defmodule FirmowidWeb.Analysis.Components.EntryCategories do
  @moduledoc "Category editing above matching controls, including invoices linked to a transaction."
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Link
  import FirmowidWeb.Infrastructure.Flags, only: [flag_enabled?: 2]
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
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
     |> assign(:compact, false)
     |> assign(assigns)
     |> load_categories()
     |> load_entry()}
  end

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:title, category_title(assigns.entry))
      |> assign(:explanation, category_explanation(assigns.entry))
      |> assign(:category_entries, category_entries(assigns.entry))
      |> assign(
        :analysis_path,
        Navigation.dashboard_path(Date.beginning_of_month(entry_date(assigns.entry)))
      )

    ~H"""
    <div id={@id} class={[@compact && "-ml-2 flex min-h-6 items-center"]}>
      <%= if @compact do %>
        <CategorySelector.cell
          :for={entry <- @category_entries}
          entry={entry}
          categories={@categories}
          colors={@colors}
          limit={2}
          can_write={
            flag_enabled?(:analysis_dashboard, assigns) and
              @scope.actor.member.role in [:admin, :accountant]
          }
          target={@myself}
        />
      <% else %>
        <section class="flex flex-col gap-4 pbe-18">
          <h2 class="text-lg/tight font-medium">{@title}</h2>
          <div class="flex flex-wrap items-center gap-6">
            <div class="flex min-w-0 flex-[2_1_20rem] flex-col items-start gap-1 text-sm/snug text-grey-700">
              <p>{@explanation}</p>
              <.link
                kind="text"
                size="small"
                navigate={@analysis_path}
                class="inline-flex items-center gap-1 underline underline-offset-2"
              >
                {gettext("See in analysis.")}
                <Lucideicons.link class="size-3.5" aria-hidden="true" />
              </.link>
            </div>
            <div class="flex min-w-0 flex-[1_1_16rem] flex-col gap-3">
              <div :for={entry <- @category_entries} class="flex min-w-0 flex-col gap-1">
                <p :if={length(@category_entries) > 1} class="text-xs text-grey-700">
                  {invoice_number(entry)}
                </p>
                <CategorySelector.cell
                  entry={entry}
                  categories={@categories}
                  colors={@colors}
                  can_write={
                    flag_enabled?(:analysis_dashboard, assigns) and
                      @scope.actor.member.role in [:admin, :accountant]
                  }
                  target={@myself}
                />
              </div>
            </div>
          </div>
        </section>
      <% end %>
    </div>
    """
  end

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

    if flag_enabled?(:analysis_dashboard, socket.assigns) and entry != nil and
         CategorySelector.editable?(entry) do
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

  defp invoice_number(%SalesInvoice{invoice_number: number}), do: number
  defp invoice_number(%CostInvoice{invoice_identifier: number}), do: number

  defp category_title(%Transaction{}), do: gettext("Transaction categories")
  defp category_title(_invoice), do: gettext("Invoice categories")

  defp category_explanation(entry) do
    if Money.positive?(entry_amount(entry)) do
      gettext("Categories help you understand how this income affects your budget.")
    else
      gettext("Categories help you understand how this expense affects your budget.")
    end
  end

  defp entry_amount(%Transaction{amount: amount}), do: amount
  defp entry_amount(invoice), do: invoice.effective_amount

  defp entry_date(%Transaction{booking_date: date}), do: date
  defp entry_date(invoice), do: invoice.effective_sale_date
end
