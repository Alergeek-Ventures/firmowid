defmodule Firmowid.Invoicing.Actions.PaymentReminder do
  @moduledoc """
  Writes the message that asks the client to pay an overdue sales invoice, named by its
  `invoice_id`, for the user to send on their own: Firmowid sends nothing. It has the invoice's
  public link, created when there is none.

  An invoice waits for a payment by the rule of the inbox (`overdue_on` of `SalesInvoice.list`),
  so one paid, skipped or cancelled meanwhile gets no message. Neither does a correction: its
  amount is the corrected total, not what is left to pay.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilder
  alias Firmowid.Invoicing.Services.SalesInvoiceSharing
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  require Ash.Query

  @loads [
    :effective_amount_due,
    :outstanding_amount,
    :effective_due_date,
    :is_paid_on_issue,
    :is_correction,
    :is_corrected,
    :third_parties,
    latest_correction: [:third_parties]
  ]

  @impl true
  def run(input, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    with {:ok, invoice} <- overdue_invoice(input.arguments.invoice_id, scope),
         {:ok, url} <- SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope) do
      {:ok,
       %{
         invoice_id: invoice.id,
         text: SalesInvoiceEmailContentBuilder.reminder_message(invoice, url)
       }}
    end
  end

  @doc "The invoice with what its reminder says, or the reason why it gets none."
  @spec overdue_invoice(Ash.UUID.t(), Scope.t()) ::
          {:ok, SalesInvoice.t()} | {:error, Ash.Error.t()}
  def overdue_invoice(id, scope) do
    %{ids: [id], overdue_on: LocalDate.today(), submission: :confirmed}
    |> SalesInvoice.list(
      query: Ash.Query.filter(SalesInvoice, ksef_invoice_kind in [:vat, :settlement]),
      load: @loads,
      scope: scope,
      page: false
    )
    |> case do
      {:ok, [invoice]} -> {:ok, invoice}
      {:ok, []} -> {:error, not_overdue()}
      {:error, error} -> {:error, error}
    end
  end

  defp not_overdue do
    InvalidArgument.exception(
      field: :invoice_id,
      message: gettext_noop("This invoice is not waiting for an overdue payment.")
    )
  end
end
