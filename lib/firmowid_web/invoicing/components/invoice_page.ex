defmodule FirmowidWeb.Invoicing.Components.InvoicePage do
  @moduledoc """
  Building blocks of the single invoice page (Figma "Pojedyncza faktura"): the
  ledger-coloured band with the title, actions and summary, white panels below it,
  detail rows, and the payment panel with transfer proposals.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.FigmaIcon
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias FirmowidWeb.Analysis.Utilities.Navigation, as: AnalysisNavigation
  alias FirmowidWeb.Invoicing.Components.MatchingComponents
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.LiveView.JS
  alias Phoenix.LiveView.Rendered

  # The breadcrumb names the analysis when the page was opened from it.
  defp back_label(return_to) do
    if AnalysisNavigation.return_path(return_to),
      do: pgettext("main navigation", "Analysis"),
      else: gettext("Invoices")
  end

  @doc "Renders the band: breadcrumb, party name, actions, summary and notices."
  @spec band(map()) :: Rendered.t()
  attr :accent, :string, values: ~w(rust teal), required: true

  attr :pale, :boolean,
    default: false,
    doc: "a lighter teal, for a document that announces income but is no sale, as a pro forma"

  attr :number, :string, default: nil
  attr :title, :string, required: true
  attr :return_to, :string, default: nil

  attr :summary_key, :string,
    default: nil,
    doc: "the invoice's settlement state: when it changes, the changed values cross-fade (`MotionCard`)"

  slot :actions
  slot :summary, required: true
  slot :notice

  def band(assigns) do
    ~H"""
    <div class={[
      "flex flex-col gap-4 px-4 pt-8 pb-6 lg:px-8",
      band_styles(@accent, @pale)
    ]}>
      <header class="flex flex-wrap items-end justify-between gap-4">
        <div class="flex min-w-0 flex-col gap-1">
          <nav class="flex items-center gap-1.5 text-sm" aria-label={gettext("Breadcrumb")}>
            <.link
              id="invoice-back-link"
              kind="unstyled"
              navigate={@return_to || Navigation.invoices_list_path()}
              class="font-medium text-grey-700 hover:text-grey-900"
            >
              {back_label(@return_to)}
            </.link>
            <span :if={@number} class="text-sm text-grey-400" aria-hidden="true">/</span>
            <span :if={@number} class="text-sm text-grey-600">{@number}</span>
          </nav>
          <h1 class="text-3xl/tight font-bold text-grey-900 max-lg:text-2xl/tight">{@title}</h1>
        </div>
        <%!-- The band's actions take the ledger colour on hover instead of the ghost grey:
          rust-300 on cost invoices, teal-300 on sales ones, teal-200 on the pale band. Only the triggers themselves,
          not the buttons of the modals and menus they open. --%>
        <div
          :if={@actions != []}
          class={[
            "flex items-center gap-3 [&>:is(a,button)]:active:text-grey-900 [&>div>button]:active:text-grey-900",
            band_action_styles(@accent, @pale)
          ]}
        >
          {render_slot(@actions)}
        </div>
      </header>
      <%!-- Fixed at Figma's 103px from xl up, so matching or skipping a payment,
        which changes the amount, the status and the due-date note, never moves the page. --%>
      <div
        id="invoice-summary"
        class="relative grid grid-cols-1 gap-y-6 rounded-sm bg-white px-6 py-5 sm:max-lg:grid-cols-[repeat(2,minmax(max-content,1fr))] lg:max-xl:grid-cols-[repeat(3,minmax(max-content,1fr))] xl:flex xl:min-h-25.75 xl:flex-nowrap xl:gap-y-0"
        phx-hook={@summary_key && "MotionCard"}
        data-motion-key={@summary_key}
      >
        {render_slot(@summary)}
      </div>
      {render_slot(@notice)}
    </div>
    """
  end

  defp band_styles("rust", _pale), do: "bg-rust-200"
  defp band_styles("teal", false), do: "bg-teal-200"
  defp band_styles("teal", true), do: "bg-teal-100"

  defp band_action_styles("rust", _pale),
    do:
      "[&>:is(a,button)]:hover:bg-rust-300 [&>:is(a,button)]:active:bg-rust-400 [&>div>button]:hover:bg-rust-300 [&>div>button]:focus-visible:bg-rust-300 [&>div>button]:active:bg-rust-400 [&>div>button]:aria-expanded:bg-rust-300"

  defp band_action_styles("teal", false),
    do:
      "[&>:is(a,button)]:hover:bg-teal-300 [&>:is(a,button)]:active:bg-teal-400 [&>div>button]:hover:bg-teal-300 [&>div>button]:focus-visible:bg-teal-300 [&>div>button]:active:bg-teal-400 [&>div>button]:aria-expanded:bg-teal-300"

  defp band_action_styles("teal", true),
    do:
      "[&>:is(a,button)]:hover:bg-teal-200 [&>:is(a,button)]:active:bg-teal-300 [&>div>button]:hover:bg-teal-200 [&>div>button]:focus-visible:bg-teal-200 [&>div>button]:active:bg-teal-300 [&>div>button]:aria-expanded:bg-teal-200"

  @doc "Renders one summary column; columns after the first get a divider on their left."
  @spec summary_item(map()) :: Rendered.t()
  attr :label, :string, required: true
  attr :first, :boolean, default: false
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def summary_item(assigns) do
    ~H"""
    <div class={[
      "flex min-w-0 flex-col gap-1",
      if(@first,
        do: "pr-6 xl:min-w-fit xl:flex-1",
        else:
          "border-grey-100 sm:border-l sm:px-6 sm:max-lg:nth-[2n+1]:border-l-0 sm:max-lg:nth-[2n+1]:pl-0 lg:nth-[3n+1]:border-l-0 lg:nth-[3n+1]:pl-0 xl:flex-1 xl:nth-[3n+1]:border-l xl:nth-[3n+1]:pl-6"
      ),
      @class
    ]}>
      <p class="text-sm text-grey-600 not-in-data-invoice-screen:role-label">{@label}</p>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc "Renders a summary value with an optional note under it."
  @spec summary_value(map()) :: Rendered.t()
  attr :value, :any, required: true
  attr :note, :string, default: nil
  attr :id, :string, default: nil

  def summary_value(assigns) do
    ~H"""
    <div class="flex flex-col">
      <p
        id={@id}
        class="text-sm font-medium whitespace-nowrap text-grey-900 not-in-data-invoice-screen:role-body"
      >
        {@value}
      </p>
      <p
        :if={@note}
        class="text-xs font-medium whitespace-nowrap text-grey-600 not-in-data-invoice-screen:role-secondary in-data-invoice-screen:leading-[1.4]"
      >
        {@note}
      </p>
    </div>
    """
  end

  @doc "Renders the amount of the summary in the ledger colour."
  @spec summary_amount(map()) :: Rendered.t()
  attr :accent, :string, values: ~w(rust teal), required: true
  attr :amount, :any, required: true
  attr :id, :string, default: "total-amount"

  def summary_amount(assigns) do
    ~H"""
    <p
      id={@id}
      class={[
        "text-2xl/tight font-semibold whitespace-nowrap not-in-data-invoice-screen:role-figure-main",
        if(@accent == "rust", do: "text-rust-700", else: "text-teal-700")
      ]}
    >
      {@amount}
    </p>
    """
  end

  @doc """
  Renders an error notice under the summary, styled as the design system's error
  toast with a text action.
  """
  @spec notice(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :rest, :global
  slot :inner_block, required: true
  slot :action

  def notice(assigns) do
    ~H"""
    <div
      id={@id}
      role="alert"
      class="flex min-h-13 items-center gap-3 rounded-sm border border-grey-700/10 bg-brick-200 px-4 py-3 text-brick-700 shadow-small"
      {@rest}
    >
      <.figma_icon name="alert_circle" class="size-4 shrink-0" />
      <p class="min-w-0 grow text-sm/[1.35] not-in-data-invoice-screen:role-body">
        {render_slot(@inner_block)}
      </p>
      {render_slot(@action)}
    </div>
    """
  end

  @doc """
  Reveals content that opens in place (DESIGN.md, Motion, "Revealed fields"):
  200ms ease-out, rising 8px from opacity 0, leaving no classes behind.
  """
  @spec reveal() :: JS.t()
  def reveal do
    JS.transition(
      {"ease-out duration-200 motion-reduce:transition-none", "opacity-0 translate-y-2", ""},
      time: 200
    )
  end

  @doc """
  Renders the two columns under the band. With `phone_flow` the columns dissolve
  below `lg` into one flow of panels, so the panels can take their own `order`
  and the 16px spacing of the transaction page's phone frames.
  """
  @spec columns(map()) :: Rendered.t()
  attr :phone_flow, :boolean, default: false
  slot :left, required: true
  slot :right, required: true

  def columns(assigns) do
    ~H"""
    <div class={[
      "flex flex-col gap-6 px-4 pt-6 pb-12 lg:flex-row lg:items-start lg:px-8",
      @phone_flow && "max-lg:gap-4 max-lg:pt-4 max-lg:pb-6"
    ]}>
      <div class={["flex min-w-0 flex-1 flex-col gap-6", @phone_flow && "max-lg:contents"]}>
        {render_slot(@left)}
      </div>
      <div class={["flex min-w-0 flex-1 flex-col gap-6", @phone_flow && "max-lg:contents"]}>
        {render_slot(@right)}
      </div>
    </div>
    """
  end

  @doc "Renders a white panel with a title and an optional action beside it."
  @spec panel(map()) :: Rendered.t()
  attr :id, :string, default: nil
  attr :title, :string, required: true
  attr :class, :any, default: nil

  attr :align, :string,
    values: ~w(center start),
    default: "center",
    doc: "how the action sits beside the title"

  attr :motion_key, :string,
    default: nil,
    doc: "when it changes, the panel's new content arrives animated (`MotionCard`); defaults to `data-state`"

  attr :rest, :global
  slot :title_extra
  slot :action

  slot :aside,
    doc: "a short status text on the right of the title; it does not change the title's height"

  slot :inner_block, required: true

  def panel(assigns) do
    assigns = assign(assigns, :motion_key, assigns.motion_key || assigns.rest[:"data-state"])

    ~H"""
    <section
      id={@id}
      class={["relative flex flex-col gap-4 rounded-sm bg-white p-6", @class]}
      phx-hook={@id && @motion_key && "MotionCard"}
      data-motion-key={@motion_key}
      {@rest}
    >
      <div class={[
        "flex justify-between gap-4",
        @action != [] && "min-h-7.5",
        if(@align == "start", do: "items-start", else: "items-center")
      ]}>
        <div class="flex items-center gap-2">
          <h2 class="text-h5/[1.4] font-medium text-grey-900 not-in-data-invoice-screen:role-tile-title">
            {@title}
          </h2>
          {render_slot(@title_extra)}
        </div>
        {render_slot(@action)}
        {render_slot(@aside)}
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc """
  Renders a label and value row of the details panel, with an optional note under the
  value. The inner block replaces the plain value, for a control such as a selector.
  """
  @spec detail_row(map()) :: Rendered.t()
  attr :label, :string, required: true
  attr :value, :any, default: nil
  attr :note, :string, default: nil
  attr :piece_id, :string, default: nil
  attr :mono, :boolean, default: false, doc: "long identifiers (KSeF number, account) at 13px"

  attr :extra_note, :string, default: nil, doc: "a second line of the note"

  attr :compact, :boolean,
    default: false,
    doc: "6px above and below and a grey-200 rule, as in the salary rows of the transaction page"

  attr :closed, :boolean, default: false, doc: "keeps the rule under the last row"

  attr :stacked, :boolean,
    default: false,
    doc: "the label above the value below `md`, as on the transaction page's phone frames"

  slot :label_extra, doc: "beside the label, such as an info icon"
  slot :inner_block

  def detail_row(assigns) do
    ~H"""
    <div class={[
      "flex gap-4 border-b",
      if(@compact, do: "border-grey-200 py-1.5", else: "border-grey-100 py-2"),
      !@closed && "last:border-b-0",
      @stacked && "max-md:flex-col max-md:gap-0.5"
    ]}>
      <div class={["flex w-38 shrink-0 items-start gap-1", @stacked && "max-md:w-full"]}>
        <label for={@piece_id} class="text-sm text-grey-600 not-in-data-invoice-screen:role-label">{@label}</label>
        {render_slot(@label_extra)}
      </div>
      <div class="flex min-w-0 flex-1 flex-col">
        <%= if @inner_block != [] do %>
          {render_slot(@inner_block)}
        <% else %>
          <p
            id={@piece_id}
            class={[
              "wrap-anywhere text-grey-900 not-in-data-invoice-screen:role-body",
              if(@mono, do: "text-[13px]/[1.5]", else: "text-sm")
            ]}
          >
            {@value}
          </p>
        <% end %>
        <p
          :if={@note}
          class="text-xs font-medium text-grey-600 not-in-data-invoice-screen:role-secondary in-data-invoice-screen:leading-[1.4]"
        >
          {@note}
        </p>
        <p
          :if={@extra_note}
          class="text-xs font-medium text-grey-600 not-in-data-invoice-screen:role-secondary in-data-invoice-screen:leading-[1.4]"
        >
          {@extra_note}
        </p>
      </div>
    </div>
    """
  end

  @doc """
  Renders how sure the match is: three bars and the percent, dark green when the
  score is high, graphite when middling, grey when low.
  """
  @spec match_score(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :score, :float, default: nil
  attr :highest_green, :boolean, default: false

  attr :level, :atom,
    values: [nil, :high, :mid, :low],
    default: nil,
    doc: "the level of a match without an AI score, such as a salary: the bars show it"

  attr :text, :string, default: nil, doc: "replaces the percent, for a match without an AI score"
  attr :text_class, :any, default: nil, doc: "the colour of `text`, when it differs from the bars"

  def match_score(assigns) do
    level =
      assigns.level ||
        RecommendationThresholds.prediction_level(assigns.score, assigns.highest_green)

    filled = %{high: 3, mid: 2, low: 1}[level]

    assigns =
      assign(assigns,
        level: level,
        filled: filled,
        percent: assigns.score && round(100 * assigns.score)
      )

    ~H"""
    <span
      id={@id}
      class={[
        "inline-flex items-center gap-1.5",
        score_color_styles(@level)
      ]}
      title={@percent && gettext("AI score: %{percent}% confidence", percent: @percent)}
    >
      <span class="flex items-end gap-0.5" aria-hidden="true">
        <span
          :for={index <- 1..3}
          class={[
            "w-0.75 rounded-[1px]",
            bar_height_styles(index),
            if(index <= @filled, do: "bg-current", else: "bg-grey-200")
          ]}
        />
      </span>
      <span :if={@text} class={["text-xs/[1.4] font-medium", @text_class]}>{@text}</span>
      <span :if={is_nil(@text)} class="text-xs/[1.4] font-medium">{@percent}%</span>
    </span>
    """
  end

  defp score_color_styles(:high), do: "text-moss-700"
  defp score_color_styles(:mid), do: "text-grey-700"
  defp score_color_styles(:low), do: "text-grey-600"

  # The three bars of the score, shortest first.
  defp bar_height_styles(1), do: "h-1.5"
  defp bar_height_styles(2), do: "h-2.25"
  defp bar_height_styles(3), do: "h-3"

  @doc """
  Renders a bank transaction proposed for, or matched to, the invoice. Money that came in has the income
  colour also on a cost invoice.
  """
  @spec transfer_card(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :accent, :string, values: ~w(rust teal), required: true
  attr :transaction, :map, required: true
  attr :name, :string, default: nil
  attr :score, :float, default: nil
  attr :highest_green, :boolean, default: false
  attr :stack, :boolean, default: false, doc: "as in `proposal_card`"
  attr :flat, :boolean, default: false, doc: "as in `proposal_card`"

  attr :part, :any,
    default: nil,
    doc: "how much of the transaction pays the invoice, when it is known"

  slot :action

  def transfer_card(assigns) do
    ~H"""
    <.proposal_card
      id={@id}
      accent={if(Money.positive?(@transaction.amount), do: "teal", else: @accent)}
      name={@name}
      meta={transfer_meta(@transaction)}
      meta_extra={@part && !Money.equal?(@part, @transaction.amount) && from_transfer(@transaction)}
      amount={@part || @transaction.amount}
      score={@score}
      score_id={"match-prediction-score-#{@transaction.id}"}
      highest_green={@highest_green}
      stack={@stack}
      flat={@flat}
    >
      <:action>{render_slot(@action)}</:action>
    </.proposal_card>
    """
  end

  @doc """
  Renders one proposal as a bordered card: the name, a meta line, how sure the match is,
  the amount in the ledger colour and the action. With `stack` the amount and the action
  drop under the text on phones. With `flat` it is a plain row, for a panel that needs no
  frame inside its own.
  """
  @spec proposal_card(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :accent, :string, values: ~w(rust teal), required: true
  attr :name, :string, default: nil
  attr :meta, :string, default: nil

  attr :meta_extra, :string,
    default: nil,
    doc: "a line of its own under the meta line, which must stay readable"

  attr :amount, :any, required: true
  attr :score, :float, default: nil
  attr :score_id, :string, default: nil
  attr :highest_green, :boolean, default: false
  attr :level, :atom, default: nil
  attr :score_text, :string, default: nil
  attr :score_text_class, :any, default: nil
  attr :stack, :boolean, default: false
  attr :flat, :boolean, default: false
  slot :action

  def proposal_card(assigns) do
    ~H"""
    <div
      id={@id}
      class={[
        "flex items-center gap-4",
        !@flat && "rounded-sm border border-grey-200 py-3 pr-3 pl-4",
        @stack && "max-sm:flex-col max-sm:items-stretch max-sm:gap-3"
      ]}
    >
      <div class="flex min-w-0 flex-1 flex-col gap-1">
        <p class="truncate text-sm font-medium text-grey-900 not-in-data-invoice-screen:role-card-title">
          {@name}
        </p>
        <div class="flex min-w-0 flex-col gap-0.5">
          <p
            :if={@meta}
            class="truncate text-xs font-medium text-grey-600 not-in-data-invoice-screen:role-secondary in-data-invoice-screen:leading-[1.4]"
          >
            {@meta}
          </p>
          <p
            :if={@meta_extra}
            class="truncate text-xs font-medium text-grey-600 not-in-data-invoice-screen:role-secondary in-data-invoice-screen:leading-[1.4]"
          >
            {@meta_extra}
          </p>
          <.match_score
            :if={@score || @level}
            id={@score_id}
            score={@score}
            level={@level}
            text={@score_text}
            text_class={@score_text_class}
            highest_green={@highest_green}
          />
        </div>
      </div>
      <div class={["flex items-center gap-4", @stack && "max-sm:justify-between"]}>
        <p class={[
          "text-sm font-medium whitespace-nowrap not-in-data-invoice-screen:role-amount",
          if(@accent == "rust", do: "text-rust-700", else: "text-teal-700")
        ]}>
          {@amount}
        </p>
        {render_slot(@action)}
      </div>
    </div>
    """
  end

  @doc """
  Renders how much of an invoice a payment covers: the amount over a bar, and under it a note and
  what the bar cannot say, such as the whole amount.
  """
  @spec paid_share(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :navigate, :string, default: nil
  attr :paid, Money, required: true
  attr :total, Money, required: true, doc: "in the currency of `paid`"
  attr :note, :string, default: nil
  attr :remark, :string, required: true
  attr :accent, :string, values: ~w(rust teal), default: "teal"

  attr :flat, :boolean,
    default: false,
    doc: "without the rule and space that divide rows of a list"

  def paid_share(assigns) do
    assigns =
      assign(assigns,
        full?: Money.compare!(assigns.paid, assigns.total) != :lt,
        percent: percent(assigns.paid, assigns.total)
      )

    ~H"""
    <div
      id={@id}
      class={[
        "flex flex-col gap-2",
        !@flat && "border-b border-grey-200 py-4 first:pt-0 last:border-b-0 last:pb-0"
      ]}
    >
      <div class="flex items-baseline justify-between gap-4">
        <.link
          :if={@navigate}
          kind="unstyled"
          navigate={@navigate}
          class="min-w-0 truncate text-base text-grey-900 hover:underline"
        >
          {@name}
        </.link>
        <p :if={!@navigate} class="min-w-0 truncate text-base text-grey-900">{@name}</p>
        <p class="text-base font-semibold whitespace-nowrap text-grey-900 tabular-nums">{@paid}</p>
      </div>
      <div class="h-2 overflow-hidden rounded-full bg-grey-200" aria-hidden="true">
        <div
          class={["h-full", if(@accent == "rust", do: "bg-rust-700", else: "bg-teal-700")]}
          style={"width: #{@percent}%"}
        >
        </div>
      </div>
      <div class="flex items-baseline justify-between gap-4 text-sm">
        <p class="min-w-0 text-grey-600">{@note}</p>
        <p class={["whitespace-nowrap", if(@full?, do: "text-grey-600", else: "text-amber-700")]}>
          {@remark}
        </p>
      </div>
    </div>
    """
  end

  @doc """
  The whole amount a partly paid invoice is measured by: what the buyer pays of a sales invoice, and all of
  a cost invoice, so that what the seller says was paid before the issue counts as paid.
  """
  @spec whole_amount(CostInvoice.t() | SalesInvoice.t()) :: Money.t()
  def whole_amount(%SalesInvoice{effective_amount_due: due}), do: due
  def whole_amount(%CostInvoice{effective_amount: amount}), do: Money.abs(amount)

  @doc "What is paid of `whole_amount/1`."
  @spec paid_amount(CostInvoice.t() | SalesInvoice.t()) :: Money.t()
  def paid_amount(invoice), do: Money.sub!(whole_amount(invoice), invoice.outstanding_amount)

  @doc """
  Whether a cost invoice waits for the rest after a part was paid: by the linked transfers or, as its
  seller says, before the issue. It ignores the skip flag.
  """
  @spec partly_paid?(CostInvoice.t()) :: boolean()
  def partly_paid?(%CostInvoice{transactions: [], outstanding_amount: left} = invoice),
    do: Money.positive?(left) and Money.compare!(left, whole_amount(invoice)) == :lt

  def partly_paid?(%CostInvoice{outstanding_amount: left}), do: Money.positive?(left)

  @doc """
  Whether the seller of a cost invoice says that all of it was paid before the issue, and no transfer is
  linked yet: one may still be matched.
  """
  @spec paid_before_issue?(CostInvoice.t()) :: boolean()
  def paid_before_issue?(%CostInvoice{transactions: transactions} = invoice) do
    transactions == [] and Money.negative?(invoice.effective_amount) and
      Money.zero?(invoice.outstanding_amount)
  end

  @doc "Draws how much of an invoice is paid as a small ring, in the colour of the text beside it."
  @spec paid_ring(map()) :: Rendered.t()
  attr :invoice, :any, required: true, doc: "a `SalesInvoice` or a `CostInvoice`"
  attr :class, :any, default: "size-4"

  def paid_ring(assigns) do
    %{invoice: invoice} = assigns
    assigns = assign(assigns, :percent, percent(paid_amount(invoice), whole_amount(invoice)))

    ~H"""
    <svg
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      stroke-width="2.5"
      class={["shrink-0 -rotate-90", @class]}
      aria-hidden="true"
    >
      <circle cx="8" cy="8" r="6" class="opacity-25" />
      <circle cx="8" cy="8" r="6" pathLength="100" stroke-dasharray={"#{@percent} 100"} />
    </svg>
    """
  end

  @doc """
  Lists what the linked transfers paid of an invoice still waiting for the rest, each with a link to the
  transfer. The invoice needs `:transactions` and `:transactions_join_assoc`.
  """
  @spec payments(map()) :: Rendered.t()
  attr :invoice, :any, required: true, doc: "a `SalesInvoice` or a `CostInvoice`"
  attr :return_to, :string, required: true, doc: "where the page of a transfer leads back to"
  slot :action, doc: "beside each transfer, which it receives"

  def payments(assigns) do
    assigns =
      assign(
        assigns,
        :payments,
        Enum.map(assigns.invoice.transactions, fn transaction ->
          whole = Money.abs(transaction.amount)
          {transaction, link_part(assigns.invoice, transaction) || whole, whole}
        end)
      )

    ~H"""
    <div id="invoice-payments" class="flex flex-col">
      <div
        :for={{transaction, part, whole} <- @payments}
        id={"matched-transaction-#{transaction.id}"}
        class="flex items-center justify-between gap-4 border-t border-grey-200 py-3 last:pb-0"
      >
        <div class="flex min-w-0 flex-col gap-1">
          <.link
            kind="unstyled"
            navigate={Navigation.transaction_show_path(transaction, @return_to)}
            class="text-base text-grey-900 tabular-nums hover:underline"
          >
            {part}
          </.link>
          <p class="text-sm text-grey-600">
            {transaction.booking_date}
            <%= if !Money.equal?(part, whole) do %>
              · {from_transfer(transaction)}
            <% end %>
          </p>
        </div>
        {render_slot(@action, transaction)}
      </div>
    </div>
    """
  end

  @doc """
  How much of the invoice the linked transaction pays, without a minus: `nil` when the link does not say,
  or when the transaction paid what a cost invoice already states as paid before its issue.
  """
  @spec link_part(CostInvoice.t() | SalesInvoice.t(), Transaction.t()) :: Money.t() | nil
  def link_part(invoice, transaction) do
    part =
      Enum.find_value(invoice.transactions_join_assoc, fn link ->
        link.transaction_id == transaction.id && link.amount
      end)

    if part && not (Money.zero?(part) and stated_as_paid?(invoice)), do: part
  end

  defp stated_as_paid?(%CostInvoice{effective_paid_before_issue: paid}), do: Decimal.positive?(paid)

  defp stated_as_paid?(%SalesInvoice{}), do: false

  defp from_transfer(%{amount: amount}) do
    if Money.negative?(amount),
      do: gettext("from a transfer of %{amount}", amount: Money.abs(amount)),
      else: gettext("from a payment of %{amount}", amount: amount)
  end

  @doc "Writes an amount without its grosze when there are none, for a narrow place."
  @spec short_amount(Money.t()) :: String.t()
  def short_amount(amount) do
    if Decimal.integer?(Money.to_decimal(amount)),
      do: Money.to_string!(amount, fractional_digits: 0),
      else: Money.to_string!(amount)
  end

  @doc "Folds what a panel seldom needs under one line, so that the main decision stays alone."
  @spec more_options(map()) :: Rendered.t()
  attr :id, :string, required: true
  slot :inner_block, required: true

  def more_options(assigns) do
    ~H"""
    <details
      id={@id}
      class="group/more border-t border-grey-200 pt-4"
      phx-mounted={JS.ignore_attributes("open")}
    >
      <summary class="flex cursor-pointer list-none items-center justify-between gap-4 text-sm text-grey-700 hover:text-grey-900 [&::-webkit-details-marker]:hidden">
        {gettext("More options")}
        <.figma_icon
          name="chevron_down"
          class="size-4 transition-transform duration-200 ease-out group-open/more:rotate-180 motion-reduce:transition-none"
        />
      </summary>
      {render_slot(@inner_block)}
    </details>
    """
  end

  # A started bar stays visible and an unfinished one never looks full.
  defp percent(paid, total) do
    cond do
      Money.compare!(paid, total) != :lt ->
        100

      Money.zero?(paid) ->
        0

      true ->
        paid
        |> Money.to_decimal()
        |> Decimal.div(Money.to_decimal(total))
        |> Decimal.mult(100)
        |> Decimal.round()
        |> Decimal.to_integer()
        |> max(1)
        |> min(99)
    end
  end

  defp transfer_meta(transaction) do
    [transaction.booking_date, transaction.remittance_information_unstructured]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  @doc """
  Renders the proposals of the payment panel. The best green proposal gets the
  primary button, unless its amount is one to check first (`Windowing.amount_fits_link?/2`).
  """
  @spec proposals(map()) :: Rendered.t()
  attr :invoice, :map, required: true
  attr :accent, :string, values: ~w(rust teal), required: true
  attr :potential_transactions, :list, required: true
  attr :name_field, :atom, required: true

  def proposals(assigns) do
    assigns =
      assign(
        assigns,
        :green_idx,
        RecommendationThresholds.highest_green_index(
          assigns.potential_transactions,
          &Windowing.amount_fits_link?(assigns.invoice, &1)
        )
      )

    ~H"""
    <div class="flex flex-col gap-2">
      <.transfer_card
        :for={{{tx, score}, idx} <- Enum.with_index(@potential_transactions)}
        id={"potential-transaction-#{tx.id}"}
        accent={@accent}
        transaction={tx}
        name={Map.get(tx, @name_field)}
        score={score}
        highest_green={@green_idx == idx}
      >
        <:action>
          <.button
            phx-click="connect"
            phx-value-transaction_id={tx.id}
            variant={if(@green_idx == idx, do: "primary", else: "outline")}
            accent={@accent}
            size="small"
          >
            {gettext("Match")}
          </.button>
        </:action>
      </.transfer_card>
    </div>
    """
  end

  @doc """
  Renders the options under the proposals: asking the assistant to search older
  transactions and skipping the search.
  """
  @spec other_options(map()) :: Rendered.t()
  attr :invoice, :map, required: true
  attr :is_cost_invoice, :boolean, required: true

  attr :refund?, :boolean,
    default: false,
    doc: "the seller of a cost invoice owes money back on it"

  attr :listed?, :boolean, default: true, doc: "whether transfers to choose from are shown above"
  attr :assistant?, :boolean, default: false
  attr :question, :string, required: true, doc: "what the button asks the assistant right away"
  attr :can_write, :boolean, default: false

  attr :bank_connected?, :boolean,
    required: true,
    doc: "without a bank there is no transfer to search for: the invoice is marked as paid by hand"

  attr :folded, :boolean,
    default: false,
    doc: "inside `more_options`, which draws the rule itself"

  attr :overdue?, :boolean, default: false, doc: "the invoice still waits past its due date"

  def other_options(assigns) do
    # Without a bank there are no older transactions the assistant could search.
    assigns = assign(assigns, :assistant?, assigns.assistant? and assigns.bank_connected?)

    ~H"""
    <div
      :if={@assistant? or @can_write}
      class={[
        "@container flex flex-col gap-3",
        if(@folded, do: "pt-4", else: "mt-2 border-t border-grey-200 pt-6")
      ]}
    >
      <div
        :if={@assistant?}
        class="flex flex-col items-start gap-3 @md:flex-row @md:justify-between @md:gap-4"
      >
        <p class="max-w-[325px] text-sm text-grey-700 not-in-data-invoice-screen:role-body">
          <%= cond do %>
            <% not @listed? -> %>
              {gettext("Ask Firmowid to search older transactions.")}
            <% @is_cost_invoice -> %>
              {gettext("Is the right transfer not here? Firmowid will search older transactions.")}
            <% true -> %>
              {gettext("Is the right payment not here? Firmowid will search older transactions.")}
          <% end %>
        </p>
        <.button
          id="invoice-assistant"
          type="button"
          variant="outline"
          size="small"
          phx-click={
            Phoenix.LiveView.JS.push("ask",
              target: "#firmowid-assistant",
              value: Map.put(MatchingComponents.subject(@invoice), :question, @question)
            )
          }
        >
          <.figma_icon name="chat_bubble_left_ellipsis" class="size-4" />
          {gettext("Ask Firmowid")}
        </.button>
      </div>
      <div
        :if={@can_write}
        class="flex flex-col items-start gap-3 @md:flex-row @md:justify-between @md:gap-4"
      >
        <p class="max-w-[325px] text-sm text-grey-700 not-in-data-invoice-screen:role-body">
          <%= cond do %>
            <% not @bank_connected? and @refund? -> %>
              {gettext(
                "Did the seller already give the money back, by transfer, in cash or by deducting it from another invoice? Confirm it and Firmowid will stop waiting for the refund."
              )}
            <% not @bank_connected? -> %>
              {gettext(
                "Is the invoice already paid? Mark it and Firmowid will stop waiting for the payment."
              )}
            <% @refund? -> %>
              {gettext(
                "Did the seller refund it in cash or deduct it from another invoice? Skip searching for the transfer and the invoice will be settled outside the system."
              )}
            <% @is_cost_invoice -> %>
              {gettext(
                "Paid in cash or from an account outside Firmowid? Skip searching for the transfer and the invoice will be settled outside the system."
              )}
            <% true -> %>
              {gettext(
                "Did the client pay in cash or to an account outside Firmowid? Skip searching for the payment and the invoice will be settled outside the system."
              )}
          <% end %>
        </p>
        <%!-- Figma "Płatność / Status rozliczenia": on Skip the status tile grows and turns
             "settled outside the system" while the button shrinks to its undo icon (InvoiceMotion);
             the pair then glides into the header, where `skipped_status` takes over (MotionCard). --%>
        <div class="group/skip flex shrink-0 gap-2" data-skip-group data-motion-anchor>
          <span
            class={[
              "flex h-7.5 w-10 items-center justify-center rounded-sm border transition-[width,background-color,border-color,color] duration-300 ease-in-out group-data-skipping/skip:w-[66px] group-data-skipping/skip:border-moss-200 group-data-skipping/skip:bg-moss-200 group-data-skipping/skip:text-moss-700",
              if(@overdue? and @bank_connected?,
                do: "border-brick-200 bg-brick-200 text-brick-700",
                else: "border-grey-200 bg-white text-grey-900"
              )
            ]}
            aria-hidden="true"
          >
            <.figma_icon name="card" class="size-4" />
          </span>
          <.button
            id="invoice-skip-button"
            phx-hook="InvoiceMotion"
            phx-click="toggle-invoicing"
            variant="tertiary"
            size="small"
            class={[
              "relative overflow-hidden group-data-skipping/skip:w-[66px] group-data-skipping/skip:transition-[width,scale,background-color] group-data-skipping/skip:duration-300 group-data-skipping/skip:ease-in-out",
              if(@bank_connected?, do: "w-23", else: "w-46")
            ]}
          >
            <span class="transition-opacity duration-100 ease-out group-data-skipping/skip:opacity-0">
              {skip_label(@bank_connected?, @refund?)}
            </span>
            <.figma_icon
              name="return"
              class="absolute inset-0 m-auto size-4 opacity-0 transition-opacity duration-150 ease-out group-data-skipping/skip:opacity-100 group-data-skipping/skip:delay-150"
            />
          </.button>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Renders the "settled outside the system" status of a skipped invoice: the moss tile and the
  undo button, equal halves of 140px (Figma "Płatność / Status rozliczenia", Stan=Pominięta).
  """
  @spec skipped_status(map()) :: Rendered.t()
  attr :can_write, :boolean, required: true

  attr :bank_connected?, :boolean,
    required: true,
    doc: "without a bank the invoice was marked as paid by hand, and the undo says so"

  attr :refund?, :boolean,
    default: false,
    doc: "the seller of a cost invoice owed money back on it"

  attr :overdue?, :boolean,
    default: false,
    doc: "the due date has passed, which shows again after undo"

  def skipped_status(assigns) do
    assigns = assign(assigns, :undo_label, undo_label(assigns.bank_connected?, assigns.refund?))

    ~H"""
    <%!-- On undo it turns back into "Skip" in place first (InvoiceMotion): the tile shrinks
         to 40px and takes its waiting colour, the button widens to 92px and shows its label again. --%>
    <div
      class={["group/skip flex shrink-0 gap-2", (@can_write and @bank_connected?) && "w-35"]}
      data-skip-group
      data-motion-anchor
    >
      <span
        class={[
          "flex h-7.5 w-[66px] shrink-0 items-center justify-center rounded-sm border border-moss-200 bg-moss-200 text-moss-700 transition-[width,background-color,border-color,color] duration-300 ease-in-out group-data-skipping/skip:w-10",
          if(@overdue? and @bank_connected?,
            do:
              "group-data-skipping/skip:border-brick-200 group-data-skipping/skip:bg-brick-200 group-data-skipping/skip:text-brick-700",
            else:
              "group-data-skipping/skip:border-grey-200 group-data-skipping/skip:bg-white group-data-skipping/skip:text-grey-900"
          )
        ]}
        title={skipped_title(@bank_connected?, @refund?)}
      >
        <.figma_icon name="card" class="size-4" />
      </span>
      <.button
        :if={@can_write}
        id="invoice-unskip-button"
        type="button"
        variant="tertiary"
        size="small"
        class={
          [
            "relative overflow-hidden",
            # Beside a bank the button takes what the tile leaves, so the pair stays 140px throughout.
            if(@bank_connected?,
              do: "min-w-0 flex-1",
              else:
                "w-[66px] shrink-0 transition-[width] duration-300 ease-in-out group-data-skipping/skip:w-46"
            )
          ]
        }
        phx-hook="InvoiceMotion"
        phx-click="toggle-invoicing"
        aria-label={@undo_label}
        title={@undo_label}
      >
        <.figma_icon
          name="return"
          class="size-4 transition-opacity duration-100 ease-out group-data-skipping/skip:opacity-0"
        />
        <span
          class="absolute inset-0 m-auto flex items-center justify-center opacity-0 transition-opacity duration-150 ease-out group-data-skipping/skip:opacity-100 group-data-skipping/skip:delay-150"
          aria-hidden="true"
        >
          {skip_label(@bank_connected?, @refund?)}
        </span>
      </.button>
    </div>
    """
  end

  @doc "The button that skips an invoice; without a bank it settles the invoice by hand."
  @spec skip_label(boolean(), boolean()) :: String.t()
  def skip_label(true = _bank_connected?, _refund?), do: gettext("Skip")
  def skip_label(false, true = _refund?), do: gettext("Confirm the refund")
  def skip_label(false, false), do: gettext("Mark as paid")

  @doc "The button that undoes `skip_label/2`."
  @spec undo_label(boolean(), boolean()) :: String.t()
  def undo_label(true = _bank_connected?, _refund?), do: gettext("Undo skipping")
  def undo_label(false, true = _refund?), do: gettext("Undo settling the refund")
  def undo_label(false, false), do: gettext("Undo marking as paid")

  @doc "The title of the payment panel of a skipped invoice."
  @spec skipped_title(boolean(), boolean()) :: String.t()
  def skipped_title(bank_connected?, refund? \\ false)
  def skipped_title(true, _refund?), do: gettext("Settled outside the system")
  def skipped_title(false, true), do: gettext("Refund settled")
  def skipped_title(false, false), do: gettext("Paid outside the bank")

  @doc "What the payment panel of a skipped invoice says."
  @spec skipped_text(boolean(), boolean()) :: String.t()
  def skipped_text(bank_connected?, refund? \\ false)

  def skipped_text(true, _refund?),
    do:
      gettext(
        "Searching for payments was skipped. The invoice is settled outside Firmowid, so we will not match a transfer to it."
      )

  def skipped_text(false, true), do: gettext("The refund is marked as settled, so Firmowid is not waiting for it.")

  def skipped_text(false, false), do: gettext("The invoice is marked as paid, so Firmowid is not waiting for a payment.")

  # TODO(design-review): provisional: without a bank the status is green, as "Paid" is.
  # Alternative: the neutral grey of "Skipped".
  @doc "The tone and the label of a skipped invoice's status badge."
  @spec skipped_badge(boolean(), boolean()) :: {String.t(), String.t()}
  def skipped_badge(bank_connected?, refund? \\ false)
  def skipped_badge(true, _refund?), do: {"neutral", gettext("Skipped")}
  def skipped_badge(false, refund?), do: {"success", skipped_title(false, refund?)}

  @doc "What an open invoice's payment panel and row say when no bank is connected."
  @spec no_bank_text() :: String.t()
  def no_bank_text, do: gettext("No bank account is connected, so Firmowid does not see payments.")

  @doc """
  Renders the Figma "Status buttony" Type=Komplet: the green "Complete" tile and, to undo,
  a grey icon button beside it. Without `undo` the tile fills the 140px and ends with a check.
  The rest attributes (`phx-click`, `aria-label`, `title`) go to the undo button.
  """
  @spec complete_status(map()) :: Rendered.t()
  attr :undo, :boolean, default: false
  attr :rest, :global, include: ~w(phx-click aria-label title)

  def complete_status(assigns) do
    ~H"""
    <div class="flex h-7.5 w-35 shrink-0 gap-2">
      <div class={[
        "flex h-full items-center rounded-sm bg-moss-200 text-sm/none font-medium text-moss-700",
        if(@undo, do: "flex-1 justify-center", else: "w-full justify-between px-2")
      ]}>
        <span>{gettext("Complete")}</span>
        <.figma_icon :if={!@undo} name="check" class="size-4" />
      </div>
      <.button :if={@undo} type="button" variant="tertiary" size="small" class="w-8 px-0" {@rest}>
        <.figma_icon name="return" class="size-4" />
      </.button>
    </div>
    """
  end

  @doc """
  Renders the Figma "Status buttony" Type=Dokument: the document tile and the "Skip" button,
  or, once skipped, the green tile and the undo button (two equal halves). The rest attributes (`phx-click`) go to the button.
  """
  @spec document_status(map()) :: Rendered.t()
  attr :skipped, :boolean, default: false
  attr :rest, :global, include: ~w(phx-click)

  def document_status(%{skipped: true} = assigns) do
    ~H"""
    <div class="flex h-7.5 w-35 shrink-0 gap-2">
      <div class="flex h-full w-[66px] shrink-0 items-center justify-center rounded-sm bg-moss-200 text-moss-700">
        <.figma_icon name="invoice_full" class="size-4" />
      </div>
      <%!-- TODO(design-review): provisional (DSL migration): px-0 now applies, undo and the tile are
        equal halves (before: undo wider). Alternative: drop px-0. --%>
      <.button
        type="button"
        variant="tertiary"
        size="small"
        class="flex-1 px-0"
        aria-label={gettext("Undo skipping")}
        title={gettext("Undo skipping")}
        {@rest}
      >
        <.figma_icon name="return" class="size-4" />
      </.button>
    </div>
    """
  end

  def document_status(assigns) do
    ~H"""
    <div class="flex h-7.5 w-35 shrink-0 gap-2">
      <div class="flex h-full w-10 items-center justify-center rounded-sm bg-grey-200 text-grey-700">
        <.figma_icon name="invoice_full" class="size-4" />
      </div>
      <.button type="button" variant="tertiary" size="small" class="flex-1" {@rest}>
        {gettext("Skip")}
      </.button>
    </div>
    """
  end

  @doc """
  Renders one row of "What else can you do?": the text and its control, side by side, or
  stacked on phones.
  """
  @spec option_row(map()) :: Rendered.t()
  attr :fixed_text, :boolean, default: false, doc: "the text keeps Figma's 325px"
  slot :inner_block, required: true
  slot :control

  def option_row(assigns) do
    ~H"""
    <div class={[
      "flex gap-4 max-md:flex-col max-md:items-start max-md:gap-2",
      if(@fixed_text, do: "items-start justify-between", else: "items-center")
    ]}>
      <p class={[
        "text-sm text-grey-700 not-in-data-invoice-screen:role-body",
        if(@fixed_text, do: "w-81.25 max-md:w-full", else: "min-w-0 flex-1 max-md:flex-none")
      ]}>
        {render_slot(@inner_block)}
      </p>
      <div :if={@control != []} class="flex shrink-0">
        {render_slot(@control)}
      </div>
    </div>
    """
  end

  @doc "Renders the text under a panel title."
  @spec panel_text(map()) :: Rendered.t()
  slot :inner_block, required: true

  def panel_text(assigns) do
    ~H"""
    <p class="-mt-1 text-sm text-grey-700 not-in-data-invoice-screen:role-body">
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc "Renders the KSeF wordmark in its brand colours."
  @spec ksef_wordmark(map()) :: Rendered.t()
  def ksef_wordmark(assigns) do
    ~H"""
    <span class="font-bold"><span class="text-[#102d69]">KS</span><span class="text-[#e20e17]">e</span><span class="text-[#102d69]">F</span></span>
    """
  end

  @doc """
  Renders the "History KSeF" action: the KSeF wordmark keeps its brand colours.
  """
  @spec ksef_history_button(map()) :: Rendered.t()
  attr :failed, :boolean, default: false
  attr :rest, :global

  def ksef_history_button(assigns) do
    ~H"""
    <%!-- TODO(design-review): provisional (DSL migration): text-brick-700 now applies, a failed send
      turns label and icon red (before: grey-900, only the dot red). Alternative: drop it. --%>
    <.button
      id="invoice-history-button"
      type="button"
      variant="ghost"
      class={["relative", @failed && "text-brick-700"]}
      {@rest}
    >
      <.figma_icon name="history" class="size-5" />
      <span>
        {gettext("History")}
        <.ksef_wordmark />
      </span>
      <span
        :if={@failed}
        class="absolute -top-1 -right-1 size-2 rounded-full bg-brick-700"
        aria-label={gettext("Sending failed")}
      />
    </.button>
    """
  end

  @doc """
  Renders the analysis category of the invoice with where it comes from: chosen by
  the owner, recognised for certain (a tax or ZUS transfer) or suggested by Firmowid.
  """
  @spec category_value(map()) :: Rendered.t()
  attr :resolution, :any, required: true

  def category_value(assigns) do
    {category, source} = assigns.resolution

    assigns =
      assign(assigns,
        label:
          if(category,
            do: FirmowidWeb.Analysis.Components.PeriodDetails.category_label(category),
            else: gettext("Uncategorized")
          ),
        note:
          case source do
            :jev -> gettext("suggested by Firmowid")
            :certain -> gettext("recognised from the transfer")
            _confirmed_or_none -> nil
          end
      )

    ~H"""
    <.summary_value id="invoice-category" value={@label} note={@note} />
    """
  end

  @doc """
  Returns the match score of a transaction among the scored candidates, which also
  hold the transactions already matched to the invoice; nil when it is not scored.
  """
  @spec score_of([{map(), float()}], map()) :: float() | nil
  def score_of(potential_transactions, transaction) do
    Enum.find_value(potential_transactions, fn {tx, score} ->
      if tx.id == transaction.id, do: score
    end)
  end

  @doc "Names an invoice payment method (cost invoice and FA(3) codes)."
  @spec payment_method_label(atom()) :: String.t()
  def payment_method_label(:cash), do: gettext("Cash")
  def payment_method_label(:card), do: gettext("Card")
  def payment_method_label(:voucher), do: gettext("Voucher")
  def payment_method_label(:check), do: gettext("Cheque")
  def payment_method_label(:loan), do: gettext("Loan")
  def payment_method_label(:credit), do: gettext("Loan")
  def payment_method_label(:bank_transfer), do: gettext("Bank transfer")
  def payment_method_label(:transfer), do: gettext("Bank transfer")
  def payment_method_label(:mobile), do: gettext("Mobile payment")

  @doc "Returns the payment term as days from the issue date, nil without both dates."
  @spec payment_term_note(Date.t() | nil, Date.t() | nil) :: String.t() | nil
  def payment_term_note(%Date{} = issued, %Date{} = due) do
    days = Date.diff(due, issued)
    if days > 0, do: ngettext("%{count} day from issue", "%{count} days from issue", days)
  end

  def payment_term_note(_issued, _due), do: nil

  @doc "Returns the VAT rate as a note (\"23%\") when the amounts give one of the Polish rates."
  @spec vat_rate_note(Money.t() | nil, Decimal.t() | nil) :: String.t() | nil
  def vat_rate_note(%Money{} = net, %Decimal{} = vat) do
    net = Money.to_decimal(net)

    if Decimal.gt?(net, 0) do
      rate =
        vat |> Decimal.div(net) |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer()

      if rate in [0, 5, 8, 23], do: "#{rate}%"
    end
  end

  def vat_rate_note(_net, _vat), do: nil

  @doc """
  Renders the invoice status as the Figma "Faktura / Etykieta statusu": the design-system
  badge with the tint's 700 text (grey, moss, amber, brick) the invoice page uses.
  """
  @spec status_badge(map()) :: Rendered.t()
  attr :id, :string, default: "invoice-status-badge"
  attr :tone, :string, values: ~w(neutral success partial danger), required: true

  attr :large, :boolean,
    default: false,
    doc: "at the size of the text around it, when it carries an amount"

  slot :inner_block, required: true

  def status_badge(assigns) do
    ~H"""
    <FirmowidWeb.DesignSystem.Components.Badge.badge
      id={@id}
      tone={@tone}
      class={[
        case @tone do
          "neutral" -> "text-grey-700!"
          "success" -> "text-moss-700!"
          "partial" -> "text-amber-700!"
          "danger" -> "text-brick-700!"
        end,
        @large && "h-7! text-sm!"
      ]}
    >
      {render_slot(@inner_block)}
    </FirmowidWeb.DesignSystem.Components.Badge.badge>
    """
  end

  @doc "Returns how many days are left until the date, or how long ago it passed."
  @spec days_note(Date.t() | nil, Date.t()) :: String.t() | nil
  def days_note(nil, _today), do: nil

  def days_note(date, today) do
    case Date.diff(date, today) do
      0 -> gettext("today")
      days when days > 0 -> ngettext("in %{count} day", "in %{count} days", days)
      days -> ngettext("%{count} day ago", "%{count} days ago", -days)
    end
  end
end
