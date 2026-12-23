defmodule Firmowid.Invoicing.StripePayment.Changes.IssueInvoice do
  @moduledoc """
  Issues the invoice of a recorded Stripe payment and marks the payment invoiced, skipped when
  `InvoiceInput` finds it gets no invoice, or untaxed when Stripe charged no tax on a line of a
  VAT payer's payment.

  The payment is read from Stripe with the company's key before the transaction, so a slow
  answer holds no database connection. The invoice is issued in the payment's transaction by the
  invoicing domain's own `:issue`: it takes the payment's id, is numbered and queued for KSeF,
  so either both the invoice and the status are saved or neither is. The connection's `:invoice_kind` makes it a VAT invoice paid on the
  day of the payment or an advance invoice (KSeF ZAL) documenting that payment. A payment of a
  company that disconnected Stripe in the meantime fails, and so does one Stripe or the invoice
  rejects, or whose invoice does not add up to what Stripe took.
  """

  use Ash.Resource.Change

  alias Ash.Resource.Change.Context
  alias Firmowid.Analytics
  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.StripeConnection.Access
  alias Firmowid.Invoicing.StripePayment.InvoiceInput
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @doc "Reads the payment from Stripe, then issues its invoice inside the payment's transaction."
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_transaction(&read_payment/1)
    |> Ash.Changeset.before_action(&issue/1)
    |> Ash.Changeset.after_transaction(&capture_invoice_created/2)
  end

  defp read_payment(%{data: payment} = changeset) do
    with {:ok, connection} <-
           Invoicing.get_stripe_connection(
             scope: scope(payment, :stripe_invoicing),
             not_found_error?: true
           ),
         {:ok, organization} <-
           Core.get_organization(payment.organization_id,
             scope: scope(payment, :sales_invoice_processor)
           ),
         {:ok, api_key} <- Access.api_key(connection),
         {:ok, input} <-
           InvoiceInput.build(payment.payment_intent_id, api_key, %{
             invoice_consumers: connection.invoice_consumers,
             invoice_kind: connection.invoice_kind,
             is_vat_payer: organization.is_vat_payer,
             requested?: not is_nil(payment.invoice_requested_at)
           }) do
      Ash.Changeset.put_context(changeset, :invoice_input, input)
    else
      # Stripe says what went wrong in its message; the company reads it in the history.
      {:error, %Stripe.Error{message: message}} -> Ash.Changeset.add_error(changeset, message)
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp issue(%{context: %{invoice_input: :skip}} = changeset),
    do: Ash.Changeset.force_change_attribute(changeset, :status, :skipped)

  defp issue(%{context: %{invoice_input: :untaxed}} = changeset),
    do: Ash.Changeset.force_change_attribute(changeset, :status, :untaxed)

  defp issue(%{data: payment, context: %{invoice_input: input}} = changeset) do
    scope = scope(payment, :sales_invoice_processor)
    # A payment method without an FA(3) code is not part of an editable invoice's input.
    {payment_description, input} = Map.pop(input, :payment_description)

    invoice_number =
      Invoicing.next_sales_invoice_number(LocalDate.today(), [scope: scope],
        buyer_type: input.buyer_type,
        stripe?: true
      )

    with {:ok, invoice} <-
           Invoicing.issue_sales_invoice(
             %{
               confirmation_id: payment.id,
               input: Map.put(input, :invoice_number, invoice_number)
             },
             scope: scope,
             private_arguments: %{payment_description: payment_description}
           ),
         {:ok, %{rounded_gross_value: gross}} <-
           Ash.load(invoice, :rounded_gross_value, scope: scope),
         :ok <- adds_up(gross, payment.amount, payment.currency) do
      Ash.Changeset.force_change_attribute(changeset, :status, :invoiced)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  # The trigger runs outside a transaction, so this runs after the payment and its invoice commit.
  # The invoice's own hook would run while this transaction is still open, before the amount check.
  defp capture_invoice_created(_changeset, {:ok, %{status: :invoiced} = payment} = result) do
    Analytics.capture_business_event(
      :invoice_created,
      %SystemActor{org_id: payment.organization_id, role: :sales_invoice_processor},
      payment.organization_id,
      %{source: :stripe}
    )

    result
  end

  defp capture_invoice_created(_changeset, result), do: result

  # The invoice computes its VAT on each line's net and rounds only its total to hundredths, while
  # Stripe rounds the tax of each line to the currency's smallest unit, so the two can differ by a
  # grosz. An invoice showing another amount than the buyer paid is not issued: the error rolls it
  # back. In a zero-decimal currency the buyer can only pay whole units, so the invoice's
  # 1228.77 JPY is the 1229 JPY Stripe took.
  defp adds_up(gross, amount, currency) do
    if Decimal.eq?(StripeTerms.round_amount(gross, currency), amount),
      do: :ok,
      else: {:error, "the invoice adds up to #{gross}, Stripe took #{amount}"}
  end

  defp scope(payment, role) do
    Scope.new!(%SystemActor{org_id: payment.organization_id, role: role}, payment.organization_id)
  end
end
