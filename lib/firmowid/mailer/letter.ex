defmodule Firmowid.Mailer.Letter do
  @moduledoc """
  Shell and building blocks of the Firmowid 3.0 emails ("Maile" page in Figma): a grey
  canvas with a white card, the rust header band with a title and the Światowid
  figure, the body column and a footer, in light and dark mode.

  Dark mode works through classes switched in `prefers-color-scheme: dark` (Apple Mail,
  iOS Mail); clients without it keep the light inline colours. The header band only
  turns a darker rust in dark mode, because the Światowid drawing is black ink on a
  transparent background.
  """

  use Gettext, backend: Firmowid.Gettext
  use Phoenix.Component

  import Firmowid.Mailer.Components,
    only: [font: 0, logo_font: 0, font_face_css: 0, static_url: 1]

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  @doc """
  Makes the module an email built from these blocks: a function component with Firmowid's
  verified routes, the email helpers it draws with and `Swoosh.Email`. It still imports
  `FirmowidUI.Components.Link` itself when it draws links.
  """
  defmacro __using__(_opts) do
    quote do
      use Phoenix.Component

      use Phoenix.VerifiedRoutes,
        endpoint: FirmowidWeb.Core.Endpoint,
        router: FirmowidWeb.Core.Router

      import Firmowid.Mailer.Components, only: [font: 0, static_url: 1, to_html: 1]
      import Firmowid.Mailer.Letter
      import Phoenix.Component, except: [link: 1]
      import Swoosh.Email
    end
  end

  @canvas "#F5F5F5"
  @white "#FFFFFF"
  @band "#E6D7CE"
  @accent "#8B3F13"
  @ink "#1A1A1A"
  @text "#4E4E4E"
  @meta "#949494"
  @line "#DDDDDD"
  @subtle "#F5F5F5"

  @css """
  :root { color-scheme: light dark; supported-color-schemes: light dark; }
  body { margin: 0 !important; padding: 0 !important; width: 100% !important; }
  a[x-apple-data-detectors] { color: inherit !important; text-decoration: none !important; }
  .dark-only { display: none; }
  @media (prefers-color-scheme: dark) {
    .canvas { background: #000000 !important; }
    .bg { background: #1A1A1A !important; }
    .band { background: #D2936D !important; }
    .btn-outline { background: transparent !important; }
    .btn-outline-label { color: #FFFFFF !important; }
    .btn-dark { background: #F5F5F5 !important; }
    .btn-dark-label { color: #1A1A1A !important; }
    .ink { color: #F5F5F5 !important; }
    .text { color: #CCCCCC !important; }
    .line { border-color: #303030 !important; }
    .subtle { background: #303030 !important; }
    .light-only { display: none !important; }
    .dark-only { display: inline-block !important; }
  }
  @media only screen and (max-width: 640px) {
    .px { padding-left: 20px !important; padding-right: 20px !important; }
    .head-text { padding-left: 20px !important; }
    .head-fig { padding-right: 20px !important; }
    .canvas-pad { padding: 0 !important; }
    .card { border-radius: 0 !important; }
    .desktop-only { display: none !important; }
    .mobile-only { display: block !important; max-height: none !important; overflow: visible !important; }
  }
  """

  attr :title, :string, required: true, doc: "Text in the header band."
  attr :preheader, :string, required: true
  attr :css, :string, default: "", doc: "Extra CSS of the email, e.g. its own dark-mode classes."
  attr :lang, :string, default: "pl", doc: "Language of the email."
  slot :inner_block, required: true
  slot :footer, required: true

  @doc "Renders the whole email document around the body and footer slots."
  # sobelow_skip ["XSS.Raw"]
  # raw/1 only emits constant CSS and font URLs built from the endpoint's configured
  # host; HEEx cannot interpolate inside <style>, and no user input reaches it.
  def letter(assigns) do
    assigns =
      assign(assigns,
        style: font_face_css() <> @css <> assigns.css,
        figure_url: static_url("images/email/powitanie-swiatowid.png")
      )

    ~H"""
    <!doctype html>
    <html lang={@lang}>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="x-apple-disable-message-reformatting" />
        <meta name="format-detection" content="telephone=no, date=no, address=no, email=no" />
        <meta name="color-scheme" content="light dark" />
        <meta name="supported-color-schemes" content="light dark" />
        <title>Firmowid</title>
        {Phoenix.HTML.raw("<style>" <> @style <> "</style>")}
      </head>
      <body
        class="canvas"
        style={"margin:0; padding:0; background:#{canvas()}; -webkit-text-size-adjust:100%;"}
      >
        <div style="display:none; max-height:0; max-width:0; overflow:hidden; opacity:0; mso-hide:all; font-size:1px; line-height:1px;">
          {@preheader}
        </div>
        <%!-- The grey canvas sets the email apart from the mail client's own background. --%>
        <table
          role="presentation"
          width="100%"
          cellspacing="0"
          cellpadding="0"
          border="0"
          class="canvas"
          bgcolor={canvas()}
          style={"width:100%; background:#{canvas()}; border-collapse:collapse;"}
        >
          <tr>
            <td class="canvas-pad" align="center" style="padding:32px 16px;">
              <!--[if mso]><table role="presentation" width="680" cellspacing="0" cellpadding="0" border="0"><tr><td><![endif]-->
              <table
                role="presentation"
                width="100%"
                cellspacing="0"
                cellpadding="0"
                border="0"
                class="bg card"
                bgcolor={white()}
                style={"width:100%; max-width:680px; background:#{white()}; border-collapse:separate; border-radius:4px; overflow:hidden;"}
              >
                <tr>
                  <td class="band" bgcolor={band()} style={"background:#{band()}; padding:0;"}>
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
                          class="head-text"
                          valign="middle"
                          style={"padding:20px 0 20px 32px; font-family:#{title_font(@lang)}; font-size:24px; line-height:30px; font-weight:800; color:#000000;"}
                        >
                          {@title}
                        </td>
                        <td
                          class="head-fig"
                          width="96"
                          align="right"
                          valign="bottom"
                          style="width:96px; padding:7px 32px 0 0; font-size:0; line-height:0;"
                        >
                          <img
                            src={@figure_url}
                            width="64"
                            height="63"
                            alt=""
                            style="display:block; width:64px; height:63px; border:0;"
                          />
                        </td>
                      </tr>
                    </table>
                  </td>
                </tr>
                <tr>
                  <td class="px" style="padding:24px 32px 0; text-align:left;">
                    {render_slot(@inner_block)}
                  </td>
                </tr>
                <tr>
                  <td class="px" style="padding:32px 32px 40px; text-align:left;">
                    <div class="line" style={"border-top:1px solid #{line()}; padding-top:24px;"}>
                      {render_slot(@footer)}
                    </div>
                  </td>
                </tr>
              </table>
              <!--[if mso]></td></tr></table><![endif]-->
            </td>
          </tr>
        </table>
      </body>
    </html>
    """
  end

  # Lexend has no Cyrillic, so a Ukrainian title would mix it with a fallback font.
  # TODO(design-review): now Geist for Ukrainian titles; alternative: a Cyrillic display font.
  defp title_font("uk"), do: font()
  defp title_font(_lang), do: logo_font()

  attr :margin, :string, default: "0", doc: "CSS margin of the heading."
  slot :inner_block, required: true

  @doc "Section heading (h5: 18/25, medium)."
  def heading(assigns) do
    ~H"""
    <h2
      class="ink"
      style={"margin:#{@margin}; font-family:#{font()}; font-size:18px; line-height:25px; font-weight:500; color:#{ink()};"}
    >
      {render_slot(@inner_block)}
    </h2>
    """
  end

  attr :margin_top, :integer, default: 0
  attr :margin_bottom, :integer, default: 0
  slot :inner_block, required: true

  @doc "Body paragraph (sm: 14/21)."
  def paragraph(assigns) do
    ~H"""
    <p class="text" style={"margin:#{@margin_top}px 0 #{@margin_bottom}px; #{paragraph_style()}"}>
      {render_slot(@inner_block)}
    </p>
    """
  end

  attr :margin, :string, default: "32px 0"

  @doc "1px separator."
  def divider(assigns) do
    ~H"""
    <div
      class="line"
      style={"border-top:1px solid #{line()}; margin:#{@margin}; font-size:0; line-height:0;"}
    >
    </div>
    """
  end

  attr :href, :string, required: true
  attr :variant, :atom, default: :primary, values: [:primary, :outline, :dark]
  slot :inner_block, required: true

  @doc """
  Library "Main buttons" in Big (36px): rust primary or outline, or dark, the ink-black
  button of an email built around a single action; dark mode turns it light.
  """
  def button(assigns) do
    {fill, label, cell_class, label_class, border} = button_look(assigns.variant)

    assigns =
      assign(assigns,
        fill: fill,
        label: label,
        cell_class: cell_class,
        label_class: label_class,
        border: border
      )

    ~H"""
    <table
      role="presentation"
      cellspacing="0"
      cellpadding="0"
      border="0"
      style="border-collapse:separate; display:inline-table;"
    >
      <tr>
        <td
          class={@cell_class}
          align="center"
          bgcolor={@fill}
          style={"background:#{@fill}; border-radius:4px;#{@border}"}
        >
          <.link
            kind="unstyled"
            external={@href}
            target="_blank"
            class={@label_class}
            style={"display:block; padding:#{if @border == "", do: "8px 10px", else: "7px 10px"}; font-family:#{font()}; font-size:16px; line-height:20px; font-weight:500; color:#{@label}; text-decoration:none; border-radius:4px;"}
          >
            {render_slot(@inner_block)}
          </.link>
        </td>
      </tr>
    </table>
    """
  end

  # Fill, label colour, dark-mode classes of the cell and the label, and border of a variant.
  defp button_look(:primary), do: {accent(), white(), nil, nil, ""}

  defp button_look(:outline), do: {white(), ink(), "btn-outline", "btn-outline-label", " border:1px solid #{line()};"}

  defp button_look(:dark), do: {ink(), white(), "btn-dark", "btn-dark-label", ""}

  attr :href, :string, required: true
  slot :inner_block, required: true

  @doc "The email's action button, set apart from the text above it."
  def action(assigns) do
    ~H"""
    <%!-- font-size:0 drops the line box an inline button table would leave under itself. --%>
    <div style="padding-top:32px; font-size:0; line-height:0;">
      <.button href={@href}>{render_slot(@inner_block)}</.button>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, required: true

  @doc "A label and its value in one row, separated from the next row by a line."
  def detail_row(assigns) do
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
        <td
          class="line"
          width="160"
          valign="top"
          style={"width:160px; padding:10px 16px 10px 0; border-bottom:1px solid #{line()}; font-family:#{font()}; font-size:14px; line-height:21px; color:#{meta()};"}
        >
          {@label}
        </td>
        <td
          class="ink line"
          valign="top"
          style={"padding:10px 0; border-bottom:1px solid #{line()}; font-family:#{font()}; font-size:14px; line-height:21px; font-weight:500; color:#{ink()};"}
        >
          {@value}
        </td>
      </tr>
    </table>
    """
  end

  attr :label, :string, required: true
  attr :margin, :string, default: "24px 0 0", doc: "CSS margin of the block."
  slot :inner_block, required: true

  @doc """
  A short text from a person, such as the reason of a request, under a label. A line on
  its left sets it apart instead of quotation marks, which differ between languages.
  """
  def quotation(assigns) do
    ~H"""
    <div style={"margin:#{@margin};"}>
      <p style={"margin:0; font-family:#{font()}; font-size:14px; line-height:21px; color:#{meta()};"}>
        {@label}
      </p>
      <p
        class="ink line"
        style={"margin:8px 0 0; padding-left:12px; border-left:2px solid #{line()}; font-family:#{font()}; font-size:16px; line-height:24px; color:#{ink()};"}
      >
        {render_slot(@inner_block)}
      </p>
    </div>
    """
  end

  attr :text, :string, required: true, doc: "A translated sentence that contains `value`."

  attr :value, :string,
    required: true,
    doc: "The part of the text set in semibold, such as an address."

  @doc """
  Typesets a translated sentence and sets the value it names, such as the account's
  address, in semibold. The text is split before typesetting, so the value stays as given. The value comes through a Gettext placeholder, so it sits wherever
  the language puts it.
  """
  def emphasized(assigns) do
    [before, rest] = String.split(assigns.text, assigns.value, parts: 2)
    assigns = assign(assigns, before: typeset(before), rest: typeset_rest(rest))

    ~H"""
    {@before}<span class="ink" style={"font-weight:600; color:#{ink()};"}>{@value}</span>{@rest}
    """
  end

  @doc "Stanisław's handwritten signature, light and dark, with his name and address."
  def signature(assigns) do
    assigns =
      Map.merge(assigns, %{
        signature_url: static_url("images/email/podpis-stanislaw.png"),
        signature_dark_url: static_url("images/email/podpis-stanislaw-ciemny.png")
      })

    ~H"""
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
    """
  end

  attr :href, :string, required: true
  slot :inner_block, required: true

  @doc "Underlined, semibold link inside body text."
  def text_link(assigns) do
    ~H"""
    <.link
      kind="unstyled"
      external={@href}
      target="_blank"
      class="ink"
      style={"color:#{ink()}; font-weight:600; text-decoration:underline;"}
    >{render_slot(@inner_block)}</.link>
    """
  end

  attr :margin_bottom, :integer, default: 4
  slot :inner_block, required: true

  @doc "One line of the footer (xs: 12/17, medium)."
  def footer_line(assigns) do
    ~H"""
    <p style={"margin:0 0 #{@margin_bottom}px; font-family:#{font()}; font-size:12px; line-height:17px; font-weight:500; color:#{meta()};"}>
      {render_slot(@inner_block)}
    </p>
    """
  end

  attr :href, :string, required: true
  slot :inner_block, required: true

  @doc "Underlined link in the footer."
  def footer_link(assigns) do
    ~H"""
    <.link
      kind="unstyled"
      external={@href}
      target="_blank"
      class="text"
      style={"color:#{text()}; text-decoration:underline;"}
    >{render_slot(@inner_block)}</.link>
    """
  end

  attr :home_url, :string, required: true
  attr :help_url, :string, required: true

  attr :lang, :string,
    default: "pl",
    doc: "Language of the email; given explicitly, so the emails without translations stay Polish."

  @doc "Footer line with the company and the links to the site and help."
  def company_line(assigns) do
    assigns =
      Gettext.with_locale(Firmowid.Gettext, assigns.lang, fn ->
        assign(assigns,
          company: gettext("Firmowid is a product of Alergeek Ventures Spółka z o.o."),
          help: gettext("Help")
        )
      end)

    ~H"""
    <.footer_line>
      {@company}
      <.footer_link href={@home_url}>firmowid.pl</.footer_link>
      · <.footer_link href={@help_url}>{@help}</.footer_link>
    </.footer_line>
    """
  end

  attr :href, :string, required: true
  attr :lang, :string, default: "pl", doc: "Language of the email."

  @doc "Footer line with the address behind the button, for clients where the button does not work."
  def fallback_line(assigns) do
    assigns =
      assign(
        assigns,
        :label,
        Gettext.with_locale(Firmowid.Gettext, assigns.lang, fn ->
          gettext("If the button does not work, open")
        end)
      )

    ~H"""
    <.footer_line>
      {@label}
      <span style="word-break:break-all;"><.footer_link href={@href}>{@href}</.footer_link></span>
    </.footer_line>
    """
  end

  @doc "Language of an email to a recipient with this locale: Polish when they chose none."
  @spec recipient_lang(:pl | :en | :uk | nil) :: String.t()
  def recipient_lang(nil), do: "pl"
  def recipient_lang(locale), do: Atom.to_string(locale)

  @doc """
  An email from Stanisław, who signs the welcome and guidance emails, in the recipient's
  language (`in_language/2`): `build` gets the language and the greeting by first name and
  returns the subject, the HTML and the text.
  """
  @spec stanislaw_email(
          %{
            :email => String.t(),
            :first_name => String.t() | nil,
            :locale => :pl | :en | :uk | nil,
            optional(atom()) => term()
          },
          (String.t(), String.t() -> {String.t(), String.t(), String.t()})
        ) :: Swoosh.Email.t()
  def stanislaw_email(%{email: email, first_name: first_name, locale: locale}, build) do
    in_language(locale, fn lang ->
      {subject, html, text} = build.(lang, greeting(first_name))

      Swoosh.Email.new(
        to: email,
        from: {gettext("Stanisław from Firmowid"), "stanislaw@firmowid.pl"},
        subject: subject,
        html_body: html,
        text_body: text
      )
    end)
  end

  # A member who joined by invite may have no name on their membership.
  defp greeting(nil), do: gettext("Hi,")
  defp greeting(first_name), do: gettext("Hi %{name},", name: first_name)

  @doc """
  Runs `build` with the language of a recipient with this locale (`recipient_lang/1`) as the
  Gettext and Cldr locale, so texts, dates and amounts follow it; `build` gets the language.
  """
  @spec in_language(:pl | :en | :uk | nil, (String.t() -> result)) :: result when result: var
  def in_language(locale, build) do
    lang = recipient_lang(locale)

    Gettext.with_locale(Firmowid.Gettext, lang, fn ->
      Firmowid.Cldr.with_locale(lang, fn -> build.(lang) end)
    end)
  end

  @doc """
  Glues the first word of every sentence to the next one with a no-break space, so a
  line never ends with a lone word that starts a new sentence ("…gmail.com. Jeśli").
  The start of the text counts as a sentence start, which also covers a sentence that
  follows a separately rendered fragment, like a link or a bold address.
  """
  @spec typeset(String.t()) :: String.t()
  def typeset(text), do: Regex.replace(~r/(?:^|(?<=[.!?] ))(\S+) /u, text, "\\1\u00A0")

  @doc "A gross amount in złoty as billing emails give it, such as \"11,07 zł brutto\"."
  @spec gross_pln(Decimal.t()) :: String.t()
  def gross_pln(amount) do
    gettext("%{amount} gross",
      amount: :PLN |> Money.new(amount) |> Money.to_string!(no_fraction_if_integer: true)
    )
  end

  # typeset/1 for the text after an emphasized value: it continues the sentence, so its
  # start is no sentence start.
  defp typeset_rest(text), do: Regex.replace(~r/(?<=[.!?] )(\S+) /u, text, "\\1\u00A0")

  @doc "Inline style of body text, for paragraphs built outside `paragraph/1`."
  @spec paragraph_style() :: String.t()
  def paragraph_style, do: "font-family:#{font()}; font-size:14px; line-height:21px; color:#{text()};"

  @doc "Card background (white)."
  @spec white() :: String.t()
  def white, do: @white

  @doc "Primary action colour (rust-700)."
  @spec accent() :: String.t()
  def accent, do: @accent

  @doc "Strongest text (grey-900); dark mode swaps it through the `ink` class."
  @spec ink() :: String.t()
  def ink, do: @ink

  @doc "Body text (grey-700); dark mode swaps it through the `text` class."
  @spec text() :: String.t()
  def text, do: @text

  @doc "Secondary text (grey-500), the same in both modes."
  @spec meta() :: String.t()
  def meta, do: @meta

  @doc "Separator (grey-200); dark mode swaps it through the `line` class."
  @spec line() :: String.t()
  def line, do: @line

  @doc "Quiet fill of chips and number badges (grey-100); dark mode swaps it through the `subtle` class."
  @spec subtle() :: String.t()
  def subtle, do: @subtle

  defp canvas, do: @canvas
  defp band, do: @band
end
