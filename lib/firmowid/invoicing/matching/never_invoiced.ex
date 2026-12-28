defmodule Firmowid.Invoicing.Matching.NeverInvoiced do
  @moduledoc """
  Tells the transfers that may pay something no invoice is issued for: a salary, a business trip, ZUS,
  a tax, a transfer between the company's own accounts, or an expected payment.

  One already assigned to any of these, or skipped, is not pending, so matching never gets it. This is
  for those nobody assigned yet: `Matching.JointPayment` links on weaker evidence than one pair needs,
  and people who work for the company also issue it invoices. In doubt a transfer is one of these.
  """

  alias Firmowid.Analysis
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Core.Member
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Taxes.Forecast.PublicOffices

  require Ash.Query

  @enforce_keys [:own_accounts, :team, :expected]
  defstruct [:own_accounts, :team, :expected]

  @type t :: %__MODULE__{
          own_accounts: OwnAccounts.t(),
          team: MapSet.t({:name | :account, String.t()}),
          expected: [Money.t()]
        }

  # As `PublicOffices.plain/1` writes a title.
  @title ~r/\b(?:
    wynagrodz | pensj | wyplat | premi[aei]\b | zasil(?:ek|k) | salar(?:y|ies)\b | payroll | wages?\b |
    delegacj | podroz[y]?\ sluzbow | business\ trip |
    zus\b | sklad(?:ka|ki|ke|ek)\b | podat(?:ek|k) | (?:pit|cit)\b | vat-?7 |
    przelew\ (?:wlasny|wewnetrzny) | srodki\ wlasne
  )/x

  @doc "Reads what tells these transfers from others."
  @spec load(Scope.t()) :: t()
  def load(scope) do
    %__MODULE__{
      own_accounts: OwnAccounts.load(scope),
      team: MapSet.union(team_accounts(scope), paid_team(scope)),
      expected:
        %{fulfilled: false}
        |> Finances.list_expected_transactions!(query: [select: [:amount]], scope: scope)
        |> Enum.map(& &1.amount)
    }
  end

  # The matcher may not read about the team, only which accounts are its.
  defp team_accounts(%{tenant: organization_id}) do
    scope =
      Scope.new!(%SystemActor{org_id: organization_id, role: :payout_recognizer}, organization_id)

    [scope: scope, query: [select: [:bank_account_number]]]
    |> Member.list!()
    |> Enum.flat_map(&keys(nil, &1.bank_account_number))
    |> MapSet.new()
  end

  # Whoever got a salary or the money for a business trip before.
  defp paid_team(scope) do
    query =
      Transaction
      |> Ash.Query.filter(has_salary? or has_delegation?)
      |> Ash.Query.select([:creditor_name, :creditor_account])

    %{}
    |> Finances.list_transactions!(query: query, scope: scope)
    |> Enum.flat_map(&keys(&1.creditor_name, &1.creditor_account))
    |> MapSet.new()
  end

  @doc "Whether the transfer may be one of these."
  @spec may_be?(t(), Transaction.t()) :: boolean()
  def may_be?(%__MODULE__{} = never, transaction) do
    {name, account} = other_side(transaction)

    Analysis.public_levy(transaction) != nil or PublicOffices.tax_office?(name) or
      PublicOffices.zus?(name) or
      OwnAccounts.transfer?(transaction, never.own_accounts) or
      Enum.any?(keys(name, account), &(&1 in never.team)) or
      Enum.any?(never.expected, &Money.equal?(&1, transaction.amount)) or
      PublicOffices.plain(transaction.remittance_information_unstructured) =~ @title
  end

  defp other_side(%Transaction{amount: amount} = transaction) do
    if Money.positive?(amount),
      do: {transaction.debtor_name, transaction.debtor_account},
      else: {transaction.creditor_name, transaction.creditor_account}
  end

  defp keys(name, account) do
    for {_kind, value} = key when value != nil <- [
          name: CounterpartyDetection.normalize_name(name),
          account: AccountNumber.key(account)
        ],
        do: key
  end
end
