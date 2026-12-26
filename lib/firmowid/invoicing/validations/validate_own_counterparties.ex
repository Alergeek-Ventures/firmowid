defmodule Firmowid.Invoicing.Validations.ValidateOwnCounterparties do
  @moduledoc """
  Checks that the counterparties the given attributes point to belong to the organization. A foreign
  key alone also admits another organization's counterparty, which the organization cannot read.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Changeset
  alias Firmowid.Invoicing.Counterparty

  @impl true
  def validate(changeset, opts, context) do
    ash_opts = context |> Ash.Context.to_opts() |> Keyword.put(:not_found_error?, false)

    opts
    |> Keyword.fetch!(:fields)
    |> Enum.filter(&Changeset.changing_attribute?(changeset, &1))
    |> Enum.find_value(:ok, fn field ->
      case check(field, Changeset.get_attribute(changeset, field), ash_opts) do
        :ok -> nil
        error -> error
      end
    end)
  end

  defp check(_field, nil, _ash_opts), do: :ok

  defp check(field, id, ash_opts) do
    case Counterparty.get(id, ash_opts) do
      {:ok, %Counterparty{merged_into_id: nil}} ->
        :ok

      {:ok, %Counterparty{}} ->
        {:error, field: field, message: gettext_noop("This counterparty was merged into another one. Choose that one.")}

      {:ok, nil} ->
        {:error, field: field, message: gettext_noop("Counterparty must belong to the current organization.")}

      {:error, error} ->
        {:error, error}
    end
  end
end
