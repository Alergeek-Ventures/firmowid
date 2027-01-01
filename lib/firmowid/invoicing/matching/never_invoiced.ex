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
  alias Firmowid.Invoicing.Matching.Party
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Taxes.Forecast.PublicOffices

  require Ash.Query

  @enforce_keys [:own_accounts, :team, :expected, :partly_paid]
  defstruct [:own_accounts, :team, :expected, :partly_paid]

  @type t :: %__MODULE__{
          own_accounts: OwnAccounts.t(),
          team: MapSet.t({:name | :account, String.t()}),
          expected: [Money.t()],
          partly_paid: [{Money.t() | :unknown, Party.t()}]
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
        %{fulfilled: false, pending_at_bank: false}
        |> Finances.list_expected_transactions!(query: [select: [:amount]], scope: scope)
        |> Enum.map(& &1.amount),
      partly_paid: partly_paid(scope)
    }
  end

  # What is left of the expected payments of which something came, and whose they are.
  defp partly_paid(scope) do
    %{fulfilled: true}
    |> Finances.list_expected_transactions!(
      load: [transactions: [:expected_transactions_join_assoc]],
      scope: scope
    )
    |> Enum.map(fn expected ->
      name =
        if expected.counterparty_name in [nil, ""],
          do: expected.description,
          else: expected.counterparty_name

      {left(expected), Party.named(name)}
    end)
  end

  # As in `Matching.OnlyOwed`, a transfer in another currency or for several expected payments does not tell.
  defp left(%{amount: amount, transactions: came}) do
    if Enum.all?(
         came,
         &(&1.amount.currency == amount.currency and
             match?([_only], &1.expected_transactions_join_assoc))
       ),
       do: Enum.reduce(came, amount, &Money.sub!(&2, &1.amount)),
       else: :unknown
  end

  defp team_accounts(scope), do: MapSet.new(payout_accounts(scope), &{:account, &1})

  @doc """
  The keys (`AccountNumber.key/1`) of the accounts the team is paid to. The matcher may not read about
  the team, only which accounts are its.
  """
  @spec payout_accounts(Scope.t()) :: MapSet.t(String.t())
  def payout_accounts(%{tenant: organization_id}) do
    scope =
      Scope.new!(%SystemActor{org_id: organization_id, role: :payout_recognizer}, organization_id)

    [scope: scope, query: [select: [:bank_account_number]]]
    |> Member.list!()
    |> MapSet.new(&AccountNumber.key(&1.bank_account_number))
    |> MapSet.delete(nil)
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

  @doc """
  Whether the transfers, given as all those of one group, may be these: one of them is (`may_be?/2`), or
  one or all of them together are an expected payment or what is left of it.
  """
  @spec group_may_be?(t(), [Transaction.t(), ...]) :: boolean()
  def group_may_be?(%__MODULE__{} = never, transactions) do
    each = Enum.map(transactions, & &1.amount)
    amounts = [Enum.reduce(each, &Money.add!/2) | each]
    whole = Enum.map(never.expected, &{&1, nil})

    Enum.any?(transactions, &may_be?(never, &1)) or
      Enum.any?(whole ++ never.partly_paid, fn
        {:unknown, party} -> Enum.any?(transactions, &Party.maybe_same?(party, other_party(&1)))
        {left, _party} -> Enum.any?(amounts, &Money.equal?(&1, left))
      end)
  end

  defp other_party(transaction), do: transaction |> other_side() |> elem(0) |> Party.named()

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
