defmodule Firmowid.Finances.ExpectedTransaction.Validations.NotFulfilled do
  @moduledoc "Rejects deleting an expectation bank transactions fulfil, which would silently unlink them."
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges

  @impl true
  def validate(changeset, _opts, context) do
    expected = Ash.load!(changeset.data, :is_fulfilled, Ash.Context.to_opts(context))

    if expected.is_fulfilled do
      {:error,
       InvalidChanges.exception(
         fields: [],
         message: gettext_noop("A bank transaction is linked to this expected transaction. Unlink it first.")
       )}
    else
      :ok
    end
  end
end
