defmodule Firmowid.Invoicing.Validations.SettledOnItsOwn do
  @moduledoc "Rejects skipping a cost correction, which is settled together with the invoice it corrects."
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges

  @impl true
  def validate(changeset, _opts, context) do
    invoice = Ash.load!(changeset.data, :has_original_invoice, Ash.Context.to_opts(context))

    if invoice.has_original_invoice do
      {:error,
       InvalidChanges.exception(
         fields: [],
         message: gettext_noop("A correction is settled with the invoice it corrects. Choose that invoice instead.")
       )}
    else
      :ok
    end
  end
end
