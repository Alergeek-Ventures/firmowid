defmodule FirmowidWeb.Analysis.Components.EntryCategories do
  @moduledoc "Category editing above matching controls, including invoices linked to a transaction."
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Link
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Finances.Transaction
  alias FirmowidWeb.Analysis.Components.CategorySelector
  alias FirmowidWeb.Analysis.Utilities.CategoryColors
  alias FirmowidWeb.Analysis.Utilities.EntryCategoryChanges
  alias FirmowidWeb.Analysis.Utilities.Navigation

  @impl true
  def mount(socket), do: {:ok, attach_access_hook(socket, :scope)}

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(:mode, :compact)
     |> assign(assigns)
     |> load_categories()
     |> load_entry()}
  end

  @impl true
  def render(assigns) do
    entries = category_entries(assigns.entry)

    assigns =
      assigns
      |> assign(:category_entries, entries)
      |> assign(:row_entries, if(length(entries) > 1, do: [assigns.entry], else: entries))

    ~H"""
    <div id={@id} class={[@mode == :compact && "-ml-2 flex min-h-6 items-center"]}>
      <CategorySelector.cell
        :for={entry <- @category_entries}
        :if={@mode == :compact}
        entry={entry}
        categories={@categories}
        colors={@colors}
        limit={2}
        can_write={@scope.actor.member.role in [:admin, :accountant]}
        target={@myself}
      />
      <div :if={@mode == :row} class="flex flex-col gap-0.5">
        <%!-- Several matched invoices: their categories read as one text, each is edited on its invoice. --%>
        <CategorySelector.cell
          :for={entry <- @row_entries}
          entry={entry}
          categories={@categories}
          colors={@colors}
          appearance={if @row_entries != @category_entries, do: "text", else: "row"}
          can_write={
            @row_entries == @category_entries and @scope.actor.member.role in [:admin, :accountant]
          }
          target={@myself}
        />
        <.analysis_link entry={@entry} />
      </div>
    </div>
    """
  end

  attr :entry, :any, required: true

  # The link to the analysis of the month the transaction was booked in, narrowed to the categories
  # shown; without any it has nothing to narrow to, so it is not shown.
  defp analysis_link(assigns) do
    filters = tag_filters(category_entries(assigns.entry))

    assigns =
      assign(
        assigns,
        filters: filters,
        analysis_path: Navigation.dashboard_path(Date.beginning_of_month(entry_date(assigns.entry)), filters)
      )

    ~H"""
    <.link
      :if={@filters != []}
      kind="unstyled"
      navigate={@analysis_path}
      class="text-xs font-medium text-grey-600 underline hover:text-grey-700 in-data-invoice-screen:leading-[1.4]"
    >
      {gettext("See in analysis")}
    </.link>
    """
  end

  @doc "Names how the categories of a transaction affect the budget, for the hint beside the label."
  @spec explanation(Transaction.t()) :: String.t()
  def explanation(%Transaction{direction: :income}),
    do: pgettext("transaction page", "Categories help you understand how this income affects your budget.")

  def explanation(%Transaction{}),
    do: pgettext("transaction page", "Categories help you understand how this expense affects your budget.")

  @impl true
  def handle_event(event, params, socket)
      when event in ["set-entity-category", "clear-entity-tags", "toggle-project-tag", "create-category"] do
    entry =
      socket.assigns.entry
      |> category_entries()
      |> Enum.find(fn entry ->
        %{entity_type: type, resource_id: id} = EntryCategoryChanges.entity_arguments(entry)
        id == params["entity_id"] and Atom.to_string(type) == params["entity_type"]
      end)

    if entry != nil and CategorySelector.editable?(entry) do
      case EntryCategoryChanges.change(
             event,
             params,
             entry,
             socket.assigns.categories,
             socket.assigns.scope
           ) do
        {:ok, _} when event == "create-category" ->
          {:noreply, socket |> load_categories() |> load_entry()}

        {:ok, _} ->
          {:noreply, load_entry(socket)}

        {:error, _} ->
          LiveToast.send_toast(:error, gettext("Could not update categories."))
          {:noreply, socket}
      end
    else
      {:noreply, socket}
    end
  end

  defp load_categories(socket) do
    definitions = TagDefinition.list_tag_definitions!(scope: socket.assigns.scope)

    socket
    |> assign(:categories, definitions)
    |> assign(:colors, CategoryColors.for_definitions(definitions))
  end

  defp load_entry(socket) do
    entry =
      Ash.load!(socket.assigns.entry, category_loads(socket.assigns.entry), scope: socket.assigns.scope)

    assign(socket, :entry, entry)
  end

  defp category_loads(%Transaction{}),
    do: [
      entity_tags: :tag_definition,
      cost_invoices: [:transactions, entity_tags: :tag_definition],
      sales_invoices: [:transactions, entity_tags: :tag_definition]
    ]

  defp category_loads(_invoice), do: [entity_tags: :tag_definition]

  defp category_entries(%Transaction{cost_invoices: costs, sales_invoices: sales} = transaction) do
    case costs ++ sales do
      [] -> [transaction]
      invoices -> invoices
    end
  end

  defp category_entries(invoice), do: [invoice]

  # The analysis filters that select what the entries' categories name. A company function counts as
  # the company's own costs, as the analysis does; "Skipped" is no category to narrow to.
  defp tag_filters(entries) do
    entries
    |> Enum.flat_map(& &1.entity_tags)
    |> Enum.flat_map(fn
      %{kind: :project, tag_definition: %{overhead: true}} -> [{:company}]
      %{kind: :project, tag_definition_id: id} -> [{:project, id}]
      %{kind: :company} -> [{:company}]
      %{kind: :taxes} -> [{:taxes}]
      _skipped -> []
    end)
    |> Enum.uniq()
  end

  defp entry_date(%Transaction{booking_date: date}), do: date
  defp entry_date(invoice), do: invoice.effective_sale_date
end
