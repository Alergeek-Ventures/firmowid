defmodule FirmowidWeb.Management.Views.Counterparties do
  @moduledoc """
  Management LiveView for listing active and archived counterparties.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.EmptyState
  import FirmowidWeb.Invoicing.Components.CounterpartyList
  import FirmowidWeb.Management.Components.ListToolbar
  import FirmowidWeb.Management.Components.SidePanel
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Invoicing.ThirdPartyRole
  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias FirmowidWeb.Management.Utilities.Navigation
  alias FirmowidWeb.Search.Utilities.SearchIndex

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :counterparties}

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.ash_scope

    {:ok,
     socket
     |> assign(:page_title, gettext("Counterparty management"))
     # The page spaces itself, as in the design (see `counterparties.html.heex`).
     |> assign(:no_padding, true)
     |> assign(:suggestions, suggestions(socket.assigns.current_user.member, scope))
     # The sales invoicing role adds and edits counterparties but neither archives them
     # nor sees which invoices are paid, which the total paid tells.
     |> assign(:can_archive?, Ash.can?({Counterparty, :unarchive}, scope))
     |> assign(:payments_visible?, Ash.can?({SalesInvoiceTransaction, :read}, scope))
     |> assign(:view, :standard)}
  end

  # The new counterparties page is the admin's (`RequireAdmin`).
  defp suggestions(%{role: :admin}, scope), do: CounterpartyDetection.waiting_count(scope)
  defp suggestions(_member, _scope), do: %{waiting: 0, skipped: 0}

  @impl true
  def handle_params(params, _uri, socket) do
    params = Navigation.counterparties_params(params)

    socket =
      socket
      |> assign(:params, params)
      |> assign(:search, params["szukaj"] || "")
      |> assign(:type_filter, Navigation.parse_counterparty_type(params["typ"]))
      |> assign_counterparties()
      |> assign_form()

    {:noreply, socket}
  end

  @impl true
  def handle_event("search", %{"szukaj" => search}, socket) do
    {:noreply, refresh_page(socket, Map.put(socket.assigns.params, "szukaj", String.trim(search)), replace: true)}
  end

  def handle_event("toggle_type", %{"typ" => type}, socket) do
    next_type =
      case {socket.assigns.type_filter, Navigation.parse_counterparty_type(type)} do
        {current, current} -> nil
        {_current, parsed} -> parsed
      end

    params =
      case next_type do
        nil ->
          Map.delete(socket.assigns.params, "typ")

        value ->
          Map.put(socket.assigns.params, "typ", Navigation.encode_counterparty_type(value))
      end

    {:noreply, refresh_page(socket, params)}
  end

  def handle_event("unarchive_counterparty", %{"id" => id}, socket) do
    scope = socket.assigns.ash_scope

    with {:ok, counterparty} when not is_nil(counterparty) <-
           Invoicing.get_counterparty(id, scope: scope, not_found_error?: false),
         {:ok, _counterparty} <- Invoicing.unarchive_counterparty(counterparty, %{}, scope: scope) do
      {:noreply, assign_counterparties(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not restore the counterparty."))}
    end
  end

  def handle_event("toggle_cooperation_value_view", _params, socket) do
    {:noreply,
     socket
     |> assign(
       :view,
       if(socket.assigns.view == :standard, do: :cooperation_value, else: :standard)
     )
     |> assign_counterparties()
     |> assign_form()}
  end

  defp assign_counterparties(socket) do
    scope = socket.assigns.ash_scope

    status = if socket.assigns.live_action == :archive, do: :archived, else: :active

    filters =
      %{
        status: status,
        type: socket.assigns.type_filter
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()

    # The cooperation value loads every invoice of every counterparty, so it is
    # fetched only while its column is shown, and only to who sees which invoices are paid.
    load = [
      :display_label,
      :tax_id_type,
      :third_party_of
      | if(socket.assigns.view == :cooperation_value and socket.assigns.payments_visible?,
          do: [:cooperation_value],
          else: []
        )
    ]

    counterparties =
      filters
      |> Invoicing.list_counterparties!(load: load, scope: scope)
      |> SearchIndex.narrow(socket.assigns.search)

    # Only who may merge them is told.
    duplicates =
      if status == :active and socket.assigns.can_archive?,
        do: CounterpartyDetection.duplicate_pairs(counterparties),
        else: []

    assign(socket, counterparties: counterparties, duplicates: duplicates)
  end

  defp assign_form(socket) do
    assign(
      socket,
      :form,
      to_form(%{"view_cooperation_value" => socket.assigns.view != :standard})
    )
  end

  defp refresh_page(socket, params, opts \\ []) do
    params =
      Map.reject(params, fn
        {_k, ""} -> true
        {_k, nil} -> true
        _other -> false
      end)

    push_patch(socket,
      to: Navigation.counterparties_path(socket.assigns.live_action, params),
      replace: Keyword.get(opts, :replace, false)
    )
  end

  defp counterparty_path(counterparty, live_action, params) do
    Navigation.counterparty_path(counterparty.id, %{
      powrot_do: Navigation.counterparties_path(live_action, params)
    })
  end

  @shown_duplicates 3

  attr :pairs, :list,
    required: true,
    doc: "the pairs from `CounterpartyDetection.duplicate_pairs/1`"

  attr :live_action, :atom, required: true
  attr :params, :map, required: true

  # TODO(design-review): provisional: a notice above the list on every screen. Alternative: a card in
  # the side panel, which only wide screens have.
  defp duplicates_notice(assigns) do
    assigns =
      assign(assigns,
        shown: Enum.take(assigns.pairs, @shown_duplicates),
        more: length(assigns.pairs) - @shown_duplicates
      )

    ~H"""
    <.alert
      id="counterparty-duplicates"
      class="mb-6"
      title={gettext("The same client may be saved twice")}
    >
      <ul class="mt-1 flex flex-col gap-2">
        <li :for={{one, other} <- @shown} class="flex flex-wrap items-baseline gap-x-4 gap-y-1">
          <span class="min-w-0 wrap-anywhere">{CounterpartyHelpers.identified_label(one)} · {CounterpartyHelpers.identified_label(
            other
          )}</span>
          <.link
            kind="unstyled"
            class="font-medium underline"
            navigate={
              Navigation.counterparty_merge_path(one.id, %{
                duplikat: other.id,
                powrot_do: Navigation.counterparties_path(@live_action, @params)
              })
            }
          >
            {gettext("Compare and merge")}
          </.link>
        </li>
      </ul>
      <p :if={@more > 0} class="mt-2 role-secondary">
        {ngettext("And %{count} more pair", "And %{count} more pairs", @more)}
      </p>
    </.alert>
    """
  end

  attr :counterparties, :list, required: true

  # Figma "Kontrahenci": the active list in numbers.
  defp active_summary(assigns) do
    assigns =
      assign(assigns,
        rows: [
          {pgettext("counterparties summary", "Active"), length(assigns.counterparties)}
          | type_rows(assigns.counterparties)
        ]
      )

    ~H"""
    <.summary_card title={pgettext("management navigation", "Counterparties")} rows={@rows} />
    """
  end

  attr :counterparties, :list, required: true

  # Figma "Archiwum": the archive in numbers.
  defp archive_summary(assigns) do
    last_archived_on = assigns.counterparties |> Enum.map(& &1.archived_at) |> Enum.max(Date)

    assigns =
      assign(assigns,
        rows:
          [
            {pgettext("counterparties archive", "Archived counterparties"), length(assigns.counterparties)}
          ] ++
            type_rows(assigns.counterparties) ++
            [
              {pgettext("counterparties archive", "Last archived"), Calendar.strftime(last_archived_on, "%d.%m.%Y")}
            ]
      )

    ~H"""
    <.summary_card title={pgettext("counterparties archive", "Archive")} rows={@rows} />
    """
  end

  defp type_rows(counterparties) do
    companies = Enum.count(counterparties, &(&1.type == :company))

    [
      {gettext("Companies and organizations"), companies},
      {gettext("Private individuals"), length(counterparties) - companies}
    ]
  end

  attr :counterparties, :list, required: true
  attr :live_action, :atom, required: true
  attr :params, :map, required: true

  # Figma "Bez identyfikatora": the companies to complete, so their invoices carry a tax
  # identifier. Hidden when no company lacks one it needs.
  defp companies_without_identifier(assigns) do
    assigns =
      assign(assigns, :missing, Enum.filter(assigns.counterparties, &missing_identifier?/1))

    ~H"""
    <.panel_card
      :if={@missing != []}
      title={gettext("Without an identifier")}
      count={length(@missing)}
    >
      <ul class="flex flex-col gap-3">
        <li :for={counterparty <- @missing} class="min-w-0">
          <.link
            kind="unstyled"
            navigate={counterparty_path(counterparty, @live_action, @params)}
            class="block truncate role-card-title hover:underline"
          >
            {counterparty.display_label}
          </.link>
        </li>
      </ul>
      <p class="text-sm role-secondary">
        {gettext("Fill in the identifier in the counterparty's profile.")}
      </p>
    </.panel_card>
    """
  end

  defp missing_identifier?(counterparty) do
    counterparty.type == :company and CounterpartyHelpers.identifier(counterparty) == "—" and
      counterparty.tax_id_type not in [:no_id, :optional_id] and
      not unit_without_identifier?(counterparty)
  end

  # A branch or unit, such as a school of its municipality, may have no number (see
  # `Firmowid.Invoicing.Validations.ValidateInternalId`), unless another role of it requires one.
  defp unit_without_identifier?(%{third_party_of: relations}) do
    Enum.any?(relations, &(&1.role == :recipient)) and
      not Enum.any?(relations, &ThirdPartyRole.requires_identifier?(&1.role))
  end

  defp cooperation_value_cell(nil), do: "—"

  defp cooperation_value_cell(%{total: total, currency: currency}) do
    total
    |> Money.new(currency)
    |> Money.to_string!(fractional_digits: 2)
  end
end
