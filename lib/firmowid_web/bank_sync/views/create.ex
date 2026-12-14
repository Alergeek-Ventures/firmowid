defmodule FirmowidWeb.BankSync.Views.Create do
  @moduledoc """
  LiveView for creating GoCardless bank connections.

  The AshOban trigger on Requisition polls the status of a new connection.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Degradation
  alias Firmowid.Finances
  alias FirmowidWeb.Core.Endpoint

  require Logger

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @institution_refresh_delay 300
  @institution_refresh_limit 5

  @impl true
  def render(assigns) do
    ~H"""
    <section class="container flex flex-col gap-8 pt-4">
      <.header>
        {gettext("Add bank account")}
      </.header>

      <div class="flex flex-col gap-1">
        <p class="m-0">
          {gettext(
            "Using the solution of our partner, GoCardless, we will connect your account to Firmowid."
          )}
        </p>
        <p class="m-0">
          {gettext(
            "This makes transactions synchronize automatically and invoices get matched automatically."
          )}
        </p>
      </div>

      <%= if is_nil(@requisition_link) do %>
        <p :if={@institutions_failed?} id="institutions-failed" class="m-0 text-grey-600">
          {gettext("We cannot load the banks right now. Try again in a moment.")}
        </p>
        <div class="grid grid-cols-1 items-center gap-4 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-4 xl:grid-cols-5">
          <form
            :for={institution <- @available_institutions}
            id={"institution-#{institution.id}"}
            phx-submit="institution_selected"
            phx-value-institution-id={institution.id}
            phx-value-institution-transaction-total-days={institution.transaction_total_days}
          >
            <.institution_button
              id={"institution-button-#{institution.id}"}
              color_rgb={institution.dominant_color_rgb}
              phx-hook="TippyWhenTruncated"
              data-tippy-content={institution.name}
              data-tippy-truncate-selector="[data-role='institution-name']"
            >
              <img src={~p"/banki/#{institution.id}/logotyp"} alt="" class="h-10 w-auto" />
              <p data-role="institution-name" class="max-w-40 truncate">
                {institution.name}
              </p>
            </.institution_button>
          </form>
          <form
            id="instiution-SANDBOXFINANCE_SFIN0000"
            phx-submit="institution_selected"
            phx-value-institution-id="SANDBOXFINANCE_SFIN0000"
            phx-value-institution-transaction-total-days={90}
            phx-hook="Tippy"
            data-tippy-content={
              gettext(
                "Click to add a bank account prepared by us, which contains a dozen or so transactions and lets you try out the system."
              )
            }
          >
            <.institution_button>
              <div class="flex h-10 items-center justify-center">
                <Lucideicons.flask_conical class="size-7" />
              </div>
              <p>
                {gettext("Sandbox account")}
              </p>
            </.institution_button>
          </form>
        </div>
      <% else %>
        <.link kind="unstyled" external={@requisition_link} class="text-xl font-bold underline">
          {gettext("Click to confirm the connection")}
          <.icon name="hero-arrow-right-start-on-rectangle" class="size-8" />
        </.link>
      <% end %>
    </section>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:institution_refresh_attempts, 0)
      |> assign_institutions()
      |> assign(:requisition_link, nil)
      |> assign(:page_title, gettext("Add bank account"))

    maybe_schedule_institution_refresh(socket)

    {:ok, socket}
  end

  @impl true
  def handle_info(:refresh_institutions, socket) do
    socket =
      socket
      |> update(:institution_refresh_attempts, &(&1 + 1))
      |> assign_institutions()

    maybe_schedule_institution_refresh(socket)

    {:noreply, socket}
  end

  @impl true
  def handle_params(params, _url, socket) do
    socket = assign(socket, :redirect_url, Endpoint.url() <> ~p"/ustawienia/bank/dodaj")

    {:noreply, handle_bank_return(socket, params)}
  end

  # GoCardless sends the owner back with the requisition as `ref`, or with an error.
  defp handle_bank_return(socket, %{"ref" => requisition_id, "error" => error} = params) do
    requisition_id
    |> Finances.cancel_requisition(scope: socket.assigns.ash_scope)
    |> pending_requisition_handled()

    Logger.warning("Failed to connect to bank",
      requisition_id: requisition_id,
      error_kind: error,
      details: params["details"]
    )

    socket
    |> LiveToast.put_toast(:error, gettext("The bank did not confirm the connection. Try again."),
      title: gettext("The bank connection could not be created at this time.")
    )
    |> push_navigate(to: ~p"/ustawienia/konta-bankowe")
  end

  # The bank accounts page shows the check running and announces its result.
  # Checking from the connected render keeps the status check after the accounts
  # page (which records the acceptance) has a chance to subscribe.
  defp handle_bank_return(socket, %{"ref" => requisition_id}) do
    if connected?(socket) do
      requisition_id
      |> Finances.check_requisition_now(scope: socket.assigns.ash_scope)
      |> pending_requisition_handled()

      push_navigate(socket, to: ~p"/ustawienia/konta-bankowe")
    else
      socket
    end
  end

  defp handle_bank_return(socket, _params), do: socket

  # A repeated or late return finds no pending requisition, which leaves nothing to do.
  defp pending_requisition_handled({:ok, _requisition}), do: :ok

  defp pending_requisition_handled({:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}}), do: :ok

  @impl true
  def handle_event(
        "institution_selected",
        %{"institution-id" => institution_id, "institution-transaction-total-days" => transaction_total_days},
        socket
      ) do
    case Finances.create_requisition(
           institution_id,
           String.to_integer(transaction_total_days),
           socket.assigns.redirect_url,
           scope: socket.assigns.ash_scope
         ) do
      {:ok, link} ->
        {:noreply, assign(socket, :requisition_link, link)}

      {:error, error} ->
        Degradation.report(error, :bank_connection)

        {:noreply,
         LiveToast.put_toast(
           socket,
           :error,
           gettext("An error occurred while connecting the bank account. Try again.")
         )}
    end
  end

  attr :rest, :global
  attr :color_rgb, :string, default: nil
  slot :inner_block, required: true

  defp institution_button(assigns) do
    ~H"""
    <.button
      type="submit"
      variant="unstyled"
      style={institution_button_style(@color_rgb)}
      class={["block w-full cursor-pointer", institution_button_styles(@color_rgb)]}
      {@rest}
    >
      <div class="flex size-full flex-row items-center justify-between gap-4 p-4 text-center">
        {render_slot(@inner_block)}
      </div>
    </.button>
    """
  end

  defp institution_button_style(nil), do: nil

  defp institution_button_style(color_rgb) do
    "background-color: rgb(#{color_rgb} / 0.5); color: #{institution_button_text_color(color_rgb)};"
  end

  defp institution_button_styles(nil) do
    [
      "size-full rounded-sm border-2 border-black/20 bg-white transition",
      "hover:border-black hover:bg-white/10 active:bg-white/20"
    ]
  end

  defp institution_button_styles(_color_rgb) do
    [
      "size-full rounded-sm border-2 border-black/20 transition",
      "hover:border-black hover:opacity-75"
    ]
  end

  defp assign_institutions(socket) do
    case Finances.list_institutions("pl", actor: socket.assigns.current_user) do
      {:ok, institutions} ->
        assign(socket, available_institutions: institutions, institutions_failed?: false)

      # The static render asks too, so only the connected one reports.
      {:error, error} ->
        if connected?(socket), do: Degradation.report(error, :bank_institutions)
        # A failed refresh keeps the banks already on the screen.
        institutions = socket.assigns[:available_institutions] || []

        assign(socket,
          available_institutions: institutions,
          institutions_failed?: institutions == []
        )
    end
  end

  defp maybe_schedule_institution_refresh(socket) do
    if should_refresh_institutions?(socket) do
      Process.send_after(self(), :refresh_institutions, @institution_refresh_delay)
    end

    socket
  end

  defp should_refresh_institutions?(socket) do
    socket.assigns.institution_refresh_attempts < @institution_refresh_limit and
      Enum.any?(socket.assigns.available_institutions, &is_nil(&1.dominant_color_rgb))
  end

  defp institution_button_text_color(color_rgb) do
    [red, green, blue] = color_rgb |> String.split(" ") |> Enum.map(&String.to_integer/1)

    if contrast_prefers_dark_text?({red, green, blue}) do
      "rgb(17 24 39)"
    else
      "rgb(255 255 255)"
    end
  end

  defp contrast_prefers_dark_text?({red, green, blue}) do
    brightness = red * 0.299 + green * 0.587 + blue * 0.114
    brightness >= 160
  end
end
