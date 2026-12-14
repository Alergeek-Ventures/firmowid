defmodule Firmowid.Billing.AssistantEmail do
  @moduledoc """
  The email from Stanisław that shows the assistant to the admins of a company on the Free
  plan, ten days before its welcome period ends, and invites them to the Przedsiębiorca plan.

  It opens with an example conversation drawn as the assistant shows it (the user's bubble,
  the answer and the invoice card of `FirmowidWeb.Assistant.Components.Invoice`, without its
  buttons, so the email keeps one action). A company that never had a Stripe subscription
  buys with the free 60 days (`trial?`); one that had it pays from the start. The email is
  in Polish only.

  `build/2` returns the email without sending it;
  `Firmowid.Billing.Workers.AssistantEmailWorker` delivers it. The layout follows the
  welcome email (`Firmowid.Mailer.Letter`).
  """

  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: FirmowidWeb.Core.Endpoint, router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components, only: [font: 0, static_url: 1, to_html: 1]
  import Firmowid.Mailer.Letter
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]
  import Swoosh.Email

  alias Firmowid.Billing.PlanCatalog

  @booking_url "https://cal.com/stanislawmadej/firmowid-onboarding"

  @subject "Wystawisz fakturę jednym zdaniem? Asystent w Firmowidzie"
  @preheader "Piszesz, co zrobić. Asystent przygotowuje, Ty zatwierdzasz."

  # Colours of the assistant's conversation and of the drawings beside the sections.
  @grey_200 "#DDDDDD"
  @grey_600 "#707070"
  @grey_700 "#4E4E4E"
  @grey_800 "#303030"
  @shape "#EEEEEE"
  @teal_300 "#8BC9C9"
  @teal_600 "#578383"
  @teal_700 "#455E5E"
  @rust_400 "#DEA785"
  @rust_200 "#E6D7CE"
  @rust_600 "#9C5D39"

  @css """
  @media (prefers-color-scheme: dark) {
    .fill-ink { background: #F5F5F5 !important; }
    .bubble { background: transparent !important; }
    .amount { color: #8BC9C9 !important; }
    .item-meta { color: #B5B5B5 !important; }
  }
  @media only screen and (max-width: 640px) {
    .section-gap { padding-left: 12px !important; padding-right: 12px !important; }
    .thumb { display: none !important; }
  }
  """

  # The example invoice of the conversation: a web studio's two items of November again.
  @items [
    %{
      name: "Projekt strony internetowej",
      meta: "1 usł. × 4 000,00 zł netto",
      gross: "4 920,00 zł"
    },
    %{name: "Opieka techniczna", meta: "10 godz. × 150,00 zł netto", gross: "1 845,00 zł"}
  ]

  @sections [
    %{
      title: "Przelewy",
      text: "Dopasuje przelewy z banku do faktur, a Ty to zatwierdzisz.",
      art: :transfer
    },
    %{
      title: "Czas pracy",
      text: "Wpisze godziny w projekt albo złoży wniosek o urlop.",
      art: :hours
    },
    %{title: "Podatki", text: "Policzy, ile podatku zapłacisz w tym roku.", art: :taxes}
  ]

  @doc """
  Builds the email for `recipient`; `trial?` says whether buying the plan starts with the
  free 60 days.
  """
  @spec build(%{email: String.t(), first_name: String.t() | nil}, boolean()) :: Swoosh.Email.t()
  def build(%{email: email, first_name: first_name}, trial?) do
    content = content(greeting(first_name), trial?)

    new()
    |> to(email)
    |> from({"Stanisław z Firmowida", "stanislaw@firmowid.pl"})
    |> subject(@subject)
    |> html_body(content |> html() |> to_html())
    |> text_body(plain_text(content))
  end

  @doc "The email's subject."
  @spec subject() :: String.t()
  def subject, do: @subject

  defp content(greeting, trial?) do
    plan = PlanCatalog.plan_with(:assistant)
    %{monthly_price_pln: monthly, yearly_price_pln: yearly} = PlanCatalog.plan!(plan)

    {button, price} =
      if trial?,
        do:
          {"Wypróbuj przez 60 dni za darmo",
           "Asystent jest w planie Przedsiębiorca: #{monthly} zł netto miesięcznie, a pierwsze 60 dni są za darmo. " <>
             "Kartę podajesz przy zakupie, a do końca próby możesz zrezygnować bez opłat."},
        else:
          {"Przejdź na plan Przedsiębiorca",
           "Asystent jest w planie Przedsiębiorca: #{monthly} zł netto miesięcznie albo #{yearly} zł netto za rok. " <>
             "Zrezygnujesz w każdej chwili."}

    %{
      greeting: greeting,
      intro: "W Firmowidzie jest Asystent: piszesz zwykłym zdaniem, co trzeba zrobić, a on przygotowuje to w aplikacji.",
      question: "Wystaw fakturę dla Studio Pixel za grudzień, tak jak w listopadzie.",
      answer: "Przygotowałem fakturę z tymi samymi pozycjami co w listopadzie. Sprawdź ją i zatwierdź.",
      consent: "Każdą zmianę zatwierdzasz sam. Bez Twojej zgody Asystent niczego nie zapisuje.",
      button: %{label: button, url: url(~p"/ustawienia/abonament")},
      price: price,
      ksef:
        "Za 10 dni kończą się też maile o nowych fakturach w KSeF, które dostajesz od założenia konta. W płatnych planach zostają.",
      sections: @sections
    }
  end

  # An admin who joined by invite may have no name on their membership.
  defp greeting(nil), do: "Cześć,"
  defp greeting(first_name), do: "Cześć #{first_name},"

  defp html(content) do
    assigns =
      Map.merge(content, %{
        css: @css,
        preheader: @preheader,
        items: @items,
        booking_url: @booking_url,
        assistant_icon_url: static_url("images/email/asystent.png"),
        signature_url: static_url("images/email/podpis-stanislaw.png"),
        signature_dark_url: static_url("images/email/podpis-stanislaw-ciemny.png"),
        home_url: url(~p"/"),
        pomoc_url: url(~p"/pomoc")
      })

    ~H"""
    <.letter title={@greeting} preheader={@preheader} css={@css} lang="pl">
      <.paragraph>{typeset(@intro)}</.paragraph>

      <div style="padding:32px 0 0;">
        <p style={"margin:0 0 12px; font-family:#{font()}; font-size:12px; line-height:17px; font-weight:500; color:#{meta()};"}>
          Przykład · Asystent w Firmowidzie
        </p>
        <.conversation
          question={@question}
          answer={@answer}
          items={@items}
          icon_url={@assistant_icon_url}
        />
        <p style={"margin:16px 0 0 40px; font-family:#{font()}; font-size:12px; line-height:20px; color:#{grey_600()};"}>
          {typeset(@consent)}
        </p>
      </div>

      <div style="padding:36px 0 0; text-align:center;">
        <.button href={@button.url} variant={:dark}>{@button.label}&nbsp;&nbsp;→</.button>
      </div>
      <.divider margin="40px 0 0" />
      <.sections sections={@sections} />

      <div style="padding:40px 0 0;">
        <.paragraph>{typeset(@price)}</.paragraph>
      </div>
      <div style="padding:12px 0 0;">
        <.paragraph>{typeset(@ksef)}</.paragraph>
      </div>

      <.divider margin="40px 0" />
      <.heading margin="0 0 12px">Wolisz zobaczyć to na żywo?</.heading>
      <.paragraph>
        {typeset(
          "Zarezerwuj 15 minut, a pokażę Ci Asystenta na koncie demonstracyjnym i odpowiem na pytania."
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

  attr :question, :string, required: true
  attr :answer, :string, required: true
  attr :items, :list, required: true
  attr :icon_url, :string, required: true

  # The user's bubble on the right, the assistant's avatar, answer and invoice card below, in
  # tables so every mail client lays them out.
  defp conversation(assigns) do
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
        <td width="15%" style="width:15%; padding:0;"></td>
        <td align="right" style="padding:0;">
          <span
            class="bubble ink"
            style={"display:inline-block; text-align:left; border:1px solid #{grey_200()}; border-radius:16px; background:#{white()}; padding:8px 12px; font-family:#{font()}; font-size:16px; line-height:24px; color:#{ink()};"}
          >
            {@question}
          </span>
        </td>
      </tr>
    </table>
    <div style="height:24px; line-height:24px; font-size:0;">&nbsp;</div>
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:collapse;"
    >
      <tr>
        <td width="28" valign="top" style="width:28px; padding:0;">
          <img
            src={@icon_url}
            width="28"
            height="28"
            alt=""
            style="display:block; width:28px; height:28px; border:0; border-radius:4px;"
          />
        </td>
        <td valign="top" style="padding:2px 0 0 12px;">
          <p
            class="text"
            style={"margin:0; font-family:#{font()}; font-size:16px; line-height:24px; color:#{grey_800()};"}
          >
            {typeset(@answer)}
          </p>
          <div style="height:12px; line-height:12px; font-size:0;">&nbsp;</div>
          <.invoice_card items={@items} />
        </td>
      </tr>
    </table>
    """
  end

  attr :items, :list, required: true

  defp invoice_card(assigns) do
    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      class="line"
      style={"border-collapse:separate; border:1px solid #{grey_200()}; border-radius:8px;"}
    >
      <tr>
        <td
          class="thumb"
          width="120"
          valign="top"
          style="width:120px; padding:12px 0 14px 12px;"
          aria-hidden="true"
        >
          <div style={"width:120px; height:164px; box-sizing:border-box; border:1px solid #{grey_200()}; border-radius:4px; background:#{white()}; padding:12px 10px;"}>
            <.bar width={45} colour={ink()} ink />
            <.gap px={10} />
            <.bar width={70} colour={grey_200()} />
            <.gap px={5} />
            <.bar width={55} colour={grey_200()} />
            <.gap px={14} />
            <.bar width={100} colour={shape()} />
            <.gap px={5} />
            <.bar width={100} colour={shape()} />
            <.gap px={5} />
            <.bar width={100} colour={shape()} />
          </div>
        </td>
        <td valign="top" style="padding:14px 16px;">
          <table
            role="presentation"
            width="100%"
            cellspacing="0"
            cellpadding="0"
            border="0"
            style="border-collapse:collapse;"
          >
            <tr>
              <td style="padding:0;">
                <p
                  class="ink"
                  style={"margin:0; font-family:#{font()}; font-size:14px; line-height:19px; font-weight:600; color:#{ink()};"}
                >
                  Faktura VAT FV 12/2026
                </p>
                <p style={"margin:0; font-family:#{font()}; font-size:14px; line-height:20px; color:#{grey_600()};"}>
                  Studio Pixel sp. z o.o.
                </p>
              </td>
              <td align="right" valign="top" style="padding:0;">
                <span
                  class="ink"
                  style={"display:inline-block; border:1px solid #{grey_200()}; border-radius:4px; padding:6px 7px; font-family:#{font()}; font-size:14px; line-height:14px; font-weight:500; color:#{ink()}; white-space:nowrap;"}
                >
                  Podgląd
                </span>
              </td>
            </tr>
          </table>
          <div style="height:8px; line-height:8px; font-size:0;">&nbsp;</div>
          <table
            role="presentation"
            width="100%"
            cellspacing="0"
            cellpadding="0"
            border="0"
            style={"border-collapse:collapse; border-top:1px solid #{grey_200()}; border-bottom:1px solid #{grey_200()};"}
          >
            <tr :for={{item, index} <- Enum.with_index(@items)}>
              <td
                style={"padding:8px 0; #{row_border(index)}font-family:#{font()}; font-size:14px; line-height:20px; color:#{ink()};"}
                class="ink"
              >
                {item.name}<br />
                <span class="item-meta" style={"font-size:12px; color:#{grey_700()};"}>{item.meta}</span>
              </td>
              <td
                align="right"
                valign="top"
                class="amount"
                style={"padding:8px 0; #{row_border(index)}font-family:#{font()}; font-size:14px; line-height:20px; font-weight:500; color:#{teal_700()}; white-space:nowrap;"}
              >
                {item.gross}
              </td>
            </tr>
          </table>
          <div style="height:8px; line-height:8px; font-size:0;">&nbsp;</div>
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
                class="ink"
                style={"padding:0; font-family:#{font()}; font-size:14px; line-height:20px; font-weight:500; color:#{ink()};"}
              >
                Do zapłaty<br />
                <span style={"font-size:12px; font-weight:400; color:#{grey_600()};"}>netto 5 500,00 zł · VAT 1 265,00 zł</span>
              </td>
              <td
                align="right"
                class="ink"
                style={"padding:0; font-family:#{font()}; font-size:16px; font-weight:600; color:#{ink()}; white-space:nowrap;"}
              >
                6 765,00 zł
              </td>
            </tr>
          </table>
          <p style={"margin:8px 0 0; font-family:#{font()}; font-size:14px; line-height:20px; color:#{grey_600()};"}>
            Sprzedaż 31.12.2026 · termin 14.01.2027
          </p>
        </td>
      </tr>
    </table>
    """
  end

  attr :sections, :list, required: true

  # One section under another, its drawing and its text half the width each; the drawings
  # alternate sides, as in the email about the Analysis.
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
        <td width="62%" style="width:62%; padding:0;"><.bar width={100} colour={grey_200()} /></td>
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

  defp art(%{kind: :hours} = assigns) do
    assigns =
      assign(assigns,
        rows: [
          [teal_600(), teal_600(), teal_600(), teal_300(), shape()],
          [teal_600(), rust_400(), rust_400(), shape(), shape()]
        ]
      )

    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="4"
      cellpadding="0"
      border="0"
      style="border-collapse:separate;"
    >
      <tr :for={row <- @rows}>
        <td
          :for={colour <- row}
          height="26"
          bgcolor={colour}
          style={"height:26px; background:#{colour}; border-radius:3px; font-size:0; line-height:0;"}
        >
          &nbsp;
        </td>
      </tr>
    </table>
    """
  end

  defp art(%{kind: :taxes} = assigns) do
    columns = [
      {14, rust_600()},
      {18, rust_600()},
      {16, rust_600()},
      {20, rust_200()},
      {22, rust_200()},
      {24, rust_200()}
    ]

    assigns = assign(assigns, columns: columns)

    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style={"border-collapse:collapse; border-bottom:1px solid #{grey_200()};"}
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

  defp plain_text(content) do
    sections = Enum.map_join(content.sections, "\n", &"#{&1.title}: #{lower_first(&1.text)}")

    """
    #{content.greeting}

    #{content.intro}

    Przykład:
    Ty: #{content.question}
    Asystent: #{content.answer}

    #{content.consent}

    #{content.button.label}: #{content.button.url}

    #{sections}

    #{content.price}

    #{content.ksef}

    Wolisz zobaczyć to na żywo? Zarezerwuj 15 minut: #{@booking_url}

    Stanisław Madej
    Firmowid · stanislaw@firmowid.pl
    """
  end

  defp row_border(0), do: ""
  defp row_border(_index), do: "border-top:1px solid #{@grey_200}; "

  defp lower_first(<<first::utf8, rest::binary>>), do: String.downcase(<<first::utf8>>) <> rest

  defp grey_200, do: @grey_200
  defp grey_600, do: @grey_600
  defp grey_700, do: @grey_700
  defp grey_800, do: @grey_800
  defp shape, do: @shape
  defp teal_300, do: @teal_300
  defp teal_600, do: @teal_600
  defp teal_700, do: @teal_700
  defp rust_200, do: @rust_200
  defp rust_400, do: @rust_400
  defp rust_600, do: @rust_600
end
