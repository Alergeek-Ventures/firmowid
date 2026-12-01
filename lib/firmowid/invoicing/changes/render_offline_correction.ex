defmodule Firmowid.Invoicing.Changes.RenderOfflineCorrection do
  @moduledoc """
  Prepares an offline24 invoice KSeF rejected to be sent again as KSeF's technical correction:
  its FA(3) document is rendered anew from the same invoice, so a fix in Firmowid's rendering
  reaches KSeF, while the content stays as issued. A document that never reached KSeF is sent
  again unchanged.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.SubmissionInfo
  alias Firmowid.Scope

  @doc "Refuses an invoice still being sent and renders the document of a rejected one."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    # Under the row lock, so two sessions cannot both send the invoice again.
    Ash.Changeset.before_action(changeset, fn changeset ->
      invoice = changeset.data

      cond do
        SubmissionInfo.submitting?(SubmissionInfo.for_invoice(invoice)) ->
          Ash.Changeset.add_error(changeset,
            field: :ksef_number,
            message: gettext_noop("The invoice is being sent to KSeF.")
          )

        is_nil(invoice.ksef_rejected_offline_hash) ->
          changeset

        true ->
          xml = invoice |> InvoiceRenderer.render_fa3(scope: scope) |> IO.iodata_to_binary()
          Ash.Changeset.force_change_attribute(changeset, :ksef_offline_xml, xml)
      end
    end)
  end
end
