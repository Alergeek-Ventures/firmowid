defmodule Firmowid.Invoicing.Changes.FreezeOfflineDocument do
  @moduledoc """
  Keeps the FA(3) document of an invoice issued while the organization works in offline24 mode.

  Its hash goes into the codes printed on the invoice, and the document names the moment it was
  created, so KSeF must later receive these exact bytes rather than a document rendered again.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Scope

  @doc "Renders and stores the document after the invoice and its items are written."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    Ash.Changeset.after_action(changeset, fn _changeset, invoice ->
      if Ksef.offline_mode?(scope.tenant), do: freeze(invoice, scope), else: {:ok, invoice}
    end)
  end

  defp freeze(invoice, scope) do
    xml = invoice |> InvoiceRenderer.render_fa3(scope: scope) |> IO.iodata_to_binary()

    with {:ok, _frozen} <-
           SalesInvoice.freeze_offline_xml(invoice, %{ksef_offline_xml: xml}, scope: scope) do
      {:ok, %{invoice | ksef_offline_xml: xml}}
    end
  end
end
