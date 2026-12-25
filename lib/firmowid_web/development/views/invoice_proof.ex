defmodule FirmowidWeb.Development.Views.InvoiceProof do
  @moduledoc """
  Development-only, clickable prototype of the invoice proof: the switch in the company
  settings, the action on an invoice that makes a link, and the page an outsider without an
  account opens under that link.

  The documents are made up and nothing is stored or sent. The outsider's answer is really
  calculated with `Firmowid.Invoicing.LedgerSeal`; only the external time stamp is a mock.
  Like the other previews, its route exists only in the development environment.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Settings.Components.SettingsPage
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing.LedgerSeal
  alias FirmowidWeb.Invoicing.Components.InvoicePage

  # Dev-only route: verified routes would warn in environments without it.
  @path "/development/dowod-faktury"

  @screens [
    {"ustawienia", "Ustawienia",
     [{"wylaczone", "Wyłączone"}, {"pierwszy-dzien", "Pierwszy dzień"}, {"dziala", "Po miesiącu"}]},
    {"faktura", "Faktura", []},
    {"odbiorca", "Odbiorca", [{"bez-zmian", "Bez zmian"}, {"zmieniona", "Zmieniona"}, {"korekta", "Z korektą"}]}
  ]

  @sealed_on ~D[2026-11-03]

  @invoice %{
    seller: "Drukarnia Akapit sp. z o.o.",
    seller_nip: "1234567890",
    number: "FV/118/10/2026",
    issued_on: ~D[2026-10-30],
    item: "Druk plakatów A2, 300 szt.",
    net: "1 500,00 zł",
    vat: "345,00 zł",
    gross: "1 845,00 zł"
  }

  @altered_invoice %{@invoice | net: "2 500,00 zł", vat: "575,00 zł", gross: "3 075,00 zł"}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Dowód faktury: prototyp",
       path: @path,
       screens: @screens,
       sealed_on: @sealed_on,
       no_padding: true,
       hide_floating_assistant: true,
       link_created?: false
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {screen, _label, states} = List.keyfind(@screens, params["ekran"], 0, hd(@screens))
    state = params["stan"] || default_state(states)
    invoice = if state == "zmieniona", do: @altered_invoice, else: @invoice

    {:noreply,
     assign(socket,
       screen: screen,
       states: states,
       state: state,
       invoice: invoice,
       unchanged?: unchanged?(invoice),
       # The outsider has no account, so their page has no app navigation.
       focused: if(screen == "odbiorca", do: true)
     )}
  end

  @impl true
  def handle_event("set_sealing", %{"sealing" => %{"enabled" => enabled}}, socket) do
    state =
      case {enabled, socket.assigns.state} do
        {"true", "zatrzymane"} -> "dziala"
        {"true", _state} -> "pierwszy-dzien"
        {"false", "dziala"} -> "zatrzymane"
        {"false", _state} -> "wylaczone"
      end

    {:noreply, push_patch(socket, to: screen_path("ustawienia", state))}
  end

  def handle_event("create_link", _params, socket), do: {:noreply, assign(socket, link_created?: true)}

  def handle_event("turn_off_link", _params, socket), do: {:noreply, assign(socket, link_created?: false)}

  defp default_state([{state, _label} | _]), do: state
  defp default_state([]), do: nil

  # What the outsider's page asks the module: is this very document among those sealed on the
  # day, and does that day still lead to the seal stamped outside.
  defp unchanged?(invoice) do
    first_day = entries([@invoice, "Inna faktura 1", "Inna faktura 2"])
    second_day = entries(["Inna faktura 3"])

    links = [
      {@sealed_on, LedgerSeal.day_root(first_day)},
      {Date.add(@sealed_on, 1), LedgerSeal.day_root(second_day)}
    ]

    stamped =
      Enum.reduce(links, nil, fn {date, root}, previous ->
        {:ok, seal} = LedgerSeal.seal(previous, date, root)
        seal
      end)

    LedgerSeal.includes?(document(invoice), first_day, LedgerSeal.day_root(first_day)) and
      LedgerSeal.extends?(nil, links, stamped)
  end

  defp entries(documents) do
    {:ok, entries} =
      documents
      |> Enum.map(&Base.encode16(:crypto.hash(:sha256, document(&1))))
      |> LedgerSeal.day_entries()

    entries
  end

  defp document(document), do: inspect(document)

  defp screen_path(screen, state \\ nil),
    do: @path <> "?" <> URI.encode_query(if(state, do: [ekran: screen, stan: state], else: [ekran: screen]))

  @impl true
  def render(assigns) do
    ~H"""
    <nav
      id="prototype-bar"
      aria-label="Prototyp"
      class="flex flex-wrap items-center gap-x-4 gap-y-2 border-be border-dashed border-grey-300 bg-white px-4 py-2 lg:px-8"
    >
      <.segment_bar id="prototype-screens" label="Ekran prototypu">
        <:segment
          :for={{screen, label, _states} <- @screens}
          patch={screen_path(screen, screen == "ustawienia" && "dziala")}
          active={screen == @screen}
        >
          {label}
        </:segment>
      </.segment_bar>
      <.segment_bar :if={@states != []} id={"prototype-states-#{@screen}"} label="Stan ekranu">
        <:segment
          :for={{state, label} <- @states}
          patch={screen_path(@screen, state)}
          active={state == @state or (state == "wylaczone" and @state == "zatrzymane")}
        >
          {label}
        </:segment>
      </.segment_bar>
      <p class="text-xs role-secondary">Prototyp. Faktura i znacznik czasu są zmyślone.</p>
    </nav>
    <%= case @screen do %>
      <% "ustawienia" -> %>
        <.settings_screen state={@state} sealed_on={@sealed_on} />
      <% "faktura" -> %>
        <.invoice_screen
          invoice={@invoice}
          sealed_on={@sealed_on}
          link_created?={@link_created?}
          link={FirmowidWeb.Core.Endpoint.url() <> "/dowod/8Kq2vT4mXw"}
        />
      <% "odbiorca" -> %>
        <.outsider_screen
          invoice={@invoice}
          company={@current_org.display_name}
          sealed_on={@sealed_on}
          unchanged?={@unchanged?}
          corrected?={@state == "korekta"}
        />
    <% end %>
    """
  end

  attr :state, :string, required: true
  attr :sealed_on, Date, required: true

  # The "Invoices" card of the company settings with one switch more.
  defp settings_screen(assigns) do
    assigns =
      assigns
      |> assign(:on?, assigns.state in ["pierwszy-dzien", "dziala"])
      |> then(&assign(&1, :sealing, to_form(%{"enabled" => &1.on?}, as: :sealing)[:enabled]))
      |> assign(:branding, to_form(%{"on" => false}, as: :branding)[:on])
      |> assign(:reminders, to_form(%{"on" => true}, as: :reminders)[:on])

    ~H"""
    <div class="p-4 sm:px-6 lg:px-8">
      <.settings_page title="Dane firmy">
        <section class="flex flex-col gap-5 rounded-md bg-white p-5">
          <h2 class="role-tile-title">Faktury</h2>
          <form id="proof-branding-form" class="flex flex-col gap-2">
            <.switch
              field={@branding}
              label="Ukryj logo Firmowida i link na fakturach"
              color="teal"
            />
            <p class="text-sm role-secondary">
              Z faktur zniknie stopka „Faktura wygenerowana z Firmowid.pl”.
            </p>
          </form>
          <form id="proof-reminders-form" class="flex flex-col gap-2">
            <.switch
              field={@reminders}
              label="Przypomnienia o płatności dla klientów"
              color="teal"
            />
            <p class="text-sm role-secondary">
              Co 7 dni klient dostanie przypomnienie o fakturze po terminie.
            </p>
          </form>
          <form id="sealing-form" phx-change="set_sealing" class="flex flex-col gap-2">
            <.switch field={@sealing} label="Pieczętuj faktury codziennie" color="black" />
            <p class="max-w-prose text-sm role-secondary">
              Grantodawca, zarząd albo kontroler sprawdzi przez link, że faktura nie zmieniła się od danego dnia. Bez konta i bez wglądu w pozostałe faktury.
            </p>
            <p
              :if={@state != "wylaczone"}
              id="sealing-status"
              role="status"
              class="mbs-1 flex items-start gap-2 text-sm text-grey-900"
            >
              <%= case @state do %>
                <% "pierwszy-dzien" -> %>
                  <.figma_icon name="czasosledz" class="mbs-0.5 size-4 shrink-0 text-grey-600" />
                  <span>
                    <span class="font-medium">Pierwsza pieczęć dziś w nocy.</span>
                    Obejmie wszystkie faktury, które już tu są.
                  </span>
                <% "dziala" -> %>
                  <.figma_icon name="check" class="mbs-0.5 size-4 shrink-0 text-moss-700" />
                  <span>
                    <span class="font-medium">Faktury opieczętowane codziennie od {day(@sealed_on)}.</span>
                    Link dla osoby z zewnątrz utworzysz na stronie faktury, w menu „Więcej”.
                  </span>
                <% "zatrzymane" -> %>
                  <.figma_icon name="info" class="mbs-0.5 size-4 shrink-0 text-grey-600" />
                  <span>
                    <span class="font-medium">Nowych pieczęci nie będzie.</span>
                    Linki, które już wysłano, działają dalej.
                  </span>
              <% end %>
            </p>
          </form>
        </section>
      </.settings_page>
    </div>
    """
  end

  attr :invoice, :map, required: true
  attr :sealed_on, Date, required: true
  attr :link_created?, :boolean, required: true
  attr :link, :string, required: true

  defp invoice_screen(assigns) do
    ~H"""
    <div data-invoice-screen class="flex flex-col">
      <InvoicePage.band accent="rust" number={@invoice.number} title={@invoice.seller}>
        <:actions>
          <.menu
            id="invoice-actions"
            label="Więcej"
            panel_class="w-70"
            trigger_class="size-9 text-grey-900 [&>svg]:size-5"
          >
            <.menu_item
              description="Link dla grantodawcy lub kontrolera, bez logowania."
              phx-click={show_modal("proof-modal")}
            >
              Udostępnij z dowodem
            </.menu_item>
          </.menu>
        </:actions>
        <:summary>
          <InvoicePage.summary_item label="Zapłacono" first>
            <InvoicePage.summary_amount accent="rust" amount={@invoice.gross} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label="Termin płatności">
            <InvoicePage.summary_value value="13 listopada 2026" />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label="Status">
            <div>
              <InvoicePage.status_badge tone="success">Zapłacona</InvoicePage.status_badge>
            </div>
          </InvoicePage.summary_item>
        </:summary>
      </InvoicePage.band>
      <InvoicePage.columns>
        <:left>
          <InvoicePage.panel title="Szczegóły">
            <div class="flex flex-col">
              <InvoicePage.detail_row
                label="Sprzedawca"
                value={@invoice.seller}
                note={"NIP #{@invoice.seller_nip}"}
              />
              <InvoicePage.detail_row label="Numer faktury" value={@invoice.number} />
              <InvoicePage.detail_row label="Data wystawienia" value={day(@invoice.issued_on)} />
              <InvoicePage.detail_row
                label="Opieczętowana"
                value={day(@sealed_on)}
                note="od tego dnia bez zmian"
              />
            </div>
          </InvoicePage.panel>
        </:left>
        <:right>
          <InvoicePage.panel title="Opis wewnętrzny">
            <p class="text-sm text-grey-700">Plakaty na warsztaty, zadanie 2 z wniosku.</p>
          </InvoicePage.panel>
        </:right>
      </InvoicePage.columns>
    </div>

    <.modal id="proof-modal" size="large">
      <:header>
        <.modal_heading id="proof-modal" title="Udostępnij z dowodem">
          Kto ma ten link, zobaczy tę fakturę i potwierdzenie, że nie zmieniła się od {day(@sealed_on)}. Nie musi się logować i nie zobaczy innych faktur.
        </.modal_heading>
      </:header>
      <div :if={@link_created?} class="flex items-center gap-3">
        <input
          id="proof-link"
          type="text"
          readonly
          value={@link}
          aria-label="Link z dowodem"
          class="h-7.5 min-w-0 flex-1 rounded-sm border border-grey-200 bg-grey-50 px-3 py-0 text-sm text-grey-900"
        />
        <.button
          id="proof-copy"
          type="button"
          variant="tertiary"
          size="small"
          phx-hook="CopyToClipboard"
        >
          Kopiuj
        </.button>
      </div>
      <div :if={@link_created?} class="mbs-4 flex flex-wrap gap-x-6 gap-y-2">
        <.link kind="text" size="small" patch={screen_path("odbiorca")}>
          Zobacz, co widzi odbiorca
        </.link>
        <.button
          type="button"
          variant="link"
          size="small"
          class="h-auto! p-0! text-grey-700"
          phx-click="turn_off_link"
        >
          Wyłącz link
        </.button>
      </div>
      <.modal_footer :if={!@link_created?}>
        <.button
          type="button"
          variant="outline"
          size="small"
          phx-click={hide_modal("proof-modal")}
        >
          Zamknij
        </.button>
        <.button type="button" variant="special" size="small" phx-click="create_link">
          Utwórz link
        </.button>
      </.modal_footer>
    </.modal>
    """
  end

  attr :invoice, :map, required: true
  attr :company, :string, required: true
  attr :sealed_on, Date, required: true
  attr :unchanged?, :boolean, required: true
  attr :corrected?, :boolean, required: true

  defp outsider_screen(assigns) do
    ~H"""
    <div class="flex flex-1 flex-col bg-grey-100">
      <.navbar class="py-4">
        <.navbar_logo />
      </.navbar>
      <div class="mx-auto grid w-full max-w-6xl items-start gap-x-16 gap-y-10 px-4 py-8 md:px-8 md:py-14 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
        <div class="flex flex-col gap-8">
          <header class="flex flex-col gap-4">
            <span
              class={[
                "grid size-12 place-items-center rounded-full",
                if(@unchanged?,
                  do: "bg-moss-200 text-moss-700",
                  else: "bg-brick-200 text-brick-700"
                )
              ]}
              aria-hidden="true"
            >
              <.figma_icon
                name={if(@unchanged?, do: "check", else: "alert_triangle")}
                class="size-6"
              />
            </span>
            <h1 id="proof-verdict" class="page-title">
              <%= if @unchanged? do %>
                Ta faktura nie zmieniła się od {day(@sealed_on)}
              <% else %>
                Ta faktura różni się od tej z {day(@sealed_on)}
              <% end %>
            </h1>
            <p class="max-w-prose role-lead text-grey-700">
              <%= if @unchanged? do %>
                {@company} pokazuje Ci tę jedną fakturę. Porównaliśmy ją z zapisem z {short_day(
                  @sealed_on
                )}: to dokładnie ten sam dokument.
              <% else %>
                {@company} pokazuje Ci dokument, który nie zgadza się z zapisem z {short_day(
                  @sealed_on
                )}. Zapytaj firmę, co się zmieniło, zanim go przyjmiesz.
              <% end %>
            </p>
            <.alert :if={@corrected?} title="Do tej faktury jest korekta">
              Z 20 listopada 2026, kwota po korekcie to 1 230,00 zł. Poproś firmę o link także do niej.
            </.alert>
          </header>

          <dl class="flex flex-col rounded-md bg-white px-6 py-4">
            <.fact label="Wystawiona">{day(@invoice.issued_on)}</.fact>
            <.fact label={if(@unchanged?, do: "Bez zmian od", else: "Zapis z dnia")}>
              {day(@sealed_on)}, godz. 3:00
            </.fact>
            <.fact label="Datę potwierdza">
              Niezależny dostawca znaczników czasu, nie firma i nie Firmowid
            </.fact>
          </dl>

          <section class="flex max-w-prose flex-col gap-2">
            <h2 class="role-subsection">Czego nie wiemy</h2>
            <p class="role-body">
              <%= if @unchanged? do %>
                Czy zakup był zasadny, czy firma pokazała Ci wszystkie faktury i co działo się z tą fakturą przed {short_day(
                  @sealed_on
                )}.
              <% else %>
                Co się zmieniło i dlaczego. Przechowujemy ślad dokumentu, a nie jego kopię.
              <% end %>
            </p>
          </section>
        </div>

        <.invoice_sheet invoice={@invoice} company={@company} />
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  slot :inner_block, required: true

  defp fact(assigns) do
    ~H"""
    <div class="flex gap-4 border-be border-grey-100 py-2 last:border-be-0">
      <dt class="w-32 shrink-0 role-label">{@label}</dt>
      <dd class="min-w-0 flex-1 role-body text-grey-900">{render_slot(@inner_block)}</dd>
    </div>
    """
  end

  attr :invoice, :map, required: true
  attr :company, :string, required: true

  # Stands in for the preview of the real file.
  defp invoice_sheet(assigns) do
    ~H"""
    <article
      aria-label={"Faktura #{@invoice.number}"}
      class="flex flex-col gap-8 rounded-sm border border-grey-200 bg-white p-6 text-sm text-grey-900 md:p-10"
    >
      <header class="flex flex-wrap items-baseline justify-between gap-2">
        <h2 class="role-tile-title">Faktura {@invoice.number}</h2>
        <p class="role-secondary">{day(@invoice.issued_on)}</p>
      </header>
      <div class="grid gap-6 sm:grid-cols-2">
        <div>
          <p class="role-label">Sprzedawca</p>
          <p class="font-medium">{@invoice.seller}</p>
          <p>ul. Przykładowa 1, 00-001 Warszawa</p>
          <p>NIP {@invoice.seller_nip}</p>
        </div>
        <div>
          <p class="role-label">Nabywca</p>
          <p class="font-medium">{@company}</p>
          <p>ul. Wzorcowa 2, 00-002 Warszawa</p>
        </div>
      </div>
      <div class="flex flex-col">
        <div class="flex justify-between gap-4 border-be border-grey-200 py-2 role-table-header">
          <span>Pozycja</span><span>Netto</span>
        </div>
        <div class="flex justify-between gap-4 border-be border-grey-200 py-3">
          <span>{@invoice.item}</span><span class="whitespace-nowrap tabular-nums">{@invoice.net}</span>
        </div>
        <div class="flex justify-between gap-4 py-2 text-grey-600">
          <span>VAT 23%</span><span class="whitespace-nowrap tabular-nums">{@invoice.vat}</span>
        </div>
        <div class="flex items-baseline justify-between gap-4 pbs-2">
          <span class="font-medium">Razem</span>
          <span class="role-figure whitespace-nowrap">{@invoice.gross}</span>
        </div>
      </div>
    </article>
    """
  end

  @months ~w(stycznia lutego marca kwietnia maja czerwca lipca sierpnia września października listopada grudnia)

  defp day(date), do: "#{short_day(date)} #{date.year}"
  defp short_day(date), do: "#{date.day} #{Enum.at(@months, date.month - 1)}"
end
