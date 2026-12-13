defmodule Firmowid.Invoicing.CurrencyRates do
  @moduledoc """
  The exchange rate of a sales invoice in a foreign currency, and its VAT in PLN.

  The rate is a fact of the invoice. Each line keeps the rate its VAT converts at
  (`SalesInvoiceItem.currency_rate`), and the invoice names where the rates come from
  (`currency_rate_source`, with the table for NBP). `Changes.SetCurrencyRates` sets them when
  the invoice is saved:

    * a document imported from KSeF converts at the rates it states;
    * a correction converts at the rates of the invoice it corrects (art. 31b of the VAT Act);
    * any other invoice converts at NBP's average rate (table A) of the last business day before
      the earlier of its issue and sale dates (art. 31a).

  Documents, previews and tax calculations read the saved rates; nothing asks NBP again.
  """

  alias Firmowid.Currencies.NbpApiClient
  alias Firmowid.Ksef.VatRate

  @type nbp_rate :: %{rate: Decimal.t(), table: String.t(), table_date: Date.t()}

  @doc "NBP's rate for an invoice in `currency` issued on `issue_date` for a sale on `sale_date`."
  @spec nbp_rate(String.t(), Date.t(), Date.t() | nil) :: {:ok, nbp_rate()} | {:error, term()}
  def nbp_rate(currency, issue_date, sale_date) do
    date = if sale_date && Date.before?(sale_date, issue_date), do: sale_date, else: issue_date

    with {:ok, %{rate: rate, table_number: table, effective_date: table_date}} <-
           NbpApiClient.get_exchange_rate(currency, date) do
      {:ok, %{rate: Decimal.from_float(rate), table: table, table_date: Date.from_iso8601!(table_date)}}
    end
  end

  @doc "The rate all `items` convert at, or nil when they convert at different rates or at none."
  @spec common_rate([map()]) :: Decimal.t() | nil
  def common_rate(items) do
    case items |> Enum.map(& &1.currency_rate) |> Enum.uniq_by(&(&1 && Decimal.normalize(&1))) do
      [rate] -> rate
      _none_or_several -> nil
    end
  end

  @doc """
  The lines of the state a correction corrects, at the rates the correction converts them at.
  When both convert at one rate each, the state before converts at the correction's, as the
  correction's document does; otherwise each line keeps its own rate.
  """
  @spec state_before([map()], [map()]) :: [map()]
  def state_before(before_items, correction_items) do
    with rate when not is_nil(rate) <- common_rate(correction_items),
         before_rate when not is_nil(before_rate) <- common_rate(before_items) do
      Enum.map(before_items, &Map.put(&1, :currency_rate, rate))
    else
      nil -> before_items
    end
  end

  @doc """
  Whether `state_before/2` keeps the lines of the state a correction corrects at their own rates:
  both states convert at one and the same rate, or at none.
  """
  @spec same_rate?([map()], [map()]) :: boolean()
  def same_rate?(before_items, correction_items) do
    case {common_rate(before_items), common_rate(correction_items)} do
      {nil, nil} -> true
      {%Decimal{} = before_rate, %Decimal{} = rate} -> Decimal.eq?(before_rate, rate)
      _one_converts -> false
    end
  end

  @doc """
  The VAT of `items` in PLN, as FA(3) states it (P_14_xW) for the lines of a rate group: the VAT
  of the lines sharing a FA(3) VAT field and an exchange rate, rounded to the grosz, converted and
  rounded again, summed. Lines without VAT convert to nothing at any rate.
  """
  @spec vat_in_pln([map()]) :: Decimal.t()
  def vat_in_pln(items) do
    items
    |> Enum.reject(&Decimal.eq?(&1.vat_value, 0))
    |> Enum.group_by(&{VatRate.group(&1.vat_rate), Decimal.normalize(&1.currency_rate)}, & &1)
    |> Enum.reduce(Decimal.new(0), fn {{_vat_field, rate}, items}, sum ->
      items
      |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.vat_value, &2))
      |> Decimal.round(2)
      |> Decimal.mult(rate)
      |> Decimal.round(2)
      |> Decimal.add(sum)
    end)
  end
end
