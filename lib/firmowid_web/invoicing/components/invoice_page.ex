defmodule FirmowidWeb.Invoicing.Components.InvoicePage do
  @moduledoc """
  Building blocks of the single invoice page (Figma "Pojedyncza faktura"): the
  ledger-coloured band with the title, actions and summary, white panels below it,
  detail rows, and the payment panel with transfer proposals.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.FigmaIcon
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing.RecommendationThresholds
  alias FirmowidWeb.Invoicing.Components.MatchingComponents
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.LiveView.JS
  alias Phoenix.LiveView.Rendered

  @doc "Renders the band: breadcrumb, party name, actions, summary and notices."
  @spec band(map()) :: Rendered.t()
  attr :accent, :string, values: ~w(rust teal), required: true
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
      if(@accent == "rust", do: "bg-rust-200", else: "bg-teal-200")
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
              {gettext("Invoices")}
            </.link>
            <span :if={@number} class="text-sm text-grey-400" aria-hidden="true">/</span>
            <span :if={@number} class="text-sm text-grey-600">{@number}</span>
          </nav>
          <h1 class="text-3xl/tight font-bold text-grey-900 max-lg:text-2xl/tight">{@title}</h1>
        </div>
        <%!-- The band's actions take the ledger colour on hover instead of the ghost grey:
          rust-300 on cost invoices, teal-300 on sales ones. Only the triggers themselves,
          not the buttons of the modals and menus they open. --%>
        <div
          :if={@actions != []}
          class={[
            "flex items-center gap-3 [&>:is(a,button)]:active:text-grey-900 [&>div>button]:active:text-grey-900",
            if(@accent == "rust",
              do:
                "[&>:is(a,button)]:hover:bg-rust-300 [&>:is(a,button)]:active:bg-rust-400 [&>div>button]:hover:bg-rust-300 [&>div>button]:focus-visible:bg-rust-300 [&>div>button]:active:bg-rust-400 [&>div>button]:aria-expanded:bg-rust-300",
              else:
                "[&>:is(a,button)]:hover:bg-teal-300 [&>:is(a,button)]:active:bg-teal-400 [&>div>button]:hover:bg-teal-300 [&>div>button]:focus-visible:bg-teal-300 [&>div>button]:active:bg-teal-400 [&>div>button]:aria-expanded:bg-teal-300"
            )
          ]}
        >
          {render_slot(@actions)}
        </div>
      </header>
      <%!-- Fixed at Figma's 103px from xl up, so matching or skipping a payment,
        which changes the amount, the status and the due-date note, never moves the page. --%>
      <div
        id="invoice-summary"
        class="relative grid grid-cols-1 gap-y-6 rounded-sm bg-white px-6 py-5 sm:max-lg:grid-cols-[repeat(2,minmax(max-content,1fr))] lg:max-xl:grid-cols-[repeat(3,minmax(max-content,1fr))] xl:flex xl:h-25.75 xl:flex-nowrap xl:gap-y-0"
        phx-hook={@summary_key && "MotionCard"}
        data-motion-key={@summary_key}
      >
        {render_slot(@summary)}
      </div>
      {render_slot(@notice)}
    </div>
    """
  end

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
      <p class="text-sm text-grey-500">{@label}</p>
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
      <p id={@id} class="text-sm font-medium whitespace-nowrap text-grey-900">{@value}</p>
      <p :if={@note} class="text-xs/[1.4] font-medium whitespace-nowrap text-grey-500">{@note}</p>
    </div>
    """
  end

  @doc "Renders the amount of the summary in the ledger colour."
  @spec summary_amount(map()) :: Rendered.t()
  attr :accent, :string, values: ~w(rust teal), required: true
  attr :amount, :any, required: true

  def summary_amount(assigns) do
    ~H"""
    <p
      id="total-amount"
      class={[
        "text-2xl/tight font-semibold whitespace-nowrap",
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
      <p class="min-w-0 grow text-sm/[1.35]">{render_slot(@inner_block)}</p>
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

  @doc "Renders the two columns under the band."
  @spec columns(map()) :: Rendered.t()
  slot :left, required: true
  slot :right, required: true

  def columns(assigns) do
    ~H"""
    <div class="flex flex-col gap-6 px-4 pt-6 pb-12 lg:flex-row lg:items-start lg:px-8">
      <div class="flex min-w-0 flex-1 flex-col gap-6">{render_slot(@left)}</div>
      <div class="flex min-w-0 flex-1 flex-col gap-6">{render_slot(@right)}</div>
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
          <h2 class="text-h5/[1.4] font-medium text-grey-900">{@title}</h2>
          {render_slot(@title_extra)}
        </div>
        {render_slot(@action)}
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc "Renders a label and value row of the details panel, with an optional note under the value."
  @spec detail_row(map()) :: Rendered.t()
  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :note, :string, default: nil
  attr :piece_id, :string, default: nil
  attr :mono, :boolean, default: false, doc: "long identifiers (KSeF number, account) at 13px"

  def detail_row(assigns) do
    ~H"""
    <div class="flex gap-4 border-b border-grey-100 py-2 last:border-b-0">
      <label for={@piece_id} class="w-38 shrink-0 text-sm text-grey-500">{@label}</label>
      <div class="flex min-w-0 flex-1 flex-col">
        <p
          id={@piece_id}
          class={["wrap-anywhere text-grey-900", if(@mono, do: "text-[13px]/[1.5]", else: "text-sm")]}
        >
          {@value}
        </p>
        <p :if={@note} class="text-xs/[1.4] font-medium text-grey-500">{@note}</p>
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
  attr :score, :float, required: true
  attr :highest_green, :boolean, default: false

  def match_score(assigns) do
    level = RecommendationThresholds.prediction_level(assigns.score, assigns.highest_green)
    filled = %{high: 3, mid: 2, low: 1}[level]

    assigns =
      assign(assigns,
        level: level,
        filled: filled,
        percent: round(100 * assigns.score)
      )

    ~H"""
    <span
      id={@id}
      class={[
        "inline-flex items-center gap-1.5",
        score_color_styles(@level)
      ]}
      title={gettext("AI score: %{percent}% confidence", percent: @percent)}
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
      <span class="text-xs/[1.4] font-medium">{@percent}%</span>
    </span>
    """
  end

  defp score_color_styles(:high), do: "text-moss-700"
  defp score_color_styles(:mid), do: "text-grey-700"
  defp score_color_styles(:low), do: "text-grey-500"

  # The three bars of the score, shortest first.
  defp bar_height_styles(1), do: "h-1.5"
  defp bar_height_styles(2), do: "h-2.25"
  defp bar_height_styles(3), do: "h-3"

  @doc "Renders a bank transaction proposed for, or matched to, the invoice."
  @spec transfer_card(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :accent, :string, values: ~w(rust teal), required: true
  attr :transaction, :map, required: true
  attr :name, :string, default: nil
  attr :score, :float, default: nil
  attr :highest_green, :boolean, default: false
  slot :action

  def transfer_card(assigns) do
    ~H"""
    <div id={@id} class="flex items-center gap-4 rounded-sm border border-grey-200 py-3 pr-3 pl-4">
      <div class="flex min-w-0 flex-1 flex-col gap-1">
        <p class="truncate text-sm font-medium text-grey-900">{@name}</p>
        <div class="flex min-w-0 flex-col gap-0.5">
          <p class="truncate text-xs/[1.4] font-medium text-grey-500">
            {transfer_meta(@transaction)}
          </p>
          <.match_score
            :if={@score}
            id={"match-prediction-score-#{@transaction.id}"}
            score={@score}
            highest_green={@highest_green}
          />
        </div>
      </div>
      <p class={[
        "text-sm font-medium whitespace-nowrap",
        if(@accent == "rust", do: "text-rust-700", else: "text-teal-700")
      ]}>
        {@transaction.amount}
      </p>
      {render_slot(@action)}
    </div>
    """
  end

  defp transfer_meta(transaction) do
    [transaction.booking_date, transaction.remittance_information_unstructured]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  @doc """
  Renders the proposals of the payment panel. The best green proposal gets the
  primary button.
  """
  @spec proposals(map()) :: Rendered.t()
  attr :accent, :string, values: ~w(rust teal), required: true
  attr :potential_transactions, :list, required: true
  attr :name_field, :atom, required: true

  def proposals(assigns) do
    assigns =
      assign(
        assigns,
        :green_idx,
        RecommendationThresholds.highest_green_index(assigns.potential_transactions)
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
  attr :assistant?, :boolean, default: false
  attr :can_write, :boolean, default: false

  def other_options(assigns) do
    ~H"""
    <div
      :if={@assistant? or @can_write}
      class="@container mt-2 flex flex-col gap-3 border-t border-grey-200 pt-6"
    >
      <div
        :if={@assistant?}
        class="flex flex-col items-start gap-3 @md:flex-row @md:justify-between @md:gap-4"
      >
        <p class="max-w-[325px] text-sm text-grey-700">
          <%= if @is_cost_invoice do %>
            {gettext("Is the right transfer not here? Firmowid will search older transactions.")}
          <% else %>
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
              value: MatchingComponents.subject(@invoice)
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
        <p class="max-w-[325px] text-sm text-grey-700">
          <%= if @is_cost_invoice do %>
            {gettext(
              "Paid in cash or from an account outside Firmowid? Skip searching for the transfer and the invoice will be settled outside the system."
            )}
          <% else %>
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
            class="flex h-7.5 w-10 items-center justify-center rounded-sm border border-grey-200 bg-white text-grey-900 transition-[width,background-color,border-color,color] duration-300 ease-in-out group-data-skipping/skip:w-[66px] group-data-skipping/skip:border-moss-200 group-data-skipping/skip:bg-moss-200 group-data-skipping/skip:text-moss-700"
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
            class="relative w-[111px] overflow-hidden group-data-skipping/skip:w-[66px] group-data-skipping/skip:transition-[width,scale,background-color] group-data-skipping/skip:duration-300 group-data-skipping/skip:ease-in-out"
          >
            <span class="transition-opacity duration-100 ease-out group-data-skipping/skip:opacity-0">
              {gettext("Skip")}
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

  def skipped_status(assigns) do
    ~H"""
    <%!-- On undo it turns back into "Skip" in place first (InvoiceMotion): the tile shrinks
         to 40px and whitens, the button widens to 111px and shows its label again. --%>
    <div class="group/skip flex shrink-0 gap-2" data-skip-group data-motion-anchor>
      <span
        class="flex h-7.5 w-[66px] shrink-0 items-center justify-center rounded-sm border border-moss-200 bg-moss-200 text-moss-700 transition-[width,background-color,border-color,color] duration-300 ease-in-out group-data-skipping/skip:w-10 group-data-skipping/skip:border-grey-200 group-data-skipping/skip:bg-white group-data-skipping/skip:text-grey-900"
        title={gettext("Settled outside the system")}
      >
        <.figma_icon name="card" class="size-4" />
      </span>
      <.button
        :if={@can_write}
        id="invoice-unskip-button"
        type="button"
        variant="tertiary"
        size="small"
        class="relative w-[66px] shrink-0 overflow-hidden transition-[width] duration-300 ease-in-out group-data-skipping/skip:w-[111px]"
        phx-hook="InvoiceMotion"
        phx-click="toggle-invoicing"
        aria-label={gettext("Undo skipping")}
        title={gettext("Undo skipping")}
      >
        <.figma_icon
          name="return"
          class="size-4 transition-opacity duration-100 ease-out group-data-skipping/skip:opacity-0"
        />
        <span
          class="absolute inset-0 m-auto flex items-center justify-center opacity-0 transition-opacity duration-150 ease-out group-data-skipping/skip:opacity-100 group-data-skipping/skip:delay-150"
          aria-hidden="true"
        >
          {gettext("Skip")}
        </span>
      </.button>
    </div>
    """
  end

  @doc "Renders the text under a panel title."
  @spec panel_text(map()) :: Rendered.t()
  slot :inner_block, required: true

  def panel_text(assigns) do
    ~H"""
    <p class="-mt-1 text-sm text-grey-700">{render_slot(@inner_block)}</p>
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
  badge with the tint's 700 text (grey, moss, brick) the invoice page uses.
  """
  @spec status_badge(map()) :: Rendered.t()
  attr :tone, :string, values: ~w(neutral success danger), required: true
  slot :inner_block, required: true

  def status_badge(assigns) do
    ~H"""
    <FirmowidWeb.DesignSystem.Components.Badge.badge
      id="invoice-status-badge"
      tone={@tone}
      class={[
        case @tone do
          "neutral" -> "text-grey-700!"
          "success" -> "text-moss-700!"
          "danger" -> "text-brick-700!"
        end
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
