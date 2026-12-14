defmodule Firmowid.Invoicing.Changes.LinkSettledKsefAdvances do
  @moduledoc """
  Turns the advance invoices a settlement invoice (ROZ, art. 106f ust. 3) settles into the
  deductions of its settlement, one per advance, each linked to the advance it names.

  A settlement invoice's lines state the whole order while its totals state only what is left to
  pay after the advances, so deducting them gives the amount due the document states. The import is
  rejected when an advance it names is not saved in Firmowid, or when the number names something
  else; a later import records the settlement once the advance is there, as a correction of a
  missing invoice does.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.SalesInvoice

  require Ash.Query

  @missing gettext_noop("the advance invoice being settled is not saved in Firmowid")

  @doc """
  Sets `settlement_entries` to one deduction per advance of `advance_invoice_ksef_numbers`.
  """
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    numbers = Ash.Changeset.get_argument(changeset, :advance_invoice_ksef_numbers)

    if Ash.Changeset.get_attribute(changeset, :ksef_invoice_kind) == :settlement and numbers != [] do
      case advances(numbers, Ash.Context.to_opts(context)) do
        {:ok, advances} ->
          Ash.Changeset.set_argument(changeset, :settlement_entries, entries(advances))

        {:missing, message} ->
          Ash.Changeset.add_error(changeset,
            field: :advance_invoice_ksef_numbers,
            message: message
          )

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    else
      changeset
    end
  end

  defp advances(numbers, opts) do
    query =
      SalesInvoice
      |> Ash.Query.filter(ksef_number in ^numbers)
      |> Ash.Query.load([:effective_amount])

    case list(query, opts) do
      {:ok, found} -> in_document_order(numbers, found)
      {:error, error} -> {:error, error}
    end
  end

  # Every number must name exactly one of the organization's invoices, an advance one.
  defp in_document_order(numbers, found) do
    named = Enum.uniq(numbers)

    if Enum.all?(named, fn number ->
         match?(
           [%SalesInvoice{ksef_invoice_kind: :advance}],
           Enum.filter(found, &(&1.ksef_number == number))
         )
       end) do
      {:ok, Enum.map(numbers, &Enum.find(found, fn invoice -> invoice.ksef_number == &1 end))}
    else
      {:missing, @missing}
    end
  end

  # The settlement's own entries are none: its document states no charges or deductions. A corrected
  # advance is deducted at its current amount, what its latest correction leaves of it.
  defp entries(advances) do
    advances
    |> Enum.with_index()
    |> Enum.map(fn {advance, index} ->
      %{
        index: index,
        kind: :deduction,
        amount: Decimal.round(advance.effective_amount.amount, 2),
        reason: "Zaliczka nr #{advance.invoice_number}",
        advance_invoice_id: advance.id
      }
    end)
  end

  defp list(query, opts), do: SalesInvoice.list(%{documents: true}, Keyword.put(opts, :query, query))
end
