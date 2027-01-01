defmodule Firmowid.Invoicing.Actions.ClientLink do
  @moduledoc """
  Creates or revokes the public link of an issued sales invoice, named by its `invoice_id`.

  Corrections share the link of the invoice they correct, so both act on the whole chain (see
  `Firmowid.Invoicing.Services.SalesInvoiceSharing`). A collective correction belongs to several
  invoices and the public page does not open it, so it gets no link.

  ## Options

    * `:operation` — `:create` returns the link, an existing one unchanged; `:revoke` turns it off
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceSharing
  alias Firmowid.Scope

  @impl true
  def run(input, [operation: operation], context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    with {:ok, invoice} <-
           SalesInvoice.by_id(input.arguments.invoice_id, scope: scope, not_found_error?: true) do
      apply_operation(operation, invoice, scope)
    end
  end

  @doc "Whether the invoice can have a client link, or the reason why it gets none."
  @spec validate_linkable(SalesInvoice.t(), Scope.t()) :: :ok | {:error, Ash.Error.t()}
  def validate_linkable(invoice, scope) do
    with :ok <- validate_issued(invoice),
         {:ok, invoice} <- Ash.load(invoice, :given_correction_shares, scope: scope, lazy?: true) do
      if SalesInvoice.collective_correction?(invoice),
        do: {:error, collective_correction()},
        else: :ok
    end
  end

  defp collective_correction do
    InvalidArgument.exception(
      field: :invoice_id,
      message: gettext_noop("A collective correction has no client link. Share the invoices it corrects instead.")
    )
  end

  defp validate_issued(%{invoice_number: nil}) do
    {:error,
     InvalidArgument.exception(
       field: :invoice_id,
       message: gettext_noop("Only an issued invoice can have a client link.")
     )}
  end

  defp validate_issued(_invoice), do: :ok

  defp apply_operation(:create, invoice, scope) do
    with :ok <- validate_linkable(invoice, scope),
         {:ok, url} <- SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope),
         do: {:ok, %{invoice_id: invoice.id, url: url}}
  end

  defp apply_operation(:revoke, invoice, scope) do
    with :ok <- validate_issued(invoice),
         {:ok, _root} <- SalesInvoiceSharing.revoke_share_url_for_sales_invoice(invoice, scope),
         do: {:ok, %{invoice_id: invoice.id}}
  end
end
