defmodule FirmowidWeb.Development.Views.InboxScenarios do
  @moduledoc """
  Development-only preview of the inbox in prepared situations: for the
  company layer an empty queue, a usual day, blocked integrations, many
  approvals, many overdue invoices, long texts and so on; for the member's own
  layer things to do next to a running session, or nothing at all.

  It renders the real inbox template with made-up items, so design changes to
  the inbox show here without preparing data in the database. Decisions only
  take the item off the preview. Like the design system catalog, its route
  exists only in the development environment.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.LocalDate
  alias Firmowid.Timetracker.LeaveRequest
  alias Firmowid.Timetracker.Session
  alias FirmowidWeb.Delegations.Utilities.DelegationPresentation
  alias FirmowidWeb.Inbox.Utilities.Shortcuts
  alias FirmowidWeb.Inbox.Views.Index
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  # Dev-only route: verified routes would warn in environments without it.
  @path "/development/skrzynka"

  @scenarios [
    {"zamykanie-miesiaca", "Zamykanie miesiąca, 20.11"},
    {"do-naprawy", "Do naprawy, 23.11"},
    {"zwykly-dzien", "Zwykły dzień"},
    {"wspolpraca-b2b", "Współpraca B2B"},
    {"wszystko-zrobione", "Wszystko zrobione"},
    {"wszystko-zrobione-duzy-zespol", "Wszystko zrobione, duży zespół"},
    {"pilne", "Pilne: KSeF i bank"},
    {"ksef-niepodlaczony", "KSeF niepodłączony"},
    {"duzo-wnioskow", "Dużo wniosków"},
    {"duzo-faktur", "Dużo zaległych faktur"},
    {"ksiegowa", "Widok księgowej"},
    {"dlugie-teksty", "Długie teksty"},
    {"nowa-firma", "Nowa firma"},
    {"duzy-zespol", "Duży zespół"},
    {"wszystko-naraz", "Wszystko naraz"},
    {"duzo-odlozonych", "Dużo spraw i odłożonych"},
    {"ty-sprawy", "Ty: sprawy i sesja"},
    {"ty-wszystko-zrobione", "Ty: wszystko zrobione"},
    {"ty-bez-sesji", "Ty: bez sesji"},
    {"ty-duzy-zespol", "Ty: duży zespół, zdalnie"},
    {"ty-duzo-zadan", "Ty: dużo zadań"},
    {"ty-dlugie-teksty", "Ty: długie teksty"},
    {"ty-sam", "Ty: sama w firmie"}
  ]

  # Trips the live button files for the member, one after another.
  @trips [
    "Targi w Poznaniu",
    "Spotkanie z klientem w Gdańsku",
    "Szkolenie we Wrocławiu",
    "Konferencja w Berlinie",
    "Audyt u klienta w Łodzi"
  ]

  # Provisional guesses: how many recorded days make a habit, and what share of them has to start
  # within a quarter of an hour of the usual time.
  @b2b_habit_days 15
  @b2b_habit_share 0.8

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Skrzynka: scenariusze",
       scenarios: @scenarios,
       path: @path,
       no_padding: true,
       hide_floating_assistant: true,
       # The organization's real shortcuts; the upload one only shows its button.
       company_shortcuts: Shortcuts.for_company(socket.assigns.ash_scope, DateTime.utc_now()),
       currently_uploading_count: 0,
       processing_blobs_count: 0
     )
     |> allow_upload(:file, accept: :any)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    key =
      if List.keymember?(@scenarios, params["scenariusz"], 0),
        do: params["scenariusz"],
        else: "zamykanie-miesiaca"

    today = socket.assigns.timezone |> DateTime.now!() |> DateTime.to_date()
    scenario = scenario(key, today)

    {:noreply,
     assign(socket,
       scenario: key,
       layer: Map.get(scenario, :layer, :company),
       today: Map.get(scenario, :today, today),
       items: scenario.items,
       put_aside: Map.get(scenario, :put_aside, []),
       hidden: [],
       presence: scenario.presence,
       month: scenario.month,
       month_duration: Map.get(scenario, :month_duration),
       fresh: MapSet.new(),
       query: "",
       open: nil,
       chosen: MapSet.new(),
       expanded: MapSet.new(),
       showing_put_aside: false,
       swapped: false,
       shortcuts:
         if(Map.get(scenario, :layer, :company) == :company,
           do: socket.assigns.company_shortcuts,
           else: []
         ),
       session: Map.get(scenario, :session),
       workplace: nil,
       last_session: Map.get(scenario, :last_session)
     )}
  end

  @impl true
  # Plays what an open inbox does when a new task of the member's arrives,
  # such as a business trip that has just ended.
  def handle_event("simulate_new", _params, %{assigns: %{layer: :me}} = socket) do
    n = System.unique_integer([:positive])
    ends_on = Date.add(socket.assigns.today, -1)
    status = if rem(n, 3) == 0, do: :awaiting_signature, else: :in_progress

    item =
      personal_delegation(
        "new-#{n}",
        Enum.at(@trips, rem(n, length(@trips))),
        Date.add(ends_on, -rem(n, 4)),
        ends_on,
        status
      )

    {:noreply, assign(socket, items: [item | socket.assigns.items], fresh: MapSet.new([item.id]))}
  end

  # Plays what an open inbox does when someone files a request elsewhere.
  def handle_event("simulate_new", _params, socket) do
    n = System.unique_integer([:positive])

    item =
      leave(
        "new-#{n}",
        Enum.random(["Ewa Wójcik", "Jan Kowalczyk", "Zosia Nowak"]),
        :vacation,
        socket.assigns.today,
        7,
        3
      )

    {:noreply, assign(socket, items: [item | socket.assigns.items], fresh: MapSet.new([item.id]))}
  end

  # Files chosen on the upload shortcut go nowhere in the preview.
  def handle_event("upload", _params, socket), do: {:noreply, socket}

  def handle_event(event, params, socket)
      when event in ["toggle_section", "toggle_category", "toggle_item", "search", "show_put_aside", "show_queue"],
      do: Index.handle_event(event, params, socket)

  def handle_event("set_workplace", %{"remote" => remote}, %{assigns: %{session: %Session{}}} = socket) do
    {:noreply, update(socket, :session, &%{&1 | is_remote: remote == "true"})}
  end

  def handle_event("mark_workplace", %{"remote" => remote}, socket),
    do: {:noreply, assign(socket, :workplace, %{is_remote: remote == "true"})}

  def handle_event("stop_session", _params, %{assigns: %{session: %Session{} = session}} = socket) do
    {:noreply, assign(socket, session: nil, last_session: session)}
  end

  def handle_event("start_session", _params, %{assigns: %{session: nil, last_session: %Session{} = last}} = socket) do
    {:noreply, assign(socket, :session, %{last | start_datetime: DateTime.utc_now()})}
  end

  # A second click that arrives before the page shows the first one's result.
  def handle_event(event, _params, socket) when event in ["set_workplace", "stop_session", "start_session"],
    do: {:noreply, socket}

  # Puts an item aside in the scenario only, as the inbox does for the whole
  # company, with the same toasts; an item hidden for good waits in `hidden`,
  # so its toast can still undo it.
  def handle_event("snooze_item", %{"id" => id} = params, socket) do
    days = params["days"] && String.to_integer(params["days"])
    Index.put_aside_toast(id, days, socket.assigns.today)
    {:noreply, place(socket, id, days)}
  end

  def handle_event("remove_item", %{"id" => id}, socket) do
    Index.removed_toast(id, days_left(socket, id))
    {:noreply, place(socket, id, nil)}
  end

  def handle_event("restore_item", %{"id" => id}, socket) do
    Index.restored_toast(id, days_left(socket, id))
    {:noreply, place(socket, id, :queue)}
  end

  def handle_event("undo_item", %{"id" => id} = params, socket),
    do: {:noreply, place(socket, id, if(params["days"], do: String.to_integer(params["days"]), else: :queue))}

  def handle_event("decide_item", %{"id" => id, "decision" => decision}, socket) do
    LiveToast.send_toast(
      :info,
      case decision do
        "accept_leave_request" -> "Wniosek zaakceptowany (podgląd, nic nie zapisano)."
        "decline_leave_request" -> "Wniosek odrzucony (podgląd, nic nie zapisano)."
        "confirm_match" -> "Płatność dopasowana (podgląd, nic nie zapisano)."
        "confirm_expected_payment" -> "Płatność dopasowana (podgląd, nic nie zapisano)."
        "skip_transaction" -> "Transakcja pominięta (podgląd, nic nie zapisano)."
        "delete_pro_forma" -> "Pro forma usunięta (podgląd, nic nie zapisano)."
        "remind_about_" <> _matter -> "Przypomnienie wysłane (podgląd, nic nie wysłano)."
        "drop_expected_payment" -> "Płatność usunięta z prognozy (podgląd, nic nie zapisano)."
      end
    )

    {:noreply, update(socket, :items, &Enum.reject(&1, fn item -> item.id == id end))}
  end

  defp days_left(socket, id) do
    {_item, snooze} = Enum.find(socket.assigns.put_aside, fn {item, _snooze} -> item.id == id end)
    Index.days_left(snooze.until, socket.assigns.today, socket.assigns.timezone)
  end

  # Takes the item from wherever it is and puts it in the queue (`:queue`),
  # aside for some days, or hidden for good (`nil`).
  defp place(socket, id, where) do
    %{items: items, put_aside: put_aside, hidden: hidden} = socket.assigns
    {found, items} = Enum.split_with(items, &(&1.id == id))
    {aside, put_aside} = Enum.split_with(put_aside, fn {item, _snooze} -> item.id == id end)
    {gone, hidden} = Enum.split_with(hidden, &(&1.id == id))

    case found ++ Enum.map(aside, &elem(&1, 0)) ++ gone do
      [] ->
        socket

      [item | _] ->
        case where do
          :queue ->
            assign(socket, items: [item | items], put_aside: put_aside, hidden: hidden)

          nil ->
            assign(socket, items: items, put_aside: put_aside, hidden: [item | hidden])

          days ->
            until = DateTime.shift(DateTime.utc_now(), day: days)

            assign(socket,
              items: items,
              put_aside: put_aside ++ [{item, %{until: until}}],
              hidden: hidden
            )
        end
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col">
      <nav
        aria-label="Scenariusze skrzynki"
        class="mx-4 mt-4 flex flex-wrap items-center gap-1.5 rounded-sm border border-dashed border-grey-300 p-2 md:mx-10"
      >
        <span class="px-1 text-xs font-medium text-grey-600 uppercase">Podgląd</span>
        <.link
          :for={{key, label} <- @scenarios}
          kind="unstyled"
          patch={"#{@path}?scenariusz=#{key}"}
          aria-current={@scenario == key && "page"}
          class={[
            "rounded-full px-2.5 py-1 text-xs transition-colors",
            if(@scenario == key,
              do: "bg-grey-900 text-white",
              else: "bg-white text-grey-700 hover:bg-grey-200"
            )
          ]}
        >
          {label}
        </.link>
        <%!-- An accountant never receives approvals, so nothing arrives in that scenario. --%>
        <.button
          :if={@scenario != "ksiegowa"}
          type="button"
          size="small"
          variant="tertiary"
          phx-click="simulate_new"
          class="ms-auto"
        >
          <Lucideicons.plus class="size-4" aria-hidden="true" />
          {if @layer == :me, do: "Nowe zadanie na żywo", else: "Nowy wniosek na żywo"}
        </.button>
      </nav>
      {Index.render(assigns)}
    </div>
    """
  end

  # Scenarios

  defp scenario("ty-sprawy", today) do
    %{
      layer: :me,
      items: [
        personal_delegation("1", "Targi w Poznaniu", Date.add(today, -3), Date.add(today, -1)),
        contract()
      ],
      session: session(13),
      last_session: nil,
      month_duration: 49 * 3600 + 43 * 60,
      presence: presence(1, 0, 11),
      month: []
    }
  end

  defp scenario("ty-wszystko-zrobione", _today) do
    %{
      layer: :me,
      items: [],
      session: session(13),
      last_session: nil,
      month_duration: 49 * 3600 + 43 * 60,
      presence: presence(1, 1, 3),
      month: []
    }
  end

  defp scenario("ty-bez-sesji", today) do
    %{
      layer: :me,
      items: [
        personal_delegation(
          "1",
          "Konferencja w Gdańsku",
          Date.add(today, -10),
          Date.add(today, -8)
        )
      ],
      session: nil,
      last_session: session(90),
      month_duration: 12 * 3600,
      presence: presence(2, 1, 4),
      month: []
    }
  end

  defp scenario("ty-duzy-zespol", today) do
    %{
      layer: :me,
      items: [
        personal_delegation("1", "Targi w Poznaniu", Date.add(today, -3), Date.add(today, -1)),
        contract()
      ],
      session: %{session(187) | is_remote: true},
      last_session: nil,
      month_duration: 112 * 3600 + 5 * 60,
      presence: presence(9, 6, 14),
      month: []
    }
  end

  defp scenario("ty-duzo-zadan", today) do
    trips =
      @trips
      |> Enum.with_index(1)
      |> Enum.map(fn {title, i} ->
        ends_on = Date.add(today, -i * 3)

        personal_delegation(
          "#{i}",
          title,
          Date.add(ends_on, -2),
          ends_on,
          if(i == 2, do: :awaiting_signature, else: :in_progress)
        )
      end)

    %{
      layer: :me,
      items: trips ++ [contract()],
      session: session(48),
      last_session: nil,
      month_duration: 64 * 3600 + 30 * 60,
      presence: presence(4, 2, 5),
      month: []
    }
  end

  defp scenario("ty-dlugie-teksty", today) do
    %{
      layer: :me,
      items: [
        personal_delegation(
          "1",
          "Wizyta u kontrahenta w Kędzierzynie-Koźlu, przegląd wdrożenia i szkolenie zespołu księgowego",
          Date.add(today, -40),
          Date.add(today, -5)
        ),
        contract()
      ],
      session: %Session{
        title: "Przegląd i poprawki modułu rozliczeń delegacji zagranicznych po zmianie przepisów",
        project: %{name: "Acme Sp. z o.o. — wdrożenie systemu rozliczeń"},
        is_remote: false,
        start_datetime: DateTime.shift(DateTime.utc_now(), minute: -(10 * 60 + 7))
      },
      last_session: nil,
      month_duration: 168 * 3600,
      presence: [
        %{name: "Maria Konstancja Wielogórska-Przybyszewska", status: :office},
        %{name: nil, status: :remote}
        | presence(0, 0, 3)
      ],
      month: []
    }
  end

  defp scenario("ty-sam", _today) do
    %{
      layer: :me,
      items: [],
      session: session(2),
      last_session: nil,
      month_duration: 0,
      presence: [%{name: "Kinga Nowak", status: :office}],
      month: []
    }
  end

  # Most kinds of items at once, on the day the month's CIT and PIT-4 are due.
  defp scenario("zamykanie-miesiaca", _today) do
    today = ~D[2026-11-20]

    %{
      today: today,
      items: [
        match("1", :sales, "FV/7/10/2026", "Kowalski i Wspólnicy", "1 230,00 zł", today, -7),
        leave("1", "Ola Lewandowska", :vacation, today, 17, 2),
        expected("1", "leasing", "Leasing Plus S.A.", "2 152,50 zł", today, -5),
        tax("cit", "CIT za październik", "6 310,00 zł", today, 0),
        tax("pit", "PIT-4 za październik", "4 128,00 zł", today, 0),
        payable("311", "Biuro Rachunkowe Cyfrowe", "984,00 zł", today, 0),
        payable("5120448713", "Google Ireland Ltd.", "318,20 zł", today, 2),
        payable(
          "4471",
          "Hotel Pod Wawelem i Restauracja Smakosz sp. z o.o. sp. k.",
          "740,00 zł",
          today,
          3
        ),
        tax("vat", "VAT za październik", "14 987,00 zł", today, 5),
        ksef_expiring(today, 2),
        unsettled_delegation("1", "Tomasz Wiśniewski", "Konferencja Infoshare", today, 4),
        unsigned_contract("1", "Ewa Wójcik", today, 6),
        paid_pro_forma("1", "PF/2/11/2026", "Fundacja Zielone Miasto", "1 230,00 zł", today),
        unpaid_pro_forma("2", "PF/1/11/2026", "Fundacja Otwarte Dane", "2 460,00 zł", today),
        payout_data("1", "Jan Kowalczyk"),
        match("2", :sales, "FV/2/11/2026", "Agencja Pixel", "3 690,00 zł", today, nil),
        match("3", :cost, "KL/118/2026", "Kancelaria Lipowa", "1 476,00 zł", today, nil),
        match("4", :cost, "F/88120", "Media Dom sp. z o.o.", "2 899,00 zł", today, nil),
        match("5", :sales, "FV/4/11/2026", "Studio Lumen sp. z o.o.", "4 920,00 zł", today, nil),
        missing_invoice("1", "Adobe Ireland", "289,99 zł", today),
        missing_invoice("2", "Amazon Web Services", "1 104,20 zł", today),
        missing_invoice("3", "Castorama", "356,40 zł", today),
        missing_invoice("4", "PKP Intercity", "169,00 zł", today),
        missing_invoice("5", "Shell", "310,15 zł", today),
        missing_invoice("6", "Media Expert", "1 899,00 zł", today),
        hours_change("1", "Marta Zielińska", today, "Zapomniałam dodać sobotniego dyżuru."),
        delegation("1", :submitted, "Piotr Kamiński", "Targi w Poznaniu")
      ],
      put_aside: [
        {payable("77", "OVHcloud", "86,10 zł", today, 6), %{until: ~U[2026-11-23 08:00:00Z]}},
        {match("6", :cost, "FV/12/2026", "Drukarnia Punkt", "369,00 zł", today, nil), %{until: ~U[2026-11-27 08:00:00Z]}}
      ],
      presence: presence(5, 1, 1),
      month: month("31 980 zł", "104 260 zł")
    }
  end

  defp scenario("do-naprawy", _today) do
    today = ~D[2026-11-23]

    %{
      today: today,
      items: [
        ksef(:expired),
        bank("1", "Santander", ~D[2026-11-20]),
        overdue("1", :sales, "Studio Lumen sp. z o.o.", "4 920,00 zł", today, -3),
        payable("4471", "Hotel Pod Wawelem", "740,00 zł", today, 0),
        tax("vat", "VAT za październik", "14 987,00 zł", today, 2),
        payable("9001", "PGE Obrót S.A.", "612,40 zł", today, 4),
        match("2", :sales, "FV/2/11/2026", "Agencja Pixel", "3 690,00 zł", today, nil),
        match("3", :cost, "KL/118/2026", "Kancelaria Lipowa", "1 476,00 zł", today, nil),
        hours_change("1", "Marta Zielińska", today, "Zapomniałam dodać sobotniego dyżuru.")
      ],
      presence: presence(5, 1, 1),
      month: month("31 980 zł", "104 260 zł")
    }
  end

  defp scenario("zwykly-dzien", today) do
    %{
      items: [
        leave("1", "Kinga Nowak", :vacation, today, 14, 5),
        hours_change("1", "Tomasz Wiśniewski", today, "Zapomniałem dodać sobotniego dyżuru."),
        delegation("1", :submitted, "Marta Zielińska", "Targi w Poznaniu"),
        overdue("1", :sales, "Studio Lumen sp. z o.o.", "4 920,00 zł", today, -6),
        overdue("2", :cost, "Orange Polska S.A.", "189,99 zł", today, -2)
      ],
      presence: presence(6, 1, 1),
      month: month("48 200 zł", "21 450 zł")
    }
  end

  # Two B2B people with accepted breaks; only the one with regular starts gets the item. The days
  # cross the clock change of 25 October.
  defp scenario("wspolpraca-b2b", _today) do
    days =
      ~D[2026-10-19]
      |> Date.range(~D[2026-11-16])
      |> Enum.filter(&(LocalDate.working_day(&1) == &1))

    regular = [-5, 3, 0, 8, -10, 5, 70, 2, -3, 12, 0, -7, 6, 1, -12, 4, -95, 9, -2, 5]

    scattered = [
      -90,
      45,
      180,
      -20,
      300,
      95,
      -60,
      240,
      15,
      130,
      360,
      -45,
      75,
      210,
      30,
      150,
      -75,
      270,
      110,
      60
    ]

    requests =
      for {starts_on, ends_on} <- [
            {~D[2026-09-14], ~D[2026-09-18]},
            {~D[2026-10-05], ~D[2026-10-06]},
            {~D[2026-11-17], ~D[2026-11-18]}
          ],
          do: %LeaveRequest{starts_on: starts_on, ends_on: ends_on, status: :accepted}

    %{
      today: ~D[2026-11-20],
      items:
        b2b_review("1", "Marta Zielińska", b2b_sessions(days, regular), requests) ++
          b2b_review("2", "Tomasz Wiśniewski", b2b_sessions(days, scattered), requests),
      presence: presence(5, 2, 0),
      month: month("48 200 zł", "21 450 zł")
    }
  end

  defp scenario("wszystko-zrobione", _today) do
    %{items: [], presence: presence(4, 2, 0), month: month("62 900 zł", "18 300 zł")}
  end

  # The empty state stretches along an office panel that folds its people.
  defp scenario("wszystko-zrobione-duzy-zespol", _today) do
    %{items: [], presence: presence(14, 6, 5), month: month("312 800 zł", "198 450 zł")}
  end

  defp scenario("pilne", today) do
    %{
      items: [
        ksef(:expired),
        bank("1", "mBank firmowy", ~D[2026-10-28]),
        bank("2", "Santander VAT", nil),
        leave("1", "Kinga Nowak", :vacation, today, 3, 2),
        overdue("1", :cost, "PGE Obrót S.A.", "612,40 zł", today, -11)
      ],
      presence: presence(5, 1, 0),
      month: month("31 040 zł", "27 980 zł")
    }
  end

  defp scenario("ksef-niepodlaczony", today) do
    %{
      items: [
        ksef(:disconnected),
        overdue("1", :sales, "Kowalski i Wspólnicy", "1 230,00 zł", today, -3)
      ],
      presence: presence(2, 0, 0),
      month: month("3 690 zł", "0 zł")
    }
  end

  defp scenario("duzo-wnioskow", today) do
    names = [
      "Kinga Nowak",
      "Tomasz Wiśniewski",
      "Marta Zielińska",
      "Piotr Kamiński",
      "Ola Lewandowska"
    ]

    leaves =
      names
      |> Enum.with_index(1)
      |> Enum.map(fn {name, i} ->
        reason = Enum.at([:vacation, :sick, :unpaid, :rest, :other], i - 1)
        leave("#{i}", name, reason, today, i * 3, rem(i, 3) + 1)
      end)

    %{
      items:
        leaves ++
          [
            hours_change("1", "Piotr Kamiński", today, "Nadgodziny z wdrożenia."),
            hours_change("2", "Ola Lewandowska", today, "Błędnie wpisany urlop 3.11."),
            delegation("1", :pending, "Marta Zielińska", "Spotkanie z klientem w Gdańsku"),
            delegation("2", :submitted, "Tomasz Wiśniewski", "Konferencja Infoshare")
          ],
      presence: presence(5, 2, 3),
      month: month("48 200 zł", "21 450 zł")
    }
  end

  defp scenario("duzo-faktur", today) do
    counterparties = [
      {"Studio Lumen sp. z o.o.", :sales},
      {"Orange Polska S.A.", :cost},
      {"Kowalski i Wspólnicy", :sales},
      {"PGE Obrót S.A.", :cost},
      {"Biuro Rachunkowe Cyfrowe", :cost},
      {"Hotel Mercure Kraków", :cost},
      {"Agencja Pixel", :sales},
      {"Allegro.pl sp. z o.o.", :cost},
      {"Fundacja Otwarte Dane", :sales},
      {"OVHcloud", :cost},
      {"Piekarnia Pod Lipami", :sales},
      {"Google Ireland Ltd.", :cost}
    ]

    items =
      counterparties
      |> Enum.with_index(1)
      |> Enum.map(fn {{name, side}, i} ->
        overdue(
          "#{i}",
          side,
          name,
          "#{i * 731},#{(i * 37) |> rem(100) |> Integer.to_string() |> String.pad_leading(2, "0")} zł",
          today,
          -(i * 4)
        )
      end)

    %{items: items, presence: presence(3, 1, 0), month: month("12 480 zł", "9 960 zł")}
  end

  defp scenario("ksiegowa", today) do
    %{
      items: [
        overdue("1", :sales, "Studio Lumen sp. z o.o.", "4 920,00 zł", today, -6),
        overdue("2", :cost, "Orange Polska S.A.", "189,99 zł", today, -2),
        overdue("3", :cost, "OVHcloud", "86,10 zł", today, -1)
      ],
      presence: presence(6, 1, 1),
      month: month("48 200 zł", "21 450 zł")
    }
  end

  defp scenario("dlugie-teksty", today) do
    %{
      items: [
        bank(
          "1",
          "Rachunek pomocniczy do rozliczeń z kontrahentami zagranicznymi w EUR",
          ~D[2026-09-30]
        ),
        leave("1", "Aleksandra Konstancja Wierzbicka-Szczepańska", :unpaid, today, 30, 14),
        hours_change(
          "1",
          "Maksymilian Grzegorz Brzęczyszczykiewicz",
          today,
          "W październiku pracowałem przy wdrożeniu u klienta w Rzeszowie i część godzin wpisałem do złego projektu, a dwa dni zdalne zostały oznaczone jako biuro."
        ),
        delegation(
          "1",
          :pending,
          "Marta Zielińska",
          "Wyjazd na międzynarodowe targi technologii finansowych oraz spotkania z partnerami w Berlinie i Monachium"
        ),
        overdue(
          "1",
          :sales,
          "Przedsiębiorstwo Handlowo-Usługowo-Produkcyjne „Mazowsze” Spółka z ograniczoną odpowiedzialnością sp. k.",
          "1 234 567,89 zł",
          today,
          -120
        )
      ],
      presence: [
        %{name: "Aleksandra Konstancja Wierzbicka-Szczepańska", status: :office},
        %{name: "Maksymilian Grzegorz Brzęczyszczykiewicz", status: :remote},
        %{name: nil, status: :away}
      ],
      month: month("1 234 567 zł", "987 654 zł")
    }
  end

  defp scenario("nowa-firma", _today) do
    %{items: [ksef(:disconnected)], presence: [], month: month("0 zł", "0 zł")}
  end

  defp scenario("duzy-zespol", today) do
    %{
      items: [leave("1", "Kinga Nowak", :vacation, today, 14, 5)],
      presence: presence(14, 6, 5),
      month: month("312 800 zł", "198 450 zł")
    }
  end

  defp scenario("wszystko-naraz", today) do
    ["pilne", "duzo-wnioskow", "duzo-faktur"]
    |> Enum.map(&scenario(&1, today))
    |> Enum.reduce(fn s, acc -> %{acc | items: acc.items ++ s.items} end)
    |> Map.update!(:items, &Enum.uniq_by(&1, fn item -> item.id end))
  end

  # 32 items waiting (the urgent ones once) and 15 put aside, coming back over
  # the next weeks.
  defp scenario("duzo-odlozonych", today) do
    base = scenario("wszystko-naraz", today)

    {urgent, others} =
      Enum.split_with(base.items, &(&1.section == :fix))

    {waiting, aside} =
      others
      |> Stream.cycle()
      |> Stream.with_index()
      |> Enum.take(32 - length(urgent) + 15)
      |> Enum.map(fn {item, index} -> %{item | id: "#{item.id}-#{index}"} end)
      |> Enum.split(32 - length(urgent))

    put_aside =
      aside
      |> Enum.with_index(1)
      |> Enum.map(fn {item, index} ->
        {item, %{until: DateTime.shift(DateTime.utc_now(), day: index * 3)}}
      end)

    Map.merge(base, %{items: urgent ++ waiting, put_aside: put_aside})
  end

  # Items, shaped like `t:FirmowidWeb.Inbox.Utilities.Queue.Item.t/0`

  defp ksef(status) do
    %{
      id: "ksef",
      section: :fix,
      category: :settings,
      permanent?: true,
      icon: "unplug",
      title: gettext("KSeF is not fetching invoices"),
      context:
        if(status == :expired,
          do: gettext("The access has expired"),
          else: gettext("It is not connected")
        ),
      facts: [
        %{label: gettext("Sales"), value: gettext("you cannot issue invoices to companies")},
        %{label: gettext("Costs"), value: gettext("new invoices do not arrive on their own")}
      ],
      person: nil,
      action: if(status == :expired, do: gettext("Renew"), else: gettext("Connect")),
      href: "#"
    }
  end

  defp bank(id, name, last_sync) do
    %{
      id: "bank-#{id}",
      section: :fix,
      category: :settings,
      permanent?: true,
      icon: "landmark",
      bank: %{institution_name: name},
      title: gettext("%{account} is not fetching transactions", account: name),
      context:
        if(last_sync,
          do: gettext("The last ones are from %{date}", date: Calendar.strftime(last_sync, "%d.%m")),
          else: gettext("None fetched yet")
        ),
      facts: [
        %{
          label: gettext("Effect"),
          value: gettext("new transfers from this account do not show")
        },
        %{
          label: gettext("What to do"),
          value: gettext("log in to the bank and confirm the access")
        }
      ],
      person: nil,
      action: gettext("Renew"),
      href: "#"
    }
  end

  defp leave(id, person, reason, today, starts_in, days) do
    starts_on = Date.add(today, starts_in)
    ends_on = Date.add(starts_on, days - 1)
    dates = "#{Calendar.strftime(starts_on, "%d.%m")}–#{Calendar.strftime(ends_on, "%d.%m")}"

    accept = %{
      action: :accept_leave_request,
      record_id: id,
      label: pgettext("inbox decision", "Accept"),
      primary?: true
    }

    reject = %{
      action: :decline_leave_request,
      record_id: id,
      label: gettext("Reject"),
      primary?: false
    }

    %{
      id: "leave-#{id}",
      section: :today,
      category: :team,
      icon: "calendar-days",
      title: gettext("Leave request"),
      date_range: dates,
      context: nil,
      person: person,
      facts: [
        %{label: gettext("Kind"), value: LeavePresentation.reason_label(reason)},
        %{
          label: gettext("When"),
          value: dates <> ", " <> ngettext("%{count} calendar day", "%{count} calendar days", days)
        },
        %{label: gettext("Sent"), value: Calendar.strftime(Date.add(today, -1), "%d.%m.%Y")},
        %{label: gettext("Also away then"), value: "Bartek Wójcik"}
      ],
      decisions: if(reason in [:vacation, :sick, :unpaid], do: [accept, reject], else: [accept]),
      page: %{label: gettext("Details"), href: "#"}
    }
  end

  defp hours_change(id, person, today, reason) do
    month = today |> Date.beginning_of_month() |> Date.add(-1)

    %{
      id: "hours-change-#{id}",
      section: :month,
      category: :team,
      icon: "clipboard-list",
      title: gettext("Timesheet change request, %{month}", month: Calendar.strftime(month, "%m.%Y")),
      context: reason,
      person: person,
      action: gettext("Check"),
      href: "#"
    }
  end

  defp delegation(id, status, person, title) do
    %{
      id: "delegation-#{id}",
      section: if(status == :pending, do: :today, else: :month),
      category: :team,
      icon: "plane",
      title:
        if(status == :pending,
          do: gettext("Business trip: %{title}", title: title),
          else: gettext("Business trip settlement: %{title}", title: title)
        ),
      context: nil,
      person: person,
      facts: [%{label: gettext("Trip"), value: title}],
      action: gettext("Check"),
      href: "#"
    }
  end

  defp personal_delegation(id, title, starts_on, ends_on, status \\ :in_progress) do
    settle_by = Date.add(ends_on, 14)

    %{
      id: "delegation-#{id}",
      section: if(Date.after?(settle_by, Date.utc_today()), do: :soon, else: :today),
      category: :team,
      due_on: settle_by,
      icon: "plane",
      title: gettext("Business trip settlement: %{title}", title: title),
      context:
        if(status == :awaiting_signature,
          do: gettext("waiting for your signature"),
          else: gettext("settle by %{date}", date: Calendar.strftime(settle_by, "%d.%m"))
        ),
      person: DelegationPresentation.format_range(starts_on, ends_on),
      action: if(status == :awaiting_signature, do: gettext("Sign"), else: gettext("Settle")),
      href: "#"
    }
  end

  defp contract do
    %{
      id: "contract-1",
      section: :today,
      category: :team,
      icon: "file-signature",
      title: gettext("Your employment contract is waiting for your signature"),
      context: gettext("Download the contract, sign it and upload the signed document."),
      person: nil,
      action: gettext("Sign"),
      href: "#"
    }
  end

  defp match(id, side, number, counterparty, amount, today, due_in) do
    due = Date.add(today, due_in || 10)
    account = %{institution_name: "mBank"}

    then(
      %{
        id: if(due_in, do: "overdue-#{side}-#{id}-1", else: "match-#{id}"),
        section: if(due_in, do: :today, else: :month),
        category: if(due_in, do: :sales, else: :transactions),
        side: side,
        icon: "arrow-left-right",
        bank: account,
        title:
          if(side == :sales,
            do: gettext("Payment matches %{number}", number: number),
            else: gettext("Transfer matches %{number}", number: number)
          ),
        amount: amount,
        income?: side == :sales,
        context: nil,
        person: counterparty,
        facts: [
          %{label: gettext("Transfer"), value: amount},
          %{
            label: if(side == :sales, do: gettext("From"), else: gettext("To")),
            value: String.upcase(counterparty)
          },
          %{label: gettext("Title"), value: number},
          %{label: gettext("Date"), value: Calendar.strftime(Date.add(today, -1), "%d.%m.%Y")},
          %{label: gettext("Account"), value: "mBank firmowy", bank: account}
        ],
        invoice: invoice(number, side, counterparty, amount, due, [:number, :party, :total]),
        not_this: gettext("Not this invoice"),
        decisions: [
          %{action: :confirm_match, record_id: id, label: gettext("Confirm"), primary?: true}
        ]
      },
      &if(due_in, do: Map.put(&1, :due_on, due), else: &1)
    )
  end

  defp ksef_expiring(today, due_in) do
    expires_on = Date.add(today, due_in)

    %{
      id: "ksef-expires",
      section: :soon,
      category: :settings,
      due_on: expires_on,
      icon: "unplug",
      title:
        gettext("The KSeF certificate expires on %{date}",
          date: Calendar.strftime(expires_on, "%d.%m")
        ),
      context: gettext("Without it you cannot issue invoices"),
      person: nil,
      action: gettext("Renew"),
      href: "#"
    }
  end

  defp unsettled_delegation(id, person, title, today, due_in) do
    %{
      id: "delegation-unsettled-#{id}",
      section: :soon,
      category: :team,
      due_on: Date.add(today, due_in),
      icon: "plane",
      title: gettext("Unsettled business trip"),
      context: nil,
      person: person,
      facts: [%{label: gettext("Trip"), value: title}],
      action: gettext("Check"),
      href: "#"
    }
  end

  defp unsigned_contract(id, person, today, starts_in) do
    starts_at = Date.add(today, starts_in)

    %{
      id: "contract-unsigned-#{id}",
      section: :soon,
      category: :team,
      due_on: starts_at,
      icon: "file-signature",
      title: gettext("Contract without the employee's signature"),
      context: nil,
      person: person,
      facts: [
        %{label: gettext("Work starts"), value: Calendar.strftime(starts_at, "%d.%m.%Y")},
        %{label: gettext("Waits for"), value: gettext("the employee's signature in Firmowid")}
      ],
      decisions: [reminder(:remind_about_contract, id, true)],
      page: %{label: gettext("Details"), href: "#"}
    }
  end

  # Two sessions a day, the first starting the given minutes from 9:00 in Poland, in UTC as the
  # database keeps them.
  defp b2b_sessions(days, minutes_from_nine) do
    for {day, minutes} <- Enum.zip(days, minutes_from_nine), later <- [0, 240] do
      start =
        DateTime.new!(day, Time.add(~T[09:00:00], minutes + later, :minute), "Europe/Warsaw")

      %Session{start_datetime: DateTime.shift_zone!(start, "Etc/UTC")}
    end
  end

  # Facts for a talk with a lawyer, never a verdict: only when the person's days start at the same
  # time and the company accepts their breaks. No item says nothing, not "no risk".
  defp b2b_review(id, person, sessions, requests) do
    first_starts =
      sessions
      |> Enum.group_by(&LocalDate.of(&1.start_datetime), &minute_of_day(&1.start_datetime))
      |> Map.new(fn {day, starts} -> {day, Enum.min(starts)} end)

    starts = first_starts |> Map.values() |> Enum.sort()
    days = length(starts)
    usual = round(Enum.at(starts, div(days, 2)) / 15) * 15
    regular = Enum.count(starts, &(abs(&1 - usual) <= 15))
    accepted = Enum.filter(requests, &(&1.status == :accepted))

    if days >= @b2b_habit_days and regular >= @b2b_habit_share * days and accepted != [] do
      first_break = accepted |> Enum.map(& &1.starts_on) |> Enum.min(Date)
      dates = Map.keys(first_starts)
      period = "#{short_date(Enum.min(dates, Date))}–#{short_date(Enum.max(dates, Date))}"

      [
        %{
          id: "b2b-review-#{id}",
          section: :month,
          category: :team,
          icon: "file-signature",
          title: "Współpraca B2B do omówienia z prawnikiem",
          context: nil,
          person: person,
          facts: [
            %{
              label: "Przerwy",
              value: "Zaakceptowane wnioski: #{length(accepted)}, pierwsza przerwa od #{short_date(first_break)}"
            },
            %{
              label: "Pierwsza sesja",
              value: "#{regular} z #{days} dni między #{clock(usual - 15)} a #{clock(usual + 15)}, #{period}"
            },
            %{
              label: "Nie wiemy",
              value: "Kto ustala godziny i wydaje polecenia, czy możliwe jest zastępstwo, czy są dyżury i inni klienci."
            },
            %{
              label: "Zapytaj",
              value: "Czy przerwę wystarczy zgłosić, bez zgody firmy? Czy umowa zostawia swobodę godzin?"
            }
          ],
          note: "To nie jest ocena prawna. Liczy się cała współpraca, a te dane pokazują tylko jej część.",
          action: gettext("Check")
        }
      ]
    else
      []
    end
  end

  defp minute_of_day(moment) do
    start = DateTime.shift_zone!(moment, "Europe/Warsaw")
    start.hour * 60 + start.minute
  end

  defp short_date(date), do: Calendar.strftime(date, "%d.%m")

  defp clock(minutes), do: Calendar.strftime(Time.add(~T[00:00:00], minutes, :minute), "%-H:%M")

  defp reminder(action, record_id, primary?),
    do: %{action: action, record_id: record_id, label: pgettext("inbox decision", "Remind"), primary?: primary?}

  defp payout_data(id, person) do
    %{
      id: "payout-data-#{id}",
      section: :month,
      category: :team,
      icon: "user-pen",
      title: gettext("Complete the payout details"),
      context: nil,
      person: person,
      facts: [%{label: gettext("Missing"), value: gettext("bank account number")}],
      decisions: [reminder(:remind_about_payout_details, id, false)],
      action: pgettext("inbox action", "Complete"),
      href: "#"
    }
  end

  defp missing_invoice(id, seller, amount, today) do
    account = %{institution_name: "mBank"}

    %{
      id: "missing-invoice-#{id}",
      section: :month,
      category: :transactions,
      side: :cost,
      icon: "arrow-left-right",
      bank: account,
      title: gettext("Missing invoice"),
      amount: amount,
      context: nil,
      person: seller,
      facts: [
        %{label: gettext("Transfer"), value: amount},
        %{label: gettext("To"), value: String.upcase(seller)},
        %{label: gettext("Date"), value: Calendar.strftime(Date.add(today, -9), "%d.%m.%Y")},
        %{label: gettext("Account"), value: "mBank firmowy", bank: account}
      ],
      page: %{label: gettext("Open the transaction"), href: "#"},
      decisions: [
        %{
          action: :skip_transaction,
          record_id: id,
          label: gettext("There will be no invoice"),
          primary?: false
        }
      ],
      action: pgettext("inbox action", "See"),
      href: "#"
    }
  end

  defp paid_pro_forma(id, number, buyer, amount, today) do
    %{
      id: "pro-forma-paid-#{id}",
      section: :month,
      category: :sales,
      side: :sales,
      icon: "file-chart-column",
      title: gettext("Issue an invoice for the payment"),
      amount: amount,
      income?: true,
      context: nil,
      person: buyer,
      facts: [
        %{label: gettext("Pro forma"), value: number},
        %{label: gettext("Issue by"), value: "15.12.2026"},
        %{label: gettext("Transfer"), value: amount},
        %{label: gettext("Date"), value: Calendar.strftime(Date.add(today, -2), "%d.%m.%Y")}
      ],
      action: gettext("Issue"),
      href: "#"
    }
  end

  defp unpaid_pro_forma(id, number, buyer, amount, today) do
    %{
      id: "pro-forma-unpaid-#{id}",
      section: :month,
      category: :sales,
      side: :sales,
      icon: "file-chart-column",
      title: gettext("Pro forma %{number} without a payment", number: number),
      amount: amount,
      context: nil,
      person: buyer,
      facts: [
        %{label: gettext("Issued"), value: Calendar.strftime(Date.add(today, -17), "%d.%m.%Y")},
        %{
          label: gettext("Payment date"),
          value: Calendar.strftime(Date.add(today, -3), "%d.%m.%Y")
        }
      ],
      note: gettext("If the client gave up, delete it. It counts neither towards sales nor taxes."),
      page: %{label: gettext("Open the pro forma"), href: "#"},
      decisions: [
        %{
          action: :delete_pro_forma,
          record_id: id,
          label: gettext("Delete"),
          confirm: gettext("Delete pro forma %{number}?", number: number),
          primary?: true
        }
      ]
    }
  end

  defp invoice(number, side, party, total, due, matching \\ []) do
    %{
      number: number,
      issued_on: Date.add(due, -14),
      side: side,
      party: party,
      total: total,
      due_on: due,
      href: "#",
      lines: ["Usługi, listopad"],
      matching: matching
    }
  end

  defp payable(number, seller, amount, today, due_in) do
    due = Date.add(today, due_in)
    number = "FV/#{number}/2026"

    %{
      id: "due-cost-#{String.replace(number, "/", "-")}",
      section: if(due_in > 0, do: :soon, else: :today),
      category: :payments,
      side: :cost,
      due_on: due,
      icon: "file-chart-column",
      title: gettext("Invoice %{number}", number: number),
      amount: amount,
      context: nil,
      person: seller,
      facts: [
        %{label: gettext("Recipient"), value: seller, copy: seller},
        %{
          label: gettext("Account"),
          value: "61 1140 2004 0000 3102 1234 5678",
          copy: "61114020040000310212345678"
        },
        %{label: gettext("Amount"), value: amount, copy: amount},
        %{label: gettext("Title"), value: number, copy: number}
      ],
      note: gettext("Once you pay, Firmowid matches the transfer on its own."),
      invoice: invoice(number, :cost, seller, amount, due),
      action: gettext("Pay")
    }
  end

  defp tax(id, title, amount, today, due_in) do
    due = Date.add(today, due_in)

    %{
      id: "due-tax-#{id}",
      section: if(due_in > 0, do: :soon, else: :today),
      category: :payments,
      side: :cost,
      due_on: due,
      icon: "landmark",
      title: title,
      amount: amount,
      context: nil,
      person: gettext("Tax office"),
      facts: [
        %{label: gettext("Amount"), value: amount, copy: amount},
        %{label: gettext("Payment date"), value: Calendar.strftime(due, "%d.%m.%Y")}
      ],
      note: gettext("Firmowid calculated the amount. Once the transfer arrives from the bank, you confirm it here."),
      action: gettext("Pay")
    }
  end

  defp expected(id, description, counterparty, amount, today, due_in) do
    due = Date.add(today, due_in)

    %{
      id: "expected-#{id}",
      section: :today,
      category: :payments,
      side: :cost,
      due_on: due,
      icon: "repeat",
      title: gettext("No transfer: %{description}", description: description),
      amount: amount,
      context: nil,
      person: counterparty,
      facts: [
        %{label: gettext("Expected"), value: Calendar.strftime(due, "%d.%m.%Y")},
        %{
          label: gettext("On the accounts"),
          value: gettext("no transfer matched to this payment")
        }
      ],
      decisions: [
        %{
          action: :drop_expected_payment,
          record_id: id,
          label: gettext("I no longer expect it"),
          primary?: false
        }
      ],
      page: %{label: gettext("Find the transfer"), href: "#"},
      action: gettext("Check")
    }
  end

  defp session(minutes_ago) do
    %Session{
      title: "Poprawki [kod]",
      project: %{name: "Acme"},
      is_remote: false,
      start_datetime: DateTime.shift(DateTime.utc_now(), minute: -minutes_ago)
    }
  end

  defp overdue(id, :cost, counterparty, amount, today, due_in),
    do: payable("#{1000 + String.to_integer(id)}", counterparty, amount, today, due_in)

  defp overdue(id, :sales, counterparty, amount, today, due_in) do
    due = Date.add(today, due_in)
    number = "FV/#{id}/#{Calendar.strftime(due, "%m/%Y")}"

    %{
      id: "overdue-sales-#{id}",
      section: :today,
      category: :sales,
      side: :sales,
      due_on: due,
      icon: "file-chart-column",
      title: gettext("The client has not paid %{number}", number: number),
      amount: amount,
      context: nil,
      person: counterparty,
      invoice: invoice(number, :sales, counterparty, amount, due),
      action: gettext("Check"),
      href: "#"
    }
  end

  @names ~w(Kinga Tomasz Marta Piotr Ola Bartek Ewa Jan Zosia Michał Natalia Kuba Iga Adam Julia Paweł Lena Filip Maja Igor Hania Oskar Nina Wiktor Ala)

  defp presence(office, remote, absent) do
    statuses =
      List.duplicate(:office, office) ++
        List.duplicate(:remote, remote) ++ List.duplicate(:leave, absent) ++ [:away]

    statuses
    |> Enum.with_index()
    |> Enum.map(fn {status, i} ->
      %{name: "#{Enum.at(@names, rem(i, length(@names)))} #{surname(i)}", status: status}
    end)
  end

  defp surname(i), do: Enum.at(~w(Nowak Wiśniewski Zielińska Kamiński Lewandowska Wójcik Kowalczyk), rem(i, 7))

  defp month(income, costs) do
    [
      %{label: gettext("Income"), value: income, side: :sales},
      %{label: gettext("Costs"), value: costs, side: :cost}
    ]
  end
end
