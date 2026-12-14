defmodule Firmowid.Core.ChatgptPluginEmail do
  @moduledoc """
  The email from Stanisław that shows what the Firmowid plugin in ChatGPT does and leads
  to adding it. The welcome email has only one sentence about the plugin; this one shows
  the three prompts of the plugin's card in ChatGPT, styled like ChatGPT, and three things
  to do with it, each beside a drawing.

  It promises only what the plugin's tools do (`FirmowidMcp`): issuing an invoice to KSeF
  after a click in Firmowid's window, matching transfers with invoices and comparing
  costs month by month. The email is in Polish only, like the plugin's feature page
  (`/funkcje/chatgpt`).

  `build/1` returns the email without sending it;
  `Firmowid.Core.Workers.ChatgptPluginEmailWorker` delivers it. The layout follows the
  Analysis email (`Firmowid.Analysis.AnnouncementEmail`).
  """

  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: FirmowidWeb.Core.Endpoint, router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components, only: [font: 0, static_url: 1, to_html: 1]
  import Firmowid.Mailer.Letter
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]
  import Swoosh.Email

  @booking_url "https://cal.com/stanislawmadej/firmowid-onboarding"
  @plugin_url "https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a"

  @subject "Używasz ChatGPT? Wystawisz w nim fakturę do KSeF"
  @preheader "Firmowid jest pluginem w ChatGPT, także w darmowym planie."
  @intro "Firmowid działa w ChatGPT jako oficjalny plugin: pytasz o firmę zwykłymi słowami, a odpowiedź przychodzi z Twoich faktur i przelewów."

  # The prompts on the plugin's card in ChatGPT; the third one shortened.
  @prompts [
    "Które faktury sprzedażowe są po terminie i o ile dni?",
    "Chcę wystawić fakturę dla firmy. Zapytaj mnie o dane.",
    "Które koszty rosną po cichu w ostatnich miesiącach?"
  ]

  @sections [
    %{
      title: "Faktura do KSeF",
      text: "Opisz ją w rozmowie, a wyślij kliknięciem w oknie Firmowida.",
      art: :invoice
    },
    %{
      title: "Przelewy bez faktur",
      text: "Zapytaj, którym przelewom brakuje dokumentu, i połącz je z fakturami.",
      art: :transfer
    },
    %{
      title: "Koszty, które rosną",
      text: "Porównaj miesiące i znajdź koszty, które rosną po cichu.",
      art: :costs
    }
  ]

  @reassurance "Plugin działa w darmowym ChatGPT i w każdym planie Firmowida. Haseł do KSeF ani do banku ChatGPT nie dostaje."

  # ChatGPT's light look: grey prompt bubbles, a blue mention and a black arrow.
  @bubble "#F4F4F4"
  @mention "#0169CC"
  @chat_ink "#0D0D0D"

  # Quiet shapes of the drawings beside the sections, as in the Analysis email.
  @shape "#DDDDDD"
  @rust_800 "#662905"
  @rust_600 "#9C5D39"
  @rust_400 "#DEA785"
  @teal_300 "#8BC9C9"
  @teal_600 "#578383"

  @css """
  @media (prefers-color-scheme: dark) {
    .fill-ink { background: #F5F5F5 !important; }
    .mention { color: #7FA7FF !important; }
    .chat-arrow { background: #F5F5F5 !important; color: #1A1A1A !important; }
  }
  @media only screen and (max-width: 640px) {
    .section-gap { padding-left: 12px !important; padding-right: 12px !important; }
  }
  """

  @doc "The email's subject."
  @spec subject() :: String.t()
  def subject, do: @subject

  @doc "Builds the email for `recipient`."
  @spec build(%{email: String.t(), first_name: String.t() | nil}) :: Swoosh.Email.t()
  def build(%{email: email, first_name: first_name}) do
    greeting = greeting(first_name)

    new()
    |> to(email)
    |> from({"Stanisław z Firmowida", "stanislaw@firmowid.pl"})
    |> subject(@subject)
    |> html_body(greeting |> html() |> to_html())
    |> text_body(plain_text(greeting))
  end

  # A member who joined by invite may have no name on their membership.
  defp greeting(nil), do: "Cześć,"
  defp greeting(first_name), do: "Cześć #{first_name},"

  defp html(greeting) do
    assigns = %{
      greeting: greeting,
      css: @css,
      preheader: @preheader,
      intro: @intro,
      prompts: @prompts,
      sections: @sections,
      reassurance: @reassurance,
      plugin_url: @plugin_url,
      guide_url: url(~p"/funkcje/chatgpt"),
      booking_url: @booking_url,
      logo_url: static_url("images/email/chatgpt.png"),
      logo_dark_url: static_url("images/email/chatgpt-ciemny.png"),
      head_url: static_url("images/email/firmowid-head.png"),
      signature_url: static_url("images/email/podpis-stanislaw.png"),
      signature_dark_url: static_url("images/email/podpis-stanislaw-ciemny.png"),
      home_url: url(~p"/"),
      pomoc_url: url(~p"/pomoc")
    }

    ~H"""
    <.letter title={@greeting} preheader={@preheader} css={@css} lang="pl">
      <.paragraph>{typeset(@intro)}</.paragraph>

      <.chat_card
        prompts={@prompts}
        logo_url={@logo_url}
        logo_dark_url={@logo_dark_url}
        head_url={@head_url}
      />

      <div style="padding:36px 0 0; text-align:center;">
        <.button href={@plugin_url} variant={:dark}>Dodaj Firmowida do ChatGPT&nbsp;&nbsp;→</.button>
      </div>
      <.divider margin="40px 0 0" />
      <.sections sections={@sections} />

      <div style="padding:40px 0 0;">
        <.paragraph>{typeset(@reassurance)}</.paragraph>
      </div>
      <div style="padding:16px 0 0;">
        <.paragraph>
          Jak go podłączyć, pokazujemy na zrzutach ekranu:
          <.text_link href={@guide_url}>Instrukcja krok po kroku</.text_link>
        </.paragraph>
      </div>

      <.divider margin="40px 0" />
      <.heading margin="0 0 12px">Wolisz przejść przez to razem?</.heading>
      <.paragraph>
        {typeset(
          "Zarezerwuj 15 minut, a pokażę Ci plugin na koncie demonstracyjnym i odpowiem na pytania."
        )}
        <.text_link href={@booking_url}>Wybierz termin</.text_link>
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
      <p style={"margin:0; font-family:#{font()}; font-size:14px; line-height:21px; color:#{meta()};"}>
        Firmowid ·
        <.link
          kind="unstyled"
          mailto="stanislaw@firmowid.pl"
          style={"color:#{meta()}; text-decoration:none;"}
        >stanislaw@firmowid.pl</.link>
      </p>

      <:footer>
        <.company_line home_url={@home_url} help_url={@pomoc_url} lang="pl" />
      </:footer>
    </.letter>
    """
  end

  attr :prompts, :list, required: true
  attr :logo_url, :string, required: true
  attr :logo_dark_url, :string, required: true
  attr :head_url, :string, required: true

  # The plugin's card as ChatGPT shows it: the ChatGPT logo and the prompts that start a chat.
  defp chat_card(assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:collapse; margin:32px 0 0;"
    >
      <tr>
        <td style="padding:0 0 18px;">
          <table
            role="presentation"
            cellspacing="0"
            cellpadding="0"
            border="0"
            style="border-collapse:collapse;"
          >
            <tr>
              <td valign="middle" style="padding:0; font-size:0; line-height:0;">
                <img
                  class="light-only"
                  src={@logo_url}
                  width="22"
                  height="22"
                  alt="ChatGPT"
                  style="display:inline-block; width:22px; height:22px; border:0;"
                />
                <img
                  class="dark-only"
                  src={@logo_dark_url}
                  width="22"
                  height="22"
                  alt="ChatGPT"
                  style="width:22px; height:22px; border:0; mso-hide:all;"
                />
              </td>
              <td
                valign="middle"
                class="ink"
                style={"padding:0 0 0 8px; font-family:#{font()}; font-size:16px; line-height:22px; font-weight:600; color:#{chat_ink()};"}
              >
                ChatGPT
              </td>
              <td
                valign="middle"
                style={"padding:0 0 0 10px; font-family:#{font()}; font-size:13px; line-height:22px; color:#{meta()};"}
              >
                ·&nbsp;&nbsp;plugin Firmowid
              </td>
            </tr>
          </table>
        </td>
      </tr>
      <tr :for={prompt <- @prompts}>
        <td style="padding:0 0 10px;">
          <table
            role="presentation"
            width="100%"
            cellspacing="0"
            cellpadding="0"
            border="0"
            style="border-collapse:separate;"
          >
            <tr>
              <td
                class="subtle"
                bgcolor={bubble()}
                style={"background:#{bubble()}; border-radius:16px; padding:12px 12px 12px 16px;"}
              >
                <table
                  role="presentation"
                  width="100%"
                  cellspacing="0"
                  cellpadding="0"
                  border="0"
                  style="border-collapse:collapse;"
                >
                  <tr>
                    <td
                      valign="middle"
                      class="ink"
                      style={"padding:0; font-family:#{font()}; font-size:15px; line-height:22px; color:#{chat_ink()};"}
                    >
                      <img
                        src={@head_url}
                        width="18"
                        height="18"
                        alt=""
                        style="width:18px; height:18px; border-radius:9px; vertical-align:-3px; border:0;"
                      />&nbsp;<span
                        class="mention"
                        style={"color:#{mention()}; font-weight:500;"}
                      >Firmowid</span>
                      {prompt}
                    </td>
                    <td
                      width="40"
                      valign="middle"
                      align="right"
                      style="width:40px; padding:0 0 0 12px;"
                    >
                      <div
                        class="chat-arrow"
                        style={"width:30px; height:30px; border-radius:15px; background:#{chat_ink()}; color:#{white()}; font-family:#{font()}; font-size:15px; line-height:30px; text-align:center;"}
                      >
                        →
                      </div>
                    </td>
                  </tr>
                </table>
              </td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
    """
  end

  attr :sections, :list, required: true

  # One section under another, its drawing and its text half the width each; the drawings
  # alternate sides, so the eye zigzags down.
  defp sections(assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:collapse; margin:40px 0 0;"
    >
      <tr :for={{section, index} <- Enum.with_index(@sections)}>
        <td style={"padding:#{if index == 0, do: 0, else: 36}px 0 0;"}>
          <table
            role="presentation"
            width="100%"
            cellspacing="0"
            cellpadding="0"
            border="0"
            style="border-collapse:collapse;"
          >
            <tr>
              <%= if rem(index, 2) == 0 do %>
                <.art_cell art={section.art} />
                <.text_cell section={section} padding="0 0 0 24px" />
              <% else %>
                <.text_cell section={section} padding="0 24px 0 0" />
                <.art_cell art={section.art} />
              <% end %>
            </tr>
          </table>
        </td>
      </tr>
    </table>
    """
  end

  attr :section, :map, required: true
  attr :padding, :string, required: true

  defp text_cell(assigns) do
    ~H"""
    <td class="section-gap" width="50%" valign="middle" style={"width:50%; padding:#{@padding};"}>
      <p
        class="ink"
        style={"margin:0; font-family:#{font()}; font-size:16px; line-height:21px; font-weight:500; color:#{ink()};"}
      >
        {@section.title}
      </p>
      <p
        class="text"
        style={"margin:4px 0 0; font-family:#{font()}; font-size:15px; line-height:21px; color:#{text()};"}
      >
        {typeset(@section.text)}
      </p>
    </td>
    """
  end

  attr :art, :atom, required: true

  defp art_cell(assigns) do
    ~H"""
    <td width="50%" valign="middle" style="width:50%; padding:0;" aria-hidden="true">
      <div style="max-width:220px; margin:0 auto;">
        <.art kind={@art} />
      </div>
    </td>
    """
  end

  attr :kind, :atom, required: true

  # Drawings without words or amounts.
  defp art(%{kind: :invoice} = assigns) do
    ~H"""
    <div
      class="line"
      style={"width:128px; box-sizing:border-box; padding:12px; border:1px solid #{shape()}; border-radius:6px;"}
    >
      <.bar width={55} colour={ink()} ink />
      <.gap px={10} />
      <.bar width={90} colour={shape()} />
      <.gap px={6} />
      <.bar width={70} colour={shape()} />
      <.gap px={12} />
      <div
        class="fill-ink"
        style={"width:100%; height:20px; border-radius:4px; background:#{ink()}; font-size:0; line-height:0;"}
      >
        &nbsp;
      </div>
    </div>
    """
  end

  defp art(%{kind: :transfer} = assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:collapse;"
    >
      <tr>
        <td width="62%" style="width:62%; padding:0;"><.bar width={100} colour={shape()} /></td>
        <td></td>
        <td width="22%" style="width:22%; padding:0;"><.bar width={100} colour={ink()} ink /></td>
      </tr>
    </table>
    <div style={"padding:6px 0 6px 4px; font-family:#{font()}; font-size:14px; line-height:14px; color:#{teal_600()};"}>
      ↕
    </div>
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:collapse;"
    >
      <tr>
        <td width="16" valign="middle" style="width:16px; padding:0;">
          <div style={"width:16px; height:16px; border-radius:8px; background:#{teal_600()}; color:#{white()}; font-family:#{font()}; font-size:10px; line-height:16px; text-align:center;"}>
            ✓
          </div>
        </td>
        <td valign="middle" style="padding:0 0 0 8px;"><.bar width={60} colour={teal_300()} /></td>
      </tr>
    </table>
    """
  end

  defp art(%{kind: :costs} = assigns) do
    assigns =
      assign(assigns,
        columns: [
          {14, @rust_400},
          {18, @rust_400},
          {21, @rust_400},
          {26, @rust_600},
          {31, @rust_600},
          {38, @rust_800}
        ]
      )

    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style={"border-collapse:collapse; border-bottom:1px solid #{shape()};"}
    >
      <tr>
        <td
          :for={{height, colour} <- @columns}
          valign="bottom"
          height="44"
          style="height:44px; padding:0 4% 6px;"
        >
          <div style={"height:#{height}px; background:#{colour}; border-radius:2px 2px 0 0; font-size:0; line-height:0;"}>
            &nbsp;
          </div>
        </td>
      </tr>
    </table>
    """
  end

  attr :width, :integer, required: true
  attr :colour, :string, required: true
  attr :ink, :boolean, default: false, doc: "whether it is ink, which dark mode turns light"

  defp bar(assigns) do
    ~H"""
    <div
      class={[@ink && "fill-ink"]}
      style={"width:#{@width}%; height:6px; border-radius:3px; background:#{@colour}; font-size:0; line-height:0;"}
    >
      &nbsp;
    </div>
    """
  end

  attr :px, :integer, required: true

  defp gap(assigns) do
    ~H"""
    <div style={"height:#{@px}px; font-size:0; line-height:0;"}>&nbsp;</div>
    """
  end

  defp plain_text(greeting) do
    prompts = Enum.map_join(@prompts, "\n", &"- @Firmowid #{&1}")
    sections = Enum.map_join(@sections, "\n", &"#{&1.title}: #{lower_first(&1.text)}")

    """
    #{greeting}

    #{@intro}

    Na przykład:
    #{prompts}

    Dodaj Firmowida do ChatGPT: #{@plugin_url}

    #{sections}

    #{@reassurance}
    Instrukcja krok po kroku: #{url(~p"/funkcje/chatgpt")}

    Wolisz przejść przez to razem? Zarezerwuj 15 minut: #{@booking_url}

    Stanisław Madej
    Firmowid · stanislaw@firmowid.pl
    """
  end

  defp lower_first(<<first::utf8, rest::binary>>), do: String.downcase(<<first::utf8>>) <> rest

  defp bubble, do: @bubble
  defp mention, do: @mention
  defp chat_ink, do: @chat_ink
  defp shape, do: @shape
  defp teal_300, do: @teal_300
  defp teal_600, do: @teal_600
end
