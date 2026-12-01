defmodule Firmowid.Invoicing.Changes.SendOfflineInvoice do
  @moduledoc """
  E-mails an invoice issued in offline24 mode to the buyer at once, with the codes that prove it
  before KSeF has it; an invoice issued online is e-mailed once KSeF accepts it.

  Queued in the issuing transaction, after `FreezeOfflineDocument`, so it goes out only with
  the invoice.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Communication
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @doc "Dispatches the e-mail of an offline24 invoice after it is written."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    scope = %Scope{
      actor: %SystemActor{org_id: context.tenant, role: :sales_invoice_processor},
      tenant: context.tenant
    }

    Ash.Changeset.after_action(changeset, fn
      _changeset, %{ksef_offline_xml: xml} = invoice when is_binary(xml) ->
        with {:ok, _result} <- Communication.dispatch(invoice, :issued_offline, scope),
             do: {:ok, invoice}

      _changeset, invoice ->
        {:ok, invoice}
    end)
  end
end
