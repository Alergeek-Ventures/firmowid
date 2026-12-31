defmodule Firmowid.Invoicing.Changes.ExpectPayment do
  @moduledoc """
  Records the payment an invoice paid on issue documents as an expected transaction linked to the
  invoice, which then counts as paid. The money reaches the bank account later, often in a payment
  gateway's payout for many orders; the bank transaction that brings it fulfils the expectation.

  An invoice returned to a draft or deleted takes its expected payment back, so issuing it again
  expects the payment once and no expectation outlives its invoice.

  An imported correction of an advance invoice moves the advance's expected payment to the amount all
  the corrections of the advance leave, on the same date. An advance corrected to zero expects no
  payment, and expects it again once a later correction raises it. A payment a bank transaction
  already fulfils stays as it is, as it shows the money that came.

  The expectation follows from issuing the invoice, not from what its issuer may see, so it is
  written as the sales invoice processor: someone who only issues invoices has no access to
  payments.
  """
  use Ash.Resource.Change

  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @doc """
  Expects the payment of an issued invoice paid on issue, corrects it after a correction of an
  advance invoice, or withdraws it from an unnumbered or deleted invoice.
  """
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(%{action_type: :destroy} = changeset, _opts, context) do
    opts = processor_opts(context)

    # Before the invoice goes, while its links to the expectations still exist.
    Ash.Changeset.before_action(changeset, fn changeset ->
      case withdraw(changeset.data, opts) do
        {:ok, _invoice} -> changeset
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  def change(changeset, _opts, context) do
    opts = processor_opts(context)

    Ash.Changeset.after_action(changeset, fn _changeset, invoice ->
      case invoice do
        %{invoice_number: nil} ->
          withdraw(invoice, opts)

        %{ksef_invoice_kind: :kor_advance, corrected_invoice_id: id} when id != nil ->
          follow_correction(invoice, opts)

        _issued ->
          expect(invoice, opts)
      end
    end)
  end

  defp processor_opts(context) do
    [
      scope: %Scope{
        actor: %SystemActor{org_id: context.tenant, role: :sales_invoice_processor},
        tenant: context.tenant
      }
    ]
  end

  defp expect(invoice, opts) do
    with {:ok, loaded} <-
           Ash.load(
             invoice,
             [:is_paid_on_issue, :payment_date, :amount_due, :buyer_display_name_label],
             opts
           ),
         {:ok, _expected} <- create_expected(loaded, loaded.amount_due, opts) do
      {:ok, invoice}
    end
  end

  defp create_expected(%{is_paid_on_issue: false}, _amount, _opts), do: {:ok, nil}
  # A skipped invoice is settled outside the bank.
  defp create_expected(%{skip_invoicing: true}, _amount, _opts), do: {:ok, nil}

  defp create_expected(invoice, amount, opts) do
    Finances.create_expected_transaction(
      %{
        date: invoice.payment_date,
        amount: amount,
        description: invoice.invoice_number,
        counterparty_name: invoice.buyer_display_name_label,
        sales_invoice_ids: [invoice.id]
      },
      opts
    )
  end

  # The amount is read from the advance, not from the correction: a correction KSeF stored earlier may
  # be imported after a later one.
  defp follow_correction(correction, opts) do
    with {:ok, %{corrected_invoice: advance}} <-
           Ash.load(
             correction,
             [
               corrected_invoice: [
                 :is_paid_on_issue,
                 :payment_date,
                 :effective_amount_due,
                 :buyer_display_name_label,
                 :transactions_join_assoc,
                 expected_transactions: [:is_fulfilled]
               ]
             ],
             opts
           ),
         :ok <- correct_expected(advance, advance.effective_amount_due, opts) do
      {:ok, correction}
    end
  end

  defp correct_expected(advance, amount, opts) do
    pending = Enum.reject(advance.expected_transactions, & &1.is_fulfilled)

    cond do
      Money.zero?(amount) ->
        destroy_all(pending, opts)

      # An earlier correction to zero withdrew it. Money linked to the advance itself is its payment.
      advance.expected_transactions == [] and advance.transactions_join_assoc == [] ->
        with {:ok, _expected} <- create_expected(advance, amount, opts), do: :ok

      true ->
        each_expected(pending, &ExpectedTransaction.follow_correction(&1, amount, opts))
    end
  end

  defp withdraw(invoice, opts) do
    with {:ok, %{expected_transactions: expected}} <-
           Ash.load(invoice, :expected_transactions, opts),
         :ok <- destroy_all(expected, opts) do
      {:ok, invoice}
    end
  end

  defp destroy_all(expected, opts), do: each_expected(expected, &Finances.destroy_expected_transaction(&1, opts))

  defp each_expected(expected, operation) do
    Enum.reduce_while(expected, :ok, fn expected_transaction, :ok ->
      case operation.(expected_transaction) do
        :ok -> {:cont, :ok}
        {:ok, _updated} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end
end
