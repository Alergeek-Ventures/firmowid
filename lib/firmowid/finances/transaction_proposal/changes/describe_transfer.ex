defmodule Firmowid.Finances.TransactionProposal.Changes.DescribeTransfer do
  @moduledoc """
  Ties a proposal to its transfer and to the bank data the transfer had then.

  A transfer settled or changed since it was judged gets no proposal (`StaleRecord`): it would replace the
  one a person has just applied, and with it the way to undo it.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Ash.Error.Changes.StaleRecord
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Scope

  # What the bank sends and a proposal may rest on.
  @bank_fields [
    :creditor_name,
    :creditor_account,
    :debtor_name,
    :debtor_account,
    :booking_date,
    :value_date,
    :remittance_information_unstructured,
    :revolut_transaction_code
  ]

  @answer_fields [:kind, :reason, :cost_invoice_id, :sales_invoice_id]

  # An upsert writes only what the changeset names, and the answer it replaces may have had these.
  @of_one_answer [
    :cost_invoice_id,
    :sales_invoice_id,
    :batch_id,
    :salary_member_id,
    :salary_month
  ]

  @impl true
  def change(changeset, _opts, %{tenant: tenant} = context) do
    case Changeset.get_argument(changeset, :transaction) do
      %Transaction{organization_id: ^tenant} = transaction ->
        answer = Map.new(@answer_fields, &{&1, Changeset.get_attribute(changeset, &1)})

        changeset
        |> Changeset.force_change_attributes(Map.new(@of_one_answer, &{&1, Changeset.get_attribute(changeset, &1)}))
        |> Changeset.force_change_attribute(:transaction_id, transaction.id)
        |> Changeset.force_change_attribute(:fingerprint, fingerprint(answer, transaction))
        |> Changeset.before_action(&require_unchanged(&1, transaction, %Scope{actor: context.actor, tenant: tenant}))

      _missing_or_of_another_company ->
        Changeset.add_error(changeset,
          field: :transaction,
          message: "is not a transfer of this organization"
        )
    end
  end

  defp require_unchanged(changeset, judged, scope) do
    with :ok <- Invoicing.lock_for_linking(judged.id, [], scope),
         {:ok, current} <-
           Finances.get_transaction(judged.id,
             load: [:reconciliation_status],
             not_found_error?: false,
             scope: scope
           ) do
      if current != nil and current.reconciliation_status == :pending and
           bank_data(current) == bank_data(judged),
         do: changeset,
         else: Changeset.add_error(changeset, StaleRecord.exception(resource: changeset.resource))
    else
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end

  @doc "Whether the bank data of the transfer is still what the proposal was made for."
  @spec current?(Ash.Resource.Record.t(), Transaction.t()) :: boolean()
  def current?(proposal, transaction), do: proposal.fingerprint == fingerprint(proposal, transaction)

  @doc """
  Names an answer, given as the attributes of a proposal or the proposal itself, and the bank data of the
  transfer it was given for.
  """
  @spec fingerprint(map(), Transaction.t()) :: String.t()
  def fingerprint(answer, transaction) do
    (Enum.map(@answer_fields, &to_string(Map.get(answer, &1))) ++ bank_data(transaction))
    |> Jason.encode!()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp bank_data(transaction) do
    # Not as Money prints it: that depends on the language of whoever runs this.
    amount =
      transaction.amount
      |> Money.to_decimal()
      |> Decimal.normalize()
      |> Decimal.to_string(:normal)

    [
      amount,
      to_string(Money.to_currency_code(transaction.amount))
      | Enum.map(@bank_fields, &to_string(Map.fetch!(transaction, &1)))
    ]
  end
end
