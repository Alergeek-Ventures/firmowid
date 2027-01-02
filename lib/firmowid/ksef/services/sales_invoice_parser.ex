defmodule Firmowid.Ksef.Services.SalesInvoiceParser do
  @moduledoc """
  Parses an FA(3) sales invoice issued outside Firmowid into `SalesInvoice` attributes.

  It reads the elements `InvoiceRenderer` writes. A document the sales invoice cannot
  represent is rejected with `{:error, {:unsupported, reason}}`: invoice kinds other than
  VAT, KOR, ZAL and ROZ, a correction or settlement with charges or deductions, a partial payment,
  a sale period or lines sold on different dates instead of one sale date, a line whose stated net,
  VAT and gross do not add up, and VAT rates outside `VatRate`. A line keeps the
  amounts its document states (`P_11`, `P_11Vat`, `P_11A`), with a price derived from them for its
  display when it states none, and the discount (`P_10`) of a line priced in gross as a net one; an
  invoice's line stating only its net or gross value keeps the VAT
  its issuer rounded for it when those roundings are the `P_14_x` the document states, and a
  descriptive payment term counts from the issue date. Split
  payment (`P_18A`) and another payment method described by `OpisPlatnosci` are kept on the
  invoice, and so are third parties
  (`Podmiot3`) in every role, with a factor's account (`RachunekBankowyFaktora`), unless they
  state more than one contact, an EORI number or a buyer ID, or the buyer's `JST` and `GV`
  markers disagree with their roles.

  An advance invoice (ZAL) takes its lines from the payment it documents (`FaWiersz`) or else from
  the order it pays for (`Zamowienie`), whichever amounts to the advance the document states, and
  one that documents only part of an order is invoiced by rate group. A correction of an advance
  invoice (KOR_ZAL) that lists its own lines marks the state before it with `StanPrzed` as any
  correction does; one that states only its order, or neither, corrects the advance by rate group,
  since the order's rows are not the advance's lines.

  A correction of invoices issued outside KSeF names no invoice Firmowid can find, and a collective one
  names several, so neither has one state before it. It keeps the differences its document states per
  rate group, whether it lists the state before it, only its differences or no lines, and converts at
  the rates its own lines or PLN VAT state.

  A correction of the corrected invoice's number (`NrFaKorygowany`) or of the seller's data
  (`Podmiot1K`) says so in the invoice's note, before the footer: the corrected invoice itself stays
  as it was issued. `NrFaKorygowany` is the right number, and the reference to the corrected invoice
  then states the wrong one.

  An invoice under the VAT margin scheme (`PMarzy`) states its sale only in gross, in `P_13_11`: its
  lines have no VAT rate and keep their gross value as the net one, with zero VAT. It may also have
  lines at VAT rates, which stay as they are, but when `P_13_11` is the only total it states, every
  line is taken for a margin scheme one, whatever rate it names.

  A settlement invoice (ROZ, art. 106f ust. 3) states the whole order in its lines and only what is
  left to pay after the advances in its totals, with the advances' numbers; one that settles an
  advance issued outside KSeF, or states no lines, states the amount left to pay by rate group
  instead, as the order it settles is not stated.

  It also reports the document's gross total (`P_15`, for a correction the change it
  makes), its VAT per rate group with any PLN conversion and, for a correction, the
  lines it lists before the correction, so the import can reject a document whose
  stated amounts or lines do not match it.
  """

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]
  import SweetXml

  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.MarginScheme
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.VatRate

  @fa3_namespace "http://crd.gov.pl/wzor/2025/06/25/13775/"
  @payment_methods %{
    "1" => :cash,
    "2" => :card,
    "3" => :voucher,
    "4" => :check,
    "5" => :credit,
    "6" => :transfer,
    "7" => :mobile
  }
  @exemption_types Map.new(VatExemption.valid_types(), &{VatExemption.label(&1), &1})
  # The third party roles a person may have, not only a company or its unit.
  @person_roles [:co_buyer, :payer, :employee]
  # The VAT rates each P_14_x (and its P_14_xW) sums; the 3% rate has no PLN amount.
  @vat_groups %{1 => ["23", "22"], 2 => ["8", "7"], 3 => ["5"], 4 => ["4"], 5 => ["3"]}
  # The FA(3) field holding a rate group's VAT in PLN (P_14_xW); the 3% group states none.
  @vat_pln_fields %{1 => :P_14_1, 2 => :P_14_2, 3 => :P_14_3, 4 => :P_14_4}
  # The VAT rates each P_13_x net total sums.
  @net_groups %{
    "1" => ["23", "22"],
    "2" => ["8", "7"],
    "3" => ["5"],
    "4" => ["4"],
    "5" => ["3"],
    "6_1" => ["0 KR"],
    "6_2" => ["0 WDT"],
    "6_3" => ["0 EX"],
    "7" => ["zw"],
    "8" => ["np I"],
    "9" => ["np II"],
    "10" => ["oo"]
  }
  # The total of the margin scheme (P_13_11), whose lines have no VAT rate.
  @margin_group "11"
  # Annotations whose procedures the sales invoice does not represent, set when "1".
  @unsupported_annotations %{
    "P_17" => "self-billing (P_17)",
    "NoweSrodkiTransportu/P_22" => "new means of transport (P_22)",
    "P_23" => "triangular procedure (P_23)"
  }
  # Elements the sales invoice cannot keep: an authorized party, the OSS procedure's rates and rarer
  # tax markers, and what a third party states beyond the data Firmowid keeps of it.
  @unsupported_elements [
    {"Podmiot3/IDNabywcy", "third party's buyer ID (IDNabywcy)"},
    {"Podmiot3/NrEORI", "third party's EORI number (NrEORI)"},
    {"Podmiot3/Adres/GLN", "third party's GLN"},
    {"Podmiot3/AdresKoresp/GLN", "third party's correspondence GLN"},
    {"PodmiotUpowazniony", "authorized party (PodmiotUpowazniony)"},
    {"Fa/FaWiersz/P_12_XII", "OSS rate (P_12_XII)"},
    {"Fa/FaWiersz/Procedura", "line procedure (Procedura)"},
    {"Fa/FaWiersz/KwotaAkcyzy", "excise duty (KwotaAkcyzy)"},
    {"Fa/Zamowienie/ZamowienieWiersz/P_12Z_XII", "OSS rate (P_12Z_XII)"},
    {"Fa/Zamowienie/ZamowienieWiersz/ProceduraZ", "line procedure (ProceduraZ)"},
    {"Fa/Zamowienie/ZamowienieWiersz/KwotaAkcyzyZ", "excise duty (KwotaAkcyzyZ)"},
    {"Fa/ZwrotAkcyzy", "excise refund (ZwrotAkcyzy)"},
    {"Fa/WarunkiTransakcji/PodmiotPosredniczacy", "intermediary in a chain transaction (PodmiotPosredniczacy)"}
  ]
  @unsupported_payment [
    {"RachunekBankowyFaktora/OpisRachunku", "factoring account description (OpisRachunku)"},
    {"RachunekBankowyFaktora/RachunekWlasnyBanku", "factor's bank's own account (RachunekWlasnyBanku)"},
    {"Skonto", "cash discount (Skonto)"},
    {"LinkDoPlatnosci", "payment link (LinkDoPlatnosci)"},
    {"IPKSeF", "payment identifier (IPKSeF)"}
  ]
  # FA(3) makes the unit optional, while every Firmowid line has one.
  @default_unit "szt."
  # The one line a settlement invoice takes for the amount left to pay, by rate group.
  @settlement_label "Pozostała część zamówienia"

  # How far a group's amounts may differ from the document's, as `VerifyImportedDocument` allows.
  @rounding_tolerance Decimal.new("0.01")
  # A line the document states too little for; the invoice states the advance by rate group instead.
  @incomplete_lines ["line without a price", "line with zero quantity"]

  @doc """
  Parses FA(3) XML into attributes for `SalesInvoice.import_from_ksef`, including
  `:sales_invoice_items`, `:ksef_gross_total`, `:stated_vat_pln` (the amount left to pay on a
  settlement invoice), `:advance_invoice_ksef_numbers` (the advances it settles) and, for a correction,
  `:corrected_invoice_ksef_number` (exactly one corrected invoice), or
  `:corrected_invoice_ksef_numbers` and `:corrected_invoice_count`, and `:corrected_lines`
  (the net value, VAT rate, name, quantity, unit price, unit and GTU of each line it lists before the
  correction). A correction that lists its lines without the state before them states either the
  complete state after it, which becomes `:sales_invoice_items` without `:corrected_lines`, or only
  the differences it makes, which become `:corrected_difference_lines`. One that lists no lines has
  `:sales_invoice_items` nil, a collective one gets one line per VAT rate group, and so does one
  that corrects only invoices issued outside KSeF, which Firmowid cannot link, and a zero one that
  states no amount still gets one zero line per rate group it names. Such a correction of one
  invoice also keeps its number (the right one, when the document corrects it) and date as
  `:corrected_invoice_number` and `:corrected_invoice_date`. It also reports the amount the document
  states before the correction (`P_15ZK`) as `:ksef_amount_before`, the advance paid or what was left
  to pay.
  """
  @spec parse(binary()) :: {:ok, map()} | {:error, {:unsupported, String.t()} | term()}
  def parse(xml) when is_binary(xml) do
    doc = SweetXml.parse(xml, namespace_conformant: true, dtd: :none)

    with {:ok, kind} <- invoice_kind(text(doc, "/Faktura/Fa/RodzajFaktury")),
         {:ok, settlement_entries} <- settlement_entries(doc, kind),
         {:ok, sale_date} <- sale_date(doc, kind),
         :ok <- no_partial_payment(doc),
         :ok <- supported_annotations(doc),
         :ok <- supported_buyer_id(doc),
         :ok <- addresses_fit(doc),
         corrected_invoices = corrected_invoices(doc),
         standalone? = standalone_correction?(kind, corrected_invoices),
         collective? = is_correction_kind(kind) and corrected_invoices.count > 1,
         unlinked? = standalone? or collective?,
         advances = settled_advances(doc),
         {:ok, items, corrected_lines, difference_lines} <-
           items(doc, kind, standalone?, collective?, advances),
         items = stated_group_vat(items, kind, doc),
         :ok <- one_rate_per_group(items),
         :ok <- one_rate_per_group(difference_lines),
         :ok <- single_due_date(doc),
         :ok <- supported_payment(doc),
         :ok <- no_unsupported_elements(doc),
         :ok <- single_seller_account(doc),
         {:ok, third_parties} <- third_parties(doc),
         {:ok, payment_method} <- payment_method(text(doc, "/Faktura/Fa/Platnosc/FormaPlatnosci")) do
      issue_date = date(text(doc, "/Faktura/Fa/P_1"))

      {:ok,
       doc
       |> seller()
       |> Map.merge(buyer(doc))
       |> Map.merge(exemption(doc))
       |> Map.merge(%{
         ksef_invoice_kind: kind,
         invoice_type: invoice_type(kind, items, doc, unlinked?),
         invoice_number: text(doc, "/Faktura/Fa/P_2"),
         currency: text(doc, "/Faktura/Fa/KodWaluty"),
         issue_date: issue_date,
         sale_date: sale_date,
         due_date: due_date(doc, issue_date),
         payment_method: payment_method,
         payment_description: text(doc, "/Faktura/Fa/Platnosc/OpisPlatnosci"),
         seller_account_number: text(doc, "/Faktura/Fa/Platnosc/RachunekBankowy/NrRB"),
         seller_account_swift: text(doc, "/Faktura/Fa/Platnosc/RachunekBankowy/SWIFT"),
         seller_account_own_bank: integer(text(doc, "/Faktura/Fa/Platnosc/RachunekBankowy/RachunekWlasnyBanku")),
         seller_account_bank_name: text(doc, "/Faktura/Fa/Platnosc/RachunekBankowy/NazwaBanku"),
         seller_account_description: text(doc, "/Faktura/Fa/Platnosc/RachunekBankowy/OpisRachunku"),
         is_reverse_charge: text(doc, "/Faktura/Fa/Adnotacje/P_18") == "1",
         is_cash_account: text(doc, "/Faktura/Fa/Adnotacje/P_16") == "1",
         split_payment: text(doc, "/Faktura/Fa/Adnotacje/P_18A") == "1",
         margin_scheme: margin_scheme(doc),
         related_parties: text(doc, "/Faktura/Fa/TP") == "1",
         receipt_invoice: text(doc, "/Faktura/Fa/FP") == "1",
         invoice_note: invoice_note(doc, kind, advances, corrected_invoices),
         correction_reason: text(doc, "/Faktura/Fa/PrzyczynaKorekty"),
         correction_effect: InvoiceRenderer.correction_effect_from_code(text(doc, "/Faktura/Fa/TypKorekty")),
         corrected_invoice_ksef_number: single_corrected_invoice_number(corrected_invoices),
         corrected_invoice_ksef_numbers: corrected_invoices.ksef_numbers,
         corrected_invoice_count: corrected_invoices.count,
         corrected_invoice_number: corrected_invoice_number(doc, corrected_invoices, standalone?),
         corrected_invoice_date: corrected_invoice_date(corrected_invoices, standalone?),
         corrected_lines: corrected_lines,
         corrected_difference_lines: difference_lines,
         ksef_gross_total: Decimal.new(text(doc, "/Faktura/Fa/P_15")),
         ksef_amount_before: decimal(text(doc, "/Faktura/Fa/P_15ZK")),
         ksef_vat: vat_groups(doc),
         stated_vat_pln: stated_vat_pln(doc),
         advance_invoice_ksef_numbers: advance_invoice_ksef_numbers(doc, kind, advances),
         sales_invoice_items: items |> stated_rates(kind, doc, unlinked?) |> without_price_source(),
         settlement_entries: settlement_entries,
         third_parties: third_parties
       })}
    end
  rescue
    e -> {:error, Exception.format(:error, e, __STACKTRACE__)}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  # Charges and deductions (Rozliczenie) change only what the buyer pays. A correction's P_15 is the
  # change it makes, so what its charges or deductions would apply to is unclear, and it is not
  # imported. A correction's Rozliczenie that only states the amount due or to refund, which must
  # then match its P_15, adds nothing.
  defp settlement_entries(doc, :advance) do
    if xpath(doc, tns(~x"/Faktura/Fa/Rozliczenie"o)),
      do: {:error, {:unsupported, "advance invoice with a settlement (Rozliczenie)"}},
      else: {:ok, []}
  end

  # A settlement invoice's totals state only what is left to pay, so its charges or deductions
  # would leave unclear what the advances and the order amount to.
  defp settlement_entries(doc, :settlement) do
    if xpath(doc, tns(~x"/Faktura/Fa/Rozliczenie"o)),
      do: {:error, {:unsupported, "settlement invoice with charges or deductions (Rozliczenie)"}},
      else: {:ok, []}
  end

  defp settlement_entries(doc, kind) do
    case xpath(doc, tns(~x"/Faktura/Fa/Rozliczenie"o)) do
      nil ->
        {:ok, []}

      settlement ->
        entries =
          settlement_rows(settlement, "Obciazenia", :charge) ++
            settlement_rows(settlement, "Odliczenia", :deduction)

        with :ok <- correction_without_entries(kind, entries),
             :ok <- valid_settlement_rows(entries),
             :ok <- settlement_adds_up(settlement, doc, entries) do
          {:ok,
           entries
           |> Enum.with_index()
           |> Enum.map(fn {entry, index} -> Map.put(entry, :index, index) end)}
        end
    end
  end

  defp correction_without_entries(kind, [_ | _]) when is_correction_kind(kind),
    do: {:error, {:unsupported, "correction with charges or deductions (Rozliczenie)"}}

  defp correction_without_entries(_kind, _entries), do: :ok

  defp settlement_rows(settlement, element, kind) do
    settlement
    |> xpath(tns(sigil_x("./#{element}", ~c"l")))
    |> Enum.map(&%{kind: kind, amount: decimal(text(&1, "./Kwota")), reason: text(&1, "./Powod")})
  end

  defp valid_settlement_rows(entries) do
    if Enum.all?(entries, &(positive_amount?(&1.amount) and is_binary(&1.reason))),
      do: :ok,
      else: {:error, {:unsupported, "charge or deduction without a positive amount or a reason"}}
  end

  defp positive_amount?(nil), do: false
  defp positive_amount?(amount), do: Decimal.gt?(amount, 0)

  # The sums and the amount due, when the document states them, must follow from its entries.
  defp settlement_adds_up(settlement, doc, entries) do
    charges = settlement_sum(entries, :charge)
    deductions = settlement_sum(entries, :deduction)

    due =
      Decimal.sub(Decimal.add(Decimal.new(text(doc, "/Faktura/Fa/P_15")), charges), deductions)

    stated = [
      {text(settlement, "./SumaObciazen"), charges},
      {text(settlement, "./SumaOdliczen"), deductions},
      {text(settlement, "./DoZaplaty"), due},
      {text(settlement, "./DoRozliczenia"), Decimal.negate(due)}
    ]

    if Enum.all?(stated, fn {value, expected} ->
         is_nil(value) or Decimal.equal?(Decimal.new(value), expected)
       end),
       do: :ok,
       else: {:error, {:unsupported, "charges or deductions (Rozliczenie) that do not add up"}}
  end

  defp settlement_sum(entries, kind) do
    for(
      %{kind: ^kind, amount: amount} <- entries,
      reduce: Decimal.new(0),
      do: (sum -> Decimal.add(sum, amount))
    )
  end

  # A Polish buyer has a NIP, which Firmowid derives from its country; it never states another
  # number for one. An EU buyer's other number (NrID) is marked instead, see `buyer/1`.
  defp supported_buyer_id(doc) do
    case buyer_id_country(doc) do
      {:nr_id, "PL"} -> {:error, {:unsupported, "Polish buyer identified by NrID"}}
      _kind -> :ok
    end
  end

  # Firmowid keeps an address as one line, which FA(3) limits to 512 characters.
  defp addresses_fit(doc) do
    addresses =
      Enum.map(
        ["/Faktura/Podmiot1/Adres", "/Faktura/Podmiot2/Adres", "/Faktura/Podmiot2/AdresKoresp"],
        &address(doc, &1)
      ) ++
        Enum.flat_map(
          xpath(doc, tns(~x"/Faktura/Podmiot3"l)),
          &[address(&1, "./Adres"), address(&1, "./AdresKoresp")]
        )

    # XSD lengths count code points, not graphemes.
    if Enum.all?(addresses, &(length(String.to_charlist(&1 || "")) <= 512)),
      do: :ok,
      else: {:error, {:unsupported, "address longer than one FA(3) address line"}}
  end

  defp buyer_id_country(doc) do
    id = "/Faktura/Podmiot2/DaneIdentyfikacyjne"

    cond do
      text(doc, "#{id}/NIP") -> {:nip, "PL"}
      text(doc, "#{id}/NrVatUE") -> {:vat_ue, text(doc, "#{id}/KodUE")}
      text(doc, "#{id}/NrID") -> {:nr_id, nr_id_country(doc)}
      true -> {:none, nil}
    end
  end

  defp no_unsupported_elements(doc) do
    case Enum.find(@unsupported_elements, fn {path, _reason} ->
           xpath(doc, tns(sigil_x("/Faktura/#{path}", ~c"o")))
         end) do
      nil -> :ok
      {_path, reason} -> {:error, {:unsupported, reason}}
    end
  end

  # Firmowid renders the seller's address in Poland and pays to one account.
  defp single_seller_account(doc) do
    cond do
      text(doc, "/Faktura/Podmiot1/Adres/KodKraju") not in [nil, "PL"] ->
        {:error, {:unsupported, "seller address outside Poland"}}

      length(xpath(doc, tns(~x"/Faktura/Fa/Platnosc/RachunekBankowy"l))) > 1 ->
        {:error, {:unsupported, "several bank accounts"}}

      true ->
        :ok
    end
  end

  # Payment instructions the sales invoice does not show: a factor's account description or the
  # marker of its bank's own account, a cash discount for early payment, or a payment link or
  # identifier.
  defp supported_payment(doc) do
    case Enum.find(@unsupported_payment, fn {element, _reason} ->
           xpath(doc, tns(sigil_x("/Faktura/Fa/Platnosc/#{element}", ~c"o")))
         end) do
      nil -> :ok
      {_element, reason} -> {:error, {:unsupported, reason}}
    end
  end

  # A sales invoice has one due date; instalments or a descriptive term would be lost.
  defp single_due_date(doc) do
    terms = "/Faktura/Fa/Platnosc/TerminPlatnosci"

    cond do
      length(xpath(doc, tns(~x"#{terms}"l))) > 1 ->
        {:error, {:unsupported, "several payment terms"}}

      text(doc, "#{terms}/Termin") ->
        :ok

      xpath(doc, tns(~x"#{terms}/TerminOpis"o)) &&
          is_nil(
            described_term(
              text(doc, "#{terms}/TerminOpis/Ilosc"),
              text(doc, "#{terms}/TerminOpis/Jednostka")
            )
          ) ->
        {:error, {:unsupported, "descriptive payment term in #{inspect(text(doc, "#{terms}/TerminOpis/Jednostka"))}"}}

      true ->
        :ok
    end
  end

  # A descriptive term (TerminOpis) counts from an event the document only names, such as the
  # delivery; the issue date is the usual start, so the term counts from it.
  defp due_date(doc, issue_date) do
    terms = "/Faktura/Fa/Platnosc/TerminPlatnosci"

    cond do
      due_date = date(text(doc, "#{terms}/Termin")) ->
        due_date

      shift =
          described_term(
            text(doc, "#{terms}/TerminOpis/Ilosc"),
            text(doc, "#{terms}/TerminOpis/Jednostka")
          ) ->
        Date.shift(issue_date, shift)

      true ->
        issue_date
    end
  end

  # FA(3) leaves the unit (Jednostka) as free text. Only plain days, weeks and months are
  # counted; working days or any other unit would give a wrong date, so it stays unsupported.
  @term_units %{
    day: ~w(d d. dz. dzień dzien dni dnia),
    week: ~w(tydz. tydzień tydzien tygodnie tygodni tygodnia tyg tyg.),
    month: ~w(m-c m-ce m-cy mc mies mies. miesiąc miesiac miesiące miesiace miesięcy miesiecy miesiąca miesiaca)
  }

  defp described_term(nil, _unit), do: nil
  defp described_term(_count, nil), do: nil

  defp described_term(count, unit) do
    unit = unit |> String.trim() |> String.downcase()

    case Enum.find(@term_units, fn {_shift, names} -> unit in names end) do
      {shift, _names} -> [{shift, String.to_integer(count)}]
      nil -> nil
    end
  end

  # A sales invoice has one sale date, so a period (OkresFa) would be lost. Lines may each state theirs
  # (P_6A), a line without one being sold on the common date (P_6) or else the issue date; the
  # invoice takes it when they and P_6 all agree. A correction's lines before it (StanPrzed) state
  # the corrected invoice's dates.
  defp sale_date(doc, kind) do
    with {:ok, date} <- common_sale_date(doc),
         {:ok, payment_date} <- advance_payment_date(doc, kind) do
      {:ok, payment_date || date}
    end
  end

  # An advance invoice states when it received the payment (ZaliczkaCzesciowa, P_6Z). Payments
  # received on several days are a document the sales invoice cannot represent.
  defp advance_payment_date(doc, :advance) do
    dates =
      doc
      |> xpath(tns(~x"/Faktura/Fa/ZaliczkaCzesciowa/P_6Z/text()"ls))
      |> Enum.map(&date/1)
      |> Enum.uniq()

    case dates do
      [] ->
        {:ok, nil}

      [date] ->
        {:ok, date}

      _several ->
        {:error, {:unsupported, "payments received on several days (ZaliczkaCzesciowa)"}}
    end
  end

  defp advance_payment_date(_doc, _kind), do: {:ok, nil}

  defp common_sale_date(doc) do
    common_date = date(text(doc, "/Faktura/Fa/P_6"))
    invoice_date = common_date || date(text(doc, "/Faktura/Fa/P_1"))

    dates =
      doc
      |> xpath(tns(~x"/Faktura/Fa/FaWiersz"l))
      |> Enum.reject(&(text(&1, "./StanPrzed") == "1"))
      |> Enum.map(&(date(text(&1, "./P_6A")) || invoice_date))
      |> then(&Enum.uniq(List.wrap(common_date) ++ &1))

    cond do
      xpath(doc, tns(~x"/Faktura/Fa/OkresFa"o)) ->
        {:error, {:unsupported, "sale period (OkresFa)"}}

      match?([_, _ | _], dates) ->
        {:error, {:unsupported, "different per-line sale dates (P_6A)"}}

      true ->
        {:ok, List.first(dates, invoice_date)}
    end
  end

  defp supported_annotations(doc) do
    case Enum.find(@unsupported_annotations, fn {path, _reason} ->
           text(doc, "/Faktura/Fa/Adnotacje/#{path}") == "1"
         end) do
      nil -> :ok
      {_path, reason} -> {:error, {:unsupported, reason}}
    end
  end

  # Firmowid shows the whole amount as due, which a partially paid document does not owe.
  defp no_partial_payment(doc) do
    if text(doc, "/Faktura/Fa/Platnosc/ZnacznikZaplatyCzesciowej") == "1",
      do: {:error, {:unsupported, "partial payment (ZaplataCzesciowa)"}},
      else: :ok
  end

  # FA(3) Podmiot3, in the document's order. Firmowid derives the buyer's JST and GV markers from
  # the parties' roles and keeps one contact and the factor's one account, so a document stating
  # them otherwise would change when corrected.
  defp third_parties(doc) do
    with {:ok, parties} <- doc |> xpath(tns(~x"/Faktura/Podmiot3"l)) |> map_ok(&third_party/1),
         :ok <- markers_match_roles(doc, parties) do
      parties
      |> Enum.with_index()
      |> Enum.map(fn {party, index} -> Map.put(party, :index, index) end)
      |> factor_account(doc)
    end
  end

  defp map_ok(nodes, fun) do
    Enum.reduce_while(nodes, {:ok, []}, fn node, {:ok, results} ->
      case fun.(node) do
        {:ok, result} -> {:cont, {:ok, results ++ [result]}}
        error -> {:halt, error}
      end
    end)
  end

  defp third_party(node) do
    with {:ok, role, description} <- third_party_role(node),
         {:ok, identity} <- third_party_identity(node, role),
         :ok <- single_contact(node) do
      share = decimal(text(node, "./Udzial"))

      if share && role != :co_buyer do
        {:error, {:unsupported, "share (Udzial) of a third party other than an additional buyer"}}
      else
        mail_address = address(node, "./AdresKoresp")

        {:ok,
         Map.merge(identity, %{
           role: role,
           role_description: description,
           share: share,
           address: address(node, "./Adres"),
           mail_address: mail_address,
           mail_country: mail_address && text(node, "./AdresKoresp/KodKraju"),
           email: text(node, "./DaneKontaktowe/Email"),
           phone: text(node, "./DaneKontaktowe/Telefon"),
           customer_number: text(node, "./NrKlienta"),
           # An invoice issued elsewhere was delivered by its issuer.
           send_email: false
         })}
      end
    end
  end

  defp third_party_role(node) do
    case {text(node, "./Rola"), text(node, "./OpisRoli")} do
      {nil, description} ->
        {:ok, :other, description}

      {code, _description} ->
        case ThirdPartyRole.from_code(code) do
          {:ok, role} -> {:ok, role, nil}
          :error -> {:error, {:unsupported, "third party role #{code}"}}
        end
    end
  end

  # Like the buyer's: one country for the tax ID and the address. FA(3) does not tell a person from
  # a company, so a party in Poland without any identifier is a person only in a role a person may
  # have. In the others it is a unit, such as the buyer's branch or school, and keeps its name whole.
  defp third_party_identity(node, role) do
    name = text(node, "./DaneIdentyfikacyjne/Nazwa")
    {kind, tax_id, internal_id, id_country} = third_party_identifier(node)

    with {:ok, country} <- third_party_country(kind, id_country, text(node, "./Adres/KodKraju")) do
      if kind == :none and country == "PL" and is_binary(name) and role in @person_roles do
        {given_names, [surname]} = name |> String.split() |> Enum.split(-1)

        {:ok,
         %{
           type: :individual,
           given_name: Enum.join(given_names, " "),
           surname: surname,
           tax_id: nil,
           internal_id: nil,
           country: country
         }}
      else
        {:ok,
         %{
           type: :company,
           full_name: name,
           tax_id: tax_id,
           internal_id: internal_id,
           country: country
         }}
      end
    end
  end

  defp third_party_country(kind, id_country, address_country) do
    country = id_country || address_country

    cond do
      kind == :nr_id and CountryCodes.eu_country?(country) ->
        {:error, {:unsupported, "EU third party identified by NrID"}}

      not is_nil(id_country) and not is_nil(address_country) and
          CountryCodes.normalize(id_country) != CountryCodes.normalize(address_country) ->
        {:error, {:unsupported, "third party tax ID country differs from address country"}}

      true ->
        {:ok, country}
    end
  end

  defp third_party_identifier(node) do
    id = "./DaneIdentyfikacyjne"

    cond do
      nip = text(node, "#{id}/NIP") -> {:nip, nip, nil, "PL"}
      internal_id = text(node, "#{id}/IDWew") -> {:nip, nil, internal_id, "PL"}
      vat_ue = text(node, "#{id}/NrVatUE") -> {:vat_ue, vat_ue, nil, text(node, "#{id}/KodUE")}
      nr_id = text(node, "#{id}/NrID") -> {:nr_id, nr_id, nil, text(node, "#{id}/KodKraju")}
      true -> {:none, nil, nil, nil}
    end
  end

  defp single_contact(node) do
    if length(xpath(node, tns(~x"./DaneKontaktowe"l))) > 1,
      do: {:error, {:unsupported, "third party with several contacts (DaneKontaktowe)"}},
      else: :ok
  end

  defp markers_match_roles(doc, parties) do
    roles = MapSet.new(parties, & &1.role)

    stated = {text(doc, "/Faktura/Podmiot2/JST") == "1", text(doc, "/Faktura/Podmiot2/GV") == "1"}
    derived = {:local_government_unit in roles, :vat_group_member in roles}

    if stated == derived,
      do: :ok,
      else: {:error, {:unsupported, "JST or GV marker without its third party (role 8 or 10)"}}
  end

  # The factor's account (RachunekBankowyFaktora) belongs to the document's one factor.
  defp factor_account(parties, doc) do
    accounts = xpath(doc, tns(~x"/Faktura/Fa/Platnosc/RachunekBankowyFaktora"l))

    case {accounts, Enum.count(parties, &(&1.role == :factor))} do
      {[], _factors} ->
        {:ok, parties}

      {[account], 1} ->
        {:ok,
         Enum.map(parties, fn
           %{role: :factor} = party ->
             Map.merge(party, %{
               account_number: text(account, "./NrRB"),
               account_swift: text(account, "./SWIFT"),
               bank_name: text(account, "./NazwaBanku")
             })

           party ->
             party
         end)}

      _accounts_and_factors ->
        {:error, {:unsupported, "factoring account (RachunekBankowyFaktora) without one factor"}}
    end
  end

  defp invoice_kind("VAT"), do: {:ok, :vat}
  defp invoice_kind("KOR"), do: {:ok, :kor}
  defp invoice_kind("KOR_ZAL"), do: {:ok, :kor_advance}
  defp invoice_kind("KOR_ROZ"), do: {:ok, :kor_settlement}
  defp invoice_kind("ZAL"), do: {:ok, :advance}
  defp invoice_kind("ROZ"), do: {:ok, :settlement}
  defp invoice_kind(kind), do: {:error, {:unsupported, "invoice kind #{kind}"}}

  defp seller(doc) do
    %{
      seller_nip: text(doc, "/Faktura/Podmiot1/DaneIdentyfikacyjne/NIP"),
      seller_vat_prefix: text(doc, "/Faktura/Podmiot1/PrefiksPodatnika"),
      seller_display_name: text(doc, "/Faktura/Podmiot1/DaneIdentyfikacyjne/Nazwa"),
      seller_address: address(doc, "/Faktura/Podmiot1/Adres")
    }
  end

  # The country of a buyer's other tax ID (NrID): FA(3) makes it optional, and then the tax ID is
  # taken to be of the address's country. Without an address too it is unknown.
  defp nr_id_country(doc) do
    CountryCodes.normalize(
      text(doc, "/Faktura/Podmiot2/DaneIdentyfikacyjne/KodKraju") ||
        text(doc, "/Faktura/Podmiot2/Adres/KodKraju")
    )
  end

  defp mark_other_tax_id?(country), do: is_nil(country) or country in CountryCodes.other_tax_id_countries()

  # FA(3) holds the buyer's name in one element; a Polish buyer without a tax ID is a consumer.
  # A document may state neither a tax ID nor an address; that buyer is taken to be a Polish one too.
  # The tax ID's country and the address's may differ; the address country is kept only then.
  # Firmowid derives the kind of a tax ID from its country, so an EU company identified by
  # another number than its EU VAT number (NrID) is marked, and its corrections repeat that number
  # as NrID rather than as an EU VAT number, which would name another buyer. So is one whose
  # number states no country.
  # A consumer named by one word, such as "Konsument", has it as the surname and no given name.
  defp buyer(doc) do
    id = "/Faktura/Podmiot2/DaneIdentyfikacyjne"
    name = text(doc, "#{id}/Nazwa")
    address_country = CountryCodes.normalize(text(doc, "/Faktura/Podmiot2/Adres/KodKraju"))

    {buyer_id, country, other_tax_id?} =
      cond do
        nip = text(doc, "#{id}/NIP") ->
          {nip, "PL", false}

        vat_ue = text(doc, "#{id}/NrVatUE") ->
          {vat_ue, text(doc, "#{id}/KodUE"), false}

        nr_id = text(doc, "#{id}/NrID") ->
          country = nr_id_country(doc)
          {nr_id, country, mark_other_tax_id?(country)}

        true ->
          {nil, address_country || "PL", false}
      end

    names =
      if is_nil(buyer_id) and country == "PL" do
        {given_names, [surname]} = name |> String.split() |> Enum.split(-1)

        %{
          buyer_type: :individual,
          buyer_display_name: name,
          buyer_given_name: Enum.join(given_names, " "),
          buyer_surname: surname
        }
      else
        %{buyer_type: :company, buyer_full_name: name}
      end

    mail_address = address(doc, "/Faktura/Podmiot2/AdresKoresp")

    Map.merge(names, %{
      buyer_id: buyer_id,
      buyer_country: country,
      buyer_other_tax_id: other_tax_id?,
      buyer_address_country: if(address_country == CountryCodes.normalize(country), do: nil, else: address_country),
      buyer_address: address(doc, "/Faktura/Podmiot2/Adres"),
      buyer_is_different_mail_address: not is_nil(mail_address),
      buyer_mail_address: mail_address,
      buyer_mail_country: CountryCodes.normalize(text(doc, "/Faktura/Podmiot2/AdresKoresp/KodKraju")),
      # Up to three contacts may be listed; the invoice keeps the first.
      buyer_email: first_text(doc, "/Faktura/Podmiot2/DaneKontaktowe/Email"),
      buyer_phone: first_text(doc, "/Faktura/Podmiot2/DaneKontaktowe/Telefon")
    })
  end

  # The foreign template shows VAT as not applicable, so it only fits a document without any,
  # including a correction's lines before it. A settlement invoice may state its VAT only in its totals,
  # which its items then come from. A correction of one invoice may leave lines with VAT it does not
  # name, which `ComposeCorrectedItems` knows.
  defp invoice_type(kind, items, doc, unlinked?) do
    rates =
      cond do
        kind == :advance or unlinked? -> Enum.map(items, & &1.vat_rate)
        is_correction_kind(kind) -> correction_rates(doc)
        true -> item_vat_rates(doc) ++ Enum.map(items, & &1.vat_rate)
      end

    # A line of the margin scheme has no rate.
    taxed? = Enum.any?(rates, &(&1 && Decimal.gt?(VatRate.to_numeric(String.trim(&1)), 0)))

    if taxed? or text(doc, "/Faktura/Podmiot2/Adres/KodKraju") in [nil, "PL"],
      do: :poland,
      else: :foreign
  end

  # The VAT rates a document's own lines state (P_12).
  defp item_vat_rates(doc), do: xpath(doc, tns(~x"/Faktura/Fa/FaWiersz/P_12/text()"ls))

  # A correction may state its lines in its order (Zamowienie) instead, as a correction of an
  # advance invoice does. One whose lines and order state no rate, or that has neither, still states
  # the totals of the rate groups it changes.
  defp correction_rates(doc) do
    with [] <- item_vat_rates(doc), [] <- order_rates(doc), do: changed_group_rates(doc)
  end

  # A rate of every group whose net value (P_13_x) or VAT (P_14_x) the document changes. The rates of
  # one group are either all taxed or all not.
  defp changed_group_rates(doc) do
    %{groups: groups, net_groups: net_groups} = vat_groups(doc)

    for %{rates: [rate | _]} = group <- net_groups ++ groups,
        not Decimal.eq?(Map.get(group, :net) || group.vat, 0),
        do: rate
  end

  # The document's VAT per rate group (P_14_x), with its PLN amount (P_14_xW) for a foreign
  # currency.
  defp vat_groups(doc) do
    groups =
      for {group, rates} <- @vat_groups do
        vat_pln = text(doc, "/Faktura/Fa/P_14_#{group}W")
        # An omitted group carries no VAT.
        vat = text(doc, "/Faktura/Fa/P_14_#{group}") || "0"

        %{
          field: Map.get(@vat_pln_fields, group),
          rates: rates,
          vat: Decimal.new(vat),
          vat_pln: vat_pln && Decimal.new(vat_pln)
        }
      end

    net_groups =
      for {group, rates} <- @net_groups do
        # An omitted group carries no net value.
        %{rates: rates, net: net_total(doc, group)}
      end

    %{groups: groups, net_groups: net_groups ++ margin_group(doc, net_groups, groups)}
  end

  defp net_total(doc, group), do: Decimal.new(text(doc, "/Faktura/Fa/P_13_#{group}") || "0")

  # The total of the lines without a VAT rate. FA(3) makes it optional, so a document of the margin
  # scheme that leaves it out states it as what its other groups leave of its gross total. A
  # correction that ends the scheme no longer marks it and still states what it takes away.
  defp margin_group(doc, net_groups, groups) do
    stated = net_total(doc, @margin_group)

    cond do
      is_nil(margin_scheme(doc)) and Decimal.eq?(stated, 0) ->
        []

      text(doc, "/Faktura/Fa/P_13_#{@margin_group}") ->
        [%{rates: [nil], net: stated}]

      true ->
        others = sum(Enum.map(net_groups, & &1.net) ++ Enum.map(groups, & &1.vat))
        [%{rates: [nil], net: Decimal.sub(Decimal.new(text(doc, "/Faktura/Fa/P_15")), others)}]
    end
  end

  # The margin scheme the document marks, nil for P_PMarzyN. The schema requires the kind with the mark.
  defp margin_scheme(doc) do
    if text(doc, "/Faktura/Fa/Adnotacje/PMarzy/P_PMarzy") == "1" do
      Enum.find_value(MarginScheme.elements(), fn {scheme, element} ->
        text(doc, "/Faktura/Fa/Adnotacje/PMarzy/#{element}") == "1" && scheme
      end)
    end
  end

  # The VAT in PLN a document states, by its FA(3) rate group: the P_14_xW of every group with
  # VAT, which a correction states as its change. A group with VAT that leaves out its P_14_xW
  # leaves the document stating no complete amount.
  defp stated_vat_pln(doc) do
    groups = vat_groups(doc).groups

    stated =
      for %{field: field, vat_pln: vat_pln} <- groups,
          not is_nil(vat_pln),
          into: %{},
          do: {field, vat_pln}

    if Enum.all?(groups, &(&1.vat_pln || Decimal.eq?(&1.vat, 0))) and map_size(stated) > 0,
      do: stated
  end

  # FA(3) states a rate group's VAT (P_14_x) as its issuer rounded it, often by rounding each line's
  # VAT to the grosz and summing. A line that states only its net or gross value gives the VAT of
  # its rate unrounded, so the group can come out a grosz away from P_14_x although the issuer
  # stated it as the rounded lines' sum. Keeping the rounded VAT of those lines makes the group,
  # and its PLN conversion (P_14_xW), the amounts the document holds, as long as the invoice's
  # gross total stays the one the document states.
  defp stated_group_vat(nil, _kind, _doc), do: nil

  # A correction's P_14_x is the change between the states it corrects, not the VAT of the lines
  # after it, so its lines keep the VAT they give. A settlement invoice's lines are the whole order
  # while its P_14_x states only what is left to pay, so they keep theirs too.
  defp stated_group_vat(items, kind, _doc) when is_correction_kind(kind) or kind == :settlement, do: items

  defp stated_group_vat(items, _kind, doc) do
    %{groups: groups} = vat_groups(doc)
    amounts = Enum.zip(items, SalesInvoiceItem.amounts(items))

    candidates =
      amounts
      |> Enum.group_by(fn {item, _amounts} -> Enum.find(groups, &(item.vat_rate in &1.rates)) end)
      |> Enum.reduce(%{}, fn
        {nil, _lines}, candidates ->
          candidates

        {group, lines}, candidates ->
          case rounded_group_vat(lines, group.vat) do
            nil -> candidates
            vat -> Map.merge(candidates, vat)
          end
      end)

    stated = Enum.map(items, &stated_item(&1, Map.get(candidates, &1.index)))

    if gross_matches?(stated, doc), do: stated, else: items
  end

  defp stated_item(item, nil), do: item

  # A line the parser priced from its gross keeps a price of the net that gross less the VAT now
  # gives it. One of no quantity is worth nothing and has no price to derive.
  defp stated_item(item, vat) do
    item = %{item | stated_vat_value: vat}

    if item[:priced_from_gross?] && not Decimal.eq?(item.quantity, 0) do
      price =
        item.stated_gross_value
        |> Decimal.sub(vat)
        |> price_before_discount(item.exact_discount, item.quantity)

      %{item | unit_price: price}
    else
      item
    end
  end

  defp without_price_source(nil), do: nil

  defp without_price_source(items), do: Enum.map(items, &Map.drop(&1, [:priced_from_gross?, :exact_discount]))

  # The VAT of the group's lines that state none, rounded one by one and keyed by line index, when
  # it and the stated VAT of the others are the P_14_x the document states while their unrounded
  # sum rounds to another amount.
  defp rounded_group_vat(lines, stated) do
    {unstated, stated_lines} =
      Enum.split_with(lines, fn {item, _amounts} -> is_nil(Map.get(item, :stated_vat_value)) end)

    candidates =
      Map.new(unstated, fn {item, amounts} ->
        {item.index, Decimal.round(amounts.vat_value, 2)}
      end)

    unrounded = vat_sum(lines)

    if candidates != %{} and
         Decimal.equal?(Decimal.add(sum(Map.values(candidates)), vat_sum(stated_lines)), stated) and
         not Decimal.equal?(Decimal.round(unrounded, 2), stated) do
      candidates
    end
  end

  # The gross total Firmowid would show must stay the P_15 the document states.
  defp gross_matches?(items, doc) do
    Decimal.equal?(
      gross_total(Enum.zip(items, SalesInvoiceItem.amounts(items))),
      Decimal.new(text(doc, "/Faktura/Fa/P_15"))
    )
  end

  # The gross total of an invoice with these lines, as `SalesInvoice` calculates it.
  defp gross_total(amounts) do
    amounts
    |> Enum.map(fn {item, amounts} -> Map.put(amounts, :vat_rate, item.vat_rate) end)
    |> SalesInvoiceItem.totals()
    |> Map.fetch!(:gross_value)
    |> Decimal.round(2)
  end

  defp vat_sum(lines), do: lines |> Enum.map(fn {_item, amounts} -> amounts.vat_value end) |> sum()

  defp sum(decimals), do: Enum.reduce(decimals, Decimal.new(0), &Decimal.add/2)

  # The exchange rates the document states for its lines: each line's KursWaluty or, for an
  # invoice that states none, the rates its P_14_xW divided by P_14_x give. A line the document
  # gives no rate takes the one rate it states for the others. A correction that states none
  # converts at the corrected invoice's rates, so its P_14_xW are not divided; a correction of
  # several invoices or of ones issued outside KSeF has no such rates and divides them like any other
  # document.
  defp stated_rates(nil, _kind, _doc, _unlinked?), do: nil

  defp stated_rates(items, kind, doc, unlinked?) do
    items =
      if Enum.any?(items, & &1.currency_rate) or (is_correction_kind(kind) and not unlinked?),
        do: items,
        else: converted_rates(items, converted_groups(doc))

    case items
         |> Enum.map(& &1.currency_rate)
         |> Enum.reject(&is_nil/1)
         |> Enum.uniq_by(&Decimal.normalize/1) do
      [rate] -> Enum.map(items, &Map.put(&1, :currency_rate, rate))
      _none_or_several -> items
    end
  end

  # The rate groups whose VAT the document converts, the one with the most VAT first: its
  # P_14_xW gives the rate most precisely.
  defp converted_groups(doc) do
    for_result =
      for {group, rates} <- @vat_groups,
          vat_pln = text(doc, "/Faktura/Fa/P_14_#{group}W"),
          vat = Decimal.new(text(doc, "/Faktura/Fa/P_14_#{group}") || "0"),
          not Decimal.eq?(vat, 0) do
        vat_pln = Decimal.new(vat_pln)
        %{rates: rates, vat: vat, vat_pln: vat_pln, rate: divided_rate(vat, vat_pln)}
      end

    Enum.sort_by(for_result, &Decimal.abs(&1.vat), {:desc, Decimal})
  end

  defp converted_rates(items, []), do: items

  # One rate that converts every group's VAT to its P_14_xW is the rate of the whole invoice;
  # otherwise each group keeps its own and a line without converted VAT takes the first one.
  defp converted_rates(items, [first | _others] = groups) do
    if Enum.all?(groups, &converts?(&1, first.rate)) do
      Enum.map(items, &Map.put(&1, :currency_rate, first.rate))
    else
      Enum.map(items, fn item ->
        group = Enum.find(groups, first, &(item.vat_rate in &1.rates))
        Map.put(item, :currency_rate, group.rate)
      end)
    end
  end

  # P_14_xW is checked to the grosz per rate group, as `VerifyImportedDocument` checks it.
  defp converts?(group, rate),
    do: group.vat |> Decimal.mult(rate) |> Decimal.sub(group.vat_pln) |> Decimal.abs() |> Decimal.compare("0.01") != :gt

  # NBP publishes rates to four decimal places, so a rate at four that converts the VAT to
  # P_14_xW is the one the issuer used; otherwise the rate keeps the six FA(3) allows.
  defp divided_rate(vat, vat_pln) do
    rate = vat_pln |> Decimal.div(vat) |> Decimal.round(4)

    rate =
      if converts?(%{vat: vat, vat_pln: vat_pln}, rate),
        do: rate,
        else: vat_pln |> Decimal.div(vat) |> Decimal.round(6)

    Decimal.normalize(rate)
  end

  defp exemption(doc) do
    zwolnienie = "/Faktura/Fa/Adnotacje/Zwolnienie"

    cond do
      basis = text(doc, "#{zwolnienie}/P_19A") ->
        case Map.fetch(@exemption_types, basis) do
          {:ok, type} -> %{vat_exemption_type: type}
          :error -> %{vat_exemption_type: :other, vat_exemption_basis: basis}
        end

      basis = text(doc, "#{zwolnienie}/P_19B") ->
        if basis == VatExemption.label(:directive_2006_112),
          do: %{vat_exemption_type: :directive_2006_112},
          else: %{vat_exemption_type: :other, vat_exemption_basis: basis}

      basis = text(doc, "#{zwolnienie}/P_19C") ->
        %{vat_exemption_type: :other, vat_exemption_basis: basis}

      true ->
        %{}
    end
  end

  # Every DaneFaKorygowanej names the invoice it corrects: by its KSeF number, or as one issued
  # outside KSeF, which has no number to link it by.
  defp corrected_invoices(doc) do
    references =
      doc
      |> xpath(tns(~x"/Faktura/Fa/DaneFaKorygowanej"l))
      |> Enum.map(fn node ->
        %{
          ksef_number: text(node, "./NrKSeFFaKorygowanej"),
          number: text(node, "./NrFaKorygowanej"),
          date: date(text(node, "./DataWystFaKorygowanej"))
        }
      end)

    %{
      count: length(references),
      numbers: Enum.map(references, & &1.number),
      ksef_numbers: references |> Enum.map(& &1.ksef_number) |> Enum.reject(&is_nil/1),
      outside_ksef?: references != [] and Enum.all?(references, &is_nil(&1.ksef_number)),
      outside: Enum.reject(references, & &1.ksef_number)
    }
  end

  # A correction is imported on its own only when every invoice it corrects was issued outside KSeF.
  # None of them can be in Firmowid, so no later import would ever link it; a correction naming an
  # invoice in KSeF keeps waiting for it, which a later import brings (it starts from the oldest
  # skipped invoice).
  defp standalone_correction?(kind, %{outside_ksef?: outside_ksef?}) when is_correction_kind(kind), do: outside_ksef?

  defp standalone_correction?(_kind, _corrected_invoices), do: false

  # A correction of exactly one invoice names it, as it always did; a collective one names none.
  defp single_corrected_invoice_number(%{count: 1, ksef_numbers: [number]}), do: number
  defp single_corrected_invoice_number(_references), do: nil

  # A correction of exactly one invoice issued outside KSeF keeps its number and date, which the
  # document states but Firmowid has no invoice to link it to. One of several cannot name them all.
  # A correction of that number refers to the invoice by the wrong one and states the right one apart.
  defp corrected_invoice_number(doc, %{count: 1, outside: [%{number: number}]}, true), do: right_number(doc) || number

  defp corrected_invoice_number(_doc, _references, _standalone?), do: nil

  defp right_number(doc), do: text(doc, "/Faktura/Fa/NrFaKorygowany")

  defp corrected_invoice_date(%{count: 1, outside: [%{date: date}]}, true), do: date
  defp corrected_invoice_date(_references, _standalone?), do: nil

  # The advance invoices a settlement invoice (art. 106f ust. 3) settles, in the document's order:
  # their KSeF numbers, or the issuer's own numbers of those issued outside KSeF.
  defp settled_advances(doc) do
    for node <- xpath(doc, tns(~x"/Faktura/Fa/FakturaZaliczkowa"l)) do
      %{ksef_number: text(node, "./NrKSeFFaZaliczkowej"), number: text(node, "./NrFaZaliczkowej")}
    end
  end

  # Whether a settlement invoice's lines can state only what is left to pay: an advance issued outside
  # KSeF leaves the order unreconciled with that amount, and a document without lines states no order.
  defp settles_remainder?(doc, advances) do
    Enum.any?(advances, &is_nil(&1.ksef_number)) or
      is_nil(xpath(doc, tns(~x"/Faktura/Fa/FaWiersz"o)))
  end

  # The advances a settlement invoice settles that the import matches to invoices in KSeF and deducts
  # from the order. What is left to pay already leaves them out, so it names none of them.
  defp advance_invoice_ksef_numbers(doc, :settlement, advances) do
    if settles_remainder?(doc, advances),
      do: [],
      else: Enum.map(advances, & &1.ksef_number)
  end

  defp advance_invoice_ksef_numbers(_doc, _kind, _advances), do: []

  # A settlement invoice whose lines state only what is left to pay names the advances it settles,
  # before the footer the document states.
  defp invoice_note(doc, :settlement, advances, _corrected_invoices) do
    if advances != [] and settles_remainder?(doc, advances) do
      numbers = Enum.map_join(advances, ", ", &(&1.ksef_number || &1.number))
      note_before_footer(["Rozliczenie faktur zaliczkowych nr #{numbers}."], doc)
    else
      footer(doc)
    end
  end

  # What a correction changes in the corrected invoice's number or the seller's data has no field of
  # its own, and the corrected invoice keeps what it was issued with, so the note states it.
  defp invoice_note(doc, kind, _advances, corrected_invoices) when is_correction_kind(kind) do
    [number_correction(right_number(doc), corrected_invoices.numbers), seller_before(doc)]
    |> Enum.reject(&is_nil/1)
    |> note_before_footer(doc)
  end

  defp invoice_note(doc, _kind, _advances, _corrected_invoices), do: footer(doc)

  defp note_before_footer(sentences, doc) do
    parts = Enum.reject([Enum.join(sentences, "\n"), footer(doc)], &(&1 in [nil, ""]))
    if parts != [], do: Enum.join(parts, "\n\n")
  end

  defp number_correction(nil, _stated), do: nil

  # The document does not say which of several corrected invoices the number belongs to.
  defp number_correction(right, [wrong]) when wrong != right,
    do: "Korekta numeru faktury korygowanej: było #{wrong}, powinno być #{right}."

  defp number_correction(right, _stated), do: "Poprawny numer faktury korygowanej: #{right}."

  # Podmiot1K repeats all the seller's data of the corrected invoice; the right ones are in Podmiot1.
  defp seller_before(doc) do
    seller = "/Faktura/Fa/Podmiot1K"

    if xpath(doc, tns(sigil_x(seller, ~c"o"))) do
      country = text(doc, "#{seller}/Adres/KodKraju")
      gln = text(doc, "#{seller}/Adres/GLN")

      data =
        Enum.reject(
          [
            text(doc, "#{seller}/DaneIdentyfikacyjne/Nazwa"),
            "NIP #{text(doc, "#{seller}/PrefiksPodatnika")}#{text(doc, "#{seller}/DaneIdentyfikacyjne/NIP")}",
            address(doc, "#{seller}/Adres"),
            if(country != "PL", do: country),
            gln && "GLN #{gln}"
          ],
          &is_nil/1
        )

      "Dane sprzedawcy przed korektą: #{Enum.join(data, ", ")}."
    end
  end

  # FA(3) allows up to three footers, which the invoice's one note keeps on separate lines.
  defp footer(doc) do
    footers =
      for node <- xpath(doc, tns(~x"/Faktura/Stopka/Informacje/StopkaFaktury"l)),
          footer = text(node, "."),
          do: footer

    if footers != [], do: Enum.join(footers, "\n")
  end

  # An advance invoice states the lines the payment documents (FaWiersz) or, when it has none,
  # the order it pays for (Zamowienie). Either becomes the invoice's lines when it names every line
  # and, per VAT rate group, amounts to the advance the document states (P_13_x and P_14_x), its
  # gross equal to the payment (P_15) to the grosz. An invoice for part of an order, or one whose
  # rows state too little, is invoiced by rate group instead; one whose rows state something wrong
  # is rejected.
  defp items(doc, :advance, _standalone?, _collective?, _advances) do
    case choose_advance_rows(doc) do
      {:ok, items} -> {:ok, items, nil, nil}
      :fallback -> {:ok, advance_group_items(doc), nil, nil}
      error -> error
    end
  end

  # A settlement invoice that settles advances issued in KSeF states the whole order in its lines,
  # which the import reduces by the advances. One that settles an advance issued outside KSeF cannot
  # reconcile the order with the amount left to pay, and one without lines states no order, so both
  # state that amount by rate group.
  # A payment it also documents (ZaliczkaCzesciowa) would leave its lines and advances short of P_15.
  defp items(doc, :settlement, _standalone?, _collective?, advances) do
    cond do
      xpath(doc, tns(~x"/Faktura/Fa/ZaliczkaCzesciowa"o)) ->
        {:error, {:unsupported, "settlement invoice documenting a further payment (ZaliczkaCzesciowa)"}}

      settles_remainder?(doc, advances) ->
        {:ok, settlement_group_items(doc), nil, nil}

      advances == [] ->
        settlement_items_without_advances(doc)

      true ->
        items_from_rows(item_rows(doc), nil)
    end
  end

  # A correction lists the lines before (StanPrzed) and after it; the invoice keeps the latter,
  # and `ComposeCorrectedItems` makes them the whole state after it. A correction may list only
  # the lines it changes. One that lists them without the state before them states either the
  # complete state after it or only its differences, and one that changes no line lists none.
  # A correction of several invoices, or of ones issued outside KSeF, has no one state before it that
  # Firmowid holds, so whatever lines it lists, its differences are the ones its document states per
  # rate group.
  defp items(doc, kind, standalone?, collective?, _advances) do
    rows = item_rows(doc)

    cond do
      standalone? ->
        {:ok, group_items(doc, "Korekta", unlinked?: true), nil, nil}

      collective? ->
        {:ok, group_items(doc, correction_label(kind), unlinked?: true), nil, nil}

      kind == :kor_advance and rows == [] ->
        {:ok, nil, nil, advance_difference_lines(doc)}

      is_correction_kind(kind) and not Enum.any?(rows, & &1.before?) ->
        correction_differences(doc, rows)

      true ->
        parsed_items(rows, kind)
    end
  end

  # A correction of an advance invoice that lists no line of its own changes only the advance,
  # whether it repeats the order or states neither. Its change is the document's groups, against
  # the advance invoice's "Zaliczka" groups.
  defp advance_difference_lines(doc) do
    rates = advance_rates(doc)

    case group_items(doc, correction_label(:kor_advance), vat_only?: true, rates: rates) do
      [] ->
        nil

      items ->
        Enum.map(
          items,
          &(&1 |> difference_line() |> Map.put(:other_rates, other_rates(&1, rates)))
        )
    end
  end

  # The name and rate the line would have at each other rate its amounts fit too, for the import to
  # choose by the advance invoice, which the document does not repeat.
  defp other_rates(%{vat_rate: rate, stated_net_value: net, stated_vat_value: vat}, rates) do
    {_group, group_rates} = rate_group(rate)
    [^rate | others] = possible_rates(%{rates: group_rates, net: net}, vat, rates)

    Enum.map(others, &%{name: group_item_name(correction_label(:kor_advance), &1), vat_rate: &1})
  end

  # A group changes the amounts of the advance invoice's line, not its quantity. Its one unit is for
  # the line it adds when the advance invoice has none of the group.
  defp difference_line(item) do
    Map.merge(item, %{
      net: item.stated_net_value,
      quantity: Decimal.new(1),
      keeps_quantity?: true,
      stated_gross_value: Decimal.add(item.stated_net_value, item.stated_vat_value)
    })
  end

  # A settlement invoice that names no advance may still state only what is left to pay in P_13_x,
  # P_14_x and P_15, so its lines become the invoice only when they amount to them; rows stating
  # too little to price leave it to those amounts too.
  defp settlement_items_without_advances(doc) do
    case items_from_rows(item_rows(doc), nil) do
      {:ok, items, nil, nil} = rows ->
        if rows_match_totals?(items, doc),
          do: rows,
          else: {:ok, settlement_group_items(doc), nil, nil}

      {:error, {:unsupported, reason}} when reason in @incomplete_lines ->
        {:ok, settlement_group_items(doc), nil, nil}

      error ->
        error
    end
  end

  defp choose_advance_rows(doc) do
    doc
    |> advance_row_sets()
    |> Enum.reduce_while(:fallback, fn rows, _fallback ->
      case advance_row_items(rows, doc) do
        {:ok, items} -> {:halt, {:ok, items}}
        :fallback -> {:cont, :fallback}
        error -> {:halt, error}
      end
    end)
  end

  defp advance_row_items(rows, doc) do
    if Enum.any?(rows, &is_nil(&1.name)) do
      :fallback
    else
      currency_rate = advance_currency_rate(doc)

      case items_from_rows(rows, nil) do
        {:ok, items, nil, nil} ->
          items =
            Enum.map(items, &%{&1 | currency_rate: &1.currency_rate || currency_rate})

          if rows_match_totals?(items, doc), do: {:ok, items}, else: :fallback

        # A row that states no rate leaves the invoice to state the advance by rate group; one that
        # states a rate it cannot use is rejected.
        {:error, {:unsupported, "VAT rate " <> _}} = error ->
          if Enum.any?(rows, &is_nil(&1.vat_rate)), do: :fallback, else: error

        {:error, {:unsupported, reason}} when reason in @incomplete_lines ->
          :fallback

        error ->
          error
      end
    end
  end

  defp advance_row_sets(doc), do: Enum.reject([item_rows(doc), zamowienie_rows(doc)], &(&1 == []))

  # An advance invoice's order (art. 106f ust. 1 pkt 4) in the shapes an invoice's lines take. The
  # document states one exchange rate for the payment (KursWalutyZ), which its lines convert at.
  defp zamowienie_rows(doc) do
    currency_rate = advance_currency_rate(doc)

    doc
    |> xpath(tns(~x"/Faktura/Fa/Zamowienie/ZamowienieWiersz"l))
    |> Enum.map(fn row ->
      %{
        name: text(row, "./P_7Z"),
        unit: text(row, "./P_8AZ"),
        quantity: text(row, "./P_8BZ"),
        unit_price: text(row, "./P_9AZ"),
        discount: nil,
        exact_discount: nil,
        net_value: text(row, "./P_11NettoZ"),
        gross_value: nil,
        vat_value: text(row, "./P_11VatZ"),
        vat_rate: text(row, "./P_12Z"),
        gtu: text(row, "./GTUZ"),
        annex_15: text(row, "./P_12Z_Zal_15") == "1",
        currency_rate: currency_rate,
        before?: false
      }
    end)
  end

  # Whether the lines amount, per VAT rate group, to the values the document states, and their gross
  # to its total (P_15).
  defp rows_match_totals?(items, doc) do
    %{net_groups: net_groups, groups: groups} = vat_groups(doc)

    amounts = Enum.zip(items, SalesInvoiceItem.amounts(items))
    by_rate = Enum.group_by(amounts, fn {item, _amounts} -> item.vat_rate end, &elem(&1, 1))

    Decimal.equal?(gross_total(amounts), Decimal.new(text(doc, "/Faktura/Fa/P_15"))) and
      Enum.all?(net_groups, &group_matches?(by_rate, &1.rates, &1.net, :net_value)) and
      Enum.all?(groups, &group_matches?(by_rate, &1.rates, &1.vat, :vat_value))
  end

  defp group_matches?(amounts, rates, stated, field) do
    sum =
      rates
      |> Enum.flat_map(&Map.get(amounts, &1, []))
      |> Enum.reduce(Decimal.new(0), &Decimal.add(&2, Map.fetch!(&1, field)))
      |> Decimal.round(2)

    Decimal.compare(Decimal.abs(Decimal.sub(sum, stated)), @rounding_tolerance) != :gt
  end

  # The advance by VAT rate group, for a payment that covers part of an order.
  defp advance_group_items(doc) do
    group_items(doc, "Zaliczka",
      rates: advance_rates(doc),
      currency_rate: advance_currency_rate(doc)
    )
  end

  # What is left to pay on a settlement invoice, by rate group, when the order it settles is not
  # stated in a way that reconciles with that amount.
  defp settlement_group_items(doc) do
    rates = for row <- item_rows(doc), rate = row.vat_rate, do: rate

    items =
      group_items(doc, @settlement_label,
        rates: rates,
        currency_rate: advance_currency_rate(doc)
      )

    if items == [], do: settlement_zero_items(doc), else: items
  end

  # A fully advanced settlement invoice states nothing left to pay, so it gets one zero line per
  # rate its order is taxed at, or per rate group of its totals when it states no lines.
  defp settlement_zero_items(doc) do
    rates =
      case item_rows(doc) do
        [] ->
          Enum.map(zero_groups(doc), &hd(&1.rates))

        rows ->
          rows
          |> Enum.filter(&(&1.vat_rate || Map.get(&1, :margin?, false)))
          |> Enum.map(& &1.vat_rate)
          |> Enum.uniq()
      end

    rates
    |> Enum.with_index()
    |> Enum.map(fn {rate, index} ->
      %{
        index: index,
        name: group_item_name(@settlement_label, rate),
        unit: @default_unit,
        quantity: Decimal.new(1),
        unit_price: Decimal.new(0),
        discount: nil,
        vat_rate: rate,
        gtu: nil,
        annex_15: false,
        currency_rate: advance_currency_rate(doc),
        stated_net_value: Decimal.new(0),
        stated_vat_value: Decimal.new(0)
      }
    end)
  end

  # The one rate the document states for the payment (KursWalutyZ), which its lines convert at.
  defp advance_currency_rate(doc), do: decimal(text(doc, "/Faktura/Fa/KursWalutyZ"))

  # The rates the document states for the payment's lines, or else the ones its order states, so a
  # group states the one its lines are taxed at.
  defp advance_rates(doc) do
    rates = for row <- item_rows(doc), rate = row.vat_rate, do: rate

    if rates == [], do: order_rates(doc), else: rates
  end

  defp order_rates(doc) do
    doc
    |> xpath(tns(~x"/Faktura/Fa/Zamowienie/ZamowienieWiersz/P_12Z/text()"ls))
    |> Enum.map(&String.trim/1)
  end

  defp item_rows(doc) do
    doc
    |> xpath(tns(~x"/Faktura/Fa/FaWiersz"l))
    |> Enum.map(fn row ->
      %{
        name: text(row, "./P_7"),
        unit: text(row, "./P_8A"),
        quantity: text(row, "./P_8B"),
        unit_price: text(row, "./P_9A"),
        gross_unit_price: text(row, "./P_9B"),
        discount: text(row, "./P_10"),
        net_value: text(row, "./P_11"),
        gross_value: text(row, "./P_11A"),
        vat_value: text(row, "./P_11Vat"),
        vat_rate: text(row, "./P_12"),
        gtu: text(row, "./GTU"),
        annex_15: text(row, "./P_12_Zal_15") == "1",
        currency_rate: text(row, "./KursWaluty"),
        before?: text(row, "./StanPrzed") == "1"
      }
    end)
    |> margin_rows(doc)
    |> Enum.map(&net_discount/1)
  end

  # The margin scheme's lines state only what the buyer pays, in P_9B and P_11A or, by an issuer who has
  # no other amount, in P_9A and P_11. Some state a rate too, such as "zw", and then the document has
  # no total for it.
  defp margin_rows(rows, doc) do
    if margin_scheme(doc) do
      rated = ordinary_rates(doc)
      corrects_one? = not is_nil(single_corrected_invoice_number(corrected_invoices(doc)))

      Enum.map(rows, fn row ->
        cond do
          row.vat_rate in rated ->
            row

          corrects_one? and row.vat_rate ->
            row |> margin_row() |> Map.put(:stated_rate, row.vat_rate)

          true ->
            margin_row(row)
        end
      end)
    else
      rows
    end
  end

  # The rates of the document's lines outside the scheme: those it has a total for. A correction and a
  # settlement invoice have none for lines that did not change or were paid before, so there a rate
  # that charges VAT is enough. Another rate of such a line may be one the scheme's line names or that of
  # an unchanged line outside it, with the same amounts: `:stated_rate` lets `ComposeCorrectedItems` tell
  # by the invoice the document corrects.
  defp ordinary_rates(doc) do
    charging =
      if text(doc, "/Faktura/Fa/RodzajFaktury") in ["VAT", "UPR", "ZAL"],
        do: [],
        else: @vat_groups |> Map.values() |> List.flatten()

    totalled =
      for {group, rates} <- @net_groups,
          not Decimal.eq?(net_total(doc, group), 0),
          rate <- rates,
          do: rate

    charging ++ totalled
  end

  defp margin_row(row) do
    value = row.gross_value || gross_of_net(row)

    Map.merge(row, %{
      margin?: true,
      vat_rate: nil,
      # Without its own gross price, a line whose value is not P_11 gets the price from the value.
      unit_price: row.gross_unit_price || if(same_value?(value, row.net_value), do: row.unit_price),
      gross_unit_price: nil,
      net_value: value,
      vat_value: value && "0",
      gross_value: value
    })
  end

  defp same_value?(value, net) when is_nil(value) or is_nil(net), do: value == net
  defp same_value?(value, net), do: Decimal.eq?(Decimal.new(value), Decimal.new(net))

  defp gross_of_net(%{net_value: net, vat_value: vat}) when is_nil(net) or is_nil(vat), do: net

  defp gross_of_net(%{net_value: net, vat_value: vat}),
    do: net |> Decimal.new() |> Decimal.add(Decimal.new(vat)) |> Decimal.to_string(:normal)

  # FA(3) states a discount (P_10) in the terms of the line's unit price: a line priced in gross
  # (art. 106e ust. 7 of the VAT Act) states P_9B instead of P_9A, and its discount is gross too.
  # A Firmowid line has only a net discount, so it takes the net part at the line's rate. It is
  # rounded towards zero to stay within the line's value, while the unit price is derived from the
  # exact one: a small quantity would multiply what the rounding leaves out. See P_9B, P_10 and P_11A in
  # https://ksef.podatki.gov.pl/media/nuclnu0w/broszura-informacyjna-dotyczaca-struktury-logicznej-fa-3.pdf
  defp net_discount(row) do
    discount = decimal(row.discount)

    if discount && not Decimal.eq?(discount, 0) && priced_in_gross?(row) do
      exact = net_of_gross(discount, row.vat_rate)
      Map.merge(row, %{discount: stored_discount(exact), exact_discount: exact})
    else
      Map.merge(row, %{discount: discount, exact_discount: discount})
    end
  end

  defp priced_in_gross?(%{unit_price: nil} = row), do: not is_nil(row.gross_unit_price) or is_nil(row.net_value)

  defp priced_in_gross?(_row), do: false

  defp net_of_gross(gross, rate), do: Decimal.div(gross, Decimal.add(1, Decimal.div(VatRate.to_numeric(rate), 100)))

  # A correction may list its lines without the state before them, stating either the complete
  # state after it or only its differences. Summing, per VAT rate group, to the net values the
  # document states (P_13_x) to the grosz makes them the differences, since for a correction
  # those are the change it makes; otherwise they are the complete state after it. When the
  # invoice it corrects has no net value in a group, both readings fit, and the differences win:
  # they leave the lines the document does not list as they are.
  defp correction_differences(_doc, []), do: {:ok, nil, nil, nil}

  defp correction_differences(doc, rows) do
    with {:ok, lines} <- listed_lines(rows) do
      if difference_lines?(doc, lines),
        # A difference that states no quantity changes none.
        do: {:ok, nil, nil, Enum.map(lines, &%{&1 | quantity: &1.quantity || Decimal.new(0)})},
        else: items_from_rows(rows, nil)
    end
  end

  # A correction of an advance invoice states its differences against the advance invoice's own
  # groups, which it named "Zaliczka".
  defp correction_label(:kor_advance), do: "Zaliczka"
  defp correction_label(_kind), do: "Korekta"

  # The rows of the state after a correction sum to that state's net value, while those of its
  # differences sum to the change it makes, which P_13_x states.
  defp difference_lines?(doc, lines) do
    %{net_groups: net_groups} = vat_groups(doc)

    Enum.all?(net_groups, fn %{rates: rates, net: net} ->
      lines
      |> Enum.filter(&(&1.vat_rate in rates))
      |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.net, &2))
      |> Decimal.round(2)
      |> Decimal.equal?(net)
    end)
  end

  defp parsed_items(rows, kind) do
    with {:ok, corrected_lines} <- corrected_lines(kind, rows) do
      items_from_rows(Enum.reject(rows, & &1.before?), corrected_lines)
    end
  end

  # The state after a correction that lists it whole is its lines; it lists none before it.
  defp items_from_rows(rows, corrected_lines) do
    rows
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {row, index}, {:ok, items} ->
      case item(row, index) do
        {:ok, item} -> {:cont, {:ok, [item | items]}}
        error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, items} -> {:ok, Enum.reverse(items), corrected_lines, nil}
      error -> error
    end)
  end

  # A correction of several invoices, or of ones issued outside KSeF (`unlinked?`), states its
  # differences per VAT rate group; one line per non-zero group gives the
  # row the same net, VAT and gross totals as the document. An advance invoice whose own lines and
  # order do not state the advance takes its lines the same way.
  # A group that states neither net value nor VAT states nothing. One that states VAT alone is kept
  # for a correction, which may change only the VAT.
  defp group_items(doc, label, opts) do
    %{net_groups: net_groups, groups: groups} = vat_groups(doc)
    vat_by_rates = Map.new(groups, &{&1.rates, &1.vat})
    rows = item_rows(doc)
    unlinked? = Keyword.get(opts, :unlinked?, false)
    vat_only? = unlinked? or Keyword.get(opts, :vat_only?, false)

    net_groups
    |> Enum.reject(fn group ->
      Decimal.eq?(group.net, 0) and
        (not vat_only? or
           Decimal.eq?(Map.get(vat_by_rates, group.rates, Decimal.new(0)), 0))
    end)
    |> then(fn groups ->
      if groups == [] and unlinked?, do: zero_groups(doc), else: groups
    end)
    |> Enum.with_index()
    |> Enum.map(fn {group, index} ->
      vat = Map.get(vat_by_rates, group.rates, Decimal.new(0))
      [rate | _others] = possible_rates(group, vat, Keyword.get(opts, :rates, []))

      %{
        index: index,
        name: group_item_name(label, rate),
        unit: @default_unit,
        quantity: Decimal.new(1),
        unit_price: group.net,
        discount: nil,
        vat_rate: rate,
        gtu: nil,
        annex_15: false,
        currency_rate:
          Keyword.get(opts, :currency_rate) ||
            if(unlinked?, do: group_currency_rate(doc, rows, group, rate)),
        # The document's own amounts, which the price and the rate may not give to the grosz.
        stated_net_value: group.net,
        stated_vat_value: vat
      }
    end)
  end

  defp group_item_name(label, rate), do: "#{label} (#{group_label(rate)})"

  defp group_label(nil), do: "procedura marży"
  defp group_label(rate), do: "stawka #{rate}"

  # A correction that changes nothing states no amount, but it still imports one zero line to
  # state that. Each VAT group the document names gets such a line: the groups of its P_13_x
  # totals or, when it states none, the FA(3) groups of the rates its lines state after the
  # correction. A document that names no group at all states no VAT rate, and keeps one zero line
  # at the first rate of the 23%/22% group.
  defp zero_groups(doc) do
    case {margin_scheme(doc), stated_zero_groups(doc)} do
      {nil, []} -> row_zero_groups(doc)
      {nil, groups} -> groups
      {_scheme, groups} -> groups ++ [%{rates: [nil], net: Decimal.new(0)}]
    end
  end

  defp stated_zero_groups(doc) do
    for {group, rates} <- @net_groups,
        not is_nil(text(doc, "/Faktura/Fa/P_13_#{group}")),
        do: %{rates: rates, net: Decimal.new(0)}
  end

  defp row_zero_groups(doc) do
    rows = item_rows(doc)

    case_result =
      case Enum.reject(rows, & &1.before?) do
        [] -> rows
        after_rows -> after_rows
      end

    case_result
    |> Enum.map(& &1.vat_rate)
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&rate_group/1)
    |> Enum.uniq_by(fn {_group, rates} -> rates end)
    |> case do
      [] -> [%{rates: @net_groups["1"], net: Decimal.new(0)}]
      groups -> Enum.map(groups, fn {_group, rates} -> %{rates: rates, net: Decimal.new(0)} end)
    end
  end

  # The FA(3) group a rate belongs to; a rate outside them keeps a group of its own.
  defp rate_group(rate) do
    Enum.find(@net_groups, {rate, [rate]}, fn {_group, rates} -> rate in rates end)
  end

  # The one exchange rate a group's lines state, those after the correction first, unless the document
  # converts the group's VAT (P_14_xW) at another: the lines of several invoices differ in theirs, and
  # P_14_xW then gives the one for their sum. When no line states a rate, `stated_rates/4` takes one
  # for all groups.
  defp group_currency_rate(doc, rows, group, vat_rate) do
    rows = Enum.filter(rows, &(&1.currency_rate && &1.vat_rate in group.rates))
    rate = only_rate(Enum.reject(rows, & &1.before?)) || only_rate(rows)
    converted = Enum.find(converted_groups(doc), &(&1.rates == group.rates))

    cond do
      rows == [] ->
        nil

      is_nil(converted) or (rate && stated_conversion?(converted, rate, group.net, vat_rate)) ->
        rate

      true ->
        converted.rate
    end
  end

  # P_14_xW is the group's VAT at the rate, or the VAT of its net at the rate; `VerifyImportedDocument`
  # accepts both.
  defp stated_conversion?(converted, rate, net, vat_rate) do
    net_pln = net |> Decimal.mult(rate) |> Decimal.round(2)

    converts?(converted, rate) or gives_vat?(net_pln, vat_rate, converted.vat_pln)
  end

  defp only_rate(rows) do
    case rows |> Enum.map(&Decimal.normalize(Decimal.new(&1.currency_rate))) |> Enum.uniq() do
      [rate] -> rate
      _none_or_several -> nil
    end
  end

  # A rate the order states within the group wins; otherwise 23% and 22% share P_13_1/P_14_1, as
  # 8% and 7% share P_13_2/P_14_2, and the group's VAT tells which one. VAT that fits none of them,
  # such as a change of VAT alone, leaves them all possible; the first is the one a line takes.
  defp possible_rates(group, vat, rates) do
    with [_, _ | _] <- stated_rates_or_all(group.rates, rates),
         [] <- Enum.filter(group.rates, &gives_vat?(group.net, &1, vat)),
         do: group.rates
  end

  defp stated_rates_or_all(group_rates, rates) do
    case Enum.filter(group_rates, &(&1 in rates)) do
      [rate] -> [rate]
      _none_or_several -> group_rates
    end
  end

  defp gives_vat?(net, rate, vat) do
    expected = Decimal.mult(net, Decimal.div(VatRate.to_numeric(rate), 100))

    Decimal.compare(Decimal.abs(Decimal.sub(expected, vat)), @rounding_tolerance) != :gt
  end

  # FA(3) sums 22% with 23% and 7% with 8% in one total, which Firmowid's correction
  # summary would write twice.
  defp one_rate_per_group(nil), do: :ok

  defp one_rate_per_group(items) do
    rates = MapSet.new(items, & &1.vat_rate)

    if Enum.any?([["22", "23"], ["7", "8"]], &Enum.all?(&1, fn rate -> rate in rates end)),
      do: {:error, {:unsupported, "two VAT rates of one FA(3) group"}},
      else: :ok
  end

  defp corrected_lines(:vat, _rows), do: {:ok, nil}

  # A state before the correction lists each line at the quantity it states or one, since a line
  # that states none is one unit.
  defp corrected_lines(kind, rows) when is_correction_kind(kind) do
    with {:ok, lines} <- listed_lines(Enum.filter(rows, & &1.before?)) do
      {:ok, Enum.map(lines, &%{&1 | quantity: &1.quantity || Decimal.new(1)})}
    end
  end

  # What a correction's lines state, before it or as its differences, without the amounts it sums.
  # A line states its net value (P_11), or else the one its gross value (P_11A) less the VAT it
  # states or the one of its rate gives, or else the one its unit price (P_9A) gives at the
  # quantity it states or one, less its discount (P_10).
  defp listed_lines(rows) do
    rows
    |> Enum.reduce_while({:ok, []}, fn row, {:ok, lines} ->
      with nil <- missing_price_error(row),
           nil <- line_amounts_error(row),
           {:ok, line} <- listed_line(row) do
        {:cont, {:ok, [line | lines]}}
      else
        error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, lines} -> {:ok, Enum.reverse(lines)}
      error -> error
    end)
  end

  defp listed_line(row) do
    quantity = row.quantity && Decimal.new(row.quantity)
    stated = quantity || Decimal.new(1)
    price = unit_price(row, stated)

    case listed_net(row, price, stated) do
      nil ->
        {:error, {:unsupported, "line without a price"}}

      net ->
        {:ok,
         row
         |> Map.take([:stated_rate])
         |> Map.merge(%{
           net: net,
           discount: row.discount,
           vat_rate: row.vat_rate,
           name: row.name,
           quantity: quantity,
           unit_price: price,
           # Tells a price the document states from one derived from the line's value.
           stated_unit_price: decimal(row.unit_price),
           unit: row.unit || @default_unit,
           gtu: row.gtu,
           annex_15: row.annex_15,
           stated_net_value: decimal(row.net_value),
           stated_vat_value: decimal(row.vat_value),
           stated_gross_value: decimal(row.gross_value)
         })}
    end
  end

  defp item(row, index) do
    quantity = if row.quantity, do: Decimal.new(row.quantity), else: Decimal.new(1)

    with :ok <- check_line(row, quantity) do
      {:ok,
       row
       |> Map.take([:stated_rate])
       |> Map.merge(%{
         index: index,
         name: row.name,
         unit: row.unit || @default_unit,
         quantity: quantity,
         unit_price: unit_price(row, quantity),
         # Only for `stated_group_vat/3`: whether the line states neither P_9A nor P_11, and its
         # discount before rounding.
         priced_from_gross?: is_nil(row.unit_price) and is_nil(row.net_value),
         exact_discount: row.exact_discount,
         discount: row.discount,
         vat_rate: row.vat_rate,
         gtu: row.gtu,
         annex_15: row.annex_15,
         currency_rate: decimal(row.currency_rate),
         stated_net_value: decimal(row.net_value),
         stated_vat_value: decimal(row.vat_value),
         stated_gross_value: decimal(row.gross_value)
       })}
    end
  end

  defp check_line(row, quantity) do
    price = unit_price(row, quantity)

    cond do
      not VatRate.valid?(row.vat_rate) and not Map.get(row, :margin?, false) ->
        {:error, {:unsupported, "VAT rate #{inspect(row.vat_rate)}"}}

      error = line_price_error(row, price) ->
        error

      error = line_amounts_error(row) ->
        error

      # FA(3) TKwotowy and TKwotowy2 allow at most 14 digits before the decimal point.
      Decimal.compare(Decimal.abs(price), Decimal.new("100000000000000")) != :lt ->
        {:error, {:unsupported, "unit price above the FA(3) amount range"}}

      true ->
        :ok
    end
  end

  # The line must have an amount or a price to store: a price of its own (P_9A), a net value
  # (P_11) or a gross value (P_11A) to derive the one the line shows.
  defp line_price_error(row, price) do
    cond do
      error = missing_price_error(row) ->
        error

      is_nil(price) ->
        {:error, {:unsupported, "line with zero quantity"}}

      true ->
        nil
    end
  end

  defp missing_price_error(%{unit_price: nil, net_value: nil, gross_value: nil}),
    do: {:error, {:unsupported, "line without a price"}}

  defp missing_price_error(_row), do: nil

  # A line's stated net (P_11), VAT (P_11Vat) and gross (P_11A) are shown as they are, and every
  # reader of them takes the gross to be the net plus the VAT. Only amounts that do not add up
  # cannot be stored.
  defp line_amounts_error(%{net_value: net, vat_value: vat, gross_value: gross})
       when not is_nil(net) and not is_nil(vat) and not is_nil(gross) do
    if Decimal.equal?(Decimal.add(Decimal.new(net), Decimal.new(vat)), Decimal.new(gross)),
      do: nil,
      else: {:error, {:unsupported, "line amounts do not add up"}}
  end

  defp line_amounts_error(_row), do: nil

  # The net value a listed line states, or else the one its gross value or unit price gives.
  defp listed_net(row, price, stated) do
    cond do
      row.net_value ->
        Decimal.new(row.net_value)

      row.gross_value && row.vat_value ->
        Decimal.sub(Decimal.new(row.gross_value), Decimal.new(row.vat_value))

      row.gross_value ->
        gross_net_value(row.gross_value, row.vat_rate)

      is_nil(price) ->
        nil

      true ->
        line_net_value(price, row.discount, stated)
    end
  end

  # A gross value that states no VAT of its own takes the VAT share of its rate.
  defp gross_net_value(gross, rate) do
    gross = Decimal.new(gross)
    percent = VatRate.to_numeric(rate)
    vat = Decimal.div(Decimal.mult(gross, percent), Decimal.add(100, percent))

    Decimal.sub(gross, vat)
  end

  defp line_net_value(price, discount, quantity) do
    Decimal.sub(Decimal.mult(price, quantity), discount || Decimal.new(0))
  end

  # The price the document states (P_9A) is kept as it is: the amounts the line shows are the
  # ones the document states.
  defp unit_price(%{unit_price: unit_price}, _quantity) when not is_nil(unit_price), do: Decimal.new(unit_price)

  # Without P_9A, a line gets the net unit price Firmowid stores, to 8 decimal places, from its
  # net value (P_11, or P_11A less the VAT it states or the one of its rate) plus its net
  # discount. The document's totals then decide whether the invoice reproduces the document.
  defp unit_price(%{net_value: nil, gross_value: gross, vat_rate: rate} = row, quantity) when not is_nil(gross) do
    cond do
      Decimal.eq?(quantity, 0) ->
        worthless_line_price([gross, row.discount])

      # A line that states its VAT leaves the net the gross less it states.
      not is_nil(row.vat_value) ->
        gross
        |> Decimal.new()
        |> Decimal.sub(Decimal.new(row.vat_value))
        |> price_before_discount(row.exact_discount, quantity)

      not VatRate.valid?(rate) ->
        nil

      true ->
        gross
        |> Decimal.new()
        |> net_of_gross(rate)
        |> price_before_discount(row.exact_discount, quantity)
    end
  end

  defp unit_price(%{net_value: nil}, _quantity), do: nil

  defp unit_price(row, quantity) do
    if Decimal.eq?(quantity, 0),
      do: worthless_line_price([row.net_value, row.discount]),
      else:
        row.net_value
        |> Decimal.new()
        |> price_before_discount(row.exact_discount, quantity, :ceiling)
  end

  # Rounded away from zero when the line's value before a discount would otherwise fall short of its
  # net value plus the discount it stores, so a discount of the whole line stays within that value.
  defp price_before_discount(net, exact_discount, quantity, undiscounted_rounding \\ :half_up) do
    if is_nil(exact_discount) or Decimal.eq?(exact_discount, 0) do
      net |> Decimal.div(quantity) |> Decimal.round(8, undiscounted_rounding)
    else
      exact = net |> Decimal.add(exact_discount) |> Decimal.div(quantity)
      price = Decimal.round(exact, 8)
      value = Decimal.add(net, stored_discount(exact_discount))

      if price |> Decimal.mult(quantity) |> Decimal.abs() |> Decimal.lt?(Decimal.abs(value)),
        do: Decimal.round(exact, 8, :up),
        else: price
    end
  end

  defp stored_discount(exact), do: Decimal.round(exact, 8, :down)

  # A line of no quantity, such as one a correction removes, keeps no price unless its value and
  # discount are nothing.
  defp worthless_line_price(amounts) do
    if Enum.all?(amounts, &(is_nil(&1) or Decimal.eq?(Decimal.new(&1), 0))), do: Decimal.new(0)
  end

  defp decimal(nil), do: nil
  defp decimal(value), do: Decimal.new(value)

  defp payment_method(nil), do: {:ok, nil}

  defp payment_method(code) do
    case Map.fetch(@payment_methods, code) do
      {:ok, method} -> {:ok, method}
      :error -> {:error, {:unsupported, "payment method #{code}"}}
    end
  end

  defp address(doc, path) do
    case Enum.reject([text(doc, "#{path}/AdresL1"), text(doc, "#{path}/AdresL2")], &is_nil/1) do
      [] -> nil
      lines -> Enum.join(lines, ", ")
    end
  end

  @doc """
  Reads what identifies an invoice to its seller: its number, issue date, buyer's name,
  gross total and currency. Works for any FA(3) document, including those `parse/1`
  rejects.
  """
  @spec summary(binary()) :: map()
  def summary(xml) when is_binary(xml) do
    doc = SweetXml.parse(xml, namespace_conformant: true, dtd: :none)

    %{
      invoice_number: text(doc, "/Faktura/Fa/P_2"),
      issue_date: date(text(doc, "/Faktura/Fa/P_1")),
      buyer_name: text(doc, "/Faktura/Podmiot2/DaneIdentyfikacyjne/Nazwa"),
      gross_total: Decimal.new(text(doc, "/Faktura/Fa/P_15")),
      currency: text(doc, "/Faktura/Fa/KodWaluty")
    }
  end

  defp date(nil), do: nil
  defp date(value), do: Date.from_iso8601!(value)

  defp integer(nil), do: nil
  defp integer(value), do: String.to_integer(value)

  defp text(node, path) do
    case node |> xpath(tns(sigil_x("#{path}/text()", ~c"os"))) |> to_string() |> String.trim() do
      "" -> nil
      value -> value
    end
  end

  defp first_text(node, path) do
    case xpath(node, tns(sigil_x("#{path}/text()", ~c"ls"))) do
      [value | _] -> String.trim(value)
      [] -> nil
    end
  end

  defp tns(xpath), do: add_namespace(xpath, "", @fa3_namespace)
end
