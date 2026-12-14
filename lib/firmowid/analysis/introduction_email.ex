defmodule Firmowid.Analysis.IntroductionEmail do
  @moduledoc """
  The email from Stanisław that introduces the Analysis to the members who can open it.

  With KSeF and a bank account connected and a closed month, it shows the company's own
  strip of where every 100 zł of income went this year (`story_of/2` of
  `FirmowidWeb.Analysis.Components.PeriodDetails`, the strip the page shows), worded for a
  profit or a loss. Before the first closed month it shows an example strip and says the
  Analysis counts the company once a month closes. Without KSeF or a bank account it
  shows the example and leads to what is missing, KSeF first. The email is in Polish
  only, like the Analysis texts it was written with.

  `build/2` returns the email without sending it; `Firmowid.Guidance.Emails.Analysis`
  decides the variant and when it goes out. The layout follows the welcome email
  (`Firmowid.Mailer.Letter`).
  """

  use Firmowid.Mailer.Letter

  import FirmowidUI.Components.Link

  @booking_url "https://cal.com/stanislawmadej/firmowid-onboarding"

  @subject "Ile zostaje z każdych 100 zł? Analiza jest już w Firmowidzie"

  # Colours of the strip, as `PeriodDetails` draws it: the three largest costs, the rest and
  # what stayed, and the amount of a loss.
  @rust_800 "#662905"
  @rust_600 "#9C5D39"
  @rust_400 "#DEA785"
  @rust_200 "#E6D7CE"
  @teal_600 "#578383"
  @teal_50 "#F0F7F7"
  @brick_700 "#A22A2A"

  # Quiet shapes of the drawings beside the sections.
  @shape "#DDDDDD"
  @shape_dark "#B5B5B5"
  @teal_300 "#8BC9C9"
  @teal_100 "#CEE6E6"
  @teal_800 "#455E5E"

  @css """
  @media (prefers-color-scheme: dark) {
    .fill-ink { background: #F5F5F5 !important; }
  }
  @media only screen and (max-width: 640px) {
    .section-gap { padding-left: 12px !important; padding-right: 12px !important; }
  }
  """

  # The example strip of a service company, as on the Analysis feature page.
  @example %{
    period: "Przykład · Styczeń – październik",
    kept: 23,
    spent: 77,
    segments: [
      %{label: "Wynagrodzenia i ZUS", share: 38.0, tone: {:expenses, 0}},
      %{label: "Podwykonawcy", share: 19.0, tone: {:expenses, 1}},
      %{label: "Lokal i media", share: 11.0, tone: {:expenses, 2}},
      %{label: "Reszta · 7 kategorii", share: 9.0, tone: {:expenses, 3}},
      %{label: "zostaje w firmie", share: 23.0, tone: :kept}
    ]
  }

  @typedoc """
  What the email shows: the company's own strip (`story_of/2` of `PeriodDetails`) for the
  months `period` names, after a profit or a loss; the example before the first closed
  month; or the example and the connection still missing: KSeF, while `bank?` says
  whether the bank account already is, or the bank account.
  """
  @type content ::
          %{variant: :profit | :loss, story: map(), period: String.t(), last_year?: boolean()}
          | %{variant: :first_month}
          | %{variant: :connect_ksef, bank?: boolean()}
          | %{variant: :connect_bank}

  @doc "Builds the email for `recipient` with the given `content`."
  @spec build(
          %{
            required(:email) => String.t(),
            required(:first_name) => String.t() | nil,
            optional(atom()) => term()
          },
          content()
        ) :: Swoosh.Email.t()
  def build(%{email: email, first_name: first_name}, content) do
    content = Map.put(content(content), :greeting, greeting(first_name))

    new()
    |> to(email)
    |> from({"Stanisław z Firmowida", "stanislaw@firmowid.pl"})
    |> subject(@subject)
    |> html_body(content |> html() |> to_html())
    |> text_body(plain_text(content))
  end

  defp content(%{variant: :profit, story: story, period: period, last_year?: last_year?}) do
    %{
      variant: :profit,
      preheader: "Policzyliśmy to z Twoich faktur i przelewów.",
      intro:
        if(last_year?,
          do: "Mamy w Firmowidzie nową zakładkę: Analizę. Policzyła już, ile zostało w Twojej firmie w zeszłym roku:",
          else: "Mamy w Firmowidzie nową zakładkę: Analizę. Policzyła już, ile zostaje w Twojej firmie w tym roku:"
        ),
      caption: "Twoja firma · #{period}",
      strip: story,
      button: %{label: "Zobacz, na co idą koszty", url: url(~p"/analiza")},
      sections: [
        %{
          title: "Kategorie",
          text: "Kliknij kategorię i zobacz, kto się na nią składa.",
          art: :categories
        },
        %{title: "Trendy", text: "Wynik każdego miesiąca, także dla projektu.", art: :trend},
        %{
          title: "Szybkie sprawdzenie",
          text: "Potwierdź kategorie, których Firmowid nie jest pewien.",
          art: :check
        }
      ]
    }
  end

  defp content(%{variant: :loss, story: story, period: period, last_year?: last_year?}) do
    %{
      variant: :loss,
      preheader: "Policzyliśmy to z Twoich faktur i przelewów.",
      intro:
        if(last_year?,
          do: "Mamy w Firmowidzie nową zakładkę: Analizę. Policzyła już, jak wyglądał zeszły rok w Twojej firmie:",
          else: "Mamy w Firmowidzie nową zakładkę: Analizę. Policzyła już, jak wygląda ten rok w Twojej firmie:"
        ),
      caption: "Twoja firma · #{period}",
      strip: story,
      button: %{label: "Zobacz, na co idą pieniądze", url: url(~p"/analiza")},
      sections: [
        %{
          title: "Kategorie",
          text: "Kliknij kategorię i zobacz, kto się na nią składa.",
          art: :categories
        },
        %{title: "Trendy", text: "Zobacz, które miesiące były najsłabsze.", art: :weak_trend},
        %{title: "Asystent AI", text: "Zapytaj, gdzie da się zaoszczędzić.", art: :assistant}
      ]
    }
  end

  defp content(%{variant: :first_month}) do
    %{
      variant: :connect,
      preheader: "Pierwsze liczby Twojej firmy zobaczysz po zamknięciu miesiąca.",
      intro:
        "Mamy w Firmowidzie nową zakładkę: Analizę. Pokazuje, ile z każdych 100 zł przychodu zostaje w firmie i na co idzie reszta. Twoją firmę policzy, gdy zamknie się pierwszy miesiąc z przychodem i kosztami. Tak to wygląda w przykładowej firmie:",
      caption: @example.period,
      strip: @example,
      button: %{label: "Otwórz Analizę", url: url(~p"/analiza")},
      sections: [
        transfers_section(),
        %{
          title: "Szybkie sprawdzenie",
          text: "Potwierdź kategorie, których Firmowid nie jest pewien.",
          art: :check
        }
      ]
    }
  end

  defp content(%{variant: :connect_ksef, bank?: bank?}) do
    connect(
      "Połącz KSeF, a Firmowid policzy to za Ciebie.",
      %{label: "Połącz KSeF", url: url(~p"/ustawienia/ksef")},
      [
        %{
          title: "Połącz KSeF",
          text: "Faktury kosztowe i sprzedażowe pobiorą się same.",
          art: :invoice
        },
        if(bank?, do: transfers_section(), else: bank_section())
      ]
    )
  end

  defp content(%{variant: :connect_bank}) do
    connect(
      "Połącz bank, a Firmowid policzy to za Ciebie.",
      %{label: "Połącz konto", url: url(~p"/ustawienia/konta-bankowe")},
      [bank_section(), transfers_section()]
    )
  end

  # The example strip and the connection still missing.
  defp connect(preheader, button, sections) do
    %{
      variant: :connect,
      preheader: preheader,
      intro:
        "Mamy w Firmowidzie nową zakładkę: Analizę. Pokazuje, ile z każdych 100 zł przychodu zostaje w firmie i na co idzie reszta. Tak to wygląda w przykładowej firmie:",
      caption: @example.period,
      strip: @example,
      button: button,
      sections: sections
    }
  end

  defp transfers_section do
    %{
      title: "Dopasuj przelewy",
      text: "Pewne pary łączą się same, resztę zatwierdzisz albo pominiesz w Skrzynce.",
      art: :transfer
    }
  end

  defp bank_section, do: %{title: "Połącz bank", text: "Dostęp tylko do odczytu, bez płatności.", art: :bank}

  # An admin who joined by invite may have no name on their membership.
  defp greeting(nil), do: "Cześć,"
  defp greeting(first_name), do: "Cześć #{first_name},"

  defp sentence(%{kept: kept}) when is_integer(kept), do: {"Z każdych 100 zł przychodu zostało", "#{kept} zł", @teal_600}

  defp sentence(%{spent: spent}), do: {"Na każde 100 zł przychodu wydano", "#{spent} zł", @brick_700}

  defp html(content) do
    {before, amount, tone} = sentence(content.strip)

    assigns =
      Map.merge(content, %{
        css: @css,
        before: before,
        amount: amount,
        amount_tone: tone,
        parts: parts(content.strip.segments),
        help_url: url(~p"/pomoc/analiza-podsumowanie-i-trendy"),
        booking_url: @booking_url,
        signature_url: static_url("images/email/podpis-stanislaw.png"),
        signature_dark_url: static_url("images/email/podpis-stanislaw-ciemny.png"),
        home_url: url(~p"/"),
        pomoc_url: url(~p"/pomoc")
      })

    ~H"""
    <.letter title={@greeting} preheader={@preheader} css={@css} lang="pl">
      <.paragraph>{typeset(@intro)}</.paragraph>

      <div style="padding:32px 0 0;">
        <p style={"margin:0 0 4px; font-family:#{font()}; font-size:12px; line-height:17px; font-weight:500; color:#{meta()};"}>
          {@caption}
        </p>
        <p
          class="ink"
          style={"margin:0 0 20px; font-family:#{font()}; font-size:20px; line-height:26px; font-weight:500; color:#{ink()};"}
        >
          {@before}
          <span style={"background:#{@amount_tone}; color:#{teal_50()}; border-radius:4px; padding:0 8px; white-space:nowrap;"}>{@amount}</span>.
        </p>
        <.strip parts={@parts} />
        <p style={"margin:16px 0 0; font-family:#{font()}; font-size:12px; line-height:20px; color:#{meta()};"}>
          <span :for={part <- @parts} style="white-space:nowrap; margin-right:12px;">
            <span style={"display:inline-block; width:7px; height:7px; background:#{part.colour}; border-radius:2px;"}></span>
            {part.label}
          </span>
        </p>
      </div>

      <%= if @variant == :connect do %>
        <.sections sections={@sections} />
        <.main_button button={@button} />
      <% else %>
        <.main_button button={@button} />
        <.divider margin="40px 0 0" />
        <.sections sections={@sections} />
        <div style="padding:40px 0 0;">
          <.paragraph>
            Co dokładnie liczy Analiza, opisaliśmy w pomocy:
            <.text_link href={@help_url}>Jak czytać liczby</.text_link>
          </.paragraph>
        </div>
      <% end %>

      <%= if @variant == :loss do %>
        <div style="padding:16px 0 0;">
          <.paragraph>
            {typeset(
              "Chcesz przejrzeć to razem? Zarezerwuj 15 minut, a pokażę Ci Analizę na koncie demonstracyjnym i odpowiem na pytania."
            )}
            <.text_link href={@booking_url}>Wybierz termin</.text_link>
          </.paragraph>
        </div>
      <% else %>
        <.divider margin="40px 0" />
        <.heading margin="0 0 12px">Wolisz przejść przez to razem?</.heading>
        <.paragraph>
          {typeset(
            "Zarezerwuj 15 minut, a pokażę Ci Analizę na koncie demonstracyjnym i odpowiem na pytania."
          )}
          <.text_link href={@booking_url}>Wybierz termin</.text_link>
        </.paragraph>
      <% end %>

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

  # The strip's parts in whole per cent of its width, each at least one, so a small cost stays visible.
  defp parts(segments) do
    total = segments |> Enum.map(& &1.share) |> Enum.sum()

    Enum.map(segments, fn segment ->
      %{
        label: segment.label,
        colour: colour(segment.tone),
        width: max(round(segment.share / total * 100), 1)
      }
    end)
  end

  defp colour({:expenses, index}), do: Enum.at([@rust_800, @rust_600, @rust_400], index, @rust_200)

  defp colour(:kept), do: @teal_600

  attr :parts, :list, required: true

  # A table, so the strip shows in every mail client without images; 2px gaps part the colours.
  defp strip(assigns) do
    assigns = assign(assigns, last: length(assigns.parts) - 1)

    ~H"""
    <table
      role="presentation"
      width="100%"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:separate; border-spacing:2px 0; margin:0 -2px;"
    >
      <tr>
        <td
          :for={{part, index} <- Enum.with_index(@parts)}
          width={"#{part.width}%"}
          height="40"
          bgcolor={part.colour}
          style={"height:40px; background:#{part.colour}; border-radius:#{radius(index, @last)}; font-size:0; line-height:0;"}
        >
          &nbsp;
        </td>
      </tr>
    </table>
    """
  end

  defp radius(0, 0), do: "4px"
  defp radius(0, _last), do: "4px 0 0 4px"
  defp radius(last, last), do: "0 4px 4px 0"
  defp radius(_index, _last), do: "0"

  attr :button, :map, required: true

  defp main_button(assigns) do
    ~H"""
    <div style="padding:36px 0 0; text-align:center;">
      <.button href={@button.url} variant={:dark}>{@button.label}&nbsp;&nbsp;→</.button>
    </div>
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
    <td
      class="section-gap"
      width="50%"
      valign="middle"
      style={"width:50%; padding:#{@padding};"}
    >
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

  # Drawings without words or amounts: they show what a section does, the strip above the numbers.
  defp art(%{kind: :categories} = assigns) do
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
        <td width="10" valign="middle" style="width:10px; padding:0;">
          <div style={"width:10px; height:10px; border-radius:2px; background:#{rust_800()}; font-size:0; line-height:0;"}>
            &nbsp;
          </div>
        </td>
        <td valign="middle" style="padding:0 0 0 8px;"><.bar width={100} colour={ink()} ink /></td>
      </tr>
      <tr>
        <td></td>
        <td style="padding:10px 0 0 8px;">
          <.bar width={80} colour={shape()} />
          <.gap px={8} />
          <.bar width={55} colour={shape()} />
          <.gap px={8} />
          <.bar width={68} colour={shape()} />
        </td>
      </tr>
    </table>
    """
  end

  defp art(%{kind: kind} = assigns) when kind in [:trend, :weak_trend] do
    columns =
      if kind == :trend,
        do: Enum.map([22, 30, 18, 34, 26, 38], &{&1, teal_600()}),
        else: [
          {22, teal_600()},
          {12, brick_700()},
          {30, teal_600()},
          {10, brick_700()},
          {18, teal_600()},
          {26, teal_600()}
        ]

    assigns = assign(assigns, columns: columns)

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

  defp art(%{kind: :check} = assigns) do
    ~H"""
    <.bar width={55} colour={ink()} ink />
    <.gap px={12} />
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
          width="58%"
          style={"width:58%; padding:7px 8px; border:1px dashed #{rust_600()}; border-radius:4px;"}
        >
          <.bar width={100} colour={rust_400()} />
        </td>
        <td></td>
        <td width="24" align="center" valign="middle" style="width:24px; padding:0;">
          <div style={"width:24px; height:22px; border-radius:4px; background:#{accent()}; color:#{white()}; font-family:#{font()}; font-size:13px; line-height:22px; text-align:center;"}>
            ✓
          </div>
        </td>
      </tr>
    </table>
    """
  end

  defp art(%{kind: :assistant} = assigns) do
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
        <td width="30%" style="width:30%; padding:0;"></td>
        <td
          style={"padding:9px 10px; background:#{subtle()}; border-radius:10px 10px 2px 10px;"}
          class="subtle"
        >
          <.bar width={100} colour={shape_dark()} />
          <.gap px={6} />
          <.bar width={60} colour={shape_dark()} />
        </td>
      </tr>
    </table>
    <.gap px={10} />
    <div style="width:78%;">
      <.bar width={100} colour={shape()} />
      <.gap px={6} />
      <.bar width={85} colour={shape()} />
      <.gap px={6} />
      <.bar width={50} colour={shape()} />
    </div>
    """
  end

  defp art(%{kind: :bank} = assigns) do
    ~H"""
    <div style={"width:96px; height:58px; box-sizing:border-box; padding:10px; border-radius:6px; background:#{teal_800()};"}>
      <div style={"width:18px; height:13px; border-radius:2px; background:#{teal_100()}; font-size:0; line-height:0;"}>
        &nbsp;
      </div>
      <.gap px={9} />
      <div style={"width:70%; height:5px; border-radius:3px; background:#{teal_300()}; font-size:0; line-height:0;"}>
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

  defp art(%{kind: :invoice} = assigns) do
    ~H"""
    <div
      style={"width:84px; box-sizing:border-box; padding:10px; border:1px solid #{shape()}; border-radius:4px;"}
      class="line"
    >
      <.bar width={60} colour={ink()} ink />
      <.gap px={8} />
      <.bar width={90} colour={shape()} />
      <.gap px={6} />
      <.bar width={70} colour={shape()} />
      <.gap px={6} />
      <.bar width={80} colour={shape()} />
      <.gap px={10} />
      <.bar width={40} colour={teal_300()} />
    </div>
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
    {before, amount, _tone} = sentence(content.strip)

    sections = Enum.map_join(content.sections, "\n", &"#{&1.title}: #{lower_first(&1.text)}")

    figures =
      if content.variant == :connect,
        do: "#{content.intro} #{before} #{amount}.",
        else: "#{content.intro} #{lower_first(before)} #{amount}."

    help =
      if content.variant == :connect,
        do: "",
        else: "\nJak czytać liczby: #{url(~p"/pomoc/analiza-podsumowanie-i-trendy")}\n"

    """
    #{content.greeting}

    #{figures}

    #{content.button.label}: #{content.button.url}

    #{sections}
    #{help}
    Wolisz przejść przez to razem? Zarezerwuj 15 minut: #{@booking_url}

    Stanisław Madej
    Firmowid · stanislaw@firmowid.pl
    """
  end

  defp lower_first(<<first::utf8, rest::binary>>), do: String.downcase(<<first::utf8>>) <> rest

  defp rust_800, do: @rust_800
  defp rust_600, do: @rust_600
  defp rust_400, do: @rust_400
  defp teal_50, do: @teal_50
  defp teal_100, do: @teal_100
  defp teal_300, do: @teal_300
  defp teal_600, do: @teal_600
  defp teal_800, do: @teal_800
  defp brick_700, do: @brick_700
  defp shape, do: @shape
  defp shape_dark, do: @shape_dark
end
