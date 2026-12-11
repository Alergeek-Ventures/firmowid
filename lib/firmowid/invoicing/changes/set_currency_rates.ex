defmodule Firmowid.Invoicing.Changes.SetCurrencyRates do
  @moduledoc """
  Sets the exchange rate of each line of an invoice in a foreign currency, and where the rates
  come from, by the rules of `Firmowid.Invoicing.CurrencyRates`.

  With `from_document?: true` (an import from KSeF) the rates the lines state come first. A
  correction then takes the rates of the state it corrects: every line takes the one rate the
  corrected invoice converts at, or, when its lines convert at different rates, the rate of the
  corrected line of the same name. Any other invoice converts at NBP's rate.

  A draft keeps the rate issuing it would set today; when NBP is unreachable it keeps none until
  it is saved again. An invoice with a number cannot be saved without its rate.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain

  @item_fields [:id, :index, :name, :quantity, :unit, :unit_price, :discount, :vat_rate, :gtu]

  @doc "Puts `currency_rate` on every line of the `sales_invoice_items` argument and sets the invoice's source."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(%{valid?: false} = changeset, _opts, _context), do: changeset

  def change(changeset, opts, context) do
    ash_opts = Ash.Context.to_opts(context)

    case items(changeset, ash_opts) do
      {:ok, items} ->
        set_rates(changeset, items, Keyword.get(opts, :from_document?, false), ash_opts)

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp set_rates(changeset, items, from_document?, opts) do
    currency = Ash.Changeset.get_attribute(changeset, :currency)

    cond do
      is_nil(currency) ->
        no_rates(changeset, items)

      from_document? and currency != "PLN" and Enum.any?(items, &stated_rate/1) ->
        document_rates(changeset, items)

      Ash.Changeset.get_attribute(changeset, :ksef_invoice_kind) == :kor ->
        corrected_rates(changeset, items, from_document?, opts)

      currency == "PLN" ->
        no_rates(changeset, items)

      true ->
        nbp_rates(changeset, items, from_document?)
    end
  end

  defp no_rates(changeset, items), do: put_rates(changeset, items, fn _item -> nil end, nil)

  defp document_rates(changeset, items) do
    if Enum.all?(items, &stated_rate/1) do
      changeset
      |> put_rates(items, &stated_rate/1, nil)
      |> Ash.Changeset.force_change_attribute(:currency_rate_source, :document)
    else
      Ash.Changeset.add_error(changeset,
        field: :currency,
        message: gettext_noop("the invoice in KSeF states an exchange rate for only some of its lines")
      )
    end
  end

  defp corrected_rates(changeset, items, from_document?, opts) do
    with {:ok, reference} <- reference(changeset, opts),
         :ok <- same_currency(changeset, reference) do
      if reference.currency == "PLN",
        do: no_rates(changeset, items),
        else: put_corrected_rates(changeset, items, reference, from_document?)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  # An invoice saved before invoices kept their rates, and not filled in since, gives its
  # correction none: the correction converts at NBP's rate of its own dates, as it did then.
  defp put_corrected_rates(changeset, items, reference, from_document?) do
    case corrected_rate(reference, items) do
      {:ok, rate_of} ->
        changeset
        |> put_rates(items, rate_of, reference)
        |> Ash.Changeset.force_change_attribute(
          :currency_rate_source,
          reference.currency_rate_source
        )

      :not_kept ->
        nbp_rates(changeset, items, from_document?)

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp same_currency(changeset, reference) do
    if Ash.Changeset.get_attribute(changeset, :currency) == reference.currency,
      do: :ok,
      else: {:error, field: :currency, message: gettext_noop("A correction cannot change the invoice's currency.")}
  end

  defp corrected_rate(reference, items) do
    cond do
      Enum.any?(reference.sales_invoice_items, &is_nil(&1.currency_rate)) ->
        :not_kept

      rate = CurrencyRates.common_rate(reference.sales_invoice_items) ->
        {:ok, fn _item -> rate end}

      true ->
        rates_by_name(reference.sales_invoice_items, items)
    end
  end

  # Only an imported invoice converts its lines at different rates. Its correction keeps each
  # line's rate; a new line would have no rate the corrected invoice states.
  defp rates_by_name(reference_items, items) do
    rates =
      reference_items
      |> Enum.group_by(& &1.name, & &1.currency_rate)
      |> Map.new(fn {name, rates} ->
        {name, Enum.uniq_by(rates, &(&1 && Decimal.normalize(&1)))}
      end)

    if Enum.all?(items, &match?([_rate], rates[field(&1, :name)])) do
      {:ok, fn item -> hd(rates[field(item, :name)]) end}
    else
      {:error,
       field: :sales_invoice_items,
       message:
         gettext_noop(
           "The corrected invoice converts its lines at different exchange rates, so its correction can only change its existing lines."
         )}
    end
  end

  defp nbp_rates(changeset, items, from_document?) do
    currency = Ash.Changeset.get_attribute(changeset, :currency)
    issue_date = Ash.Changeset.get_attribute(changeset, :issue_date)
    sale_date = Ash.Changeset.get_attribute(changeset, :sale_date)

    case CurrencyRates.nbp_rate(currency, issue_date, sale_date) do
      {:ok, nbp} ->
        changeset
        |> put_rates(items, fn _item -> nbp.rate end, %{
          nbp_table: nbp.table,
          nbp_table_date: nbp.table_date
        })
        |> Ash.Changeset.force_change_attribute(:currency_rate_source, :nbp)

      {:error, reason} ->
        cond do
          is_nil(Ash.Changeset.get_attribute(changeset, :invoice_number)) ->
            no_rates(changeset, items)

          # An import fails its job and is retried; a skipped document would stay skipped.
          from_document? and not match?({:no_rates_found, _currency, _date}, reason) ->
            raise "NBP exchange rate unavailable for #{currency} on #{issue_date}: #{inspect(reason)}"

          true ->
            Ash.Changeset.add_error(changeset, nbp_error(reason, currency))
        end
    end
  end

  defp nbp_error({:no_rates_found, _currency, _date}, currency),
    do: [
      field: :currency,
      message: gettext_noop("NBP does not publish an exchange rate for %{currency}"),
      vars: [currency: currency]
    ]

  defp nbp_error(_reason, _currency),
    do: [field: :currency, message: gettext_noop("Could not fetch the NBP exchange rate. Please try again shortly.")]

  defp put_rates(changeset, items, rate_of, table) do
    items = Enum.map(items, &put_field(&1, :currency_rate, rate_of.(&1)))

    changeset
    |> Ash.Changeset.set_argument(:sales_invoice_items, items)
    |> Ash.Changeset.force_change_attribute(:currency_rate_source, nil)
    |> Ash.Changeset.force_change_attribute(:nbp_table, table && table.nbp_table)
    |> Ash.Changeset.force_change_attribute(:nbp_table_date, table && table.nbp_table_date)
  end

  # Without a list of lines an update keeps the saved ones, which still take the rate.
  defp items(changeset, opts) do
    case Ash.Changeset.get_argument(changeset, :sales_invoice_items) do
      items when is_list(items) ->
        {:ok, items}

      nil when changeset.action_type == :update ->
        with {:ok, invoice} <- Ash.load(changeset.data, :sales_invoice_items, opts) do
          {:ok, Enum.map(invoice.sales_invoice_items, &Map.take(&1, @item_fields))}
        end

      nil ->
        {:ok, []}
    end
  end

  # The state a correction corrects: `PrepareCorrection` keeps it for a correction issued here; an
  # imported one is linked to its original invoice by `LinkCorrectedKsefInvoice`.
  defp reference(changeset, opts) do
    case changeset.context[:invoice_reference] do
      %SalesInvoice{} = reference ->
        {:ok, reference}

      nil ->
        load = [:sales_invoice_items, corrections: :sales_invoice_items]
        id = Ash.Changeset.get_attribute(changeset, :corrected_invoice_id)

        with {:ok, corrected} <- SalesInvoice.by_id(id, Keyword.put(opts, :load, load)) do
          locked_at = Ash.Changeset.get_attribute(changeset, :locked_at)

          {:ok,
           SalesInvoiceChain.state_before(corrected, %{
             id: nil,
             locked_at: locked_at,
             inserted_at: nil
           })}
        end
    end
  end

  defp stated_rate(item), do: field(item, :currency_rate)

  # Lines come as attribute maps or as form params with string keys.
  defp field(item, key), do: Map.get(item, key, Map.get(item, to_string(key)))

  defp put_field(item, key, value) do
    if Enum.any?(Map.keys(item), &is_binary/1),
      do: Map.put(item, to_string(key), value),
      else: Map.put(item, key, value)
  end
end
