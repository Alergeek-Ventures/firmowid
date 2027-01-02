defmodule FirmowidUI.Invoicing.Components.SalesInvoice do
  @moduledoc """
  Renders the sales-invoice document shared by browser previews, MCP widgets and PDFs.

  Preserves the Polish and bilingual document layouts for invoices, corrections, advance
  and settlement invoices.
  Callers supply loaded invoice calculations and items, correction references,
  currency rates and interface-appropriate logo URLs or embedded images.
  """
  use FirmowidUI, :html

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Invoicing.MarginScheme
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.VatRate
  alias FirmowidUI.Invoicing.Components.Print

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true

  defp invoice_title(assigns) do
    ~H"""
    <div class="text-sm uppercase">
      {case @sales_invoice.invoice_type do
        :poland ->
          case @sales_invoice.ksef_invoice_kind do
            :pro_forma -> ["Faktura pro forma"]
            :vat -> [(@show_vat && "Faktura VAT") || "Faktura"]
            :kor -> ["Faktura korygująca"]
            :advance -> ["Faktura zaliczkowa"]
            :settlement -> ["Faktura rozliczeniowa"]
            :kor_advance -> ["Korekta faktury zaliczkowej"]
            :kor_settlement -> ["Korekta faktury rozliczeniowej"]
          end

        :foreign ->
          case @sales_invoice.ksef_invoice_kind do
            :pro_forma ->
              ["Faktura pro forma / Pro Forma Invoice"]

            :vat ->
              [(@show_vat && "Faktura VAT / VAT Invoice:") || "Faktura / Invoice:"]

            :kor ->
              ["Faktura korygująca / Correction Invoice"]

            :advance ->
              ["Faktura zaliczkowa / Advance Invoice"]

            :settlement ->
              ["Faktura rozliczeniowa / Settlement Invoice"]

            :kor_advance ->
              ["Korekta faktury zaliczkowej / Advance Invoice Correction"]

            :kor_settlement ->
              ["Korekta faktury rozliczeniowej / Settlement Invoice Correction"]
          end
      end}
      <span class="font-bold">
        {@sales_invoice.invoice_number}
      </span>
    </div>
    """
  end

  attr :logo_data_uri, :string, default: nil
  attr :logo_url, :string, default: nil

  defp invoice_logo(assigns) do
    ~H"""
    <div class="flex items-center gap-4">
      <%= if @logo_data_uri do %>
        <img src={@logo_data_uri} class="size-8" />
      <% else %>
        <img
          :if={@logo_url}
          src={@logo_url}
          class="size-8"
        />
      <% end %>
    </div>
    """
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true
  attr :logo_data_uri, :string, default: nil
  attr :logo_url, :string, default: nil

  def sales_invoice_print_header(assigns) do
    assigns = Map.put(assigns, :show_vat, shows_vat?(assigns))

    ~H"""
    <div class="absolute inset-x-0 top-8 flex justify-between px-8 text-[10px]">
      <div class="flex flex-col gap-x-2">
        <.invoice_title sales_invoice={@sales_invoice} show_vat={@show_vat} />
      </div>
      <div>
        <.invoice_logo logo_data_uri={@logo_data_uri} logo_url={@logo_url} />
      </div>
    </div>
    """
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true
  attr :logo_data_uri, :string, default: nil
  attr :logo_url, :string, default: nil

  defp invoice_header(assigns) do
    ~H"""
    <div class="mt-1 flex justify-between text-[10px]">
      <div class="flex flex-col gap-x-2">
        <.invoice_title sales_invoice={@sales_invoice} show_vat={@show_vat} />
        <.invoice_header_details sales_invoice={@sales_invoice} />
      </div>
      <div>
        <.invoice_logo logo_data_uri={@logo_data_uri} logo_url={@logo_url} />
      </div>
    </div>
    """
  end

  attr :sales_invoice, :map, required: true

  defp invoice_header_details(assigns) do
    ~H"""
    <%= if SalesInvoice.correction?(@sales_invoice) do %>
      <% corrected_invoice = corrected_invoice(@sales_invoice)

      corrected_number =
        (corrected_invoice && corrected_invoice.invoice_number) ||
          Map.get(@sales_invoice, :corrected_invoice_number)

      corrected_date =
        (corrected_invoice && corrected_invoice.issue_date) ||
          Map.get(@sales_invoice, :corrected_invoice_date) %>
      <div :if={corrected_number} class="mt-1 text-[10px]">
        <span>
          {case @sales_invoice.invoice_type do
            :poland -> "Do faktury nr "
            :foreign -> "Do faktury nr / For invoice no. "
          end}
        </span>
        <span class="font-bold">{corrected_number}</span>
        <span>
          {case @sales_invoice.invoice_type do
            :poland -> "z dnia"
            :foreign -> "z dnia / dated"
          end}
          {corrected_date && Calendar.strftime(corrected_date, "%d.%m.%Y")}
        </span>
      </div>

      <%= if @sales_invoice.correction_reason && @sales_invoice.correction_reason != "" do %>
        <div class="mt-1 text-[10px]">
          <span>
            {case @sales_invoice.invoice_type do
              :poland -> "Przyczyna korekty:"
              :foreign -> "Przyczyna korekty / Correction reason:"
            end}
          </span>
          <span class="font-bold">{@sales_invoice.correction_reason}</span>
        </div>
      <% end %>
    <% end %>

    <div class={[
      "text-[10px]",
      if(
        SalesInvoice.correction?(@sales_invoice) and
          (corrected_invoice(@sales_invoice) ||
             Map.get(@sales_invoice, :corrected_invoice_number)),
        do: "mt-4",
        else: "mt-2"
      )
    ]}>
      <span>
        {case @sales_invoice.invoice_type do
          :poland -> "Data wystawienia:"
          :foreign -> "Data wystawienia / Issue date:"
        end}
      </span>
      <span class="font-bold">
        {@sales_invoice.issue_date |> Calendar.strftime("%d.%m.%Y")}
      </span>
    </div>
    <%!-- A pro forma documents no sale, so it has no sale date. --%>
    <div :if={@sales_invoice.sale_date} class="mt-1 text-[10px]">
      <span>
        {case {@sales_invoice.invoice_type, @sales_invoice.ksef_invoice_kind} do
          {:poland, :advance} -> "Data otrzymania zapłaty:"
          {:foreign, :advance} -> "Data otrzymania zapłaty / Payment received:"
          {:poland, _kind} -> "Data sprzedaży:"
          {:foreign, _kind} -> "Data sprzedaży / Sale date:"
        end}
      </span>
      <span class="font-bold">
        {@sales_invoice.sale_date |> Calendar.strftime("%d.%m.%Y")}
      </span>
    </div>
    """
  end

  # The third parties (FA(3) Podmiot3) an invoice was loaded or previewed with.
  defp third_parties(%{third_parties: parties}) when is_list(parties), do: parties
  defp third_parties(_sales_invoice), do: []

  # The headings of the third parties, in the invoice's language like the rest of the document.
  @third_party_headings %{
    factor: {"FAKTOR", "FACTOR"},
    recipient: {"ODBIORCA", "RECIPIENT"},
    original_entity: {"PODMIOT PIERWOTNY", "ORIGINAL ENTITY"},
    co_buyer: {"DODATKOWY NABYWCA", "ADDITIONAL BUYER"},
    issuer: {"WYSTAWCA FAKTURY", "INVOICE ISSUER"},
    payer: {"PŁATNIK", "PAYER"},
    local_government_issuer: {"JEDNOSTKA SAMORZĄDU TERYTORIALNEGO – WYSTAWCA", "LOCAL GOVERNMENT UNIT – ISSUER"},
    local_government_unit: {"JEDNOSTKA SAMORZĄDU TERYTORIALNEGO – ODBIORCA", "LOCAL GOVERNMENT UNIT – RECIPIENT"},
    vat_group_member_issuer: {"CZŁONEK GRUPY VAT – WYSTAWCA", "VAT GROUP MEMBER – ISSUER"},
    vat_group_member: {"CZŁONEK GRUPY VAT – ODBIORCA", "VAT GROUP MEMBER – RECIPIENT"},
    employee: {"PRACOWNIK", "EMPLOYEE"}
  }

  defp third_party_heading(%{role: :other, role_description: description}, _foreign?),
    do: String.upcase(description || "")

  defp third_party_heading(%{role: role}, foreign?) do
    {polish, english} = Map.fetch!(@third_party_headings, role)
    if foreign?, do: "#{polish} / #{english}", else: polish
  end

  defp third_party_name(%{type: :individual} = party), do: String.trim("#{party.given_name} #{party.surname}")

  defp third_party_name(party), do: party.full_name

  # The tax ID by its kind, which KSeF's document states the same way: a Polish company's NIP, an
  # EU company's VAT number with its country's prefix as the buyer's has, otherwise the number
  # of the party's country, which a person abroad may give too.
  defp third_party_tax_id_label(party, foreign?) do
    case CountryCodes.tax_id_type(party.country, nil, party.type) do
      :nip -> if(foreign?, do: "NIP / Tax ID:", else: "NIP:")
      :eu_vat -> "VAT-ID:"
      _other -> if(foreign?, do: "Nr identyfikacyjny / ID number:", else: "Nr identyfikacyjny:")
    end
  end

  defp third_party_tax_id(%{country: country, tax_id: tax_id} = party) do
    if CountryCodes.tax_id_type(country, nil, party.type) == :eu_vat,
      do: country <> tax_id,
      else: tax_id
  end

  attr :parties, :list, required: true
  attr :foreign?, :boolean, required: true

  # One block per third party, under the seller and the buyer and in their look.
  defp third_parties_section(assigns) do
    ~H"""
    <div class="mt-5 grid grid-cols-2 gap-5 text-[10px]/[14px]">
      <div :for={party <- @parties} class="pdf-keep-together">
        <h2 class="mb-2 text-[8px] font-bold text-grey-600">
          {third_party_heading(party, @foreign?)}
          <span :if={party.role == :co_buyer and party.share}>
            ({Decimal.to_string(Decimal.normalize(party.share), :normal)}%)
          </span>
        </h2>
        <div class="grid grid-cols-[auto_1fr] gap-1">
          <span class="text-[8px]">{if @foreign?, do: "Nazwa / Name:", else: "Nazwa:"}</span>
          <span class="font-bold">{third_party_name(party)}</span>
          <span :if={party.address not in [nil, ""]} class="text-[8px]">
            {if @foreign?, do: "Adres / Address:", else: "Adres:"}
          </span>
          <span :if={party.address not in [nil, ""]} class="whitespace-pre-line">{party.address}</span>
          <span :if={party.tax_id not in [nil, ""]} class="text-[8px]">
            {third_party_tax_id_label(party, @foreign?)}
          </span>
          <span :if={party.tax_id not in [nil, ""]}>{third_party_tax_id(party)}</span>
          <span :if={party.internal_id not in [nil, ""]} class="text-[8px]">IDWew:</span>
          <span :if={party.internal_id not in [nil, ""]}>{party.internal_id}</span>
        </div>
      </div>
    </div>
    """
  end

  # The buyer as the document shows it, also for the buyer a correction replaces.
  attr :buyer, :map, required: true
  attr :invoice_type, :atom, required: true

  defp buyer_details(assigns) do
    assigns = assign(assigns, address_country: address_country(assigns.buyer))

    ~H"""
    <div class="grid grid-cols-[auto_1fr] gap-1">
      <%= if @buyer.buyer_type == :company do %>
        <span class="text-[8px]">
          {case @invoice_type do
            :poland -> "Nazwa:"
            :foreign -> "Nazwa / Name:"
          end}
        </span>
        <span class="font-bold">
          {@buyer.buyer_full_name}
        </span>
      <% end %>

      <%= if @buyer.buyer_type == :individual do %>
        <span class="text-[8px]">
          {case @invoice_type do
            :poland -> "Imię i nazwisko:"
            :foreign -> "Imię i nazwisko / Name and surname:"
          end}
        </span>
        <span>{@buyer.buyer_given_name} {@buyer.buyer_surname}</span>
      <% end %>

      <%= if @buyer.buyer_address && @buyer.buyer_address != "" do %>
        <span class="text-[8px]">
          {case @invoice_type do
            :poland -> "Adres:"
            :foreign -> "Adres / Address:"
          end}
        </span>
        <span>
          {@buyer.buyer_address}
          <%= if @address_country do %>
            <br />{CountryCodes.country_name(@address_country)}
          <% end %>
        </span>
      <% end %>

      <%= if @buyer.buyer_type == :individual do %>
        <%= cond do %>
          <% @buyer.buyer_id not in [nil, ""] and
              not CountryCodes.pesel_country?(@buyer.buyer_country) -> %>
            <%!-- An individual abroad, identified by their own country's number as in KSeF --%>
            <span class="text-[8px]">{personal_id_label(@buyer)}:</span>
            <span class="text-[10px]">{@buyer.buyer_id}</span>
          <% @buyer.buyer_pesel not in [nil, ""] -> %>
            <span class="text-[8px]">PESEL:</span>
            <span class="text-[10px]">{@buyer.buyer_pesel}</span>
          <% true -> %>
            {nil}
        <% end %>
      <% else %>
        <%!-- An imported invoice may name a buyer without a tax ID (FA(3) BrakID). --%>
        <span :if={@buyer.buyer_id not in [nil, ""]} class="text-[8px]">
          {company_tax_id_label(@buyer, @invoice_type)}
        </span>
        <span :if={@buyer.buyer_id not in [nil, ""]} class="text-[10px]">
          {company_tax_id(@buyer, @invoice_type)}
        </span>
      <% end %>
    </div>
    """
  end

  # A sale to a company abroad may carry Polish VAT, which puts it on the Polish layout, so there the
  # kind of the number names it. The bilingual layout names every number but another tax ID a VAT-ID.
  defp company_tax_id_label(%{buyer_other_tax_id: true}, :foreign), do: "Nr identyfikacyjny / ID number:"

  defp company_tax_id_label(_buyer, :foreign), do: "VAT-ID:"

  defp company_tax_id_label(buyer, :poland) do
    case company_tax_id_type(buyer) do
      :nip -> "NIP:"
      :eu_vat -> "VAT-ID:"
      _other -> "Nr identyfikacyjny:"
    end
  end

  # An EU VAT number shows its country's prefix; another tax ID is shown as stated.
  defp company_tax_id(%{buyer_other_tax_id: true, buyer_id: id}, :foreign), do: id
  defp company_tax_id(%{buyer_country: country, buyer_id: id}, :foreign), do: "#{country}#{id}"

  defp company_tax_id(%{buyer_id: id} = buyer, :poland) do
    if company_tax_id_type(buyer) == :eu_vat,
      do: CountryCodes.normalize(buyer.buyer_country) <> id,
      else: id
  end

  # A company without a country is a Polish one, unless an imported tax ID names it.
  defp company_tax_id_type(%{buyer_other_tax_id: other_tax_id?, buyer_country: country}) do
    country = if country in [nil, ""] and other_tax_id? != true, do: "PL", else: country
    CountryCodes.tax_id_type(country, nil, :company, other_tax_id? == true)
  end

  # The country of the buyer's address, when it is outside the country of its tax ID; nil means the
  # address is in that country.
  defp address_country(%{buyer_address_country: country, buyer_country: buyer_country})
       when is_binary(country) and country not in ["", buyer_country], do: country

  defp address_country(_buyer), do: nil

  # The shared page renders an invoice without its KSeF chain, so the relationship may be
  # unloaded; a correction of an invoice issued outside KSeF has no such invoice at all.
  defp corrected_invoice(%{corrected_invoice: %SalesInvoice{} = invoice}), do: invoice

  defp corrected_invoice(_sales_invoice), do: nil

  # The rule that puts Podmiot2K in the KSeF XML decides whether the paper shows the buyer
  # the correction replaces.
  defp buyer_changed?(_sales_invoice, nil), do: false
  defp buyer_changed?(_sales_invoice, %Ash.NotLoaded{}), do: false

  defp buyer_changed?(sales_invoice, reference_invoice),
    do: InvoiceRenderer.buyer_data_changed?(sales_invoice, reference_invoice)

  attr :sales_invoice, :map, required: true
  attr :reference_invoice, :map, default: nil

  defp seller_buyer_section(assigns) do
    ~H"""
    <div class="grid grid-cols-2 gap-5 text-[10px]/[14px]">
      <div>
        <h2 class="mb-2 text-[8px] font-bold text-grey-600">
          {case @sales_invoice.invoice_type do
            :poland -> "SPRZEDAWCA"
            :foreign -> "SPRZEDAWCA / SELLER"
          end}
        </h2>
        <div class="grid grid-cols-[auto_1fr] gap-1">
          <span class="text-[8px]">
            {case @sales_invoice.invoice_type do
              :poland -> "Nazwa:"
              :foreign -> "Nazwa / Name:"
            end}
          </span>
          <span class="font-bold">
            {@sales_invoice.seller_display_name}
          </span>

          <span class="text-[8px]">
            {case @sales_invoice.invoice_type do
              :poland -> "Adres:"
              :foreign -> "Adres / Address:"
            end}
          </span>
          <span>{@sales_invoice.seller_address}</span>

          <span class="text-[8px]">
            {case @sales_invoice.invoice_type do
              :poland -> "NIP:"
              :foreign -> "VAT-ID:"
            end}
          </span>
          <span>
            <%= if @sales_invoice.invoice_type == :foreign do %>
              PL{@sales_invoice.seller_nip}
            <% else %>
              {@sales_invoice.seller_nip}
            <% end %>
          </span>
        </div>
      </div>
      <div>
        <h2 class="mb-2 text-[8px] font-bold text-grey-600">
          {case @sales_invoice.invoice_type do
            :poland -> "NABYWCA"
            :foreign -> "NABYWCA / BUYER"
          end}
        </h2>
        <%!-- A correction that changes the buyer shows the one it replaces, as the items do. --%>
        <div :if={buyer_changed?(@sales_invoice, @reference_invoice)} class="mb-1">
          <p class="text-[7px] text-grey-600 uppercase">Przed korektą</p>
          <div class="[&_span]:text-grey-600 [&_span]:line-through">
            <.buyer_details
              buyer={@reference_invoice}
              invoice_type={@sales_invoice.invoice_type}
            />
          </div>
        </div>
        <.buyer_details buyer={@sales_invoice} invoice_type={@sales_invoice.invoice_type} />
      </div>
    </div>
    """
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true

  defp items_table(assigns) do
    show_discount? = Enum.any?(assigns.sales_invoice.sales_invoice_items, & &1.discount)

    # The columns between the name and the last one: quantity, unit and unit price, the
    # discount when shown, and with VAT the rate and the net value (the gross one is last).
    vat_columns =
      if assigns.sales_invoice.invoice_type == :poland and assigns.show_vat, do: 2, else: 0

    discount_columns = if show_discount?, do: 1, else: 0

    assigns =
      assign(assigns,
        show_discount?: show_discount?,
        empty_columns: 3 + vat_columns + discount_columns
      )

    ~H"""
    <div>
      <h2 class="text-[8px] font-bold text-grey-600">
        {case @sales_invoice.invoice_type do
          :poland -> "TOWARY LUB USŁUGI"
          :foreign -> "TOWARY LUB USŁUGI / GOODS OR SERVICES"
        end}
      </h2>
      <table class="mt-1 w-full">
        <thead class="text-[8px] text-grey-700/70">
          <%= if @sales_invoice.invoice_type == :poland  do %>
            <tr class="py-2">
              <th class="text-left">Lp.</th>
              <th class="text-left">Nazwa</th>
              <th class="text-right">Ilość</th>
              <th class="text-right">J. m.</th>
              <%= if @show_vat do %>
                <th class="text-right">Cena netto</th>
                <th class="w-12 pl-5 text-center">Vat</th>
                <th :if={@show_discount?} class="text-right">{gettext("Discount")}</th>
                <th class="text-right">Wartość netto</th>
                <th class="text-right">Wartość brutto</th>
              <% else %>
                <th class="text-right">{price_heading(@sales_invoice)}</th>
                <th :if={@show_discount?} class="text-right">{gettext("Discount")}</th>
                <th class="text-right">{value_heading(@sales_invoice)}</th>
              <% end %>
            </tr>
          <% end %>
          <%= if @sales_invoice.invoice_type == :foreign do %>
            <tr class="pt-2">
              <th class="text-left">Lp.</th>
              <th class="text-left">Nazwa</th>
              <th class="text-right">Ilość</th>
              <th class="text-right">J. m.</th>
              <th class="text-right">Cena jednostkowa</th>
              <th :if={@show_discount?} class="text-right">{gettext("Discount")}</th>
              <th class="text-right">Cena sumaryczna</th>
            </tr>
            <tr class="pb-2">
              <th class="text-left">No</th>
              <th class="text-left">Name</th>
              <th class="text-right">Count</th>
              <th class="text-right">Unit</th>
              <th class="text-right">Unit price</th>
              <th :if={@show_discount?} class="text-right">Discount</th>
              <th class="text-right">Total price</th>
            </tr>
          <% end %>
        </thead>
        <tbody class="text-[10px]">
          <%= for {item, index} <- Enum.with_index(@sales_invoice.sales_invoice_items, 1) do %>
            <tr class="align-top">
              <td class="py-1">{index}.</td>
              <td class="max-w-40 py-1">{item.name}</td>
              <td class="py-1 text-right">{item.quantity}</td>
              <td class="py-1 text-right">{item.unit}</td>
              <%= if @sales_invoice.invoice_type == :poland do %>
                <td class="py-1 text-right">
                  {display_unit_price(Money.new!(@sales_invoice.currency, item.unit_price))}
                  <.gross_price_note :if={@show_vat and is_nil(item.vat_rate)} />
                </td>
                <td :if={@show_vat} class="py-1 text-right">
                  {vat_label(item)}
                </td>
                <td :if={@show_discount?} class="py-1 text-right">
                  {display_unit_price(
                    Money.new!(@sales_invoice.currency, item.discount || Decimal.new(0))
                  )}
                </td>
                <td class="py-1 text-right">
                  {line_value(@sales_invoice, item, @show_vat)}
                </td>
                <td :if={@show_vat} class="py-1 text-right">
                  {Money.new(
                    @sales_invoice.currency,
                    item.gross_value,
                    currency_symbol: ""
                  )}
                </td>
              <% end %>
              <%= if @sales_invoice.invoice_type == :foreign do %>
                <td class="py-1 text-right">
                  {display_unit_price(Money.new!(@sales_invoice.currency, item.unit_price))}
                </td>
                <td :if={@show_discount?} class="py-1 text-right">
                  {display_unit_price(
                    Money.new!(@sales_invoice.currency, item.discount || Decimal.new(0))
                  )}
                </td>
                <td class="py-1 text-right">
                  {Money.new!(
                    @sales_invoice.currency,
                    item.net_value
                  )
                  |> Money.to_string!(currency_symbol: "")}
                </td>
              <% end %>
            </tr>
          <% end %>
          <%!-- Charges and deductions (FA(3) Rozliczenie) close the list, signed in its last column. --%>
          <tr :for={entry <- settlement_entries(@sales_invoice)} class="align-top">
            <td class="py-1"></td>
            <td class="max-w-40 py-1">
              {settlement_label(entry.kind, @sales_invoice.invoice_type == :foreign)}: {entry.reason}
            </td>
            <td colspan={@empty_columns} class="py-1"></td>
            <td class="py-1 text-right whitespace-nowrap">
              {if entry.kind == :charge, do: "+", else: "−"}{Money.to_string!(
                Money.new(@sales_invoice.currency, entry.amount),
                currency_symbol: ""
              )}
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  # An invoice under the margin scheme has only gross amounts, and an invoice without VAT just amounts.
  defp price_heading(sales_invoice),
    do: if(MarginScheme.whole?(sales_invoice), do: "Cena brutto", else: "Cena jednostkowa")

  defp value_heading(sales_invoice),
    do: if(MarginScheme.whole?(sales_invoice), do: "Wartość brutto", else: "Cena sumaryczna")

  # A line of the margin scheme beside lines at VAT rates.
  defp vat_label(%{vat_rate: nil}), do: "marża"
  defp vat_label(%{vat_rate: rate}), do: VatRate.label(rate)

  # That line has no net amount, and its price, under the heading of net prices, is the gross one.
  defp line_value(_sales_invoice, %{vat_rate: nil}, true = _show_vat), do: "—"

  defp line_value(sales_invoice, item, _show_vat),
    do: Money.new(sales_invoice.currency, item.net_value, currency_symbol: "")

  defp gross_price_note(assigns) do
    ~H"""
    <span class="block text-[8px] text-grey-600">brutto</span>
    """
  end

  # With VAT the net total leaves out the lines of the margin scheme, which have a total of their own.
  defp net_and_margin(sales_invoice, true = _show_vat), do: MarginScheme.totals(sales_invoice)
  defp net_and_margin(sales_invoice, _show_vat), do: {sales_invoice.net_value, nil}

  defp display_unit_price(%Money{amount: amount} = money) do
    Money.to_string!(money,
      currency_symbol: "",
      fractional_digits: InvoiceRenderer.unit_price_places(amount)
    )
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true
  attr :item, :map, required: true
  attr :index, :integer, required: true
  attr :struck, :boolean, default: false
  attr :show_discount?, :boolean, default: false

  defp correction_item_row(assigns) do
    ~H"""
    <tr class={["align-top *:py-1 last:*:pb-0", @struck && "text-grey-600 *:line-through"]}>
      <td class="py-1">{@index}.</td>
      <td class="max-w-40 py-1">{@item.name}</td>
      <td class="py-1 text-right">{@item.quantity}</td>
      <td class="py-1 text-right">{@item.unit}</td>
      <%= if @sales_invoice.invoice_type == :poland do %>
        <td class="py-1 text-right">
          {display_unit_price(Money.new!(@sales_invoice.currency, @item.unit_price))}
          <.gross_price_note :if={@show_vat and is_nil(@item.vat_rate)} />
        </td>
        <td :if={@show_vat} class="py-1 text-right">
          {vat_label(@item)}
        </td>
        <td :if={@show_discount?} class="py-1 text-right">
          {display_unit_price(Money.new!(@sales_invoice.currency, @item.discount || Decimal.new(0)))}
        </td>
        <td class="py-1 text-right">
          {line_value(@sales_invoice, @item, @show_vat)}
        </td>
        <td :if={@show_vat} class="py-1 text-right">
          {Money.new(
            @sales_invoice.currency,
            @item.gross_value,
            currency_symbol: ""
          )}
        </td>
      <% end %>
      <%= if @sales_invoice.invoice_type == :foreign do %>
        <td class="py-1 text-right">
          {display_unit_price(Money.new!(@sales_invoice.currency, @item.unit_price))}
        </td>
        <td :if={@show_discount?} class="py-1 text-right">
          {display_unit_price(Money.new!(@sales_invoice.currency, @item.discount || Decimal.new(0)))}
        </td>
        <td class="py-1 text-right">
          {Money.new!(
            @sales_invoice.currency,
            @item.net_value
          )
          |> Money.to_string!(currency_symbol: "")}
        </td>
      <% end %>
    </tr>
    """
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true
  attr :reference_invoice, :map, required: true

  defp correction_items_table(assigns) do
    compare_vat? = assigns.sales_invoice.invoice_type == :poland and assigns.show_vat

    rows =
      correction_table_rows(
        assigns.sales_invoice.sales_invoice_items,
        assigns.reference_invoice.sales_invoice_items,
        compare_vat?
      )

    show_discount? =
      Enum.any?(assigns.sales_invoice.sales_invoice_items, & &1.discount) or
        Enum.any?(assigns.reference_invoice.sales_invoice_items, & &1.discount)

    assigns = assign(assigns, rows: rows, show_discount?: show_discount?)

    ~H"""
    <div class="mb-4">
      <h2 class="mb-4 text-[8px] font-bold text-grey-700/70">
        {case @sales_invoice.invoice_type do
          :poland -> "TOWARY LUB USŁUGI"
          :foreign -> "TOWARY LUB USŁUGI / GOODS OR SERVICES"
        end}
      </h2>
      <table class="mt-1 w-full">
        <thead class="text-[8px]/[11px] text-grey-700/70">
          <%= if @sales_invoice.invoice_type == :poland do %>
            <tr class="*:pb-1">
              <th class="text-left">Lp.</th>
              <th class="text-left">Nazwa</th>
              <th class="text-right">Ilość</th>
              <th class="text-right">J. m.</th>
              <%= if @show_vat do %>
                <th class="text-right">Cena netto</th>
                <th class="w-12 pl-5 text-center">Vat</th>
                <th :if={@show_discount?} class="text-right">{gettext("Discount")}</th>
                <th class="text-right">Wartość netto</th>
                <th class="text-right">Wartość brutto</th>
              <% else %>
                <th class="text-right">{price_heading(@sales_invoice)}</th>
                <th :if={@show_discount?} class="text-right">{gettext("Discount")}</th>
                <th class="text-right">{value_heading(@sales_invoice)}</th>
              <% end %>
            </tr>
          <% end %>
          <%= if @sales_invoice.invoice_type == :foreign do %>
            <tr class="*:pb-0.5">
              <th class="text-left">Lp.</th>
              <th class="text-left">Nazwa</th>
              <th class="text-right">Ilość</th>
              <th class="text-right">J. m.</th>
              <th class="text-right">Cena jednostkowa</th>
              <th :if={@show_discount?} class="text-right">{gettext("Discount")}</th>
              <th class="text-right">Cena sumaryczna</th>
            </tr>
            <tr class="*:pb-1">
              <th class="text-left">No</th>
              <th class="text-left">Name</th>
              <th class="text-right">Count</th>
              <th class="text-right">Unit</th>
              <th class="text-right">Unit price</th>
              <th :if={@show_discount?} class="text-right">Discount</th>
              <th class="text-right">Total price</th>
            </tr>
          <% end %>
        </thead>
        <tbody class="text-[10px]/[14px]">
          <.correction_item_row
            :for={{item, index, struck} <- @rows}
            sales_invoice={@sales_invoice}
            show_vat={@show_vat}
            show_discount?={@show_discount?}
            item={item}
            index={index}
            struck={struck}
          />
        </tbody>
      </table>
    </div>
    """
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true

  defp summary(assigns) do
    {net, margin} = net_and_margin(assigns.sales_invoice, assigns.show_vat)

    assigns =
      assign(assigns,
        margin?: MarginScheme.whole?(assigns.sales_invoice),
        net: net,
        margin: margin
      )

    ~H"""
    <div class={[
      "pdf-keep-together mt-6 ml-auto flex flex-col gap-2 rounded-md bg-grey-100 px-4 py-2 text-[10px]",
      if(@sales_invoice.invoice_type == :poland, do: "w-63.75", else: "w-86.75")
    ]}>
      <h2 class="text-[8px] font-bold text-grey-600 uppercase">
        {case @sales_invoice.invoice_type do
          :poland -> "Podsumowanie"
          :foreign -> "Podsumowanie / Summary"
        end}
      </h2>

      <%= if @sales_invoice.invoice_type == :poland do %>
        <div :if={not @margin?} class="flex items-center justify-between">
          <span>Wartość{if @show_vat, do: " netto"}:</span>
          <span>{Money.new(@sales_invoice.currency, @net)}</span>
        </div>
        <%= if @show_vat or @margin? do %>
          <div :if={not @margin?} class="flex items-center justify-between">
            <span>Wartość całkowita VAT:</span>
            <span>
              {Money.new(
                @sales_invoice.currency,
                @sales_invoice.vat_value
              )}
            </span>
          </div>
          <div :if={@margin} class="flex items-center justify-between">
            <span>Sprzedaż w procedurze marży:</span>
            <span>{Money.new(@sales_invoice.currency, @margin)}</span>
          </div>
          <%!-- An advance invoice states the order value beside the amount received (art. 106f). --%>
          <div
            :if={shows_order_value?(@sales_invoice)}
            class="flex items-center justify-between"
          >
            <span>{if @margin?, do: "Wartość zamówienia:", else: "Wartość zamówienia z VAT:"}</span>
            <span>{@sales_invoice.amount}</span>
          </div>
          <div
            :if={settlement_entries(@sales_invoice) == []}
            class="flex items-center justify-between"
          >
            <span>{total_label(@sales_invoice, false)}</span>
            <span class="text-sm/tight font-bold">
              {@sales_invoice.amount}
            </span>
          </div>
          <div
            :if={settlement_entries(@sales_invoice) != []}
            class="flex items-center justify-between"
          >
            <span>Wartość brutto:</span>
            <span>{@sales_invoice.amount}</span>
          </div>
        <% end %>
        <.amount_due sales_invoice={@sales_invoice} foreign?={false} />
      <% end %>
      <%= if @sales_invoice.invoice_type == :foreign do %>
        <div :if={not @margin?} class="flex items-center justify-between">
          <span>Wartość całkowita VAT / Total VAT:</span>
          <span>
            nie dotyczy / not applicable
          </span>
        </div>
        <div
          :if={shows_order_value?(@sales_invoice)}
          class="flex items-center justify-between"
        >
          <span>
            {if @margin?,
              do: "Wartość zamówienia / Order value:",
              else: "Wartość zamówienia z VAT / Order value incl. VAT:"}
          </span>
          <span>{@sales_invoice.amount}</span>
        </div>
        <div
          :if={settlement_entries(@sales_invoice) == []}
          class="flex items-center justify-between font-bold"
        >
          <span>{total_label(@sales_invoice, true)}</span>
          <span class="text-sm/snug">
            {@sales_invoice.amount}
          </span>
        </div>
        <div :if={settlement_entries(@sales_invoice) != []} class="flex items-center justify-between">
          <span>Wartość brutto / Gross total:</span>
          <span>{@sales_invoice.amount}</span>
        </div>
        <.amount_due sales_invoice={@sales_invoice} foreign?={true} />
      <% end %>
    </div>
    """
  end

  defp total_label(sales_invoice, foreign?) do
    case {total_kind(sales_invoice), foreign?} do
      {:received, false} -> "Otrzymana zapłata:"
      {:received, true} -> "Otrzymana zapłata / Amount received:"
      {:reduction, false} -> "Razem:"
      {:reduction, true} -> "Razem / Total:"
      {:due, false} -> "Razem do zapłaty:"
      {:due, true} -> "Razem do zapłaty / Total:"
    end
  end

  defp total_kind(sales_invoice) do
    cond do
      SalesInvoice.states_payment?(sales_invoice) -> :received
      states_reduction?(sales_invoice) -> :reduction
      true -> :due
    end
  end

  # An advance issued here pays the whole order, so its amount is the order's value. Only an
  # imported document states the amounts of its lines (`DropStatedAmounts`), and its advance states
  # the payment it documents, which is the order's value only when it paid the whole of it.
  defp shows_order_value?(%{ksef_invoice_kind: :advance, sales_invoice_items: items}) when is_list(items),
    do: not Enum.any?(items, &(&1.stated_net_value || &1.stated_vat_value || &1.stated_gross_value))

  defp shows_order_value?(_sales_invoice), do: false

  attr :sales_invoice, :map, required: true
  attr :foreign?, :boolean, required: true

  # What the buyer pays after the charges and deductions listed with the items.
  defp amount_due(assigns) do
    ~H"""
    <div
      :if={settlement_entries(@sales_invoice) != []}
      class="flex items-center justify-between font-bold"
    >
      <span class="font-normal">
        {amount_due_label(@sales_invoice.amount_due, @foreign?)}
      </span>
      <span class="text-sm/tight">{Money.abs(@sales_invoice.amount_due)}</span>
    </div>
    """
  end

  # A document assembled before saving (the creator's preview) has no settlement loaded.
  defp settlement_entries(%{settlement_entries: entries}) when is_list(entries), do: entries
  defp settlement_entries(_invoice), do: []

  defp settlement_label(:charge, false), do: "Obciążenie"
  defp settlement_label(:deduction, false), do: "Odliczenie"
  defp settlement_label(:charge, true), do: "Obciążenie / Charge"
  defp settlement_label(:deduction, true), do: "Odliczenie / Deduction"

  defp amount_due_label(amount_due, foreign?) do
    case {Money.negative?(amount_due), foreign?} do
      {false, false} -> "Razem do zapłaty:"
      {true, false} -> "Nadpłata do rozliczenia:"
      {false, true} -> "Razem do zapłaty / Total:"
      {true, true} -> "Nadpłata do rozliczenia / Overpayment to settle:"
    end
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true
  attr :reference_invoice, :map, required: true

  defp correction_summary(assigns) do
    invoice = assigns.sales_invoice
    reference = assigns.reference_invoice

    {before_net, before_margin} = net_and_margin(reference, assigns.show_vat)
    before_vat = reference.vat_value

    {after_net, after_margin} = net_and_margin(invoice, assigns.show_vat)
    after_vat = invoice.vat_value

    delta_net = Decimal.sub(after_net, before_net)
    delta_vat = Decimal.sub(after_vat, before_vat)

    assigns =
      assigns
      |> assign(:margin?, MarginScheme.whole?(invoice) and not assigns.show_vat)
      |> assign(:before_currency, reference.currency)
      |> assign(:after_currency, invoice.currency)
      |> assign(:before_net, before_net)
      |> assign(:before_vat, before_vat)
      |> assign(:after_net, after_net)
      |> assign(:after_vat, after_vat)
      |> assign(:delta_net, delta_net)
      |> assign(:delta_vat, delta_vat)
      |> assign(:margin_line?, not is_nil(before_margin || after_margin))
      |> assign(:before_margin, before_margin || Decimal.new(0))
      |> assign(:after_margin, after_margin || Decimal.new(0))

    ~H"""
    <div class="pdf-keep-together rounded-md bg-grey-200/30 px-4 py-2 text-[10px]/[14px]">
      <table class="w-full">
        <thead class="text-[8px] text-grey-600">
          <%= if @sales_invoice.invoice_type == :poland do %>
            <tr class="*:pb-2.5">
              <th class="text-left uppercase">Podsumowanie</th>
              <th class="px-2 text-right">Przed korektą</th>
              <th class="px-2 text-right">Po korekcie</th>
              <th class="pl-2 text-right">Różnica</th>
            </tr>
          <% else %>
            <tr>
              <th class="text-left uppercase">Podsumowanie</th>
              <th class="px-2 text-right">Przed korektą</th>
              <th class="px-2 text-right">Po korekcie</th>
              <th class="pl-2 text-right">Różnica</th>
            </tr>
            <tr class="*:pb-2.5">
              <th class="text-left uppercase">Summary</th>
              <th class="px-2 text-right">Before correction</th>
              <th class="px-2 text-right">After correction</th>
              <th class="pl-2 text-right">Difference</th>
            </tr>
          <% end %>
        </thead>
        <tbody>
          <%= if @sales_invoice.invoice_type == :poland do %>
            <tr :if={not @margin?}>
              <td class="py-0.5 text-[8px]">
                Wartość{if @show_vat, do: " netto"}:
              </td>
              <td class="px-2 py-0.5 text-right text-grey-600 line-through">
                {Money.new(@before_currency, @before_net)}
              </td>
              <td class="px-2 py-0.5 text-right">{Money.new(@after_currency, @after_net)}</td>
              <td class="py-0.5 pl-2 text-right font-medium">
                {signed_money_difference(
                  @before_currency,
                  @before_net,
                  @after_currency,
                  @after_net
                )}
              </td>
            </tr>
            <%= if @show_vat or @margin? do %>
              <tr :if={not @margin?}>
                <td class="py-0.5 text-[8px]">
                  Całkowita wartość VAT:
                </td>

                <td class="px-2 py-0.5 text-right text-grey-600 line-through">
                  {Money.new(@before_currency, @before_vat)}
                </td>
                <td class="px-2 py-0.5 text-right">{Money.new(@after_currency, @after_vat)}</td>
                <td class="py-0.5 pl-2 text-right font-medium">
                  {signed_money_difference(
                    @before_currency,
                    @before_vat,
                    @after_currency,
                    @after_vat
                  )}
                </td>
              </tr>

              <tr :if={@margin_line?}>
                <td class="py-0.5 text-[8px]">
                  Sprzedaż w procedurze marży:
                </td>
                <td class="px-2 py-0.5 text-right text-grey-600 line-through">
                  {Money.new(@before_currency, @before_margin)}
                </td>
                <td class="px-2 py-0.5 text-right">{Money.new(@after_currency, @after_margin)}</td>
                <td class="py-0.5 pl-2 text-right font-medium">
                  {signed_money_difference(
                    @before_currency,
                    @before_margin,
                    @after_currency,
                    @after_margin
                  )}
                </td>
              </tr>

              <tr class="text-sm/[20px] font-bold">
                <td class="pt-0.5 text-[8px] font-normal">
                  Razem do zapłaty:
                </td>
                <td class="px-2 pt-0.5 text-right text-grey-600 line-through">
                  {@reference_invoice.amount}
                </td>
                <td class="px-2 pt-0.5 text-right">{@sales_invoice.amount}</td>
                <td class="pt-0.5 pl-2 text-right">
                  {signed_money_difference(@reference_invoice.amount, @sales_invoice.amount)}
                </td>
              </tr>
            <% end %>
          <% end %>
          <%= if @sales_invoice.invoice_type == :foreign do %>
            <tr :if={not @margin?}>
              <td class="py-0.5 text-[8px]">
                Wartość całkowita VAT / Total VAT:
              </td>
              <td class="py-0.5 pl-2 text-right" colspan="3">
                nie dotyczy / not applicable
              </td>
            </tr>

            <tr class="text-sm/[20px] font-bold">
              <td class="pt-0.5 text-[8px] font-normal">
                Razem do zapłaty / Total:
              </td>
              <td class="px-2 pt-0.5 text-right text-grey-600 line-through">
                {@reference_invoice.amount}
              </td>
              <td class="px-2 pt-0.5 text-right">{@sales_invoice.amount}</td>
              <td class="pt-0.5 pl-2 text-right">
                {signed_money_difference(@reference_invoice.amount, @sales_invoice.amount)}
              </td>
            </tr>
          <% end %>
        </tbody>
      </table>
    </div>
    """
  end

  defp signed_money(currency, value) do
    money = Money.new(currency, value)

    if Decimal.positive?(value) do
      "+#{money}"
    else
      to_string(money)
    end
  end

  defp signed_money_difference(currency, before, currency, corrected),
    do: signed_money(currency, Decimal.sub(corrected, before))

  defp signed_money_difference(_before_currency, _before, _after_currency, _after), do: "—"

  defp signed_money_difference(%Money{currency: currency, amount: before}, %Money{currency: currency, amount: corrected}),
    do: signed_money(currency, Decimal.sub(corrected, before))

  defp signed_money_difference(%Money{}, %Money{}), do: "—"

  attr :sales_invoice, :map, required: true

  # What the seller's account states besides its number. The spans follow the number on its
  # line without whitespace between them.
  defp account_details(assigns) do
    ~H"""
    <span :if={@sales_invoice.seller_account_swift not in [nil, ""]}> | SWIFT: {@sales_invoice.seller_account_swift}</span><span :if={
      @sales_invoice.seller_account_bank_name not in [nil, ""]
    }> | {if @sales_invoice.invoice_type == :foreign, do: "Bank", else: "bank"}: {@sales_invoice.seller_account_bank_name}</span><span :if={
      @sales_invoice.seller_account_description not in [nil, ""]
    }> | {if @sales_invoice.invoice_type == :foreign, do: "Opis / Description", else: "opis"}: {@sales_invoice.seller_account_description}</span>
    """
  end

  attr :sales_invoice, :map, required: true

  defp payment_details(assigns) do
    ~H"""
    <h2 class="mb-2 text-[8px] font-bold text-grey-700/70 uppercase">
      {case @sales_invoice.invoice_type do
        :poland -> "Płatność"
        :foreign -> "Płatność / Payment"
      end}
    </h2>
    <div class="pdf-keep-together flex w-fit flex-col gap-1 text-[10px]/[14px]">
      <%!-- An imported invoice may state no payment method; KSeF does not require one. --%>
      <%= if @sales_invoice.invoice_type == :poland do %>
        <div :if={@sales_invoice.payment_description || @sales_invoice.payment_method}>
          Metoda płatności: {@sales_invoice.payment_description ||
            case @sales_invoice.payment_method do
              :cash -> "Gotówka"
              :card -> "Karta"
              :voucher -> "Bon"
              :check -> "Czek"
              :credit -> "Kredyt"
              :transfer -> "Przelew"
              :mobile -> "Mobilna"
            end}<span :if={@sales_invoice.seller_account_number not in [nil, ""]}> | nr konta: {@sales_invoice.seller_account_number}</span><.account_details sales_invoice={
            @sales_invoice
          } />
        </div>
        <div :if={
          is_nil(@sales_invoice.payment_description || @sales_invoice.payment_method) and
            @sales_invoice.seller_account_number not in [nil, ""]
        }>
          Nr konta: {@sales_invoice.seller_account_number}<.account_details sales_invoice={
            @sales_invoice
          } />
        </div>
      <% end %>
      <%= if @sales_invoice.invoice_type == :foreign do %>
        <div :if={@sales_invoice.payment_description || @sales_invoice.payment_method}>
          Metoda płatności / Payment method: {@sales_invoice.payment_description ||
            case @sales_invoice.payment_method do
              :cash -> "Cash"
              :card -> "Card"
              :voucher -> "Voucher"
              :check -> "Check"
              :credit -> "Credit"
              :transfer -> "Transfer"
              :mobile -> "Mobile"
            end}
        </div>
        <div :if={@sales_invoice.seller_account_number not in [nil, ""]}>
          Nr konta / Bank account number: {@sales_invoice.seller_account_number}<.account_details sales_invoice={
            @sales_invoice
          } />
        </div>
      <% end %>
      <div :if={SalesInvoice.states_payment?(@sales_invoice)}>
        {case @sales_invoice.invoice_type do
          :poland -> "Zapłacono:"
          :foreign -> "Zapłacono / Paid:"
        end}

        <span class="font-bold">
          {@sales_invoice.payment_date |> Calendar.strftime("%d.%m.%Y")}
        </span>
      </div>
      <div :if={payment_term?(@sales_invoice)}>
        {case @sales_invoice.invoice_type do
          :poland -> "Termin płatności:"
          :foreign -> "Termin płatności / Payment deadline:"
        end}

        <span class="font-bold">
          {@sales_invoice.due_date |> Calendar.strftime("%d.%m.%Y")}
        </span>
      </div>
      <div class="font-bold">
        <%= if @sales_invoice.is_reverse_charge do %>
          <div>Odwrotne obciążenie / Reverse charge</div>
        <% end %>
        <%= if @sales_invoice.is_cash_account do %>
          <div>Metoda kasowa</div>
        <% end %>
        <div :if={Map.get(@sales_invoice, :margin_scheme)}>
          {margin_scheme_text(@sales_invoice)}
        </div>
        <%= if @sales_invoice.split_payment do %>
          <div>
            {case @sales_invoice.invoice_type do
              :poland -> "mechanizm podzielonej płatności"
              :foreign -> "mechanizm podzielonej płatności / split payment"
            end}
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp margin_scheme_text(%{margin_scheme: scheme, invoice_type: type}) do
    {polish, english} = MarginScheme.document_text(scheme)
    if type == :foreign, do: "#{polish} / #{english}", else: polish
  end

  attr :footer_logo_data_uri, :string, default: nil
  attr :invoice_type, :atom, required: true
  attr :pro_forma?, :boolean, default: false
  attr :page_counter, :boolean, default: false
  attr :firmowid_branding, :boolean, required: true

  defp footer(assigns) do
    ~H"""
    <div class="flex items-end justify-start text-[8px]">
      <div class="flex items-end gap-0.5">
        <%= if @firmowid_branding do %>
          <%= if @footer_logo_data_uri do %>
            <img src={@footer_logo_data_uri} class="size-10" />
          <% else %>
            <img src="/images/invoice_firmowid_logo.png" class="size-10" />
          <% end %>
        <% end %>
        <p>
          <span :if={@page_counter} class="mb-0.5 block font-semibold">
            {case @invoice_type do
              :poland -> "Strona"
              :foreign -> "Page"
            end}
            <span class="pageNumber"></span>
            <span class="text-grey-400">/</span>
            <span class="totalPages text-grey-400"></span>
          </span>
          <%= if @firmowid_branding do %>
            {case {@invoice_type, @pro_forma?} do
              {:poland, false} -> "Faktura wygenerowana za pomocą"
              {:poland, true} -> "Dokument wygenerowany za pomocą"
              {:foreign, false} -> "Invoice from"
              {:foreign, true} -> "Document from"
            end}
            <.link
              kind="unstyled"
              external="https://firmowid.pl"
              target="_blank"
              rel="noreferrer noopener"
              class="font-black"
            >
              Firmowid.pl
            </.link>
          <% end %>
        </p>
      </div>
    </div>
    """
  end

  attr :sales_invoice, :map, required: true

  defp qrcode(assigns) do
    assigns = assign(assigns, :qrcode, ksef_qrcode_data_uri(assigns.sales_invoice))

    ~H"""
    <div :if={@qrcode} class="flex w-26 flex-col items-start justify-center">
      <p class="px-1 text-[8px] font-medium text-grey-600">
        <%= case @sales_invoice.invoice_type do %>
          <% :poland -> %>
            Sprawdź w KSeF
          <% :foreign -> %>
            Sprawdź w KSeF<br />View in KSeF
        <% end %>
      </p>
      <img src={"data:image/png; base64, #{@qrcode}"} alt="KSeF QR code" width="104" height="104" />
      <p class="max-w-26 text-center text-[8px]">{@sales_invoice.ksef_number}</p>
    </div>
    """
  end

  defp ksef_qrcode_data_uri(%{ksef_number: nil}), do: nil

  # A numbered invoice whose submission predates checksum storage has no verifiable URL.
  defp ksef_qrcode_data_uri(%{ksef_invoice_checksum: nil}), do: nil

  defp ksef_qrcode_data_uri(sales_invoice), do: sales_invoice |> Ksef.invoice_url!() |> qrcode_png()

  defp qrcode_png(url), do: url |> EQRCode.encode() |> EQRCode.png(width: 104) |> Base.encode64()

  # Before KSeF numbers an invoice issued in offline24 mode, it carries two codes under the labels
  # KSeF prescribes: the invoice link (OFFLINE) and the issuer link (CERTYFIKAT).
  attr :sales_invoice, :map, required: true

  defp offline_qrcodes(assigns) do
    codes = Ksef.offline_codes(assigns.sales_invoice)

    assigns =
      assign(
        assigns,
        :codes,
        Enum.reject(
          [{codes.invoice, "OFFLINE"}, {codes.certificate, "CERTYFIKAT"}],
          &is_nil(elem(&1, 0))
        )
      )

    ~H"""
    <div class="flex items-end gap-2">
      <div :for={{url, label} <- @codes} class="flex w-26 flex-col items-start justify-center">
        <p class="px-1 text-[8px] font-medium text-grey-600">
          <%= case @sales_invoice.invoice_type do %>
            <% :poland -> %>
              Sprawdź w KSeF
            <% :foreign -> %>
              Sprawdź w KSeF<br />View in KSeF
          <% end %>
        </p>
        <img
          src={"data:image/png; base64, #{qrcode_png(url)}"}
          alt={"KSeF QR code #{label}"}
          width="104"
          height="104"
        />
        <p class="w-full text-center text-[8px] font-bold">{label}</p>
      </div>
    </div>
    """
  end

  attr :sales_invoice, :map, required: true

  defp ksef_codes(assigns) do
    ~H"""
    <.qrcode :if={@sales_invoice.ksef_number} sales_invoice={@sales_invoice} />
    <.offline_qrcodes :if={offline_codes?(@sales_invoice)} sales_invoice={@sales_invoice} />
    """
  end

  # The document's labels are fixed Polish or bilingual text, not the interface language.
  defp personal_id_label(sales_invoice) do
    case {CountryCodes.personal_id_name(sales_invoice.buyer_country), sales_invoice.invoice_type} do
      {nil, :foreign} -> "Nr identyfikacyjny / ID number"
      {nil, _poland} -> "Nr identyfikacyjny"
      {name, _invoice_type} -> name
    end
  end

  defp ksef_codes?(sales_invoice), do: not is_nil(sales_invoice.ksef_number) or offline_codes?(sales_invoice)

  # The document of a pro forma (`Firmowid.Invoicing.ProFormaInvoice.Document`).
  defp pro_forma?(%{ksef_invoice_kind: kind}), do: kind == :pro_forma

  defp offline_codes?(%{ksef_number: nil} = sales_invoice), do: is_binary(Map.get(sales_invoice, :ksef_offline_xml))

  defp offline_codes?(_sales_invoice), do: false

  attr :sales_invoice, :map, required: true
  attr :footer_logo_data_uri, :string, default: nil
  attr :firmowid_branding, :boolean, required: true

  def sales_invoice_print_footer(assigns) do
    ~H"""
    <div class="absolute inset-x-0 bottom-8 flex items-end justify-between px-8 text-[8px]">
      <.footer
        footer_logo_data_uri={@footer_logo_data_uri}
        invoice_type={@sales_invoice.invoice_type}
        pro_forma?={pro_forma?(@sales_invoice)}
        page_counter={true}
        firmowid_branding={@firmowid_branding}
      />
      <.ksef_codes :if={ksef_codes?(@sales_invoice)} sales_invoice={@sales_invoice} />
    </div>
    """
  end

  attr :sales_invoice, :map, required: true
  attr :show_vat, :boolean, default: true
  attr :logo_data_uri, :string, default: nil
  attr :logo_url, :string, default: nil
  attr :footer_logo_data_uri, :string, default: nil
  attr :reference_invoice, :map, default: nil
  attr :body_chrome, :boolean, default: true
  attr :class, :any, default: nil
  attr :include_internal_note_page, :boolean, default: false

  attr :firmowid_branding, :boolean,
    required: true,
    doc: "Whether the footer carries Firmowid's logo and link, see `Firmowid.Invoicing.firmowid_branding?/1`."

  @doc """
  Renders an invoice or correction as an A4 document, optionally followed by its internal note.

  A correction prints the differences it states against the loaded `reference_invoice`; one
  imported without a single invoice to correct, because none was ever issued in KSeF or it
  corrects several, prints them alone. Such a correction needs `:given_correction_shares` loaded,
  because a collective one has no payment term. All invoices require their items and monetary
  calculations. A foreign-currency invoice shows the exchange rates of its lines; only a draft
  saved while NBP was unreachable has none.
  """
  @spec sales_invoice(map()) :: Phoenix.LiveView.Rendered.t()
  def sales_invoice(assigns) do
    if SalesInvoice.correction?(assigns.sales_invoice) and
         not states_differences?(assigns.sales_invoice) and
         is_nil(assigns.reference_invoice) do
      raise ArgumentError,
            "reference_invoice is required when rendering a correction invoice"
    end

    assigns = Map.put(assigns, :show_vat, shows_vat?(assigns))

    ~H"""
    <Print.a4_page>
      <.invoice_header
        :if={@body_chrome}
        sales_invoice={@sales_invoice}
        show_vat={@show_vat}
        logo_data_uri={@logo_data_uri}
        logo_url={@logo_url}
      />
      <.invoice_header_details :if={not @body_chrome} sales_invoice={@sales_invoice} />
      <hr class="my-6 border-grey-200" />
      <.seller_buyer_section
        sales_invoice={@sales_invoice}
        reference_invoice={@reference_invoice}
      />
      <.third_parties_section
        :if={third_parties(@sales_invoice) != []}
        parties={third_parties(@sales_invoice)}
        foreign?={@sales_invoice.invoice_type == :foreign}
      />
      <hr class="my-6 border-grey-200" />
      <%= if states_differences?(@sales_invoice) do %>
        <.items_table sales_invoice={@sales_invoice} show_vat={@show_vat} />
        <.summary sales_invoice={@sales_invoice} show_vat={@show_vat} />
      <% else %>
        <%= if SalesInvoice.correction?(@sales_invoice) do %>
          <% items_changed? =
            correction_items_table_changed?(@sales_invoice, @reference_invoice, @show_vat) %>
          <%= if items_changed? do %>
            <.correction_items_table
              sales_invoice={@sales_invoice}
              show_vat={@show_vat}
              reference_invoice={@reference_invoice}
            />
          <% end %>
          <.correction_summary
            sales_invoice={@sales_invoice}
            show_vat={@show_vat}
            reference_invoice={@reference_invoice}
          />
        <% else %>
          <.items_table sales_invoice={@sales_invoice} show_vat={@show_vat} />
          <.summary sales_invoice={@sales_invoice} show_vat={@show_vat} />
        <% end %>
      <% end %>

      <hr class="my-6 border-grey-200" />
      <%!-- The rate converts the amounts for tax, which a pro forma does not affect. --%>
      <%= if @sales_invoice.currency != "PLN" and not pro_forma?(@sales_invoice) do %>
        <div class="pdf-keep-together mb-3">
          <h2 class="mb-2 text-[8px] font-bold text-grey-700/70 uppercase">
            {case @sales_invoice.invoice_type do
              :poland -> "Przewalutowanie"
              :foreign -> "Przewalutowanie / Currency conversion"
            end}
          </h2>
          <.currency_rates sales_invoice={@sales_invoice} />
        </div>
      <% end %>
      <%= if InvoiceRenderer.has_exempt_items?(@sales_invoice) do %>
        <div class="pdf-keep-together mb-3">
          <h3 class="mb-2 text-[8px] font-bold text-grey-700/70 uppercase">Zwolnienie z VAT</h3>
          <div class="text-[10px]/[14px]">
            Podstawa zwolnienia z VAT:
            <span class="font-bold">
              {InvoiceRenderer.exemption_basis_label(
                Map.get(@sales_invoice, :vat_exemption_type) || :art_113,
                @sales_invoice
              )}
            </span>
          </div>
        </div>
      <% end %>
      <.payment_details :if={payment_details?(@sales_invoice)} sales_invoice={@sales_invoice} />
      <div :if={pro_forma?(@sales_invoice)} class="pdf-keep-together mt-4 text-[10px]/[14px]">
        {case @sales_invoice.invoice_type do
          :poland ->
            "Dokument nie jest fakturą w rozumieniu ustawy o VAT."

          :foreign ->
            "Dokument nie jest fakturą w rozumieniu ustawy o VAT. / This document is not a VAT invoice."
        end}
      </div>
      <%= if @sales_invoice.invoice_note && @sales_invoice.invoice_note != "" do %>
        <div class="pdf-keep-together mt-4 text-[10px]/[14px]">
          <h3 class="mb-2 text-[8px] font-bold text-grey-700/70 uppercase">Uwagi / Notes</h3>
          <div class="wrap-anywhere whitespace-pre-line">{@sales_invoice.invoice_note}</div>
        </div>
      <% end %>

      <%!-- The codes take their own space, so a document of any length ends above them. --%>
      <div
        :if={@body_chrome && (@firmowid_branding || ksef_codes?(@sales_invoice))}
        class="mt-auto flex items-end justify-between pt-4"
      >
        <.footer
          :if={@firmowid_branding}
          footer_logo_data_uri={@footer_logo_data_uri}
          invoice_type={@sales_invoice.invoice_type}
          pro_forma?={pro_forma?(@sales_invoice)}
          firmowid_branding
        />
        <div :if={ksef_codes?(@sales_invoice)} class="ml-auto">
          <.ksef_codes sales_invoice={@sales_invoice} />
        </div>
      </div>
    </Print.a4_page>

    <Print.internal_note_page
      :if={@include_internal_note_page && @sales_invoice.internal_note not in [nil, ""]}
      internal_note={@sales_invoice.internal_note}
      footer_logo_data_uri={@footer_logo_data_uri}
      firmowid_branding={@firmowid_branding}
    />
    """
  end

  # No single invoice in Firmowid holds the state before a correction linked to none: one of an
  # invoice issued outside KSeF, or a collective one. It prints only the differences it states.
  defp states_differences?(%{corrected_invoice_id: nil} = invoice), do: SalesInvoice.correction?(invoice)

  defp states_differences?(_invoice), do: false

  # A correction stating a negative difference asks for no payment.
  defp states_reduction?(invoice), do: states_differences?(invoice) and Money.negative?(invoice.amount)

  # A collective correction leaves the terms of its invoices as they are. The import gives a
  # document that states no payment term its issue date as one, so the date alone does not tell.
  defp payment_term?(invoice) do
    not SalesInvoice.states_payment?(invoice) and not states_reduction?(invoice) and
      (not states_differences?(invoice) or SalesInvoice.standalone_correction?(invoice))
  end

  # A correction without a payment term may state nothing else about the payment.
  defp payment_details?(invoice) do
    SalesInvoice.states_payment?(invoice) or payment_term?(invoice) or
      invoice.seller_account_number not in [nil, ""] or
      Enum.any?([
        invoice.payment_description,
        invoice.payment_method,
        invoice.is_reverse_charge,
        invoice.is_cash_account,
        invoice.split_payment,
        Map.get(invoice, :margin_scheme)
      ])
  end

  # A document prints the VAT its items state, and a correction also the VAT the corrected
  # invoice stated: a seller outside VAT that issued an invoice with a rate carrying VAT still
  # shows it. Rates that state no VAT (exempt and not subject) are not such a statement.
  # A document wholly under the margin scheme must not state it (art. 106e ust. 2 and 3 of the VAT
  # Act). Outside these cases the caller decides.
  defp shows_vat?(assigns) do
    reference = Map.get(assigns, :reference_invoice)

    (assigns.show_vat and not MarginScheme.whole?(assigns.sales_invoice)) or
      states_vat?(assigns.sales_invoice) or states_vat?(reference)
  end

  defp states_vat?(%{sales_invoice_items: items}) when is_list(items) do
    Enum.any?(items, &(&1.vat_rate not in [nil, "zw", "np I", "np II"]))
  end

  defp states_vat?(_invoice), do: false

  defp correction_items_table_changed?(
         %{sales_invoice_items: current_items, invoice_type: invoice_type},
         %{sales_invoice_items: reference_items},
         show_vat
       ) do
    compare_vat? = invoice_type == :poland and show_vat

    length(current_items) != length(reference_items) or
      current_items
      |> Enum.zip(reference_items)
      |> Enum.any?(fn {curr, ref} -> correction_item_changed?(curr, ref, compare_vat?) end)
  end

  defp correction_item_changed?(current, reference, compare_vat?) do
    current.name != reference.name or
      current.unit != reference.unit or
      (compare_vat? and vat_changed?(current, reference)) or
      not Decimal.eq?(current.quantity, reference.quantity) or
      not Decimal.eq?(current.unit_price, reference.unit_price) or
      not Decimal.eq?(current.discount || Decimal.new(0), reference.discount || Decimal.new(0))
  end

  # An imported correction may change the VAT its line states, so its gross value, at the same rate.
  defp vat_changed?(current, reference) do
    current.vat_rate != reference.vat_rate or
      not Decimal.eq?(printed(current.gross_value), printed(reference.gross_value))
  end

  # Rounded as `Money` prints it, so that two rows are never listed for the same amount.
  defp printed(amount), do: Decimal.round(amount, 2, :half_even)

  defp correction_table_rows(current_items, reference_items, compare_vat?) do
    reference_items_by_index = List.to_tuple(reference_items)

    rows =
      current_items
      |> Enum.with_index()
      |> Enum.flat_map(fn {curr, offset} ->
        index = offset + 1

        reference =
          if offset < tuple_size(reference_items_by_index),
            do: elem(reference_items_by_index, offset)

        case reference do
          nil ->
            [{curr, index, false}]

          ref ->
            if correction_item_changed?(curr, ref, compare_vat?) do
              [{ref, index, true}, {curr, index, false}]
            else
              [{curr, index, false}]
            end
        end
      end)

    removed_from = length(current_items)

    removed =
      reference_items
      |> Enum.drop(removed_from)
      |> Enum.with_index(removed_from + 1)
      |> Enum.map(fn {item, index} -> {item, index, true} end)

    rows ++ removed
  end

  attr :sales_invoice, :map, required: true

  # The rates of the lines: one for the whole invoice, or each line's when the document states
  # different ones. A draft saved while NBP was unreachable has none yet.
  defp currency_rates(assigns) do
    items = assigns.sales_invoice.sales_invoice_items

    assigns =
      assign(assigns,
        rate: CurrencyRates.common_rate(items),
        positions: Enum.with_index(items, 1),
        rated?: Enum.all?(items, & &1.currency_rate)
      )

    ~H"""
    <div :if={@rated? and @rate}>
      <div class="text-[10px]/[14px]">
        Kurs {@sales_invoice.currency} / {@sales_invoice.currency} exchange rate: {format_currency_rate(
          @rate
        )}
      </div>
      <.currency_rate_source sales_invoice={@sales_invoice} />
    </div>
    <div :if={@rated? and is_nil(@rate)}>
      <div :for={{item, position} <- @positions} class="text-[10px]/[14px]">
        Kurs {@sales_invoice.currency}, poz. {position} / {@sales_invoice.currency} exchange rate, item {position}: {format_currency_rate(
          item.currency_rate
        )}
      </div>
      <.currency_rate_source sales_invoice={@sales_invoice} />
    </div>
    <div :if={not @rated?} class="text-[10px]/[14px]">
      {gettext("Could not fetch the NBP exchange rate. Please try again shortly.")}
    </div>
    """
  end

  attr :sales_invoice, :map, required: true

  defp currency_rate_source(%{sales_invoice: %{currency_rate_source: :nbp}} = assigns) do
    ~H"""
    <div class="mt-1 text-[8px]">
      Kurs waluty wg. tabeli kursów średnich nr {@sales_invoice.nbp_table} z dnia {@sales_invoice.nbp_table_date}
      <br />
      Exchange rate according to average exchange rate table No. {@sales_invoice.nbp_table} of {@sales_invoice.nbp_table_date}
    </div>
    """
  end

  defp currency_rate_source(%{sales_invoice: %{currency_rate_source: :document}} = assigns) do
    ~H"""
    <div class="mt-1 text-[8px]">
      Kurs waluty podany przez wystawcę na fakturze w KSeF <br />
      Exchange rate stated by the issuer on the invoice in KSeF
    </div>
    """
  end

  defp format_currency_rate(rate),
    do: Firmowid.Cldr.Number.to_string!(rate, format: "#0.0000## ¤¤", currency: "PLN", locale: "pl")
end
