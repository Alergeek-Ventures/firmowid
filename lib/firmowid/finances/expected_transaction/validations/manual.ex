defmodule Firmowid.Finances.ExpectedTransaction.Validations.Manual do
  @moduledoc """
  Rejects deleting an expectation the application keeps itself: the tax forecast would add its own
  again, and the one of an invoice paid on issue makes that invoice count as paid.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges

  @impl true
  def validate(changeset, _opts, context) do
    expected = Ash.load!(changeset.data, :is_invoice_payment, Ash.Context.to_opts(context))

    cond do
      expected.forecast_key ->
        error(gettext_noop("The tax forecast keeps this expected transaction. It cannot be deleted by hand."))

      expected.is_invoice_payment ->
        error(gettext_noop("This expected transaction follows an invoice paid on issue. It cannot be deleted by hand."))

      true ->
        :ok
    end
  end

  defp error(message), do: {:error, InvalidChanges.exception(fields: [], message: message)}
end
