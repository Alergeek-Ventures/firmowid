defmodule Firmowid.Core.WelcomeEmail do
  @moduledoc """
  Welcome email from Stanisław for a new company, in four variants that follow the
  KSeF and bank connections: both pending, one of them connected, or both connected.

  `build/2` returns the email without sending it, so the caller decides when to
  deliver it with `Firmowid.Mailer`. The layout follows the "Maile" page of the
  Firmowid 3.0 Figma file, in light and dark mode.
  """

  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: FirmowidWeb.Core.Endpoint, router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components, only: [font: 0, static_url: 1, to_html: 1]
  import Firmowid.Mailer.Letter
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]
  import Swoosh.Email

  @type status :: :connected | :pending

  @subject "Dobrze, że jesteś"
  @sender {"Stanisław z Firmowida", "stanislaw@firmowid.pl"}
  @booking_url "https://cal.com/stanislawmadej/firmowid-onboarding"
  @chatgpt_plugin_url "https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a"

  @badge_done "#D0E6CE"

  @css """
  @media (prefers-color-scheme: dark) {
    .badge-done { background: #2D432B !important; }
  }
  """

  @doc """
  Builds the welcome email for `recipient`, worded for the current KSeF and bank
  connections. While the company is still in the first steps (`first_steps?: true`),
  the connect buttons lead back to the matching first step instead of the settings.
  """
  @spec build(
          %{email: String.t(), first_name: String.t() | nil},
          %{ksef: status(), bank: status(), first_steps?: boolean()}
        ) :: Swoosh.Email.t()
  def build(%{email: email, first_name: first_name}, %{ksef: ksef, bank: bank, first_steps?: first_steps?}) do
    pending = Enum.count([ksef, bank], &(&1 == :pending))
    ready? = pending == 0

    content = %{
      greeting: greeting(first_name),
      intro: intro(ready?),
      heading: steps_heading(pending),
      steps: steps(ksef, bank, first_steps?),
      help: help(ready?)
    }

    new()
    |> to(email)
    |> from(@sender)
    |> subject(@subject)
    |> html_body(content |> html() |> to_html())
    |> text_body(plain_text(content))
  end

  # The first step still to do gets the filled button, the ones after it an outline one.
  defp steps(ksef, bank, first_steps?) do
    integrations = [ksef_step(ksef, first_steps?), bank_step(bank, first_steps?)]

    all =
      if Enum.all?(integrations, & &1.done?),
        do: integrations ++ [inbox_step()],
        else: integrations

    first_open = Enum.find(all, &(not &1.done?))

    all
    |> Enum.with_index(1)
    |> Enum.map(fn {step, number} ->
      variant = if step == first_open, do: :primary, else: :outline

      step
      |> Map.put(:number, number)
      |> Map.update!(:button, &(&1 && Map.put(&1, :variant, variant)))
    end)
  end

  defp ksef_step(:connected, _first_steps?),
    do: %{
      done?: true,
      title: "KSeF połączony",
      text: "Faktury kosztowe i sprzedażowe pobierają się same.",
      link: nil,
      button: nil
    }

  defp ksef_step(:pending, first_steps?) do
    %{
      done?: false,
      title: "Połącz KSeF",
      text: "Faktury kosztowe i sprzedażowe z ostatnich 30 dni pobiorą się same.",
      link: %{label: "Instrukcja krok po kroku", url: url(~p"/pomoc/polaczenie-z-ksef")},
      button: %{
        label: "Połącz KSeF",
        url:
          if(first_steps?,
            do: url(~p"/pierwsze-kroki?krok=ksef"),
            else: url(~p"/ustawienia/ksef")
          )
      }
    }
  end

  defp bank_step(:connected, _first_steps?),
    do: %{
      done?: true,
      title: "Konto bankowe połączone",
      text: "Przelewy same dopasowują się do faktur.",
      link: nil,
      button: nil
    }

  defp bank_step(:pending, first_steps?) do
    %{
      done?: false,
      title: "Połącz konto bankowe",
      text: "Przelewy same dopasują się do faktur. Dostęp jest tylko do odczytu, nie zlecimy żadnej płatności.",
      link: %{label: "Jak dać zgodę w banku", url: url(~p"/pomoc/podlaczenie-konta-bankowego")},
      button: %{
        label: "Połącz konto",
        url:
          if(first_steps?,
            do: url(~p"/pierwsze-kroki?krok=bank"),
            else: url(~p"/ustawienia/konta-bankowe")
          )
      }
    }
  end

  defp inbox_step do
    %{
      done?: false,
      title: "Przejrzyj skrzynkę firmy",
      text:
        "Faktury i przelewy czekają do przejrzenia. Przez pierwsze 60 dni wysyłamy Ci też maile o nowych fakturach w KSeF.",
      link: nil,
      button: %{label: "Otwórz skrzynkę", url: url(~p"/skrzynka")}
    }
  end

  # An admin who joined by invite may have no name on their membership.
  defp greeting(nil), do: "Cześć,"
  defp greeting(first_name), do: "Cześć #{first_name},"

  defp intro(ready?) do
    ending = if ready?, do: "w razie pytań jestem pod ręką.", else: "chętnie pomogę Ci zacząć."

    "tu Stanisław z Firmowida. Tworzymy go po to, żeby wspierać firmy w codziennej pracy. " <>
      "Dziękuję, że dajesz nam szansę, " <> ending
  end

  defp steps_heading(2), do: "Na start dwa kroki"
  defp steps_heading(1), do: "Został jeden krok"
  defp steps_heading(0), do: "Gotowe, czas na skrzynkę"

  defp help(ready?) do
    demo =
      if ready?,
        do: "Umów 15 minut, a pokażę, jak pracować ze skrzynką firmy, i odpowiem na pytania.",
        else: "Umów 15 minut, a pokażę wszystko na koncie demo i odpowiem na pytania."

    chatgpt =
      if ready?,
        do: [
          %{
            text: "Pracujesz w ChatGPT? Wtyczka Firmowida jest darmowa.",
            link: %{label: "Zobacz wtyczkę", url: @chatgpt_plugin_url}
          }
        ],
        else: []

    [%{text: demo, link: %{label: "Wybierz termin", url: @booking_url}}] ++
      chatgpt ++
      [
        %{
          text:
            "Możesz też po prostu odpisać na tego maila. A gdy coś nie zadziała, zgłoś to przyciskiem „Feedback” w aplikacji 🙂",
          link: nil
        }
      ]
  end

  defp html(content) do
    assigns =
      Map.merge(content, %{
        css: @css,
        signature_url: static_url("images/email/podpis-stanislaw.png"),
        signature_dark_url: static_url("images/email/podpis-stanislaw-ciemny.png"),
        check_url: static_url("images/email/ikona-check.png"),
        check_dark_url: static_url("images/email/ikona-check-ciemna.png"),
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      })

    ~H"""
    <.letter title={@greeting} preheader={@heading} css={@css}>
      <.paragraph>{typeset(@intro)}</.paragraph>

      <.heading margin="32px 0 16px">{@heading}</.heading>
      <.step
        :for={step <- @steps}
        step={step}
        last?={step.number == length(@steps)}
        check_url={@check_url}
        check_dark_url={@check_dark_url}
      />

      <.divider />

      <.heading margin="0 0 12px">Wolisz przejść przez to razem?</.heading>
      <.paragraph
        :for={{item, index} <- Enum.with_index(@help)}
        margin_bottom={if index < length(@help) - 1, do: 12, else: 0}
      >
        {typeset(item.text)}
        <%= if item.link do %>
          <.text_link href={item.link.url}>{typeset(item.link.label)}</.text_link>
        <% end %>
      </.paragraph>

      <%!-- Spacing sits on the wrapper: Apple Mail drops margins on images. --%>
      <div style="padding:32px 0 8px; font-size:0; line-height:0;">
        <img
          class="light-only"
          src={@signature_url}
          width="115"
          height="27"
          alt="Stanisław"
          style="display:inline-block; width:115px; height:27px; border:0;"
        />
        <img
          class="dark-only"
          src={@signature_dark_url}
          width="115"
          height="27"
          alt="Stanisław"
          style="width:115px; height:27px; border:0; mso-hide:all;"
        />
      </div>
      <p
        class="ink"
        style={"margin:0; font-family:#{font()}; font-size:14px; line-height:21px; font-weight:500; color:#{ink()};"}
      >
        Stanisław Madej
      </p>
      <%!-- A real mailto link, so Apple Mail does not turn the address into a blue one. --%>
      <p style={"margin:0; font-family:#{font()}; font-size:14px; line-height:21px; color:#{meta()};"}>
        Firmowid ·
        <.link
          kind="unstyled"
          mailto="stanislaw@firmowid.pl"
          style={"color:#{meta()}; text-decoration:none;"}
        >stanislaw@firmowid.pl</.link>
      </p>

      <:footer>
        <.company_line home_url={@home_url} help_url={@help_url} />
        <.footer_line margin_bottom={0}>
          Dostajesz tę wiadomość, bo na ten adres założono firmę w Firmowidzie.
        </.footer_line>
      </:footer>
    </.letter>
    """
  end

  attr :step, :map, required: true
  attr :last?, :boolean, required: true
  attr :check_url, :string, required: true
  attr :check_dark_url, :string, required: true

  defp step(assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style={"border-collapse:collapse; margin:0 0 #{if @last?, do: 0, else: 24}px;"}
    >
      <tr>
        <td width="24" valign="top" style="width:24px; padding:0;">
          <%!-- A fixed 24×24 cell centres the number or the tick; margins and padding on
          images are not reliable in Apple Mail. --%>
          <table
            role="presentation"
            cellspacing="0"
            cellpadding="0"
            border="0"
            style="border-collapse:separate;"
          >
            <tr>
              <td
                class={[if(@step.done?, do: "badge-done", else: "subtle")]}
                width="24"
                height="24"
                align="center"
                valign="middle"
                style={"width:24px; height:24px; padding:0; border-radius:12px; background:#{if @step.done?, do: badge_done(), else: subtle()}; text-align:center; font-family:#{font()}; font-size:#{if @step.done?, do: 0, else: 14}px; line-height:#{if @step.done?, do: 0, else: 24}px; font-weight:500; color:#{ink()};"}
              >
                <%= if @step.done? do %>
                  <img
                    class="light-only"
                    src={@check_url}
                    width="16"
                    height="16"
                    alt="Gotowe"
                    style="display:inline-block; width:16px; height:16px; border:0; vertical-align:middle;"
                  />
                  <img
                    class="dark-only"
                    src={@check_dark_url}
                    width="16"
                    height="16"
                    alt=""
                    style="width:16px; height:16px; border:0; vertical-align:middle; mso-hide:all;"
                  />
                <% else %>
                  <span class="ink" style={"color:#{ink()};"}>{@step.number}</span>
                <% end %>
              </td>
            </tr>
          </table>
        </td>
        <td width="12" style="width:12px; padding:0; font-size:0; line-height:0;">&nbsp;</td>
        <td valign="middle" style="padding:0;">
          <p
            class="ink"
            style={"margin:0; font-family:#{font()}; font-size:16px; line-height:20px; font-weight:500; color:#{ink()};"}
          >
            {@step.title}
          </p>
          <p
            class="text"
            style={"margin:4px 0 0; max-width:413px; font-family:#{font()}; font-size:14px; line-height:21px; color:#{text()};"}
          >
            {typeset(@step.text)}
            <%= if @step.link do %>
              <.text_link href={@step.link.url}>{typeset(@step.link.label)}</.text_link>
            <% end %>
          </p>
          <%!-- Phones get the button under the text; the right-hand cell is hidden there. --%>
          <div
            :if={@step.button}
            class="mobile-only"
            style="display:none; max-height:0; overflow:hidden; mso-hide:all; padding-top:16px;"
          >
            <.button href={@step.button.url} variant={@step.button.variant}>{@step.button.label}</.button>
          </div>
        </td>
        <td
          :if={@step.button}
          class="desktop-only"
          align="right"
          valign="middle"
          style="padding:0 0 0 16px; white-space:nowrap;"
        >
          <.button href={@step.button.url} variant={@step.button.variant}>{@step.button.label}</.button>
        </td>
      </tr>
    </table>
    """
  end

  defp plain_text(content) do
    steps =
      Enum.map_join(content.steps, "\n\n", fn step ->
        mark = if step.done?, do: "✓", else: "#{step.number}."
        link = if step.link, do: "\n#{step.link.label}: #{step.link.url}", else: ""
        button = if step.button, do: "\n#{step.button.label}: #{step.button.url}", else: ""
        "#{mark} #{step.title}\n#{step.text}#{link}#{button}"
      end)

    help =
      Enum.map_join(content.help, "\n\n", fn item ->
        if item.link,
          do: "#{typeset(item.text)}\n#{typeset(item.link.label)}: #{item.link.url}",
          else: item.text
      end)

    """
    #{content.greeting}

    #{content.intro}

    #{content.heading}

    #{steps}

    Wolisz przejść przez to razem?

    #{help}

    Stanisław Madej
    Firmowid · stanislaw@firmowid.pl
    """
  end

  defp badge_done, do: @badge_done
end
