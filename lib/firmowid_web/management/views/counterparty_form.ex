defmodule FirmowidWeb.Management.Views.CounterpartyForm do
  @moduledoc """
  Management LiveView for creating and editing counterparties.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.SearchableSelect
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Degradation
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.Services.NipApiClient
  alias FirmowidWeb.Infrastructure.Utilities.PosthogBusinessEvents
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Utilities.Navigation

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :counterparties}

  @impl true
  def mount(params, _session, %{assigns: %{live_action: :new}} = socket) do
    scope = socket.assigns.ash_scope
    params = Navigation.counterparty_params(params)

    form =
      Counterparty
      |> AshPhoenix.Form.for_create(:create,
        scope: scope,
        as: "counterparty",
        context: %{analytics_source: creation_source(params)},
        params: %{"country" => "PL"}
      )
      |> to_form()

    {:ok, socket |> assign_navigation(nil, params) |> assign_form_view(nil, form, params)}
  end

  def mount(%{"id" => id} = params, _session, %{assigns: %{live_action: :edit}} = socket) do
    scope = socket.assigns.ash_scope
    params = Navigation.counterparty_params(params)

    case Invoicing.get_counterparty(id, scope: scope, not_found_error?: false) do
      {:ok, nil} ->
        {:ok, redirect_to_counterparties(socket, params)}

      {:ok, counterparty} ->
        form =
          counterparty
          |> AshPhoenix.Form.for_update(:update, scope: scope, as: "counterparty")
          |> to_form()

        {:ok,
         socket
         |> assign_navigation(counterparty, params)
         |> assign_form_view(counterparty, form, params)}

      {:error, _error} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Could not load the counterparty"))
         |> redirect_to_counterparties(params)}
    end
  end

  @impl true
  def handle_event("validate", %{"counterparty" => params}, socket) do
    form =
      socket.assigns.form
      |> AshPhoenix.Form.validate(params)
      |> to_form()

    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("save", %{"counterparty" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      {:ok, counterparty} ->
        socket = capture_update(socket, socket.assigns.live_action)

        {:noreply,
         push_navigate(
           socket,
           to: save_destination(counterparty, socket.assigns.live_action, socket.assigns.params)
         )}

      {:error, form} ->
        {:noreply, assign(socket, :form, to_form(form))}
    end
  end

  def handle_event("apply_eu_vat_suggestion", suggestion, socket) do
    changes =
      Map.reject(
        %{"tax_id" => suggestion["number"], "country" => suggestion["country"]},
        fn {_field, value} ->
          is_nil(value)
        end
      )

    form =
      socket.assigns.form
      |> AshPhoenix.Form.validate(Map.merge(socket.assigns.form.params, changes))
      |> to_form()

    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("fetch_by_nip", params, socket) do
    nip = Map.get(params, "nip", "")

    case fetch_counterparty_data(nip) do
      {:ok, organization} ->
        params =
          Map.merge(socket.assigns.form.params, %{
            "type" => "company",
            "tax_id" => organization.nip,
            "display_name" => organization.name,
            "full_name" => organization.name,
            "address" => organization.address,
            "country" => "PL",
            "krs" => organization.krs,
            "regon" => organization.regon
          })

        form =
          socket.assigns.form
          |> AshPhoenix.Form.validate(params, errors: false)
          |> to_form()

        {:noreply, assign(socket, :form, form)}

      {:error, message} ->
        {:noreply, assign(socket, :form, form_with_tax_id_error(socket.assigns.form, nip, message))}
    end
  end

  defp fetch_counterparty_data(""), do: {:error, gettext("NIP is required")}

  defp fetch_counterparty_data(nip) do
    case NipApiClient.fetch_org_data_by_nip(nip) do
      {:ok, organization} ->
        {:ok, organization}

      {:error, :invalid_nip} ->
        {:error, gettext("must be a valid NIP number")}

      {:error, :not_found} ->
        {:error, gettext("No counterparty found for the given NIP")}

      # The user enters the data by hand instead, so a broken register must still be seen.
      {:error, reason} ->
        Degradation.report(reason, :counterparty_nip_lookup)
        {:error, gettext("Could not fetch the counterparty data")}
    end
  end

  defp form_with_tax_id_error(form, nip, message) do
    form
    |> AshPhoenix.Form.validate(Map.put(form.params, "tax_id", nip))
    |> AshPhoenix.Form.add_error(%InvalidAttribute{field: :tax_id, message: message})
    |> to_form()
  end

  defp assign_navigation(socket, counterparty, params),
    do: assign(socket, :cancel_path, cancel_path(socket.assigns.live_action, counterparty, params))

  defp capture_update(socket, :edit), do: PosthogBusinessEvents.capture(socket, :counterparty_updated)

  defp capture_update(socket, :new), do: socket

  # The invoice creator links here with its own path as the return destination. Every other entry
  # point is the counterparty list, the review page or the keyboard shortcut.
  defp creation_source(params) do
    if InvoicingNavigation.sales_invoice_creator_return_path(params["powrot_do"]),
      do: :invoice_creator,
      else: :form
  end

  defp assign_form_view(socket, counterparty, form, params) do
    socket
    |> assign(:counterparty, counterparty)
    |> assign(:form, form)
    |> assign(
      :page_title,
      if(counterparty, do: gettext("Edit counterparty"), else: gettext("New counterparty"))
    )
    |> assign(:params, params)
    |> assign(:country_options, CountryCodes.country_options())
  end

  defp redirect_to_counterparties(socket, params) do
    push_navigate(socket, to: form_return_path(params))
  end

  defp cancel_path(:new, _counterparty, params), do: form_return_path(params)

  defp cancel_path(:edit, counterparty, params), do: Navigation.counterparty_path(counterparty.id, params)

  defp save_destination(counterparty, :new, params) do
    InvoicingNavigation.sales_invoice_creator_return_path(params["powrot_do"]) ||
      Navigation.counterparty_path(counterparty.id, params)
  end

  defp save_destination(counterparty, :edit, params), do: Navigation.counterparty_path(counterparty.id, params)

  defp form_return_path(params) do
    Navigation.counterparties_return_path(params["powrot_do"]) ||
      InvoicingNavigation.sales_invoice_creator_return_path(params["powrot_do"]) ||
      ~p"/zarzadzanie/kontrahenci"
  end
end
