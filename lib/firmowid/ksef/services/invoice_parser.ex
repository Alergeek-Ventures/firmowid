defmodule Firmowid.Ksef.Services.InvoiceParser do
  @moduledoc """
  Parses FA(3) KSeF invoice XML into a map suitable for CostInvoice changeset.
  """

  import SweetXml

  @fa3_namespace "http://crd.gov.pl/wzor/2025/06/25/13775/"

  @doc """
  Parses FA(3) XML binary and returns a map of invoice attributes.

  Returns `{:ok, attrs}` on success, `{:error, reason}` on failure.

  ## Example

      iex> xml = File.read!("path/to/invoice.xml")
      iex> {:ok, attrs} = Firmowid.Ksef.Services.InvoiceParser.parse(xml)
      iex> attrs.seller_nip
      "7191575524"
  """
  @spec parse(binary()) :: {:ok, map()} | {:error, term()}
  def parse(xml) when is_binary(xml) do
    attrs =
      xml
      |> SweetXml.parse(namespace_conformant: true, dtd: :none)
      |> xmap(
        seller_nip: tns_xpath(~x"/Faktura/Podmiot1/DaneIdentyfikacyjne/NIP/text()"os),
        seller: tns_xpath(~x"/Faktura/Podmiot1/DaneIdentyfikacyjne/Nazwa/text()"os),
        seller_country_code: tns_xpath(~x"/Faktura/Podmiot1/Adres/KodKraju/text()"os),
        seller_address: tns_xpath(~x"/Faktura/Podmiot1/Adres/AdresL1/text()"os),
        seller_email: tns_xpath(~x"/Faktura/Podmiot1/DaneKontaktowe/Email/text()"os),
        seller_phone: tns_xpath(~x"/Faktura/Podmiot1/DaneKontaktowe/Telefon/text()"os),
        currency: tns_xpath(~x"/Faktura/Fa/KodWaluty/text()"s),
        issue_date: tns_xpath(~x"/Faktura/Fa/P_1/text()"s),
        sale_date: tns_xpath(~x"/Faktura/Fa/P_6/text()"os),
        sale_period_end: tns_xpath(~x"/Faktura/Fa/OkresFa/P_6_Do/text()"os),
        advance_payments: [
          tns_xpath(~x"/Faktura/Fa/ZaliczkaCzesciowa"l),
          payment_date: tns_xpath(~x"./P_6Z/text()"os)
        ],
        invoice_identifier: tns_xpath(~x"/Faktura/Fa/P_2/text()"s),
        total_amount: tns_xpath(~x"/Faktura/Fa/P_15/text()"s),
        vat: [
          tns_xpath(~x"/Faktura/Fa"),
          amounts: tns_xpath(~x"./P_14_1/text() | ./P_14_2/text() | ./P_14_3/text() | ./P_14_4/text()"ls),
          amounts_pln: tns_xpath(~x"./P_14_1W/text() | ./P_14_2W/text() | ./P_14_3W/text() | ./P_14_4W/text()"ls)
        ],
        charges: [
          tns_xpath(~x"/Faktura/Fa/Rozliczenie/Obciazenia"l),
          amount: tns_xpath(~x"./Kwota/text()"s)
        ],
        deductions: [
          tns_xpath(~x"/Faktura/Fa/Rozliczenie/Odliczenia"l),
          amount: tns_xpath(~x"./Kwota/text()"s)
        ],
        invoice_type: tns_xpath(~x"/Faktura/Fa/RodzajFaktury/text()"s),
        corrected_invoices: [
          tns_xpath(~x"/Faktura/Fa/DaneFaKorygowanej"l),
          ksef_number: tns_xpath(~x"./NrKSeFFaKorygowanej/text()"os)
        ],
        due_date: tns_xpath(~x"/Faktura/Fa/Platnosc/TerminPlatnosci/Termin/text()"os),
        payment_method: tns_xpath(~x"/Faktura/Fa/Platnosc/FormaPlatnosci/text()"os),
        # Platnosc may list several accounts: read the first one, its number with its SWIFT code.
        account_number: tns_xpath(~x"/Faktura/Fa/Platnosc/RachunekBankowy[1]/NrRB/text()"os),
        account_swift: tns_xpath(~x"/Faktura/Fa/Platnosc/RachunekBankowy[1]/SWIFT/text()"os),
        items_list: [
          tns_xpath(~x"/Faktura/Fa/FaWiersz"l),
          name: tns_xpath(~x"./P_7/text()"os),
          quantity: tns_xpath(~x"./P_8B/text()"of),
          price: tns_xpath(~x"./P_9A/text()"of)
        ],
        sale_date_lines: [
          tns_xpath(~x"/Faktura/Fa/FaWiersz"l),
          before_correction: tns_xpath(~x"./StanPrzed/text()"s),
          sale_date: tns_xpath(~x"./P_6A/text()"os)
        ],
        order_items: [
          tns_xpath(~x"/Faktura/Fa/Zamowienie/ZamowienieWiersz"l),
          name: tns_xpath(~x"./P_7Z/text()"os),
          quantity: tns_xpath(~x"./P_8BZ/text()"of),
          price: tns_xpath(~x"./P_9AZ/text()"of)
        ]
      )
      |> trim_fields()
      |> put_original_invoice_ksef_number()
      |> Map.update!(:issue_date, &parse_date/1)
      |> Map.update!(:sale_date, &parse_date/1)
      |> Map.update!(:due_date, &parse_date/1)
      |> Map.update!(:total_amount, &parse_decimal/1)
      |> Map.update!(:invoice_type, &parse_invoice_type/1)
      |> Map.update!(:payment_method, &parse_payment_method/1)

    attrs =
      attrs
      |> put_sale_date()
      |> put_due_date()
      |> put_vat_amount()
      |> put_amount()
      |> put_order_items()

    {:ok, attrs}
  rescue
    e -> {:error, Exception.format(:error, e, __STACKTRACE__)}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  @doc """
  Reads the number of an FA(3) invoice (P_2), or `:error` when the file is not one.

  For files of anyone on the internet: `parse/1` makes an atom of every tag name, and atoms are never
  freed, so a file of made-up tags could exhaust them and stop the application. This makes none.
  """
  @spec invoice_number(binary()) :: {:ok, String.t()} | :error
  def invoice_number(xml) when is_binary(xml) do
    options = [
      :disallow_entities,
      external_entities: :none,
      event_fun: &collect_number/3,
      event_state: {[], []}
    ]

    with {:ok, {_path, text}, _rest} <- :xmerl_sax_parser.stream(xml, options),
         number = text |> List.to_string() |> String.trim(),
         true <- String.length(number) in 1..256 do
      {:ok, number}
    else
      _not_an_invoice -> :error
    end
  end

  @fa3_namespace_chars String.to_charlist(@fa3_namespace)

  defp collect_number({:startElement, @fa3_namespace_chars, name, _qualified, _attributes}, _location, {path, text}),
    do: {[name | path], text}

  defp collect_number({:startElement, _namespace, _name, _qualified, _attributes}, _location, {path, text}),
    do: {[:foreign | path], text}

  defp collect_number({:endElement, _namespace, _name, _qualified}, _location, {[_name_or_foreign | path], text}),
    do: {path, text}

  defp collect_number({:characters, characters}, _location, {[~c"P_2", ~c"Fa", ~c"Faktura"] = path, text}),
    do: {path, text ++ characters}

  defp collect_number(_event, _location, state), do: state

  defp tns_xpath(xpath), do: add_namespace(xpath, "", @fa3_namespace)

  defp parse_date(nil), do: nil
  defp parse_date(date), do: Date.from_iso8601!(date)

  # Without P_6, a periodic invoice is sold at the end of its period (OkresFa/P_6_Do), an advance
  # when its payments were received (ZaliczkaCzesciowa/P_6Z), and any other invoice on the date
  # every line but a correction's before-state (StanPrzed) states (P_6A). Otherwise the issue date
  # stands, and no received document is rejected for its dates.
  defp put_sale_date(%{sale_date: nil} = attrs) do
    attrs
    |> drop_sale_date_sources()
    |> Map.put(:sale_date, sale_date_from_document(attrs))
  end

  defp put_sale_date(attrs), do: drop_sale_date_sources(attrs)

  defp drop_sale_date_sources(attrs), do: Map.drop(attrs, [:sale_date_lines, :sale_period_end, :advance_payments])

  defp sale_date_from_document(attrs) do
    line_dates =
      for %{before_correction: before, sale_date: date} <- attrs.sale_date_lines,
          before != "1",
          do: date

    parse_date(attrs.sale_period_end) ||
      common_date(Enum.map(attrs.advance_payments, & &1.payment_date)) ||
      common_date(line_dates) ||
      attrs.issue_date
  end

  # A date only when the document states the same one everywhere it states any.
  defp common_date(dates) do
    case Enum.uniq(dates) do
      [date] when is_binary(date) -> parse_date(date)
      _none_or_several -> nil
    end
  end

  # A collective correction (several DaneFaKorygowanej) corrects none of its invoices alone, so it
  # stands as a document of its own, as does a correction of an invoice outside KSeF.
  defp put_original_invoice_ksef_number(%{corrected_invoices: corrected} = attrs) do
    number =
      case corrected do
        [%{ksef_number: number}] -> number
        _none_or_several -> nil
      end

    attrs
    |> Map.delete(:corrected_invoices)
    |> Map.put(:original_invoice_ksef_number, number)
  end

  defp parse_decimal(nil), do: nil
  defp parse_decimal(amount), do: Decimal.new(amount)

  # A correction states only what it changes (art. 106j ust. 2 pkt 6 of the VAT Act): without
  # TerminPlatnosci the term of the corrected invoice stands, so the correction gets none and
  # `CostInvoice.effective_due_date` keeps the earlier one. An invoice of its own is due on issue.
  defp put_due_date(%{due_date: nil, original_invoice_ksef_number: nil} = attrs),
    do: %{attrs | due_date: attrs.issue_date}

  defp put_due_date(attrs), do: attrs

  # Polish VAT is P_14_1 to P_14_4, which a foreign-currency invoice also states in PLN (P_14_xW);
  # P_14_5 is the VAT of another EU country (OSS). A correction states the change. No field, no VAT.
  defp put_vat_amount(%{vat: vat, currency: currency} = attrs) do
    amounts = if currency == "PLN", do: vat.amounts, else: vat.amounts_pln

    attrs
    |> Map.delete(:vat)
    |> Map.put(
      :vat_amount,
      Enum.reduce(amounts, Decimal.new(0), &Decimal.add(Decimal.new(String.trim(&1)), &2))
    )
  end

  # The amount due is P_15 plus charges (such as a bottle deposit) and minus deductions (Rozliczenie).
  defp put_amount(%{currency: currency, total_amount: total_amount} = attrs) do
    amount_due =
      total_amount
      |> Decimal.add(sum_amounts(attrs.charges))
      |> Decimal.sub(sum_amounts(attrs.deductions))

    attrs
    |> Map.drop([:currency, :total_amount, :charges, :deductions])
    |> Map.put(:amount, Money.new!(currency, amount_due))
  end

  # An advance invoice lists what was ordered in Zamowienie and has no invoice rows.
  defp put_order_items(%{items_list: [], order_items: order_items} = attrs),
    do: attrs |> Map.delete(:order_items) |> Map.put(:items_list, order_items)

  defp put_order_items(attrs), do: Map.delete(attrs, :order_items)

  defp sum_amounts(entries), do: Enum.reduce(entries, Decimal.new(0), &Decimal.add(Decimal.new(&1.amount), &2))

  defp parse_invoice_type("VAT"), do: :vat
  defp parse_invoice_type("KOR"), do: :kor
  defp parse_invoice_type("ZAL"), do: :zal
  defp parse_invoice_type("ROZ"), do: :roz
  defp parse_invoice_type("UPR"), do: :upr
  defp parse_invoice_type("KOR_ZAL"), do: :kor_zal
  defp parse_invoice_type("KOR_ROZ"), do: :kor_roz

  defp parse_invoice_type(type) do
    raise ArgumentError, "Unknown FA(3) invoice type: #{inspect(type)}"
  end

  defp parse_payment_method(nil), do: nil
  defp parse_payment_method("1"), do: :cash
  defp parse_payment_method("2"), do: :card
  defp parse_payment_method("3"), do: :voucher
  defp parse_payment_method("4"), do: :check
  defp parse_payment_method("5"), do: :loan
  defp parse_payment_method("6"), do: :bank_transfer
  defp parse_payment_method("7"), do: :mobile

  defp parse_payment_method(code) do
    raise ArgumentError, "Unknown FA(3) payment method code: #{inspect(code)}"
  end

  defp trim_fields(map) do
    Map.new(map, fn
      {k, ""} ->
        {k, nil}

      {k, v} when is_binary(v) ->
        case String.trim(v) do
          "" -> {k, nil}
          trimmed -> {k, trimmed}
        end

      {k, v} when is_list(v) ->
        {k, Enum.map(v, &trim_fields/1)}

      {k, v} ->
        {k, v}
    end)
  end
end
