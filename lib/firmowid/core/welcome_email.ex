defmodule Firmowid.Core.WelcomeEmail do
  @moduledoc """
  The welcome email to the person who has just created a company.

  It leads to the one thing the company still lacks: the KSeF connection, then the
  bank, then the company inbox. Below it shows which of the two connections work
  and which still wait, with the help page for each waiting one, tells what the
  60 day trial brings, and invites to a short call.
  """

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: FirmowidWeb.Core.Endpoint,
    router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components
  import Swoosh.Email

  alias Firmowid.Mailer

  # The sender is a person whose mailbox takes the replies the email asks for. Any
  # address of the firmowid.pl domain verified at Resend can send.
  @sender {"Stanisław z Firmowida", "stanislaw@firmowid.pl"}
  @meeting_url "https://cal.com/stanislawmadej/firmowid-onboarding"
  @chatgpt_url "https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a"
  @subject "Firmowid: od czego zacząć"
  @preheader "Kilka wskazówek na początek i zaproszenie na krótką rozmowę."

  # The ledger colours of the app: teal for what works, rust for what waits.
  @done_color "#455E5E"
  @waiting_color "#8B3F13"

  @typedoc """
  Where the company's connections stand. A KSeF connection in progress finishes by
  itself, so only a missing one is asked for.
  """
  @type status :: %{ksef: :connected | :connecting | :missing, bank: :connected | :missing}

  @doc """
  Delivers the welcome email to `recipient`, the owner of `organization`, with the
  text, the primary action and the connection rows for `status`. `name` is the
  owner's full name, whose first word greets them.
  """
  @spec deliver(String.t(), String.t() | nil, map(), status()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver(recipient, name, organization, status) do
    step = step(status)

    assigns = %{
      greeting: greeting(name),
      action: action(step, organization),
      intro: intro(step),
      status_heading: status_heading(step),
      meeting: meeting(step),
      trial: trial(step),
      connections: [ksef_row(status.ksef), bank_row(status.bank)],
      meeting_url: @meeting_url,
      chatgpt_url: @chatgpt_url,
      signature_url:
        Phoenix.VerifiedRoutes.static_url(
          FirmowidWeb.Core.Endpoint,
          "/images/email/podpis-stanislaw.png"
        ),
      site_url: url(~p"/"),
      help_url: url(~p"/pomoc"),
      preheader: @preheader
    }

    email =
      new()
      |> to(recipient)
      |> from(@sender)
      |> subject(@subject)
      |> html_body(html(assigns))
      |> text_body(text(assigns))

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  defp html(assigns) do
    to_html(~H"""
    <.email preheader={@preheader} figure={:invoice} logo={false}>
      <:headline>Dobrze, że jesteś</:headline>
      <.paragraph>{@greeting}</.paragraph>
      <.paragraph>{@intro}</.paragraph>
      <.paragraph>{@action.text}</.paragraph>
      <.button href={@action.url}>{@action.label}</.button>

      <.heading>{@status_heading}</.heading>
      <.paragraph :for={row <- @connections}>
        <span style={"font-weight:600; color:#{ink()};"}>{row.name}</span>
        <span style={"font-weight:600; color:#{row.color};"}>· {row.state}</span>
        <br />
        {row.text}
        <.text_link :if={row.guide_url} href={row.guide_url}>Instrukcja</.text_link>
      </.paragraph>

      <.heading>{@trial.heading}</.heading>
      <.paragraph>{@trial.emails}</.paragraph>
      <.paragraph>
        {@trial.chatgpt}
        <.text_link href={@chatgpt_url}>Zobacz wtyczkę</.text_link>
      </.paragraph>

      <.heading>Wolisz przejść przez to razem?</.heading>
      <.paragraph>
        {@meeting}
        <.text_link href={@meeting_url}>Wybierz termin</.text_link>
      </.paragraph>
      <.paragraph>
        Możesz też po prostu odpisać na tego maila.
      </.paragraph>
      <.paragraph>
        A gdy coś nie zadziała, zgłoś to przyciskiem „Feedback” w pasku bocznym aplikacji lub napisz do mnie 🙂
      </.paragraph>
      <%!-- Drawn on the white of the body, with a rounded edge: a tidy tile where a client in
      dark mode darkens the body around it. The alt signs the email when images are blocked. --%>
      <img
        src={@signature_url}
        width="122"
        height="34"
        alt="Stanisław"
        style={"display:block; width:122px; height:34px; margin:24px 0 8px -6px; border:0; border-radius:6px; font-family:#{font()}; font-size:16px; color:#{ink()};"}
      />
      <p style={"margin:0; font-family:#{font()}; font-size:15px; line-height:22px; font-weight:600; color:#{ink()};"}>
        Stanisław Madej
      </p>
      <p style={"margin:0; font-family:#{font()}; font-size:14px; line-height:22px; color:#{pebble()};"}>
        Firmowid · stanislaw@firmowid.pl
      </p>
      <:footer>
        <.note>
          Firmowid to produkt Alergeek Ventures Spółka z o.o.
          <.text_link href={@site_url}>firmowid.pl</.text_link>
          · <.text_link href={@help_url}>Pomoc</.text_link>
        </.note>
        <.note>
          Dostajesz tę wiadomość, bo na ten adres założono firmę w Firmowidzie.
        </.note>
      </:footer>
    </.email>
    """)
  end

  defp text(assigns) do
    connections =
      Enum.map_join(assigns.connections, "\n\n", fn row ->
        guide = if row.guide_url, do: "\nInstrukcja: #{row.guide_url}", else: ""
        "#{row.name}: #{row.state}\n#{row.text}#{guide}"
      end)

    """
    #{assigns.greeting}

    #{assigns.intro}

    #{assigns.action.text}

    #{assigns.action.label}: #{assigns.action.url}

    #{String.upcase(assigns.status_heading)}

    #{connections}

    #{String.upcase(assigns.trial.heading)}

    #{assigns.trial.emails}

    #{assigns.trial.chatgpt}
    #{assigns.chatgpt_url}

    WOLISZ PRZEJŚĆ PRZEZ TO RAZEM?

    #{assigns.meeting}
    #{assigns.meeting_url}

    Możesz też po prostu odpisać na tego maila.

    A gdy coś nie zadziała, zgłoś to przyciskiem „Feedback” w pasku bocznym aplikacji lub napisz do mnie 🙂

    Stanisław Madej
    Firmowid · stanislaw@firmowid.pl

    Firmowid to produkt Alergeek Ventures Spółka z o.o.
    #{assigns.site_url}

    Dostajesz tę wiadomość, bo na ten adres założono firmę w Firmowidzie.
    """
  end

  # Greets by the first name. An owner name that is an address, as accounts made
  # without one have, greets nobody by name.
  defp greeting(name) do
    case String.split(name || "", " ", trim: true) do
      [first | _] -> if String.contains?(first, "@"), do: "Cześć,", else: "Cześć #{first},"
      [] -> "Cześć,"
    end
  end

  defp step(%{ksef: :missing}), do: :ksef
  defp step(%{bank: :missing}), do: :bank
  defp step(_status), do: :ready

  # Until the first steps are done the app leads the owner back to them, so the
  # connection is made there; afterwards it lives in the settings.
  defp action(:ksef, organization) do
    %{
      text: "Zacznij od KSeF. Faktury kosztowe i sprzedażowe z ostatnich 30 dni pobiorą się same.",
      label: "Połącz KSeF",
      url:
        if(first_steps_done?(organization),
          do: url(~p"/ustawienia/ksef"),
          else: url(~p"/pierwsze-kroki?#{[krok: :ksef]}")
        )
    }
  end

  defp action(:bank, organization) do
    %{
      text:
        "Z KSeF już gotowe. Teraz podłącz konto firmowe, a przelewy same dopasują się do faktur. " <>
          "Dostęp jest tylko do odczytu, nie możemy zlecić żadnej płatności.",
      label: "Połącz konto bankowe",
      url:
        if(first_steps_done?(organization),
          do: url(~p"/ustawienia/konta-bankowe"),
          else: url(~p"/pierwsze-kroki?#{[krok: :bank]}")
        )
    }
  end

  defp action(:ready, _organization) do
    %{
      text: "KSeF i bank masz już za sobą. W skrzynce firmy czekają faktury i przelewy do przejrzenia.",
      label: "Otwórz skrzynkę firmy",
      url: url(~p"/skrzynka")
    }
  end

  # A company connected to both has started already and has nothing left waiting,
  # so its email offers help with the work rather than with the connections.
  @intro "tu Stanisław z Firmowida. Tworzymy go po to, żeby wspierać firmy w codziennej pracy. " <>
           "Dziękuję, że dajesz nam szansę, "

  defp intro(:ready), do: @intro <> "w razie pytań jestem pod ręką."
  defp intro(_step), do: @intro <> "chętnie pomogę Ci zacząć."

  defp status_heading(:ready), do: "Co już działa"
  defp status_heading(_step), do: "Co już działa, a co czeka"

  defp meeting(:ready), do: "Umów 15 minut. Pokażę, jak pracować ze skrzynką firmy, i odpowiem na pytania."

  defp meeting(_step),
    do: "Umów 15 minut. Pokażę na koncie demo, jak połączyć KSeF i konto bankowe, i odpowiem na pytania."

  # The emails about invoices and ChatGPT work on what KSeF and the bank bring in,
  # so a company still connecting them reads about both as what comes next.
  defp trial(:ready) do
    %{
      heading: "Na dobry początek",
      emails: "Przez pierwsze 60 dni, w okresie próbnym, wysyłamy Ci maile o nowych fakturach w KSeF.",
      chatgpt: "Możesz też pracować z Firmowidem w ChatGPT. Wtyczka jest darmowa."
    }
  end

  defp trial(_step) do
    %{
      heading: "Co zyskasz po połączeniu",
      emails:
        "Gdy połączysz KSeF i bank, przez pierwsze 60 dni, w okresie próbnym, " <>
          "wyślemy Ci maila o każdej nowej fakturze w KSeF.",
      chatgpt: "Wtedy możesz też pracować z Firmowidem w ChatGPT. Wtyczka jest darmowa."
    }
  end

  defp first_steps_done?(organization), do: not is_nil(organization.onboarding_completed_at)

  defp ksef_row(:connected) do
    %{
      name: "KSeF",
      state: "połączono",
      color: @done_color,
      text: "Faktury kosztowe i sprzedażowe pobierają się same.",
      guide_url: nil
    }
  end

  defp ksef_row(:connecting) do
    %{
      name: "KSeF",
      state: "łączenie trwa",
      color: @done_color,
      text: "Dokończy się samo, nie musisz nic robić.",
      guide_url: nil
    }
  end

  defp ksef_row(:missing) do
    %{
      name: "KSeF",
      state: "czeka na połączenie",
      color: @waiting_color,
      text: "Krok po kroku: jak nadać dostęp i co się wtedy pobierze.",
      guide_url: url(~p"/pomoc/polaczenie-z-ksef")
    }
  end

  defp bank_row(:connected) do
    %{
      name: "Konto bankowe",
      state: "połączono",
      color: @done_color,
      text: "Przelewy same dopasowują się do faktur.",
      guide_url: nil
    }
  end

  defp bank_row(:missing) do
    %{
      name: "Konto bankowe",
      state: "czeka na połączenie",
      color: @waiting_color,
      text: "Jak dać zgodę w banku i co dokładnie widzimy.",
      guide_url: url(~p"/pomoc/podlaczenie-konta-bankowego")
    }
  end
end
