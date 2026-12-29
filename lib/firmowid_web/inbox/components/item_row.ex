defmodule FirmowidWeb.Inbox.Components.ItemRow do
  @moduledoc "The rows of the inbox: one item in each, or a group of items of one kind."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges, only: [bank_badge: 1]

  import FirmowidWeb.Inbox.Components.ItemActions,
    only: [better_file_button: 1, decide: 2, size_styles: 1]

  import FirmowidWeb.Inbox.Components.ItemPanel, only: [item_panel: 1, panel_styles: 0]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Components.SellerAccountWarning

  @doc """
  A queue item, a white card one line tall: a small tile coloured by its kind (or the bank's
  logo), the title with who it concerns, the deadline, the amount and the main button. The rest
  of the row opens what stands behind the item (`ItemPanel`); one item is open at a time, so the
  page keeps which.

  As the row narrows it drops the deadline, then the amount, and on phones the button goes under
  the text. A text cut by the columns takes their place while the row is hovered (the inbox's
  `.SmoothHeight` hook marks such a row with `data-truncated`).
  """
  attr :item, :map, required: true
  attr :open?, :boolean, default: false

  attr :layer, :atom,
    default: :me,
    values: [:company, :me],
    doc: "the inbox's layer: the company's rows look apart from the member's own"

  attr :nested?, :boolean, default: false, doc: "whether it is a row of a group (`group_row/1`)"
  attr :fresh, :boolean, default: false, doc: "arrived while the page was open; it lights up once"

  attr :upload, :map, default: nil, doc: "see `ItemPanel.item_panel/1`"

  attr :today, Date,
    required: true,
    doc: "the organization's today, for the deadline and the days the menu puts it aside until"

  def item_row(assigns) do
    assigns =
      assign(assigns,
        decision: Queue.primary_decision(assigns.item),
        company?: assigns.layer == :company,
        subtitle: assigns.item.person || assigns.item.context,
        described_by:
          "item-#{assigns.item.id}-toggle" <>
            if(assigns.item[:account_warning],
              do: " item-#{assigns.item.id}-account-badge",
              else: ""
            )
      )

    ~H"""
    <article
      id={"item-#{@item.id}"}
      class={[
        "@container bg-white",
        article_styles(@company?, @nested?, @open?),
        @fresh && "motion-safe:animate-arrive"
      ]}
    >
      <.row
        id={@item.id}
        company?={@company?}
        framed?={@company? and @open? and not @nested?}
        open?={@open?}
        subtitle={@subtitle}
        due?={@item[:due_on] != nil}
        amount?={Map.has_key?(@item, :amount)}
        button?={
          @decision != nil or Map.has_key?(@item, :better_file_for) or
            (Map.has_key?(@item, :action) and not Map.has_key?(@item, :reminder))
        }
      >
        <:lead><.tile item={@item} /></:lead>
        {@item.title}{if @item[:date_range], do: " " <> @item.date_range}
        <:badge :if={@item[:account_warning]}>
          <.badge id={"item-#{@item.id}-account-badge"} tone="danger">
            {SellerAccountWarning.badge_label()}
          </.badge>
        </:badge>
        <:due>
          <span
            :if={@item[:due_on]}
            class={[
              if(Date.before?(@item.due_on, @today), do: "text-brick-700", else: "text-grey-600")
            ]}
          >
            {Queue.due_label(@item.due_on, @today)}
          </span>
        </:due>
        <:amount>
          <span
            :if={@item[:amount]}
            class={[if(@item[:income?], do: "text-teal-700", else: "text-grey-900")]}
          >
            {if @item[:income?], do: "+"}{@item.amount}
          </span>
        </:amount>
        <:action>
          <.button
            :if={@decision}
            id={"item-#{@item.id}-#{@decision.action}"}
            type="button"
            size="small"
            variant={if @item.section in [:fix, :today], do: "special", else: "outline"}
            class={
              [
                size_styles(@layer),
                # Less padding keeps "Jak w 2025" within the company's 96px.
                @company? && @decision[:row_label] && "px-1"
              ]
            }
            aria-label={@company? && @decision[:row_label] && @decision.label}
            aria-describedby={@described_by}
            phx-click={decide(@item.id, @decision)}
          >
            {(@company? && @decision[:row_label]) || @decision.label}
          </.button>
          <.better_file_button
            :if={!@decision and Map.has_key?(@item, :better_file_for)}
            layer={@layer}
            item={@item}
            variant={button_variant(@item)}
            label={@company? && pgettext("inbox row", "Add file")}
          />
          <.link
            :if={!@decision and Map.has_key?(@item, :href)}
            kind="button"
            navigate={@item.href}
            aria-label={@company? && @item[:row_label] && @item.action}
            aria-describedby={@described_by}
            size="small"
            variant={button_variant(@item)}
            class={[size_styles(@layer), grey_styles(@item)]}
          >
            {(@company? && @item[:row_label]) || @item.action}
          </.link>
          <.button
            :if={
              !@decision and Map.has_key?(@item, :action) and
                not Enum.any?([:href, :reminder], &Map.has_key?(@item, &1))
            }
            id={"item-#{@item.id}-open"}
            type="button"
            size="small"
            variant={button_variant(@item)}
            class={[size_styles(@layer), grey_styles(@item)]}
            aria-describedby={@described_by}
            aria-expanded={to_string(@open?)}
            aria-controls={"item-#{@item.id}-panel"}
            phx-click="toggle_item"
            phx-value-id={@item.id}
          >
            {@item.action}
          </.button>
        </:action>
      </.row>
      <.item_panel
        :if={@open?}
        item={@item}
        upload={@upload}
        today={@today}
        layer={@layer}
        nested?={@nested?}
      />
    </article>
    """
  end

  @doc """
  Items of one group (`Queue.group_id/1`) in one row, which opens the list of them, each a row of
  its own (`item_row/1`).
  """
  attr :id, :string, required: true, doc: "from `Queue.group_id/1`"
  attr :count, :integer, required: true, doc: "how many items the group has"
  attr :names, :string, required: true, doc: "who they concern"
  attr :note, :string, default: nil, doc: "what holds for all of them, above the list"

  attr :question, :string,
    default: nil,
    doc: "what its button asks the assistant about all of them"

  attr :open?, :boolean, required: true
  attr :layer, :atom, default: :me, values: [:company, :me], doc: "see `item_row/1`"
  slot :inner_block, required: true, doc: "the list, shown while the row is open"

  def group_row(assigns) do
    assigns = assign(assigns, company?: assigns.layer == :company)

    ~H"""
    <article
      id={"item-#{@id}"}
      class={["@container bg-white", article_styles(@company?, false, @open?)]}
    >
      <.row
        id={@id}
        company?={@company?}
        framed?={@company? and @open?}
        open?={@open?}
        subtitle={@names}
        button?={@question != nil}
      >
        <:lead><.tile item={group_tile(@id)} /></:lead>
        {Queue.group_title(@id, @count)}
        <:action>
          <%!-- Opens the assistant (`FirmowidWeb.Assistant.Views.Floating`) with the question sent. --%>
          <.button
            :if={@question}
            id={"item-#{@id}-ask"}
            type="button"
            size="small"
            variant="tertiary"
            class={[size_styles(@layer), grey_styles(%{section: :today})]}
            aria-describedby={"item-#{@id}-toggle"}
            phx-throttle="2000"
            phx-click={
              JS.push("ask_question", target: "#firmowid-assistant", value: %{question: @question})
            }
          >
            {pgettext("inbox item, asks the assistant", "Ask")}
          </.button>
        </:action>
      </.row>
      <div :if={@open?} id={"item-#{@id}-panel"} class={panel_styles()}>
        <div class="overflow-hidden">
          <%!-- The company's rows lie one under another, each under its line. --%>
          <div class={[
            "rounded-b-sm",
            if(@company?, do: "px-2", else: "border-t border-grey-100 bg-grey-50 p-2")
          ]}>
            <div :if={@note} class={[@company? && "border-t border-grey-200 pt-2"]}>
              <p class="max-w-prose px-4 pt-1 pb-3 text-sm role-secondary">{@note}</p>
            </div>
            {render_slot(@inner_block)}
          </div>
        </div>
      </div>
    </article>
    """
  end

  defp group_tile("old-costs"), do: %{icon: "file-chart-column", side: :cost}
  defp group_tile(_id), do: %{icon: "arrow-left-right"}

  # The company's open row or group is framed as a whole, over its contents, so that nothing
  # in it covers the line or moves for it. Rows of a group only have a line above.
  defp article_styles(false, _nested?, _open?), do: "rounded-sm"
  defp article_styles(true, true, _open?), do: "border-t border-grey-200"

  defp article_styles(true, false, true),
    do:
      "relative rounded-sm after:pointer-events-none after:absolute after:inset-0 after:z-20 after:rounded-sm after:border after:border-grey-300"

  defp article_styles(true, false, false), do: "rounded-sm"

  attr :id, :string, required: true
  attr :open?, :boolean, required: true
  attr :company?, :boolean, required: true
  attr :framed?, :boolean, required: true
  attr :subtitle, :string, required: true

  # Without a deadline or an amount the text takes their columns.
  attr :due?, :boolean, default: false
  attr :amount?, :boolean, default: false
  attr :button?, :boolean, required: true
  slot :lead, required: true
  slot :inner_block, required: true
  slot :badge
  slot :due
  slot :amount
  slot :action

  # The columns are the same in every row, so the deadlines, amounts and buttons line up down
  # the page. The title's button covers the row; the main button lies above it.
  defp row(assigns) do
    ~H"""
    <div
      data-row
      class={[
        "group/row relative grid min-h-11 items-center gap-x-3 rounded-sm px-4 transition-colors hover:bg-grey-50 @max-[27.5rem]:gap-y-3",
        column_styles(@company?)
      ]}
    >
      <%!-- On the company's phone cards the tile and the chevron sit by the title's first line. --%>
      <div class={["flex", @company? && "@max-[27.5rem]:self-start"]}>{render_slot(@lead)}</div>
      <div class={[
        "flex min-w-0 items-baseline gap-3 text-sm @max-[40rem]:flex-col @max-[40rem]:items-stretch @max-[40rem]:gap-0 @max-[40rem]:py-2 @max-[27.5rem]:py-0",
        !@due? && @amount? && "@min-[42.5rem]:col-span-2",
        case {@due? or @amount?, @button?} do
          {true, true} ->
            "@min-[40rem]:@max-[42.5rem]:group-data-truncated/row:col-span-2 @min-[42.5rem]:group-data-truncated/row:col-span-3"

          {true, false} ->
            "@min-[40rem]:@max-[42.5rem]:group-data-truncated/row:col-span-3 @min-[42.5rem]:group-data-truncated/row:col-span-4"

          {false, true} ->
            "@min-[40rem]:@max-[42.5rem]:col-span-2 @min-[42.5rem]:col-span-3"

          {false, false} ->
            "@min-[27.5rem]:@max-[40rem]:col-span-2 @min-[40rem]:@max-[42.5rem]:col-span-3 @min-[42.5rem]:col-span-4"
        end
      ]}>
        <%!-- However long the title, who the item concerns keeps a place beside it. --%>
        <h3 class="min-w-0 font-medium text-grey-900">
          <.button
            id={"item-#{@id}-toggle"}
            type="button"
            variant="unstyled"
            aria-expanded={to_string(@open?)}
            aria-controls={"item-#{@id}-panel"}
            phx-click="toggle_item"
            phx-value-id={@id}
            data-cut
            class={[
              "block w-full cursor-pointer truncate text-left wrap-anywhere after:absolute after:inset-0 after:rounded-sm focus-visible:outline-none focus-visible:after:outline-2 focus-visible:after:outline-(--focus-ring) @max-[40rem]:whitespace-normal",
              if(@framed?,
                do: "focus-visible:after:-outline-offset-3",
                else: "focus-visible:after:-outline-offset-2"
              )
            ]}
          >
            {render_slot(@inner_block)}
          </.button>
        </h3>
        <span :for={badge <- @badge} class="shrink-0 @max-[40rem]:my-1">{render_slot(badge)}</span>
        <p
          :if={@subtitle}
          data-cut
          class="min-w-24 flex-1 truncate role-secondary @max-[40rem]:min-w-0"
        >
          {@subtitle}
        </p>
      </div>
      <p
        :if={@due?}
        class="text-right text-sm whitespace-nowrap group-data-truncated/row:hidden @max-[42.5rem]:hidden"
      >
        {render_slot(@due)}
      </p>
      <p
        :if={@due? or @amount?}
        class="text-right text-sm font-medium whitespace-nowrap tabular-nums group-data-truncated/row:hidden @max-[40rem]:hidden"
      >
        {render_slot(@amount)}
      </p>
      <div
        :if={@due? or @amount? or @button?}
        class={[
          "relative z-10 grid @max-[27.5rem]:order-last @max-[27.5rem]:col-span-full",
          !@button? &&
            "pointer-events-none @max-[27.5rem]:hidden @min-[40rem]:group-data-truncated/row:hidden"
        ]}
      >
        {render_slot(@action)}
      </div>
      <Lucideicons.chevron_down
        class={[
          "size-4 transition-transform duration-200 ease-out motion-reduce:transition-none",
          if(@company?,
            do: "text-grey-500 @max-[27.5rem]:mt-0.5 @max-[27.5rem]:self-start",
            else: "text-grey-600"
          ),
          @open? && "rotate-180"
        ]}
        aria-hidden="true"
      />
    </div>
    """
  end

  # The company's amounts and buttons have lanes of one width in every row
  # (`--inbox-amount-lane` widens the amounts' for all of them when one does not fit).
  defp column_styles(true),
    do:
      "grid-cols-[1.875rem_minmax(0,1fr)_4rem_var(--inbox-amount-lane,5.5rem)_var(--inbox-button-lane,6rem)_1rem] @max-[42.5rem]:grid-cols-[1.875rem_minmax(0,1fr)_var(--inbox-amount-lane,5.5rem)_var(--inbox-button-lane,6rem)_1rem] @max-[40rem]:grid-cols-[1.875rem_minmax(0,1fr)_var(--inbox-button-lane,6rem)_1rem] @max-[27.5rem]:grid-cols-[1.875rem_minmax(0,1fr)_1rem] @max-[27.5rem]:py-4"

  defp column_styles(false),
    do:
      "grid-cols-[1.875rem_minmax(0,1fr)_4rem_minmax(5.75rem,max-content)_minmax(5.75rem,max-content)_1rem] @max-[42.5rem]:grid-cols-[1.875rem_minmax(0,1fr)_minmax(5.75rem,max-content)_minmax(5.75rem,max-content)_1rem] @max-[40rem]:grid-cols-[1.875rem_minmax(0,1fr)_minmax(5.75rem,max-content)_1rem] @max-[27.5rem]:grid-cols-[1.875rem_minmax(0,1fr)_1rem] @max-[27.5rem]:py-3.5"

  attr :item, :map, required: true

  defp tile(%{item: %{bank: %{}}} = assigns) do
    ~H"""
    <span class="relative h-5 w-7.5" aria-hidden="true">
      <.bank_badge institution={@item.bank} size="mini" class="origin-top-left scale-[0.8333]" />
    </span>
    """
  end

  defp tile(assigns) do
    ~H"""
    <span
      class={["flex h-5 w-7.5 items-center justify-center rounded-xs", icon_styles(@item)]}
      aria-hidden="true"
    >
      <Lucideicons.render! name={@item.icon} class="size-3.5" />
    </span>
    """
  end

  @doc "The colours of an item's tile."
  @spec icon_styles(Item.t()) :: String.t()
  def icon_styles(%{section: :fix}), do: "bg-brick-200 text-brick-700"
  def icon_styles(%{side: :cost}), do: "bg-rust-200 text-rust-700"
  def icon_styles(%{side: :sales}), do: "bg-teal-200 text-teal-700"
  def icon_styles(_item), do: "bg-grey-100 text-grey-700"

  # Black where a click settles the item or what broke keeps Firmowid from working; grey for
  # today's other items and an outline for those that can wait.
  defp button_variant(%{section: :fix}), do: "special"
  defp button_variant(%{section: :today}), do: "tertiary"
  defp button_variant(_item), do: "outline"

  # DESIGN.md, Buttons: a shade lighter than elsewhere, as a column of them outweighs the rows.
  defp grey_styles(%{section: :today}), do: "bg-grey-100 hover:bg-grey-200 active:bg-grey-300"
  defp grey_styles(_item), do: nil
end
