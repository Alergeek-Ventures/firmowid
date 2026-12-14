defmodule Firmowid.Invoicing.Changes.LinkCorrectedKsefInvoice do
  @moduledoc """
  Links an imported correction to the VAT invoice it corrects, found by the KSeF number
  of the corrected document.

  Corrections in Firmowid all point at the original VAT invoice, so a correction of a
  correction links to that correction's original. A correction naming an invoice in KSeF is
  rejected when that invoice is missing from the organization's invoices, or when another
  correction of it was stored in KSeF in the same second, which leaves their order undetermined.

  A correction whose every corrected invoice was issued outside KSeF names no invoice Firmowid
  can hold, so it is imported on its own, without a link, with the differences its document
  states per VAT rate group.

  A collective correction (`art. 106j ust. 3`) may name several invoices and states only
  differences per VAT rate group. When every invoice it names is in Firmowid, each named once
  by its KSeF number, it is left unlinked and the invoices are put in the changeset context for
  `RecordCollectiveCorrectionShares` to divide the differences among them. Otherwise it is
  skipped like a correction of a missing invoice, and a later import records it once its
  invoices are there.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Invoicing.SalesInvoice

  require Ash.Query

  @missing gettext_noop("the invoice being corrected is not saved in Firmowid")
  @not_single gettext_noop("the invoice being corrected is a collective correction of several invoices")

  @doc """
  Sets `corrected_invoice_id` of a correction from its `corrected_invoice_ksef_number` argument,
  or handles a correction that names several invoices.
  """
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    ksef_number = Ash.Changeset.get_argument(changeset, :corrected_invoice_ksef_number)
    count = Ash.Changeset.get_argument(changeset, :corrected_invoice_count) || 1
    numbers = Ash.Changeset.get_argument(changeset, :corrected_invoice_ksef_numbers)
    # FA(3) names a corrected invoice by its KSeF number, or marks it as issued outside KSeF.
    outside_ksef? = count > 0 and numbers == []

    case Ash.Changeset.get_attribute(changeset, :ksef_invoice_kind) do
      # An advance invoice corrects nothing.
      :advance ->
        changeset

      # Neither does a settlement invoice, which states the advances it settles.
      :settlement ->
        changeset

      :vat ->
        changeset

      kind when is_correction_kind(kind) ->
        link_correction(
          changeset,
          count,
          ksef_number,
          outside_ksef?,
          Ash.Context.to_opts(context)
        )
    end
  end

  # None of the corrected invoices is in KSeF, so none can be in Firmowid; the correction is
  # imported on its own, as a collective one is, with the differences its document states.
  defp link_correction(changeset, _count, _ksef_number, true, _opts), do: changeset

  defp link_correction(changeset, count, _ksef_number, _outside_ksef?, opts) when count > 1,
    do: link_collective(changeset, opts)

  defp link_correction(changeset, _count, ksef_number, _outside_ksef?, opts),
    do: link_single(changeset, ksef_number, opts)

  defp link_single(changeset, nil, _opts), do: add_missing(changeset)
  defp link_single(changeset, ksef_number, opts), do: link(changeset, ksef_number, opts)

  defp link_collective(changeset, opts) do
    numbers = Ash.Changeset.get_argument(changeset, :corrected_invoice_ksef_numbers)
    count = Ash.Changeset.get_argument(changeset, :corrected_invoice_count)

    # Every corrected invoice must be named once by its KSeF number, or its differences cannot be
    # divided among all of them. A skipped correction comes back with a later import, which starts
    # from the oldest skipped invoice.
    if length(numbers) == count and numbers == Enum.uniq(numbers) do
      case find_corrected_invoices(numbers, opts) do
        {:ok, invoices} ->
          put_collective_invoices(changeset, invoices)

        {:missing, message} ->
          add_missing(changeset, message)

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    else
      add_missing(changeset, @missing)
    end
  end

  # Every number must name exactly one of the organization's invoices, and no two of them the same
  # one.
  defp find_corrected_invoices(numbers, opts) do
    query =
      SalesInvoice
      |> Ash.Query.filter(ksef_number in ^numbers)
      |> Ash.Query.select([:id, :ksef_number, :ksef_invoice_kind, :corrected_invoice_id])

    with {:ok, referenced} <- list(query, opts),
         true <-
           Enum.all?(
             numbers,
             &(Enum.count(referenced, fn invoice -> invoice.ksef_number == &1 end) == 1)
           ),
         {:ok, ids} <- root_ids(referenced) do
      if length(Enum.uniq(ids)) == length(ids),
        do: corrected_invoice_states(ids, opts),
        else: {:missing, @missing}
    else
      false -> {:missing, @missing}
      {:missing, message} -> {:missing, message}
      {:error, error} -> {:error, error}
    end
  end

  # Corrections in Firmowid all point at the original VAT invoice, so a correction among the named
  # documents counts as the invoice it corrects, as it does for a single one. A collective
  # correction has no single original to divide the differences by.
  defp root_ids(referenced) do
    Enum.reduce_while(referenced, {:ok, []}, fn
      %SalesInvoice{ksef_invoice_kind: kind, corrected_invoice_id: nil}, _ids
      when is_correction_kind(kind) ->
        {:halt, {:missing, @not_single}}

      invoice, {:ok, ids} ->
        {:cont, {:ok, [invoice.corrected_invoice_id || invoice.id | ids]}}
    end)
  end

  # A correction states its differences in its own currency, so they cannot be divided among
  # invoices in another one, as `SetCurrencyRates` requires of a single corrected invoice.
  defp put_collective_invoices(changeset, invoices) do
    currency = Ash.Changeset.get_attribute(changeset, :currency)

    if Enum.all?(invoices, &(&1.currency == currency)) do
      Ash.Changeset.set_context(changeset, %{collective_correction_invoices: invoices})
    else
      Ash.Changeset.add_error(changeset,
        field: :currency,
        message: gettext_noop("A correction cannot change the invoice's currency.")
      )
    end
  end

  # The state each corrected invoice is in now, which the shares are proportional to.
  defp corrected_invoice_states(ids, opts) do
    query =
      SalesInvoice
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.load([
        :gross_value,
        sales_invoice_items: [:net_value],
        latest_correction: [:gross_value, sales_invoice_items: [:net_value]]
      ])

    list(query, opts)
  end

  defp list(query, opts), do: SalesInvoice.list(%{documents: true}, Keyword.put(opts, :query, query))

  defp link(changeset, ksef_number, opts) do
    query =
      SalesInvoice
      |> Ash.Query.filter(ksef_number == ^ksef_number)
      |> Ash.Query.select([:id, :ksef_invoice_kind, :corrected_invoice_id])

    case SalesInvoice.list(%{documents: true}, Keyword.put(opts, :query, query)) do
      {:ok, [%SalesInvoice{ksef_invoice_kind: kind, corrected_invoice_id: nil}]}
      when is_correction_kind(kind) ->
        add_missing(changeset, @not_single)

      {:ok, [%SalesInvoice{ksef_invoice_kind: kind, corrected_invoice_id: id}]}
      when is_correction_kind(kind) ->
        link_to(changeset, id, opts)

      {:ok, [%SalesInvoice{id: id}]} ->
        link_to(changeset, id, opts)

      {:ok, []} ->
        add_missing(changeset)

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  # Corrections are ordered by locked_at, which has whole seconds; a tie would make the order ambiguous.
  defp link_to(changeset, original_id, opts) do
    locked_at = Ash.Changeset.get_attribute(changeset, :locked_at)

    query =
      SalesInvoice
      |> Ash.Query.filter(corrected_invoice_id == ^original_id and locked_at == ^locked_at)
      |> Ash.Query.select([:id])

    case SalesInvoice.list(%{documents: true}, Keyword.put(opts, :query, query)) do
      {:ok, []} ->
        Ash.Changeset.force_change_attribute(changeset, :corrected_invoice_id, original_id)

      {:ok, [_same_second | _]} ->
        Ash.Changeset.add_error(changeset,
          field: :locked_at,
          message: gettext_noop("another correction of this invoice was saved in KSeF in the same second")
        )

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp add_missing(changeset, message \\ @missing) do
    Ash.Changeset.add_error(changeset, field: :corrected_invoice_ksef_number, message: message)
  end
end
