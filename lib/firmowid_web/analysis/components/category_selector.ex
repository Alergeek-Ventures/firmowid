defmodule FirmowidWeb.Analysis.Components.CategorySelector do
  @moduledoc """
  Pure category badges and category selector for document tables.
  """
  use FirmowidWeb, :html

  import FirmowidWeb.Analysis.Utilities.Amounts, only: [percent_label: 1]

  alias Firmowid.Analysis
  alias Firmowid.Analysis.CategoryTotals
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Phoenix.LiveView.Rendered

  attr :entry, :any, required: true
  attr :categories, :list, default: []
  attr :colors, :map, required: true
  attr :limit, :integer, default: 3, doc: "how many categories show before a count of the rest"
  attr :can_write, :boolean, default: false
  attr :target, :any, default: nil

  attr :appearance, :string,
    values: ~w(table row text),
    default: "table",
    doc: """
    `table` is the right-aligned cell of the lists; `row` is the value of a details row,
    plain text for one category; `text` is the categories of several matched invoices as one
    read-only line
    """

  attr :wrap, :boolean,
    default: false,
    doc: "puts a category that does not fit beside the others under them, where the row may grow"

  attr :lazy, :boolean,
    default: false,
    doc: "renders the selector only once opened, asking the target with `open-categories`"

  attr :opened, :boolean, default: false, doc: "whether a lazy selector was opened"

  @doc """
  Renders historical tags and a selector for built-in, custom and project categories. Projects
  sharing the entry show their part of it as a pie; the selector itself only divides equally.
  """
  @spec cell(map()) :: Rendered.t()
  def cell(assigns) do
    tags = displayed_tags(assigns.entry)

    assigns =
      assigns
      |> assign(:tags, tags)
      |> assign(:percentages, percentages(assigns.entry, tags))
      |> assign(:type, Analysis.entity_type(assigns.entry))
      |> assign(:editable, editable?(assigns.entry))
      |> assign(:selected_kind, if(tags == [], do: :unassigned, else: hd(tags).kind))
      |> assign(
        :popover_id,
        "category-select-#{Analysis.entity_type(assigns.entry)}-#{assigns.entry.id}"
      )
      |> assign(
        :project_ids,
        Enum.map(Enum.filter(tags, &(&1.kind == :project)), & &1.tag_definition_id)
      )

    ~H"""
    <div class={["relative flex min-w-0", @appearance == "table" && "justify-end"]}>
      <%= if @can_write and @editable do %>
        <FirmowidUI.Components.Button.button
          id={"#{@popover_id}-trigger"}
          type="button"
          variant="unstyled"
          role="combobox"
          aria-label={gettext("Edit categories")}
          aria-haspopup="listbox"
          aria-controls={"#{@popover_id}-listbox"}
          phx-click={
            # Closing the selector returns focus to this trigger.
            JS.push_focus(to: "##{@popover_id}-trigger")
            |> then(fn js ->
              if @lazy and not @opened,
                do: JS.push(js, "open-categories", target: @target),
                else: show_popover(js, @popover_id)
            end)
          }
          class={[
            "group/categories flex cursor-pointer items-center text-left text-grey-700 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-600",
            if(@appearance == "table",
              do: "min-h-9 w-full min-w-0 justify-end gap-2 rounded-md px-2 py-1",
              else: "min-w-0 gap-2 rounded-sm"
            )
          ]}
        >
          <.badges
            tags={@tags}
            percentages={@percentages}
            colors={@colors}
            limit={@limit}
            appearance={@appearance}
            wrap={@wrap}
          />
          <.icon
            name="hero-chevron-up-down-mini"
            class="size-4 shrink-0 text-grey-500 transition-colors group-hover/categories:text-grey-700"
          />
        </FirmowidUI.Components.Button.button>
        <%!-- A lazy selector opens as soon as it is rendered, which its first click asked for. --%>
        <.popover
          :if={not @lazy or @opened}
          id={@popover_id}
          reference_id={"#{@popover_id}-trigger"}
          placement={if @appearance == "table", do: "bottom-end", else: "bottom-start"}
          strategy="fixed"
          phx-mounted={@lazy && show_popover(@popover_id)}
        >
          <%!-- As wide as the screen allows and as tall as the room left around the trigger,
               borders included; only the list scrolls. On touch screens the list may fill that room. --%>
          <div
            id={"#{@popover_id}-combobox"}
            class={[
              "flex max-h-(--popover-available-height) flex-col overflow-hidden rounded-lg border border-grey-200 bg-white transition-[opacity,scale] duration-150 ease-out motion-reduce:transition-none starting:scale-95 starting:opacity-0",
              if(@appearance == "table",
                do: "origin-top-right inline-[min(24rem,calc(100vw-2rem))]",
                else: "origin-top-left inline-[min(17.5rem,calc(100vw-2rem))]"
              )
            ]}
            phx-hook=".CategoryCombobox"
          >
            <input
              type="text"
              autocomplete="off"
              placeholder={gettext("Search categories")}
              aria-label={gettext("Search categories")}
              aria-controls={"#{@popover_id}-listbox"}
              data-combobox-input
              class="w-full shrink-0 border-0 border-b border-grey-200 px-3 py-2 text-base text-grey-700 placeholder:text-grey-500 focus:ring-0 focus:outline-none pointer-fine:text-sm"
            />
            <div
              id={"#{@popover_id}-listbox"}
              role="listbox"
              aria-multiselectable="true"
              class="flex min-h-0 flex-col overflow-y-auto overscroll-contain p-1 transition-opacity pointer-fine:max-h-72 phx-click-loading:pointer-events-none phx-click-loading:opacity-50"
            >
              <FirmowidUI.Components.Button.button
                :for={category <- @categories}
                type="button"
                variant="unstyled"
                role="option"
                aria-selected={to_string(category.id in @project_ids)}
                data-combobox-option={category.name}
                phx-click={JS.push("toggle-project-tag", loading: "##{@popover_id}-combobox")}
                phx-target={@target}
                phx-value-entity_type={@type}
                phx-value-entity_id={@entry.id}
                phx-value-tag_definition_id={category.id}
                class={option_styles()}
              >
                <.color_dot
                  color={Map.fetch!(@colors, {:project, category.id})}
                  percentage={@percentages[category.id]}
                />
                <span class="flex-1 truncate">{category.name}</span>
                <span :if={@percentages[category.id]} class="shrink-0 text-grey-600 tabular-nums">
                  {percent_label(@percentages[category.id])}
                </span>
                <.icon
                  name="hero-check-mini"
                  class="invisible size-4 shrink-0 group-aria-selected:visible"
                />
              </FirmowidUI.Components.Button.button>
              <div
                :if={@categories != []}
                role="separator"
                data-combobox-separator
                class="mx-2 my-1 border-t border-grey-100"
              />
              <FirmowidUI.Components.Button.button
                type="button"
                variant="unstyled"
                role="option"
                aria-selected={to_string(@selected_kind == :company)}
                data-combobox-option={gettext("Company")}
                phx-click={JS.push("set-entity-category", loading: "##{@popover_id}-combobox")}
                phx-target={@target}
                phx-value-entity_type={@type}
                phx-value-entity_id={@entry.id}
                phx-value-kind="company"
                class={option_styles()}
              >
                <.color_dot color={Map.fetch!(@colors, :company)} />
                <span class="flex-1">{gettext("Company")}</span>
                <.icon
                  name="hero-check-mini"
                  class="invisible size-4 shrink-0 group-aria-selected:visible"
                />
              </FirmowidUI.Components.Button.button>
              <FirmowidUI.Components.Button.button
                type="button"
                variant="unstyled"
                role="option"
                aria-selected={to_string(@selected_kind == :internal)}
                data-combobox-option={gettext("Omitted")}
                phx-click={JS.push("set-entity-category", loading: "##{@popover_id}-combobox")}
                phx-target={@target}
                phx-value-entity_type={@type}
                phx-value-entity_id={@entry.id}
                phx-value-kind="internal"
                class={option_styles()}
              >
                <.omitted_dot />
                <span class="flex-1">{gettext("Omitted")}</span>
                <.icon
                  name="hero-check-mini"
                  class="invisible size-4 shrink-0 group-aria-selected:visible"
                />
              </FirmowidUI.Components.Button.button>
              <FirmowidUI.Components.Button.button
                type="button"
                variant="unstyled"
                role="option"
                aria-selected={to_string(@selected_kind == :taxes)}
                data-combobox-option={gettext("Taxes")}
                phx-click={JS.push("set-entity-category", loading: "##{@popover_id}-combobox")}
                phx-target={@target}
                phx-value-entity_type={@type}
                phx-value-entity_id={@entry.id}
                phx-value-kind="taxes"
                class={option_styles()}
              >
                <.color_dot color={Map.fetch!(@colors, :taxes)} />
                <span class="flex-1">{gettext("Taxes")}</span>
                <.icon
                  name="hero-check-mini"
                  class="invisible size-4 shrink-0 group-aria-selected:visible"
                />
              </FirmowidUI.Components.Button.button>
              <FirmowidUI.Components.Button.button
                type="button"
                variant="unstyled"
                role="option"
                aria-selected="false"
                hidden
                data-combobox-create
                phx-click={JS.push("create-category", loading: "##{@popover_id}-combobox")}
                phx-target={@target}
                phx-value-entity_type={@type}
                phx-value-entity_id={@entry.id}
                class={option_styles()}
              >
                <.icon name="hero-plus-mini" class="size-4 shrink-0" />
                <span class="shrink-0">{gettext("New category")}</span>
                <span class="min-w-0 truncate font-medium" data-combobox-create-name />
              </FirmowidUI.Components.Button.button>
            </div>
            <div class="flex shrink-0 items-center justify-between gap-2 border-t border-grey-200 px-3 py-2 text-sm text-grey-700 pointer-fine:text-xs">
              <.icon
                name="hero-arrow-path-mini"
                class="invisible size-4 shrink-0 animate-spin phx-click-loading:visible"
              />
              <FirmowidUI.Components.Button.button
                type="button"
                variant="unstyled"
                disabled={@selected_kind == :unassigned}
                phx-click={JS.push("clear-entity-tags", loading: "##{@popover_id}-combobox")}
                phx-target={@target}
                phx-value-entity_type={@type}
                phx-value-entity_id={@entry.id}
                class="shrink-0 cursor-pointer underline hover:text-grey-900 disabled:cursor-default disabled:text-grey-400 disabled:no-underline"
              >
                {gettext("Clear categories")}
              </FirmowidUI.Components.Button.button>
            </div>
          </div>
        </.popover>
      <% else %>
        <%!-- Spaced like the editable trigger, with the chevron's room kept, so read-only
             badges line up with editable ones in the same column. --%>
        <div class={[
          "flex items-center",
          if(@appearance == "table",
            do: "min-h-9 w-full justify-end gap-2 px-2 py-1",
            else: "min-w-0 gap-2"
          )
        ]}>
          <.badges
            tags={@tags}
            percentages={@percentages}
            colors={@colors}
            limit={@limit}
            appearance={@appearance}
            wrap={@wrap}
          />
          <span :if={@appearance == "table"} class="size-4 shrink-0" aria-hidden="true"></span>
        </div>
      <% end %>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".CategoryCombobox">
        export default {
          mounted() {
            this.input = this.el.querySelector("[data-combobox-input]");
            this.input.addEventListener("input", () => this.filter());
            this.el.addEventListener("keydown", (event) => this.onKeydown(event));
            this.filter();
          },
          updated() {
            this.filter();
          },
          options() {
            return [...this.el.querySelectorAll("[data-combobox-option], [data-combobox-create]")].filter((option) => !option.hidden);
          },
          filter() {
            const name = this.input.value.trim();
            const query = name.toLocaleLowerCase();
            let matches = 0;
            this.el.querySelectorAll("[data-combobox-option]").forEach((option) => {
              option.hidden = !option.dataset.comboboxOption.toLocaleLowerCase().includes(query);
              if (!option.hidden) matches += 1;
            });
            const create = this.el.querySelector("[data-combobox-create]");
            const separator = this.el.querySelector("[data-combobox-separator]");
            if (separator) separator.hidden = query !== "";
            create.hidden = name === "" || matches > 0;
            create.setAttribute("phx-value-name", name);
            create.querySelector("[data-combobox-create-name]").textContent = name;
          },
          onKeydown(event) {
            const options = this.options();
            const index = options.indexOf(document.activeElement);

            if (event.key === "ArrowDown" || event.key === "ArrowUp") {
              event.preventDefault();
              const step = event.key === "ArrowDown" ? 1 : -1;
              const next = index === -1 ? (step === 1 ? 0 : options.length - 1) : index + step;
              options[next]?.focus();
              if (next < 0) this.input.focus();
            } else if (event.key === "Enter" && document.activeElement === this.input) {
              event.preventDefault();
              options[0]?.click();
            }
          },
        };
      </script>
    </div>
    """
  end

  attr :tags, :list, required: true

  attr :percentages, :map,
    default: %{},
    doc: "each project's percent of the entry by tag definition ID, as `CategoryTotals.percentages/1` gives"

  attr :colors, :map, required: true
  attr :limit, :integer, default: 3
  attr :appearance, :string, values: ~w(table row text), default: "table"

  attr :wrap, :boolean,
    default: false,
    doc: "lets `table` badges take several lines"

  @doc """
  Renders the first `limit` categories and a count of the rest. A project sharing the
  entry has a pie of its part, and the title gives all names with the exact percents. An empty list
  shows an explicit unassigned badge. Inside an editable trigger, hovering it darkens the badges
  themselves.
  """
  @spec badges(map()) :: Rendered.t()
  def badges(assigns) do
    assigns = update(assigns, :tags, &Enum.sort_by(&1, fn tag -> tag_label(tag) end))

    ~H"""
    <span
      :if={@appearance == "text" or (@appearance == "row" and length(@tags) <= 1)}
      class="text-sm font-medium text-grey-900 in-data-invoice-screen:leading-normal"
      title={tags_title(@tags, @percentages)}
    >
      {if @tags == [], do: gettext("Unassigned"), else: Enum.map_join(@tags, ", ", &tag_label/1)}
    </span>
    <span
      :if={@appearance == "row" and length(@tags) > 1}
      class="flex min-w-0 flex-wrap items-center gap-1 overflow-hidden"
      title={tags_title(@tags, @percentages)}
    >
      <span
        :for={tag <- Enum.take(@tags, @limit)}
        class="inline-flex h-6 min-w-0 items-center gap-1.5 rounded-sm bg-grey-200 px-2 text-xs/[1.4] font-medium text-grey-700"
      >
        <.color_dot
          :if={@percentages[tag.tag_definition_id]}
          color={tag_color(tag, @colors)}
          percentage={@percentages[tag.tag_definition_id]}
        />
        <span class="truncate">{tag_label(tag)}</span>
        <.spoken_percent value={@percentages[tag.tag_definition_id]} />
      </span>
      <span
        :if={length(@tags) > @limit}
        class="inline-flex h-6 shrink-0 items-center rounded-sm bg-grey-200 px-1.5 text-xs/[1.4] font-medium text-grey-700"
      >
        +{length(@tags) - @limit}
      </span>
    </span>
    <span
      :if={@appearance == "table"}
      class={["flex min-w-0 items-center gap-1 overflow-hidden", @wrap && "flex-wrap"]}
      title={tags_title(@tags, @percentages)}
    >
      <span
        :if={@tags == []}
        class="inline-flex items-center gap-1.5 rounded-full bg-grey-100 px-2 py-0.5 text-xs text-grey-600 transition-colors group-hover/categories:bg-grey-200/50"
      >
        <.color_dot color={Map.fetch!(@colors, :unassigned)} />{gettext("Unassigned")}
      </span>
      <span
        :for={tag <- Enum.take(@tags, @limit)}
        class="inline-flex min-w-0 items-center gap-1.5 rounded-full bg-grey-100 px-2 py-0.5 text-xs text-grey-700 transition-colors group-hover/categories:bg-grey-200/50"
      >
        <.omitted_dot :if={tag.kind == :internal} />
        <.color_dot
          :if={tag.kind != :internal}
          color={tag_color(tag, @colors)}
          percentage={@percentages[tag.tag_definition_id]}
        />
        <span class="truncate">{tag_label(tag)}</span>
        <.spoken_percent value={@percentages[tag.tag_definition_id]} />
      </span>
      <span
        :if={length(@tags) > @limit}
        class="shrink-0 rounded-full bg-grey-100 px-1.5 py-0.5 text-xs text-grey-700 transition-colors group-hover/categories:bg-grey-200/50"
      >
        +{length(@tags) - @limit}
      </span>
    </span>
    """
  end

  attr :value, :any, required: true, doc: "nil renders nothing"

  # The percent a pie shows, for a screen reader.
  defp spoken_percent(assigns) do
    ~H"""
    <span :if={@value} class="sr-only">{percent_label(@value)}</span>
    """
  end

  attr :color, :string, required: true

  attr :percentage, :any,
    default: nil,
    doc: "the project's part of the entry, which turns the dot into a pie"

  defp color_dot(%{percentage: %Decimal{}} = assigns) do
    ~H"""
    <%!-- Larger than the dot to be readable, in the same space, so names stay in line. --%>
    <span
      class="-mx-0.5 size-3.5 shrink-0 rounded-full bg-[conic-gradient(var(--pie)_var(--part),color-mix(in_oklch,var(--pie)_35%,white)_0)]"
      style={"--pie: #{@color}; --part: #{@percentage}%"}
      aria-hidden="true"
    />
    """
  end

  defp color_dot(assigns) do
    ~H"""
    <span
      class="size-2.5 shrink-0 rounded-full"
      style={"background-color: #{@color}"}
      aria-hidden="true"
    />
    """
  end

  defp omitted_dot(assigns) do
    ~H"""
    <span class="size-2.5 shrink-0 rounded-full border-2 border-grey-500" aria-hidden="true" />
    """
  end

  defp option_styles do
    "group flex min-h-11 w-full shrink-0 cursor-pointer items-center gap-2 rounded-md px-2 py-1.5 text-left text-base text-grey-700 transition hover:bg-grey-100 focus-visible:bg-grey-100 focus-visible:outline-none pointer-fine:min-h-9 pointer-fine:text-sm"
  end

  defp tag_color(%{kind: :company}, colors), do: Map.fetch!(colors, :company)
  defp tag_color(%{kind: :taxes}, colors), do: Map.fetch!(colors, :taxes)

  defp tag_color(%{kind: :project, tag_definition_id: id}, colors), do: Map.fetch!(colors, {:project, id})

  defp tag_color(_tag, colors), do: Map.fetch!(colors, :unassigned)

  @doc """
  Whether the entry's categories may change: a transaction that is skipped or pays a
  business trip, but no salary (split by tracked time instead), or a skipped or paid invoice.
  """
  @spec editable?(SalesInvoice.t() | CostInvoice.t() | Transaction.t()) :: boolean()
  def editable?(%Transaction{} = row), do: (row.skip_invoicing or row.delegation_id != nil) and is_nil(row.salary_month)

  def editable?(row), do: row.skip_invoicing or row.transactions != []

  defp tag_label(%{kind: :company}), do: gettext("Company")
  defp tag_label(%{kind: :taxes}), do: gettext("Taxes")
  defp tag_label(%{kind: :internal}), do: gettext("Omitted")
  defp tag_label(%{kind: :project, tag_definition: %{name: name}}), do: name
  defp tag_label(_), do: gettext("Project")

  defp tags_title(tags, percentages) do
    Enum.map_join(tags, ", ", fn tag ->
      case percentages[tag.tag_definition_id] do
        nil -> tag_label(tag)
        percentage -> "#{tag_label(tag)} #{percent_label(percentage)}"
      end
    end)
  end

  # Each of several invoices paid together divides its own amount, so their merged projects have no
  # common percent.
  defp percentages(%Transaction{cost_invoices: costs, sales_invoices: sales}, tags)
       when is_list(costs) and is_list(sales) do
    case costs ++ sales do
      [_, _ | _] -> %{}
      _one_or_none -> CategoryTotals.percentages(tags)
    end
  end

  defp percentages(_entry, tags), do: CategoryTotals.percentages(tags)

  defp displayed_tags(%Transaction{cost_invoices: costs, sales_invoices: sales})
       when is_list(costs) and is_list(sales) and (costs != [] or sales != []) do
    (costs ++ sales)
    |> Enum.flat_map(& &1.entity_tags)
    |> Enum.uniq_by(&{&1.kind, &1.tag_definition_id})
  end

  defp displayed_tags(%{entity_tags: tags}) when is_list(tags), do: tags
  defp displayed_tags(_entry), do: []
end
