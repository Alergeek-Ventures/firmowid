defmodule Firmowid.Invoicing.ForeignService do
  @moduledoc """
  What an invoice for a service sold to a company abroad has to say: the VAT rate code and the
  annotation, NBP's exchange rate, whether VIES knows the buyer, and what is due afterwards.

  It covers services taxed where the buyer is (art. 28b of the VAT Act).
  """

  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Invoicing.EuVatNumber
  alias Firmowid.Invoicing.Services.VatEuApiClient
  alias Firmowid.Ksef.VatRate
  alias Firmowid.LocalDate

  @type answer :: %{
          buyer: :active | :inactive | :unavailable | :outside_eu,
          country: String.t() | nil,
          number: String.t() | nil,
          name: String.t() | nil,
          vat_rate: String.t() | nil,
          annotation: String.t() | nil,
          rate: CurrencyRates.nbp_rate(),
          in_pln: Decimal.t(),
          ec_sales_list_due: Date.t() | nil
        }

  @doc "Answers for a service done on `done_on` and invoiced on `issued_on`; `vat_number` is nil outside the EU."
  @spec answer(String.t() | nil, Date.t(), Date.t(), Decimal.t(), String.t()) ::
          {:ok, answer()} | {:error, :vat_number | :rate}
  def answer(vat_number, done_on, issued_on, amount, currency) do
    with {:ok, buyer} <- buyer(vat_number),
         {:ok, rate} <- rate(currency, issued_on, done_on) do
      {:ok,
       buyer
       |> Map.merge(vat(buyer, done_on))
       |> Map.merge(%{rate: rate, in_pln: amount |> Decimal.mult(rate.rate) |> Decimal.round(2)})}
    end
  end

  # A buyer VIES does not know may not be a taxpayer, and then the service is usually taxed in Poland.
  defp vat(%{buyer: :inactive}, _done_on), do: %{vat_rate: nil, annotation: nil, ec_sales_list_due: nil}

  defp vat(%{buyer: :outside_eu}, _done_on),
    do: %{vat_rate: VatRate.reverse_charge_rate(nil, :other_id), annotation: nil, ec_sales_list_due: nil}

  defp vat(buyer, done_on) do
    %{
      vat_rate: VatRate.reverse_charge_rate(buyer.country, :eu_vat),
      annotation: "odwrotne obciążenie",
      ec_sales_list_due: ec_sales_list_due(done_on)
    }
  end

  defp buyer(nil), do: {:ok, %{buyer: :outside_eu, country: nil, number: nil, name: nil}}

  defp buyer(written) do
    with <<prefix::binary-size(2), number::binary>> <- EuVatNumber.normalize(written),
         country = CountryCodes.normalize(prefix),
         true <- country != "PL",
         {:ok, number} <- EuVatNumber.check(country, number) do
      {status, name} = vies(country, number)
      {:ok, %{buyer: status, country: country, number: number, name: name}}
    else
      _not_a_vat_number -> {:error, :vat_number}
    end
  end

  defp vies(country, number) do
    case VatEuApiClient.check_vat_number(country, number) do
      {:ok, %{valid: true, name: name}} -> {:active, if(name not in [nil, "", "---"], do: name)}
      {:ok, _not_valid} -> {:inactive, nil}
      {:error, _reason} -> {:unavailable, nil}
    end
  end

  defp rate(currency, issued_on, done_on) do
    with {:error, _reason} <- CurrencyRates.nbp_rate(currency, issued_on, done_on),
         do: {:error, :rate}
  end

  # Art. 100 ust. 3 of the VAT Act: by the 25th of the month after the one the tax arose in.
  defp ec_sales_list_due(done_on) do
    next_month = done_on |> Date.end_of_month() |> Date.add(1)
    LocalDate.working_day(%{next_month | day: 25})
  end
end
