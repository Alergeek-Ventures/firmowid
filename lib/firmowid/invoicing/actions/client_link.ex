defmodule Firmowid.Invoicing.Actions.ClientLink do
  @moduledoc """
  Creates or revokes the public link of an issued sales invoice, named by its `invoice_id`.

  Corrections share the link of the invoice they correct, so both act on the whole chain (see
  `Firmowid.Invoicing.Services.SalesInvoiceSharing`).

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
           SalesInvoice.by_id(input.arguments.invoice_id, scope: scope, not_found_error?: true),
         :ok <- validate_issued(invoice) do
      apply_operation(operation, invoice, scope)
    end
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
    with {:ok, url} <- SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope),
         do: {:ok, %{invoice_id: invoice.id, url: url}}
  end

  defp apply_operation(:revoke, invoice, scope) do
    with {:ok, _root} <- SalesInvoiceSharing.revoke_share_url_for_sales_invoice(invoice, scope),
         do: {:ok, %{invoice_id: invoice.id}}
  end
end
