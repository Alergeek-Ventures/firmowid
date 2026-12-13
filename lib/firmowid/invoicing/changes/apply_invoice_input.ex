defmodule Firmowid.Invoicing.Changes.ApplyInvoiceInput do
  @moduledoc "Applies typed document input through the owning invoice action's accepted fields."
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Resource.Info
  alias Firmowid.Invoicing.SalesInvoiceItem

  @doc "Casts accepted fields and forwards supplied line items, settlement entries and third parties to relationship management."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    changeset = keep_defaults(changeset)

    case Ash.Changeset.get_argument(changeset, :input) do
      nil ->
        changeset

      input ->
        # Clients may send null for fields they leave out; it must not replace a field's default.
        attributes =
          input
          |> Map.take(changeset.action.accept)
          |> Map.reject(fn {field, value} ->
            is_nil(value) and defaulted?(changeset.resource, field)
          end)

        changeset = Ash.Changeset.change_attributes(changeset, attributes)

        changeset =
          case Map.fetch(input, :sales_invoice_items) do
            {:ok, items} ->
              Ash.Changeset.set_argument(
                changeset,
                :sales_invoice_items,
                without_null_defaults(items)
              )

            :error ->
              changeset
          end

        changeset = forward_settlement_entries(changeset, Map.get(input, :settlement_entries))

        # A null list keeps a draft's saved parties and gives a correction the corrected invoice's.
        case Map.get(input, :third_parties) do
          nil -> changeset
          parties -> Ash.Changeset.set_argument(changeset, :third_parties, parties)
        end
    end
  end

  # A correction (`:correct`) has no settlement entries of its own; refusing them keeps an agent
  # from believing it changed them.
  defp forward_settlement_entries(changeset, entries) do
    cond do
      Enum.any?(changeset.action.arguments, &(&1.name == :settlement_entries)) and
          not is_nil(entries) ->
        Ash.Changeset.set_argument(changeset, :settlement_entries, entries)

      entries in [nil, []] ->
        changeset

      true ->
        Ash.Changeset.add_error(changeset,
          field: :settlement_entries,
          message: gettext_noop("A correction cannot change the invoice's charges and deductions.")
        )
    end
  end

  # The same holds for the fields given beside `input`: a null on a field with a default
  # means "left out", so a new invoice takes the default and a revised one keeps its value.
  defp keep_defaults(changeset) do
    Enum.reduce(changeset.action.accept, changeset, fn field, changeset ->
      cond do
        Map.fetch(changeset.attributes, field) != {:ok, nil} or
            not defaulted?(changeset.resource, field) ->
          changeset

        changeset.action_type == :create ->
          default = Info.attribute(changeset.resource, field).default
          Ash.Changeset.change_default_attribute(changeset, field, default)

        true ->
          Ash.Changeset.clear_change(changeset, field)
      end
    end)
  end

  # A line's field likewise: a line takes its default, and a correction's line inherits it.
  defp without_null_defaults(items) when is_list(items) do
    Enum.map(items, fn item ->
      Map.reject(item, fn {field, value} ->
        is_nil(value) and
          match?(%{default: default} when not is_nil(default), item_attribute(field))
      end)
    end)
  end

  defp without_null_defaults(items), do: items

  defp item_attribute(field) when is_atom(field), do: Info.attribute(SalesInvoiceItem, field)
  defp item_attribute(_field), do: nil

  defp defaulted?(resource, field), do: not is_nil(Info.attribute(resource, field).default)
end
