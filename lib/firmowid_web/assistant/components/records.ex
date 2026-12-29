defmodule FirmowidWeb.Assistant.Components.Records do
  @moduledoc "Dense record rows for answers, subjects and approval previews, from already-authorized data."
  use FirmowidWeb, :html

  alias FirmowidUI.Components.Button
  alias FirmowidUI.Components.Link
  alias Phoenix.LiveView.Rendered

  # A longer list of unchanged invoice lines would bury the changes above it.
  @shown_unchanged 5

  attr :record, :map, required: true
  attr :class, :any, default: nil

  @doc "Renders a record's label, kind, date and amount without exposing internal identifiers."
  @spec preview(map()) :: Rendered.t()
  def preview(assigns) do
    ~H"""
    <div class={["@container", @class]}>
      <%= if @record do %>
        <.row amount={@record.amount} amount_tone={@record.amount_tone}>
          <:title><.record_title record={@record} /></:title>
          <:meta>{meta(@record)}</:meta>
        </.row>
      <% else %>
        <.unavailable class="py-2" />
      <% end %>
    </div>
    """
  end

  attr :record, :map, required: true

  defp record_title(assigns) do
    ~H"""
    <Link.link
      :if={@record.path}
      kind="unstyled"
      navigate={@record.path}
      class="text-grey-900 underline decoration-transparent underline-offset-[.2em] select-text hover:decoration-current active:text-grey-700"
    >{@record.label}</Link.link>
    <span :if={!@record.path}>{@record.label}</span>
    """
  end

  attr :class, :any, default: nil

  defp unavailable(assigns) do
    ~H"""
    <p class={["text-sm role-secondary text-brick-700", @class]}>
      {gettext("This record is no longer available.")}
    </p>
    """
  end

  attr :records, :map, required: true, doc: "A record list from `Presentation` answer blocks."

  @doc "Renders an answer's record list; a long one shows its first rows and expands in place."
  @spec record_list(map()) :: Rendered.t()
  def record_list(assigns) do
    {visible, rest} =
      if assigns.records.collapse?,
        do: Enum.split(assigns.records.rows, assigns.records.visible),
        else: {assigns.records.rows, []}

    assigns = assign(assigns, visible: visible, rest: rest)

    ~H"""
    <div
      id={@records.id}
      class="@container flex flex-col overflow-clip rounded-sm border border-grey-200 bg-white"
    >
      <div class="flex flex-col divide-y divide-grey-200">
        <.answer_row :for={row <- @visible} row={row} />
      </div>
      <div
        :if={@rest != []}
        id={"#{@records.id}-rest"}
        class="flex flex-col divide-y divide-grey-200 border-bs border-grey-200 motion-safe:animate-step-in"
        hidden
      >
        <.answer_row :for={row <- @rest} row={row} />
      </div>
      <.more_rows :if={@rest != []} id={"#{@records.id}-rest"} count={length(@rest)} />
    </div>
    """
  end

  attr :id, :string, required: true, doc: "The hidden rest of the list."
  attr :count, :integer, required: true
  attr :class, :string, default: nil

  defp more_rows(assigns) do
    ~H"""
    <%!-- The list's own last row, under the same divider, not a separate action. --%>
    <Button.button
      type="button"
      variant="unstyled"
      class={[
        "group flex cursor-pointer items-center justify-center gap-1 border-bs border-grey-200 text-sm font-medium text-grey-800 inline-full min-block-11 active:bg-grey-100 pointer-fine:hover:text-grey-900",
        @class
      ]}
      aria-expanded="false"
      aria-controls={@id}
      phx-click={
        JS.toggle_attribute({"hidden", ""}, to: "##{@id}")
        |> JS.toggle_attribute({"aria-expanded", "true", "false"})
      }
    >
      <span class="underline-offset-[.2em] group-aria-expanded:hidden pointer-fine:group-hover:underline">
        {ngettext("Show %{count} more row", "Show %{count} more rows", @count)}
      </span>
      <span class="hidden underline-offset-[.2em] group-aria-expanded:inline pointer-fine:group-hover:underline">
        {gettext("Collapse the list")}
      </span>
      <Lucideicons.chevron_down
        class="size-3.5 group-aria-expanded:rotate-180 motion-safe:transition-transform motion-safe:duration-200 motion-safe:ease-out"
        aria-hidden="true"
      />
    </Button.button>
    """
  end

  attr :pick, :map, required: true, doc: "A pick list from `Presentation` answer blocks."
  attr :conversation_id, :string, required: true
  attr :active?, :boolean, required: true, doc: "Whether the question is still open."

  @doc """
  Renders the candidates the assistant asks the user to choose from, best first: date,
  counterparty and title, the evidence with caveats in rust, and the amount. Choosing one sends
  it as the next message.
  """
  @spec pick_list(map()) :: Rendered.t()
  def pick_list(assigns) do
    ~H"""
    <div id={@pick.id} class="@container flex flex-col divide-y divide-grey-200">
      <Button.button
        :for={candidate <- @pick.candidates}
        type="button"
        variant="unstyled"
        class="group -mx-2 grid cursor-pointer grid-cols-[1.25rem_minmax(0,1fr)_fit-content(50%)_auto] items-baseline gap-x-3 rounded-none p-2 text-start text-sm font-normal whitespace-normal select-none [grid-template-areas:'r_c_y_a'] first:rounded-t-md last:rounded-b-md active:enabled:bg-grey-100 disabled:cursor-default disabled:opacity-100 @max-[37.5rem]:grid-cols-[1.25rem_minmax(0,1fr)_auto] @max-[37.5rem]:gap-y-0.5 @max-[37.5rem]:[grid-template-areas:'r_c_a''r_y_y'] pointer-fine:enabled:hover:bg-grey-50 phx-click-loading:bg-grey-100"
        phx-click="pick"
        phx-value-choice={candidate.choice}
        phx-value-conversation-id={@conversation_id}
        disabled={!@active?}
      >
        <Lucideicons.circle
          class="size-4 self-center text-grey-400 [grid-area:r] group-enabled:pointer-fine:group-hover:text-grey-700"
          aria-hidden="true"
        />
        <span class="truncate text-grey-600 [grid-area:c]">
          <span class="inline-block text-grey-900 tabular-nums min-inline-[3.3em]">{candidate.date}</span>
          <span class="role-card-title-dense">{candidate.counterparty}</span>
          <span aria-hidden="true"> · </span>{candidate.title}
        </span>
        <span class="text-xs role-secondary [grid-area:y] [&_em]:text-rust-700 [&_em]:not-italic">
          {candidate.evidence}
        </span>
        <span
          class={[
            "justify-self-end rounded-sm px-1.5 py-0.5 role-amount text-nowrap [grid-area:a]",
            amount_styles(candidate.amount_tone)
          ]}
          data-tone={candidate.amount_tone}
        >{candidate.amount}</span>
      </Button.button>
    </div>
    """
  end

  attr :row, :map, required: true

  # The first column with the first detail under it (a number, a date), the other details in a
  # column of their own and the amount at the end. A narrow list puts the other details under
  # the amount.
  defp answer_row(assigns) do
    {first, details} = Enum.split(assigns.row.meta, 1)
    assigns = assign(assigns, first: first, details: details)

    ~H"""
    <div class="flex items-center gap-3 p-3 block-15 @min-[37.5rem]:gap-4 @min-[37.5rem]:px-4 @min-[37.5rem]:block-auto">
      <p class="flex flex-1 flex-col min-inline-0">
        <span class="truncate role-card-title-dense [&_a]:underline [&_a]:decoration-grey-300 [&_a]:underline-offset-[.2em]">
          {@row.title}
        </span>
        <span :for={cell <- @first} class="truncate text-xs role-secondary">{cell}</span>
      </p>
      <p
        :if={@details != []}
        class="hidden flex-none truncate text-sm role-secondary inline-40 @min-[37.5rem]:block"
      >
        <.details cells={@details} />
      </p>
      <p class="flex flex-none flex-col items-end gap-1 text-end @min-[37.5rem]:inline-28">
        <span
          :if={@row.amount}
          class={[
            "role-amount text-nowrap",
            amount_text_styles(@row.amount_tone)
          ]}
          data-tone={@row.amount_tone}
        >{@row.amount}</span>
        <span
          :if={@details != []}
          class="text-xs role-secondary text-nowrap @min-[37.5rem]:hidden"
        >
          <.details cells={@details} />
        </span>
      </p>
    </div>
    """
  end

  attr :cells, :list, required: true

  defp details(assigns) do
    ~H"""
    <%= for {cell, index} <- Enum.with_index(@cells) do %>
      <span :if={index > 0} aria-hidden="true"> · </span>{cell}
    <% end %>
    """
  end

  defp amount_text_styles(:income), do: "text-teal-700"
  defp amount_text_styles(:expense), do: "text-rust-700"
  defp amount_text_styles(_tone), do: "text-grey-900"

  attr :amount, :any, default: nil
  attr :amount_tone, :atom, default: nil
  slot :title, required: true
  slot :meta

  @doc "Renders one dense row: title, details and the amount at the end, two lines when narrow."
  @spec row(map()) :: Rendered.t()
  def row(assigns) do
    ~H"""
    <div class="grid grid-cols-[minmax(0,1fr)_minmax(0,.85fr)_minmax(7.5em,auto)] items-baseline gap-x-4 py-2 [grid-template-areas:'t_m_a'] @max-[31.25rem]:grid-cols-[minmax(0,1fr)_auto] @max-[31.25rem]:gap-y-px @max-[31.25rem]:[grid-template-areas:'t_a''m_m']">
      <p class="truncate role-card-title-dense [grid-area:t]">{render_slot(@title)}</p>
      <p class="truncate text-xs role-secondary [grid-area:m]">{render_slot(@meta)}</p>
      <.amount_pill :if={@amount} amount={@amount} tone={@amount_tone} class="[grid-area:a]" />
    </div>
    """
  end

  attr :amount, :any, required: true
  attr :tone, :atom, required: true
  attr :class, :string, required: true, doc: "Where the pill sits in its row."

  defp amount_pill(assigns) do
    ~H"""
    <span
      class={[
        "justify-self-end rounded-sm px-1.5 py-0.5 role-amount text-nowrap",
        amount_styles(@tone),
        @class
      ]}
      data-tone={@tone}
    >{@amount}</span>
    """
  end

  attr :plan, :map, required: true
  attr :version, :integer, required: true
  attr :conversation_id, :string, required: true

  @doc "Renders the exact plan and version submitted by the approval controls."
  @spec approval_plan(map()) :: Rendered.t()
  def approval_plan(assigns) do
    ~H"""
    <section
      id={"assistant-plan-#{@version}"}
      class="flex flex-col gap-6 rounded-lg border border-grey-200 p-5"
      aria-label={gettext("Proposed changes")}
    >
      <%!-- Space alone separates the parts, and more of it one operation from the next. --%>
      <div class="flex flex-col gap-10">
        <div :for={call <- @plan.calls} class="flex flex-col gap-4">
          <h4 class="role-card-title-dense">{call.label}</h4>
          <.plan_records
            :if={call.records != []}
            id={"assistant-plan-#{@version}-#{call.id}"}
            records={call.records}
          />
          <div
            :if={call.changes != [] || call.warning || call.mismatch || call.refusal}
            class={["flex flex-col gap-4", call.records != [] && "mbs-1"]}
          >
            <.changes :if={call.changes != []} changes={call.changes} />
            <p :if={call.warning} class="text-sm role-secondary" data-warning>{call.warning}</p>
            <p
              :if={call.mismatch}
              class="flex items-start gap-2 rounded-md bg-amber-100 px-3 py-2 text-sm/snug text-amber-900"
              data-warning
            >
              <Lucideicons.triangle_alert
                class="mt-0.5 size-4 shrink-0 text-amber-700"
                aria-hidden="true"
              />
              {call.mismatch}
            </p>
            <p :if={call.refusal} class="text-sm text-brick-700" data-refusal>
              <span :if={call.refusal_title} class="mbe-1 block font-medium">{call.refusal_title}</span>
              {call.refusal}
            </p>
          </div>
        </div>
      </div>
      <p :if={!@plan.readable?} class="role-body text-brick-700">
        {gettext("Some records could not be read. Reject this proposal and ask for a new one.")}
      </p>
      <div class="flex flex-col gap-4">
        <p
          :if={@plan.available? and @plan.lists_changes? and not @plan.only_removals?}
          class="text-xs role-secondary"
        >
          {gettext("Only the changes listed above will be applied.")}
        </p>
        <div class="flex items-center justify-end gap-2">
          <Button.button
            type="button"
            variant={if @plan.available?, do: "ghost", else: "tertiary"}
            class="pointer-coarse:min-block-11 pointer-coarse:min-inline-11"
            data-plan-reject
            phx-click="deny"
            phx-value-version={@version}
            phx-value-conversation-id={@conversation_id}
            phx-disable-with={gettext("Rejecting…")}
          >{gettext("Reject")}</Button.button>
          <Button.button
            :if={@plan.available?}
            type="button"
            variant={if @plan.destructive?, do: "destructive", else: "special"}
            class="pointer-coarse:min-block-11 pointer-coarse:min-inline-11"
            data-plan-approve
            phx-click="approve"
            phx-value-version={@version}
            phx-value-conversation-id={@conversation_id}
            phx-disable-with={approving_label(@plan.action)}
          >{approve_label(@plan.action)}</Button.button>
        </div>
      </div>
    </section>
    """
  end

  defp approve_label(:delete), do: gettext("Delete")
  defp approve_label(:forget), do: gettext("Forget")
  defp approve_label(:withdraw), do: gettext("Undo")
  defp approve_label(:confirm), do: gettext("Confirm")

  defp approving_label(:delete), do: gettext("Deleting…")
  defp approving_label(:forget), do: gettext("Forgetting…")
  defp approving_label(:withdraw), do: gettext("Undoing…")
  defp approving_label(:confirm), do: gettext("Confirming…")

  attr :id, :string, required: true
  attr :records, :list, required: true

  # A long list folds, so what the assistant says above the card and the decision under it fit
  # the panel together.
  defp plan_records(assigns) do
    {visible, rest} =
      if length(assigns.records) > 6,
        do: Enum.split(assigns.records, 3),
        else: {assigns.records, []}

    assigns = assign(assigns, visible: visible, rest: rest)

    ~H"""
    <div class="flex flex-col">
      <%!-- One record sits flush; the rows of a list keep their lines and padding. --%>
      <div class="flex flex-col divide-y divide-grey-200">
        <.plan_record
          :for={record <- @visible}
          record={record}
          class={["py-4 first:pt-0", @rest == [] && "last:pb-0"]}
        />
      </div>
      <div
        :if={@rest != []}
        id={"#{@id}-rest"}
        class="flex flex-col divide-y divide-grey-200 border-bs border-grey-200 motion-safe:animate-step-in"
        hidden
      >
        <.plan_record :for={record <- @rest} record={record} class="py-4" />
      </div>
      <%!-- The label sits 16px under its line like a row; the space below it is left to the
      card's own gap, so the tap area reaches into that gap instead of adding to it. --%>
      <.more_rows :if={@rest != []} id={"#{@id}-rest"} count={length(@rest)} class="-mbe-4 py-4" />
    </div>
    """
  end

  attr :record, :map, required: true
  attr :class, :any, default: nil

  # The approval card's own row: name and details wrap in the left column, and the amount pill
  # keeps a column of its own at the name's first line. Its negative margin keeps its padding
  # from making that line taller. Lists and documents keep the shared `row`.
  defp plan_record(assigns) do
    assigns = assign(assigns, :details, if(assigns.record, do: dotted_meta(assigns.record)))

    ~H"""
    <div class={@class}>
      <div :if={@record} class="grid grid-cols-[minmax(0,1fr)_auto] gap-x-4 gap-y-1">
        <p class={["role-card-title-dense wrap-anywhere", !@record.amount && "col-span-full"]}>
          <.record_title record={@record} />
        </p>
        <.amount_pill
          :if={@record.amount}
          amount={@record.amount}
          tone={@record.amount_tone}
          class="col-start-2 row-start-1 -my-0.5 self-start"
        />
        <p
          :if={@details != []}
          class={["col-start-1 text-xs role-secondary", !@record.amount && "col-span-full"]}
        >
          <%!-- Each part moves to the next line whole, taking the dot after it along. --%>
          <%= for part <- @details do %>
            <span class="inline-block wrap-anywhere max-inline-full">{part}</span>
          <% end %>
        </p>
      </div>
      <.unavailable :if={!@record} />
    </div>
    """
  end

  attr :changes, :list, required: true

  # Each changed field as it was and as it will be.
  defp changes(assigns) do
    ~H"""
    <dl class="grid grid-cols-[minmax(0,max-content)_minmax(0,1fr)] gap-x-6 gap-y-2 text-sm max-[30rem]:grid-cols-1">
      <%= for change <- @changes do %>
        <%= if change[:items] do %>
          <div class="col-span-full flex flex-col gap-1 min-inline-0 not-first:mbs-2">
            <dt class="text-grey-600">{change.label}</dt>
            <dd class="wrap-anywhere min-inline-0">
              <.item_changes items={change.items} unchanged={change.unchanged} />
            </dd>
          </div>
        <% else %>
          <%!-- Side by side the pair sits in the list's columns; stacked it keeps to itself. --%>
          <div class="contents max-[30rem]:flex max-[30rem]:flex-col max-[30rem]:gap-1">
            <dt class="text-grey-600">{change.label}</dt>
            <dd class="wrap-anywhere min-inline-0">
              <.values change={change} />
            </dd>
          </div>
        <% end %>
      <% end %>
    </dl>
    """
  end

  attr :change, :map, required: true

  # A value that stays the same is no change, so it has no marks.
  defp values(%{change: %{from: same, to: same}} = assigns) when not is_nil(same) do
    ~H"""
    <span class="font-medium text-grey-900">{@change.to}</span>
    """
  end

  # A value set where there was none stands alone, and a removed one is struck through like a removed
  # invoice line, with the word for screen readers, which may not announce the strike.
  defp values(assigns) do
    ~H"""
    <del :if={@change.from} class={["text-grey-600", @change[:nowrap?] && "text-nowrap"]}>{@change.from}</del>
    <Lucideicons.arrow_right
      :if={@change.from && @change.to}
      class="mx-1.5 inline-block size-3.5 -translate-y-px text-grey-400"
      aria-hidden="true"
    />
    <ins
      :if={@change.to}
      class={["font-medium text-grey-900 no-underline", @change[:nowrap?] && "text-nowrap"]}
    >{@change.to}</ins>
    <span
      :if={!@change.to}
      class={[if(@change.from, do: "sr-only", else: "text-grey-400")]}
    >{gettext("none")}</span>
    """
  end

  attr :items, :list, required: true
  attr :unchanged, :list, required: true, doc: "the full text of each line left as it was"

  # The invoice lines that differ, with what they keep, then the first of those left as they were.
  defp item_changes(assigns) do
    assigns =
      assign(assigns,
        shown: Enum.take(assigns.unchanged, @shown_unchanged),
        more: max(length(assigns.unchanged) - @shown_unchanged, 0)
      )

    ~H"""
    <div class="flex flex-col gap-4">
      <ul :if={@items != []} class="flex flex-col gap-4">
        <li :for={item <- @items} class="flex flex-col gap-1" data-item={item.kind}>
          <%= case item.kind do %>
            <% :changed -> %>
              <p class="font-medium text-grey-900">{item.name}</p>
              <p :if={item.details} class="role-secondary">{item.details}</p>
              <p :for={field <- item.fields}>
                <span class="text-grey-600">{field.label}:</span>
                <.values change={field} />
              </p>
            <% :added -> %>
              <p class="role-secondary">{pgettext("invoice line", "Added")}</p>
              <ins class="block font-medium text-grey-900 no-underline">{item.line}</ins>
            <% :removed -> %>
              <p class="role-secondary">{pgettext("invoice line", "Removed")}</p>
              <del class="block text-grey-600">{item.line}</del>
          <% end %>
        </li>
      </ul>
      <div :if={@unchanged != []} class="flex flex-col gap-1 role-secondary">
        <p>{pgettext("invoice line", "Unchanged")}</p>
        <ul class="flex flex-col gap-4">
          <li :for={line <- @shown} data-unchanged>{line}</li>
          <li :if={@more > 0}>{ngettext("and %{count} more", "and %{count} more", @more)}</li>
        </ul>
      </div>
    </div>
    """
  end

  defp meta(record), do: record |> meta_parts() |> Enum.join(" · ")

  # A no-break space ties each separator to the part before it, so no line starts with one.
  defp dotted_meta(record) do
    {parts, last} = record |> meta_parts() |> Enum.split(-1)
    Enum.map(parts, &"#{&1}\u00A0·") ++ last
  end

  defp meta_parts(record) do
    Enum.reject(
      [
        record.kind,
        record.date && Calendar.strftime(record.date, "%d.%m.%Y"),
        record.description
      ],
      &(&1 in [nil, ""])
    )
  end

  @doc "Tints income teal and costs rust."
  @spec amount_styles(atom()) :: String.t()
  def amount_styles(:income), do: "bg-teal-200 text-teal-700"
  def amount_styles(:expense), do: "bg-rust-200 text-rust-700"
  def amount_styles(_tone), do: "text-grey-900"
end
