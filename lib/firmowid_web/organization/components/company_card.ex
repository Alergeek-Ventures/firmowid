defmodule FirmowidWeb.Organization.Components.CompanyCard do
  @moduledoc """
  The company card of onboarding: a sheet of paper with the company's register
  data that collects ink stamps as the setup steps are done.
  """
  use FirmowidWeb, :html

  alias Firmowid.Core.LegalForm
  alias FirmowidWeb.Analysis.Utilities.Industry
  alias Phoenix.LiveView.Rendered

  # Length of the circle a stamp's text runs along (radius 52, see the `-ring` path).
  @ring_length 326

  # Lucide icon paths drawn inside the stamps' own SVG.
  @icons %{
    receipt:
      ~s(<path d="M13 16H8M14 8H8M16 12H8"/><path d="M4 3a1 1 0 0 1 1-1 1.3 1.3 0 0 1 .7.2l.933.6a1.3 1.3 0 0 0 1.4 0l.934-.6a1.3 1.3 0 0 1 1.4 0l.933.6a1.3 1.3 0 0 0 1.4 0l.933-.6a1.3 1.3 0 0 1 1.4 0l.934.6a1.3 1.3 0 0 0 1.4 0l.933-.6A1.3 1.3 0 0 1 19 2a1 1 0 0 1 1 1v18a1 1 0 0 1-1 1 1.3 1.3 0 0 1-.7-.2l-.933-.6a1.3 1.3 0 0 0-1.4 0l-.934.6a1.3 1.3 0 0 1-1.4 0l-.933-.6a1.3 1.3 0 0 0-1.4 0l-.933.6a1.3 1.3 0 0 1-1.4 0l-.934-.6a1.3 1.3 0 0 0-1.4 0l-.933.6a1.3 1.3 0 0 1-.7.2 1 1 0 0 1-1-1z"/>),
    plug: ~s(<path d="M12 22v-5M9 8V2M15 8V2M18 8v5a4 4 0 0 1-4 4h-4a4 4 0 0 1-4-4V8Z"/>),
    landmark: ~s(<path d="M3 22h18M6 18v-7M10 18v-7M14 18v-7M18 18v-7M12 2l8 5H4Z"/>),
    users:
      ~s(<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"/>)
  }

  @doc """
  Renders the card. Without a `name` it is the blank card of a company that does
  not exist yet. Rows marked `fresh` are highlighted as just filled in.
  """
  @spec company_card(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :name, :string, default: nil

  attr :rows, :list,
    default: [],
    doc: "`%{label:, value:, fresh: boolean}` maps; nil values render as blanks"

  attr :size, :atom,
    default: :full,
    values: [:empty, :full, :compact],
    doc: "the height of the sheet: the blank card, the filled one, or the short one of joining a team"

  attr :steady, :boolean,
    default: false,
    doc:
      "keeps the card as tall as the first steps' one (560px) and what stands on it in its place, so that nothing moves while the data fills in: the name has the room above the rows (two lines and a legal form under them) and the rows the room above the stamps (a two-line address); a longer name or value takes the free room, and only when there is none the card grows"

  attr :stamps_layout, :atom,
    default: :three,
    values: [:three, :end],
    doc:
      "where the stamps stand: three of them in the middle (the first steps), or the pair of the sign-up flow, against the right edge of the card"

  attr :class, :any, default: nil
  slot :stamps

  def company_card(assigns) do
    assigns = assign(assigns, split_name(assigns.name))

    ~H"""
    <article
      id={@id}
      class={
        [
          "relative w-full rounded bg-white p-9 shadow-paper lg:origin-top-left lg:rotate-1",
          # The sign-up flow's card is as tall as the first steps' one, and what stands on it keeps its place:
          # the name has the room above the rows, the rows the room above the stamps (see `steady`).
          @steady && "min-h-[560px] grid-rows-[minmax(128px,auto)_auto_1fr]",
          not @steady && @size == :empty && "min-h-[490px] justify-between gap-12",
          not @steady && @size == :full && "min-h-[560px] justify-between gap-12",
          not @steady && @size == :compact && "gap-10 max-sm:min-h-0 sm:min-h-[400px]",
          @steady && "grid",
          not @steady && "flex flex-col",
          @class
        ]
      }
    >
      <svg width="0" height="0" class="absolute" aria-hidden="true">
        <defs>
          <filter id={"#{@id}-ink"} x="-5%" y="-5%" width="110%" height="110%">
            <feTurbulence type="fractalNoise" baseFrequency=".85" numOctaves="2" seed="4" result="n" />
            <feDisplacementMap
              in="SourceGraphic"
              in2="n"
              scale="2.4"
              xChannelSelector="R"
              yChannelSelector="G"
              result="d"
            />
            <feTurbulence type="fractalNoise" baseFrequency="2.2" seed="9" result="g" />
            <feColorMatrix
              in="g"
              type="matrix"
              values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 -1.3 1.55"
              result="m"
            />
            <feComposite in="d" in2="m" operator="in" />
          </filter>
          <path id={"#{@id}-ring"} d="M75 75m-52 0a52 52 0 1 1 104 0a52 52 0 1 1-104 0" />
        </defs>
      </svg>

      <%= if @steady do %>
        <%!-- Room for a name of two lines and a legal form under it, whatever is written so far. The
        legal form is one block: it stands beside the name only when it fits whole, otherwise it goes
        under it whole. A longer name wraps on and the card grows; nothing is cut. --%>
        <h2 class="flex flex-wrap content-start items-baseline gap-x-3 gap-y-1 pb-3 text-[2.875rem]/[3.01875rem] font-semibold tracking-[-1.15px]">
          <span
            :if={@name}
            class="min-w-0 wrap-anywhere text-grey-900"
          >
            {@base_name}
          </span>
          <span
            :if={@name && @legal_form}
            class="w-max max-w-full text-[1.375rem]/[1.2] font-medium tracking-[-0.5px] text-grey-600"
          >
            {@legal_form}
          </span>
          <span :if={is_nil(@name)} class="text-grey-300">{gettext("Your company")}</span>
        </h2>
      <% else %>
        <%= if @name do %>
          <%!-- A long word breaks rather than leave the card. --%>
          <h2 class="flex flex-wrap items-baseline gap-3">
            <span class="text-[2.875rem]/[3.01875rem] font-semibold tracking-[-1.15px] wrap-anywhere text-grey-900">
              {@base_name}
            </span>
            <span
              :if={@legal_form}
              class="text-[1.375rem] font-medium tracking-[-0.5px] text-grey-600"
            >
              {@legal_form}
            </span>
          </h2>
        <% else %>
          <p class="text-[2.875rem]/[3.01875rem] font-semibold tracking-[-1.15px] text-grey-300">
            {gettext("Your company")}
          </p>
        <% end %>
      <% end %>

      <dl
        id={"#{@id}-rows"}
        phx-hook=".FilledRows"
        class={
          [
            "mx-5 grid gap-y-3 sm:grid-cols-[9rem_minmax(0,1fr)] sm:items-center",
            # Room for the whole block (two-line address), not for each row, so the rows stand
            # evenly and what is below them does not move; a longer value grows the card.
            @steady && "sm:content-start sm:items-start",
            not @steady && is_nil(@name) && "sm:auto-rows-[23px]"
          ]
        }
      >
        <%= for {row, index} <- Enum.with_index(@rows) do %>
          <%!-- On a phone the label sits above the value; on a wide screen the row is one grid line. --%>
          <div class="flex flex-col gap-0.5 sm:contents">
            <dt class={
              [
                "text-grey-600",
                if(is_nil(@name) and not @steady, do: "text-sm/[21px]", else: "text-sm/[18px]"),
                # the label stands level with the first line of the value
                @steady && "sm:pt-[3.5px]"
              ]
            }>
              {row.label}
            </dt>
            <%!-- The value and the blank bar share one cell: a value can then fade in
                 over the bar it replaces without the rows jumping. --%>
            <dd class={[
              "grid text-[1.125rem]/[1.5625rem] font-medium text-grey-900",
              if(not is_nil(@name) or @steady, do: "min-h-[25px] items-center"),
              @steady && "sm:items-start"
            ]}>
              <div
                :if={row.value}
                class="col-start-1 row-start-1 min-w-0 wrap-break-word"
              >
                <%!-- Inline and cloned per line, so a value that wraps is marked on every line. --%>
                <span
                  class={[
                    row[:fresh] &&
                      "bg-[linear-gradient(transparent_60%,var(--color-moss-200)_60%)] box-decoration-clone bg-no-repeat motion-safe:animate-marker"
                  ]}
                  style={row[:fresh] && "animation-delay: #{150 + index * 90}ms"}
                >
                  {row.value}
                </span>
              </div>
              <span class={[
                "col-start-1 row-start-1 block h-3 w-48 max-w-full self-center rounded-full bg-grey-100 transition-opacity duration-200",
                row.value && "opacity-0"
              ]}></span>
            </dd>
          </div>
        <% end %>
      </dl>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".FilledRows">
        // A row that fills in while the person types: the value rises into place once,
        // when it replaces the blank bar. Later keystrokes only change the text.
        export default {
          mounted() {
            this.values = new Map();
            this.settled = new WeakSet();
            this.rows().forEach((dd) => this.values.set(dd, dd.textContent.trim()));
          },
          updated() {
            const before = this.values;
            this.values = new Map();
            for (const dd of this.rows()) {
              const text = dd.textContent.trim();
              this.values.set(dd, text);
              this.settleMark(dd);
              if (before.get(dd) === "" && text !== "") this.rise(dd);
            }
          },
          rows() {
            return Array.from(this.el.querySelectorAll("dd"));
          },
          rise(dd) {
            const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
            const from = reduce ? { opacity: 0 } : { opacity: 0, transform: "translateY(4px)" };
            dd.animate([from, { opacity: 1, transform: "translateY(0)" }], {
              duration: 200,
              easing: "cubic-bezier(0.22, 1, 0.36, 1)"
            });
          },
          // The highlighter draws itself with a CSS animation and then stays as a plain
          // background, because a finished background-size animation can leave the mark
          // unpainted.
          settleMark(dd) {
            for (const span of dd.querySelectorAll('[class*="animate-marker"]')) {
              if (this.settled.has(span)) continue;
              this.settled.add(span);
              span.addEventListener(
                "animationend",
                () => {
                  span.style.animation = "none";
                },
                { once: true }
              );
            }
          }
        };
      </script>

      <div :if={@stamps != []} class={stamps_styles(@stamps_layout, @steady)}>
        {render_slot(@stamps, @id)}
      </div>
    </article>
    """
  end

  defp stamps_styles(:three, steady?),
    do: [
      "grid w-full max-w-[451px] grid-cols-3 gap-2",
      if(steady?, do: "self-end justify-self-center", else: "self-center")
    ]

  # Two stamps of 145.328px with 8px between them, as in Figma, against the right edge of the card.
  defp stamps_styles(:end, _steady?), do: "grid w-full max-w-[298.656px] grid-cols-2 gap-2 self-end justify-self-end"

  @doc "An applied ink stamp: `text` runs around the ring, `icon` sits in the middle."
  @spec stamp(map()) :: Rendered.t()
  attr :card, :string,
    required: true,
    doc: "the card id, whose ink filter and ring the stamp uses"

  attr :text, :string, required: true
  attr :icon, :atom, required: true, values: [:receipt, :plug, :landmark, :users]
  attr :rotate, :integer, default: 0
  attr :pressed, :boolean, default: false, doc: "animates the stamp being pressed onto the card"

  attr :preview, :boolean,
    default: false,
    doc: "the faint stamp still to be pressed: no ink, so it reads as not there yet"

  attr :faint, :boolean,
    default: false,
    doc: "a fainter preview, and a press that starts from it (the sign-up flow); the first steps keep theirs"

  attr :class, :any, default: nil

  # sobelow_skip ["XSS.Raw"]
  # The raw markup is one of the SVG paths in the module's @icons constant, picked by
  # an icon atom the attr restricts to that list; no user input reaches it.
  def stamp(assigns) do
    assigns =
      assigns
      |> assign(:icon_paths, Map.fetch!(@icons, assigns.icon))
      |> assign(:ring_text, ring_text(assigns.text))
      |> assign(:ring_length, @ring_length)

    ~H"""
    <div class="relative aspect-square w-full">
      <%!-- The printed field stays under the stamp and shows around it. --%>
      <.field_ring state={:active} />
      <svg
        viewBox="0 0 150 150"
        class={[
          "absolute inset-0 size-full",
          @preview && if(@faint, do: "opacity-[.16]", else: "opacity-[.38]"),
          if(@pressed, do: "motion-safe:animate-stamp-press motion-reduce:animate-stamp-ink"),
          @class
        ]}
        style={"--stamp-rotate: #{@rotate}deg; rotate: var(--stamp-rotate); translate: 2px 1px#{if @faint, do: "; --stamp-from: .16", else: ""}"}
        role="img"
        aria-label={@text}
      >
        <g filter={ink_filter(@card, @preview)} fill="none" stroke="var(--color-moss-800)">
          <circle cx="75" cy="75" r="66" stroke-width="3.6" />
          <circle cx="75" cy="75" r="40" stroke-width="1.6" />
          <text fill="var(--color-moss-800)" stroke="none" class="text-xs font-bold tracking-[.14em]">
            <textPath href={"##{@card}-ring"} textLength={@ring_length} lengthAdjust="spacing">
              {@ring_text}
            </textPath>
          </text>
          <g
            transform="translate(57 57) scale(1.5)"
            stroke-width="1.6"
            stroke-linecap="round"
            stroke-linejoin="round"
          >
            {Phoenix.HTML.raw(@icon_paths)}
          </g>
        </g>
      </svg>
    </div>
    """
  end

  @doc """
  The stamp of a finished step: a double ring with the step's name and a small
  \"DONE\" inside, pressed onto the card like the industry stamp.
  """
  @spec done_stamp(map()) :: Rendered.t()
  attr :card, :string,
    required: true,
    doc: "the card id, whose ink filter the stamp uses"

  attr :label, :string, required: true
  attr :rotate, :integer, default: 0
  attr :pressed, :boolean, default: false, doc: "animates the stamp being pressed onto the card"

  attr :preview, :boolean,
    default: false,
    doc: "the faint stamp still to be pressed: no ink, so it reads as not there yet"

  attr :faint, :boolean,
    default: false,
    doc: "a fainter preview, and a press that starts from it (the sign-up flow); the first steps keep theirs"

  attr :class, :any, default: nil

  def done_stamp(assigns) do
    assigns = assign(assigns, :done, String.upcase(gettext("Done")))

    ~H"""
    <div class="relative aspect-square w-full">
      <%!-- The printed field stays under the stamp and shows around it. --%>
      <.field_ring state={:active} />
      <svg
        viewBox="0 0 145.328 145.328"
        class={[
          "absolute inset-0 size-full",
          @preview && if(@faint, do: "opacity-[.16]", else: "opacity-[.38]"),
          if(@pressed, do: "motion-safe:animate-stamp-press motion-reduce:animate-stamp-ink"),
          @class
        ]}
        style={"--stamp-rotate: #{@rotate}deg; rotate: var(--stamp-rotate); translate: 2px 1px#{if @faint, do: "; --stamp-from: .16", else: ""}"}
        role="img"
        aria-label={"#{@label}: #{if @preview, do: gettext("waiting for a stamp"), else: @done}"}
      >
        <g filter={ink_filter(@card, @preview)} fill="none" stroke="var(--color-moss-800)">
          <circle cx="72.664" cy="72.664" r="64.8166" stroke-width="3.4879" />
          <circle cx="72.664" cy="72.664" r="38.754" stroke-width="1.5502" />
          <text
            x="72.664"
            y="69.5"
            text-anchor="middle"
            stroke="none"
            fill="var(--color-moss-800)"
            class="text-[22px] font-bold"
          >
            {@label}
          </text>
          <text
            :if={not @preview}
            x="72.664"
            y="88.7"
            text-anchor="middle"
            stroke="none"
            fill="var(--color-moss-800)"
            class="text-[9px] font-bold tracking-[1.5px]"
          >
            {@done}
          </text>
        </g>
      </svg>
    </div>
    """
  end

  # A preview wears no ink: the filter would texture a stamp that is not pressed yet.
  defp ink_filter(_card, true), do: nil
  defp ink_filter(card, _preview), do: "url(##{card}-ink)"

  # The ring holds about 34 letters. A short text repeats to fill it like a real
  # stamp's, and `textLength` spreads the letters over the whole ring. A dot follows
  # every repeat, so the last one separates the end from the start; the no-break space
  # after it survives SVG's whitespace trimming.
  @ring_letters 34

  defp ring_text(text) do
    copies = max(div(@ring_letters, String.length(text) + 3), 1)
    String.duplicate("#{text} ·\u00A0", copies)
  end

  @doc """
  A place for a stamp that is not there yet: the printed field of an official
  form, a thin double circle waiting for its stamp. Active firms the line up on
  the step at hand, pending spins a moss arc while work runs in the background.
  """
  @spec stamp_slot(map()) :: Rendered.t()
  attr :label, :string, required: true
  attr :hint, :string, required: true
  attr :state, :atom, default: :waiting, values: [:waiting, :active, :pending]
  attr :class, :any, default: nil

  def stamp_slot(assigns) do
    # The word "connecting" breathes (not with reduced motion), whatever the card or the sheet it stands on;
    # the ring of the stamp stays still.
    assigns = assign(assigns, :breathe?, assigns.hint == gettext("connecting"))

    ~H"""
    <div
      class={["relative aspect-square w-full", @class]}
      role="img"
      aria-label={"#{@label}: #{@hint}"}
    >
      <.field_ring state={@state} />
      <svg
        :if={@state == :pending}
        viewBox="0 0 145.328 145.328"
        class="absolute inset-0 size-full"
        aria-hidden="true"
      >
        <circle
          cx="72.664"
          cy="72.664"
          r="69.5"
          fill="none"
          stroke="var(--color-moss-700)"
          stroke-width="1.6"
          stroke-linecap="round"
          stroke-dasharray="150 287"
          class="origin-center [animation-duration:2.8s] motion-safe:animate-spin"
        />
      </svg>
      <div class="absolute inset-0 flex flex-col items-center justify-center gap-px text-center">
        <span class={[
          "text-xs/[16.8px] font-medium",
          @state == :pending && "text-moss-700",
          @state != :pending && "text-grey-600"
        ]}>
          {@label}
        </span>
        <span class={[
          "max-w-[80%] text-xs/[18px] text-balance",
          @breathe? && "motion-safe:animate-breathe",
          @state == :pending && "font-medium text-moss-700",
          @state != :pending && "text-grey-600"
        ]}>
          {@hint}
        </span>
      </div>
    </div>
    """
  end

  # The field a stamp lands on: two thin printed circles, paler than any border on
  # the card and firmer on the step at hand, so a stamp lands inside a printed form.
  attr :state, :atom, default: :waiting

  defp field_ring(assigns) do
    ~H"""
    <svg viewBox="0 0 145.328 145.328" class="absolute inset-0 size-full" aria-hidden="true">
      <circle
        cx="72.664"
        cy="72.664"
        r="69.5"
        fill="none"
        stroke-width="1"
        class={field_stroke_styles(@state)}
      />
      <circle
        cx="72.664"
        cy="72.664"
        r="44.5"
        fill="none"
        stroke-width="1"
        class={field_stroke_styles(@state)}
      />
    </svg>
    """
  end

  defp field_stroke_styles(:waiting), do: "stroke-[#E9E9E9]"
  defp field_stroke_styles(_state), do: "stroke-[#CFCFCF]"

  @doc """
  The place of a stamp that is not there yet, as the sign-up flow's card has it in Figma: a thin printed ring
  with the step's name and number (`:waiting`), or a dashed ring with the name set large, for the step at hand
  (`:active`, the hint says it waits for its stamp) and for one whose work goes on in the background
  (`:pending`, the hint says it connects).
  """
  @spec stamp_place(map()) :: Rendered.t()
  attr :label, :string, required: true
  attr :hint, :string, required: true
  attr :state, :atom, default: :waiting, values: [:waiting, :active, :pending]
  attr :class, :any, default: nil

  def stamp_place(assigns) do
    # The word "connecting" breathes (not with reduced motion), whatever the card or the sheet it stands on;
    # the ring of the stamp stays still.
    assigns = assign(assigns, :breathe?, assigns.hint == connecting_hint())

    ~H"""
    <div
      class={["relative aspect-square w-full", @class]}
      role="img"
      aria-label={"#{@label}: #{@hint}"}
    >
      <svg viewBox="0 0 145.328 145.328" class="absolute inset-0 size-full" aria-hidden="true">
        <circle
          :if={@state == :waiting}
          cx="72.664"
          cy="72.664"
          r="62"
          fill="none"
          stroke-width="1"
          class="stroke-grey-200"
        />
        <circle
          :if={@state != :waiting}
          cx="72.664"
          cy="72.664"
          r="62"
          fill="none"
          stroke-width="1.45328"
          stroke-dasharray="4.058 4.058"
          class="stroke-grey-900"
        />
      </svg>
      <div
        :if={@state == :waiting}
        class="absolute inset-0 flex flex-col items-center justify-center gap-px text-center"
      >
        <span class="text-xs/[16.8px] font-medium text-grey-600">{@label}</span>
        <span class={[
          "max-w-[80%] text-xs/[18px] text-balance text-grey-600",
          @breathe? && "motion-safe:animate-breathe"
        ]}>
          {@hint}
        </span>
      </div>
      <div :if={@state != :waiting} class="absolute inset-0 text-center">
        <span class="absolute inset-x-0 top-[33.33%] text-[21.3px]/[1.3] font-semibold whitespace-nowrap text-grey-900">
          {@label}
        </span>
        <span class={[
          "absolute inset-x-0 top-[54.1%] text-caps-sm/normal whitespace-nowrap text-grey-700",
          @breathe? && "motion-safe:animate-breathe"
        ]}>
          {@hint}
        </span>
      </div>
    </div>
    """
  end

  @doc "What a stamp's place says while its step connects in the background."
  @spec connecting_hint() :: String.t()
  def connecting_hint, do: pgettext("company card stamp", "connecting")

  @doc "Text of the industry stamp."
  @spec industry_stamp_text(atom()) :: String.t()
  def industry_stamp_text(industry), do: String.upcase(Industry.label(industry))

  @doc "Groups the ten digits of a NIP the way it is printed: `616 152 58 11`."
  @spec format_nip(String.t()) :: String.t()
  def format_nip(<<a::binary-size(3), b::binary-size(3), c::binary-size(2), d::binary-size(2)>>),
    do: "#{a} #{b} #{c} #{d}"

  def format_nip(nip), do: nip

  @doc """
  Groups the digits of a NIP while it is being typed: `6161` is `616 1`, and
  the full number reads as `616 152 58 11`. Empty input gives `nil`.
  """
  @spec format_nip_typed(String.t() | nil) :: String.t() | nil
  def format_nip_typed(nil), do: nil
  def format_nip_typed(""), do: nil

  def format_nip_typed(digits) do
    {parts, _rest} =
      Enum.map_reduce([3, 3, 2, 2], String.slice(digits, 0, 10), fn size, rest ->
        {String.slice(rest, 0, size), String.slice(rest, size..-1//1)}
      end)

    parts |> Enum.reject(&(&1 == "")) |> Enum.join(" ")
  end

  @doc """
  Suggests the short name the app shows: the registered name without its legal
  form, with shouted words softened (`ALLEGRO` → `Allegro`, `JAN` → `Jan`) except
  two-letter ones, which are usually acronyms (`CD`).
  """
  @spec suggested_display_name(String.t()) :: String.t()
  def suggested_display_name(name) do
    %{base_name: base_name} = split_name(name)
    base_name |> String.split(" ", trim: true) |> Enum.map_join(" ", &soften/1)
  end

  defp soften(word) do
    if String.length(word) > 2 and word == String.upcase(word),
      do: String.capitalize(word),
      else: word
  end

  @doc """
  Splits a registered name into the plain name and its legal form, if it ends in
  one. The sheet repeats the card's heading, so it splits names the same way.
  """
  @spec split_name(String.t() | nil) :: %{
          base_name: String.t() | nil,
          legal_form: String.t() | nil
        }
  def split_name(nil), do: %{base_name: nil, legal_form: nil}

  # Registered names may hold non-breaking or repeated spaces, which the legal forms would not match, so the
  # name is split with its spaces made plain (see `Firmowid.Core.LegalForm`).
  def split_name(name), do: LegalForm.split(name)
end
