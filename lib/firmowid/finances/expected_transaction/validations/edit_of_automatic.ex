defmodule Firmowid.Finances.ExpectedTransaction.Validations.EditOfAutomatic do
  @moduledoc """
  Limits what a person may change in an expectation kept by an automation to its date and amount:
  the automation finds and names the payment by the rest. The amount keeps its currency and its
  side, since a tax typed without the minus would turn into income; zero means there is nothing to pay.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidChanges

  @impl true
  def validate(changeset, _opts, context) do
    expected = Ash.load!(changeset.data, :is_automatic, Ash.Context.to_opts(context))

    if expected.is_automatic, do: validate_edit(changeset, expected), else: :ok
  end

  defp validate_edit(changeset, expected) do
    amount = Changeset.get_argument(changeset, :amount)

    cond do
      renamed?(changeset, :description) or renamed?(changeset, :counterparty_name) ->
        error(gettext_noop("Firmowid keeps this expected transaction. Only its date and amount can be changed."))

      amount && not same_side?(amount, expected.automatic_amount || expected.amount) ->
        error(gettext_noop("Keep the currency and the sign of the amount: expenses are negative, income is positive."))

      true ->
        :ok
    end
  end

  defp renamed?(changeset, field),
    do: Changeset.get_argument(changeset, field) not in [nil, Map.get(changeset.data, field)]

  defp same_side?(amount, original) do
    Money.to_currency_code(amount) == Money.to_currency_code(original) and
      (Money.zero?(amount) or Money.positive?(amount) == Money.positive?(original))
  end

  defp error(message), do: {:error, InvalidChanges.exception(fields: [], message: message)}
end
