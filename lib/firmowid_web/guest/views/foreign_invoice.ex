defmodule FirmowidWeb.Guest.Views.ForeignInvoice do
  @moduledoc """
  What to write on an invoice for a company abroad, for people without an account.

  Prototype: Polish only, so its texts are not in Gettext.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Inputs, only: [input: 1]
  import FirmowidWeb.Landing.Components.LegalPage, only: [legal_page: 1]

  alias Firmowid.Invoicing.ForeignService
  alias Firmowid.LocalDate

  @path "/faktura-dla-zagranicznej-firmy"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Faktura dla zagranicznej firmy · Firmowid",
       meta_description: "Stawka VAT, adnotacja i kurs NBP na fakturę dla firmy z zagranicy. Bez konta.",
       public_marketing?: true
     ), layout: false}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    today = Date.to_iso8601(LocalDate.today())

    values =
      Map.merge(
        %{
          "klient" => "ue",
          "vat_ue" => "",
          "wykonanie" => today,
          "wystawienie" => today,
          "kwota" => "",
          "waluta" => "EUR"
        },
        Map.take(params, ~w(klient vat_ue wykonanie wystawienie kwota waluta))
      )

    {:noreply, assign(socket, form: to_form(values), result: if(connected?(socket), do: result(values)))}
  end

  @impl true
  def handle_event("change", %{"klient" => _} = params, socket) do
    {:noreply, assign(socket, form: params |> Map.delete("_target") |> to_form(), result: nil)}
  end

  def handle_event("check", params, socket) do
    {:noreply, push_patch(socket, to: @path <> "?" <> URI.encode_query(Map.delete(params, "_target")))}
  end

  defp result(%{"kwota" => ""}), do: nil

  defp result(values) do
    with {amount, ""} <-
           values["kwota"]
           |> String.replace([" ", " "], "")
           |> String.replace(",", ".")
           |> Decimal.parse(),
         {:ok, done_on} <- Date.from_iso8601(values["wykonanie"]),
         {:ok, issued_on} <- Date.from_iso8601(values["wystawienie"]),
         number = if(values["klient"] == "ue", do: values["vat_ue"]),
         {:ok, answer} <-
           ForeignService.answer(number, done_on, issued_on, amount, values["waluta"]) do
      {:ok,
       Map.merge(answer, %{
         amount: amount,
         currency: values["waluta"],
         done_on: done_on,
         issued_on: issued_on
       })}
    else
      {:error, :vat_number} ->
        {:error, "To nie jest numer VAT-UE. Wpisz go z kodem kraju, na przykład DE999999999."}

      {:error, :rate} ->
        {:error, "NBP nie podał kursu. Sprawdź daty i spróbuj jeszcze raz."}

      _invalid ->
        {:error, "Sprawdź kwotę i daty."}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.legal_page class="overflow-x-clip">
      <div class="mx-auto w-[min(1080px,calc(100%-32px))] pt-24 pb-20 lg:pt-36">
        <h1 class="max-w-180 text-[34px] leading-[1.1] font-bold tracking-[-0.06rem] text-balance lg:text-[3.25rem]">
          Co wpisać na fakturze dla zagranicznej firmy
        </h1>
        <p class="mt-4 max-w-150 text-base/6.5 text-grey-700 lg:text-lg/7">
          Podaj numer klienta, daty i kwotę. Dostaniesz stawkę, adnotację i kurs NBP z właściwego dnia, a klienta sprawdzimy w VIES. Bez konta.
        </p>

        <div class="mt-10 grid gap-8 lg:mt-14 lg:grid-cols-[21rem_1fr] lg:gap-14">
          <.form
            for={@form}
            id="faktura"
            phx-change="change"
            phx-submit="check"
            class="flex flex-col gap-5 self-start"
          >
            <fieldset class="grid grid-cols-2 gap-1 rounded-sm bg-(--landing-beige) p-1">
              <legend class="sr-only">Skąd jest klient</legend>
              <label
                :for={{value, label} <- [{"ue", "Firma z UE"}, {"poza_ue", "Firma spoza UE"}]}
                class="cursor-pointer rounded-xs px-3 py-2 text-center text-sm font-medium text-grey-700 has-checked:bg-white has-checked:text-grey-900 has-checked:shadow-sm has-focus-visible:outline-2 has-focus-visible:outline-rust-600"
              >
                <input
                  type="radio"
                  name="klient"
                  value={value}
                  checked={@form[:klient].value == value}
                  class="sr-only"
                />
                {label}
              </label>
            </fieldset>
            <.input
              :if={@form[:klient].value == "ue"}
              field={@form[:vat_ue]}
              label="Numer VAT-UE klienta"
              placeholder="DE999999999"
              autocomplete="off"
              required
            />
            <.input field={@form[:wykonanie]} type="date" label="Data wykonania usługi" required />
            <.input field={@form[:wystawienie]} type="date" label="Data wystawienia faktury" required />
            <div class="grid grid-cols-[1fr_6rem] gap-3">
              <.input
                field={@form[:kwota]}
                label="Kwota netto"
                inputmode="decimal"
                placeholder="4 800"
                required
              />
              <.input
                field={@form[:waluta]}
                type="select"
                label="Waluta"
                options={~w(EUR USD GBP CHF SEK NOK DKK CZK)}
              />
            </div>
            <.button type="submit" variant="primary" accent="teal" phx-disable-with="Sprawdzam…">Sprawdź</.button>
            <p class="text-xs/5 text-grey-700">
              Niczego nie zapisujemy. Numer klienta wysyłamy tylko do VIES.
            </p>
          </.form>

          <section aria-live="polite" class="min-w-0">
            <.answer :if={match?({:ok, _}, @result)} answer={elem(@result, 1)} />
            <p :if={match?({:error, _}, @result)} role="alert" class="text-base text-brick-700">
              {elem(@result, 1)}
            </p>
            <p :if={is_nil(@result)} class="max-w-110 text-base/6.5 text-grey-700">
              Tu pojawi się gotowa treść do przepisania na fakturę, z terminem informacji podsumowującej VAT-UE.
            </p>
          </section>
        </div>
      </div>
    </.legal_page>
    """
  end

  attr :answer, :map, required: true

  defp answer(assigns) do
    ~H"""
    <div id="wynik" tabindex="-1" phx-mounted={Phoenix.LiveView.JS.focus()} class="outline-none">
      <.buyer answer={@answer} />
    </div>

    <h2 class="mt-8 text-xl font-semibold">
      {if @answer.vat_rate, do: "Wpisz na fakturze", else: "Kurs na fakturę"}
    </h2>
    <dl class="mt-3 border-t border-(--landing-line)">
      <.line
        :if={@answer.number && @answer.vat_rate}
        id="nabywca"
        label="VAT-UE nabywcy"
        value={@answer.country <> @answer.number}
      >
        W KSeF kod kraju i numer mają osobne pola.
      </.line>
      <.line :if={@answer.vat_rate} id="stawka" label="Stawka VAT" value={@answer.vat_rate}>
        Bez polskiego VAT. Netto i brutto to {number(@answer.amount)} {@answer.currency}.
      </.line>
      <.line :if={@answer.annotation} id="adnotacja" label="Adnotacja" value={@answer.annotation}>
        VAT rozlicza klient w swoim kraju.
      </.line>
      <.line
        :if={@answer.buyer == :outside_eu}
        id="adnotacja"
        label="Adnotacja"
        value="zależy od usługi"
        copy={false}
      >
        „Odwrotne obciążenie” wpisujesz, gdy podatek rozlicza klient w swoim kraju.
      </.line>
      <.line id="kurs" label="Kurs NBP" value={number(@answer.rate.rate, 4)}>
        Tabela {@answer.rate.table} z {date(@answer.rate.table_date)}, ostatni dzień roboczy przed {if Date.before?(
                                                                                                         @answer.issued_on,
                                                                                                         @answer.done_on
                                                                                                       ),
                                                                                                       do:
                                                                                                         "wystawieniem faktury",
                                                                                                       else:
                                                                                                         "wykonaniem usługi"}.
      </.line>
      <.line id="zlote" label="Wartość w złotych" value={number(@answer.in_pln)}>
        Do ewidencji VAT.
      </.line>
    </dl>

    <h2 class="mt-9 text-xl font-semibold">Po wystawieniu</h2>
    <ul class="mt-3 flex max-w-140 list-disc flex-col gap-2 pl-5 text-base/6.5 text-grey-700">
      <li>
        Fakturę wystaw w KSeF, a klientowi wyślij PDF. Zagraniczna firma nie pobierze jej z KSeF.
      </li>
      <li :if={@answer.ec_sales_list_due}>
        Informację podsumowującą VAT-UE złóż do <strong class="text-grey-900">{date(@answer.ec_sales_list_due)}</strong>. Przed pierwszą taką usługą zarejestruj się do VAT-UE.
      </li>
    </ul>

    <p class="mt-8 max-w-140 text-sm/6 text-grey-700">
      Dotyczy usług rozliczanych w kraju klienta (art. 28b ustawy o VAT), na przykład programowania, projektowania i marketingu. Usługi związane z nieruchomością i wstęp na wydarzenia mają inne zasady. To informacja ogólna, nie porada podatkowa.
    </p>

    <div class="mt-8 flex flex-col items-start gap-3 rounded-sm bg-(--landing-beige) p-6">
      <p class="max-w-120 text-base/6.5">
        Firmowid wpisuje to sam: sprawdza klienta w VIES, pobiera kurs i wysyła fakturę do KSeF. W planie Darmowym też.
      </p>
      <a href="/zarejestruj" class="font-semibold text-rust-600 underline underline-offset-4">Wystaw tę fakturę w Firmowidzie</a>
    </div>
    """
  end

  attr :answer, :map, required: true

  defp buyer(%{answer: %{buyer: :active}} = assigns) do
    ~H"""
    <p class="flex items-start gap-2.5 text-lg/7 font-medium">
      <Lucideicons.circle_check class="mt-0.5 size-6 shrink-0 text-teal-600" />
      <span>
        Numer {@answer.country}{@answer.number} jest aktywny w VIES<span :if={@answer.name}>: {@answer.name}</span>.
      </span>
    </p>
    """
  end

  defp buyer(%{answer: %{buyer: :inactive}} = assigns) do
    ~H"""
    <div role="alert" class="flex items-start gap-2.5 text-brick-700">
      <Lucideicons.circle_alert class="mt-0.5 size-6 shrink-0" />
      <div>
        <p class="text-lg/7 font-medium">Numeru {@answer.country}{@answer.number} nie ma w VIES.</p>
        <p class="mt-1 max-w-130 text-base/6.5">
          Poproś klienta o aktywny numer, zanim wystawisz fakturę bez VAT. Jeśli klient nie jest podatnikiem, usługę zwykle opodatkowujesz w Polsce.
        </p>
      </div>
    </div>
    """
  end

  defp buyer(%{answer: %{buyer: :unavailable}} = assigns) do
    ~H"""
    <p role="alert" class="text-base/6.5 text-brick-700">
      VIES teraz nie odpowiada, więc nie wiemy, czy numer jest aktywny. Sprawdź go jeszcze raz przed wystawieniem faktury.
    </p>
    """
  end

  defp buyer(assigns) do
    ~H"""
    <p class="max-w-140 text-base/6.5 text-grey-700">
      Firm spoza UE nie ma w VIES. Zachowaj dowód, że klient prowadzi firmę, na przykład jego numer podatkowy.
    </p>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :copy, :boolean, default: true
  slot :inner_block, required: true

  defp line(assigns) do
    ~H"""
    <div class="grid grid-cols-[1fr_auto] items-start gap-x-4 border-b border-(--landing-line) py-4 sm:grid-cols-[10rem_1fr_auto]">
      <dt class="col-span-2 text-sm/7 text-grey-700 sm:col-span-1">{@label}</dt>
      <dd class="min-w-0">
        <p class="text-lg/7 font-semibold tabular-nums">{@value}</p>
        <p class="text-sm/6 text-grey-700">{render_slot(@inner_block)}</p>
      </dd>
      <button
        :if={@copy}
        id={"kopiuj-" <> @id}
        type="button"
        phx-hook="CopyToClipboard"
        data-copy-text={String.replace(@value, "\u00A0", "")}
        aria-label={"Kopiuj: " <> @label}
        class="cursor-pointer rounded-sm p-2 text-grey-700 hover:bg-(--landing-beige) hover:text-grey-900"
      >
        <span data-copy-label><Lucideicons.copy class="size-5" /></span>
        <span data-copy-done class="hidden text-teal-600"><Lucideicons.check class="size-5" /></span>
      </button>
    </div>
    """
  end

  defp date(date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp number(decimal, places \\ 2) do
    [whole, rest] =
      decimal |> Decimal.round(places) |> Decimal.to_string(:normal) |> String.split(".")

    Regex.replace(~r/\B(?=(\d{3})+$)/, whole, "\u00A0") <> "," <> rest
  end
end
