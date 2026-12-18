defmodule FirmowidWeb.Onboarding.Views.Flow do
  @moduledoc """
  The steps of the sign-up flow that come before the login: the welcome screen, the company's NIP,
  the industry and the plan. As in the first steps of a company, one LiveView holds them all and
  the steps move by `push_patch`, so the company card is never mounted anew: it stays on the page
  and its animations (the stamp pressing, the rows filling in) run on.

  Each step is a module of its own (`Start`, `Nip`, `Industry`, `Plan`) that answers for what it
  shows and does; this view enters the step the route names and hands it the events. The KSeF
  and bank steps go here too, between the industry and the plan, once they are designed. The
  screens of the login are separate views: they leave for Google and the password form.
  """
  use FirmowidWeb, :live_view

  alias Firmowid.Analytics
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Infrastructure.Utilities.TelemetryPath
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Views.Bank
  alias FirmowidWeb.Onboarding.Views.Industry
  alias FirmowidWeb.Onboarding.Views.Ksef
  alias FirmowidWeb.Onboarding.Views.Nip
  alias FirmowidWeb.Onboarding.Views.Plan
  alias FirmowidWeb.Onboarding.Views.Start
  alias FirmowidWeb.Onboarding.Views.Team

  @steps %{
    start: Start,
    company: Nip,
    industry: Industry,
    ksef: Ksef,
    bank: Bank,
    plan: Plan,
    team: Team
  }

  @impl true
  def mount(_params, session, socket) do
    socket =
      assign(socket,
        step: nil,
        # A reconnect mounts the view again on a step that was already counted.
        counted_step: if(get_connect_params(socket)["_mounts"] != 0, do: socket.assigns.live_action),
        flow_session: session,
        visitor: PosthogVisitor.from_connect_params(get_connect_params(socket))
      )

    capture_page_view(socket)
    {:ok, socket}
  end

  # The entrance is captured here, not in the start step's mount: connect params exist
  # only in this mount, while a step module mounts from handle_params/3. As on the old
  # sign-up page the view counts once, on the first connected mount; the steps after the
  # start are separate pages with their own browser pageviews.
  defp capture_page_view(socket) do
    params = get_connect_params(socket)

    if connected?(socket) and socket.assigns.live_action == :start and params["_mounts"] == 0 do
      Analytics.capture_registration_page_viewed(
        %{returned_after_error: false, referrer_path: TelemetryPath.referrer_path(params)},
        socket.assigns.visitor
      )
    end
  end

  @impl true
  def handle_params(_params, _uri, %{assigns: %{step: step, live_action: step}} = socket), do: {:noreply, socket}

  def handle_params(params, _uri, socket) do
    action = socket.assigns.live_action

    {:ok, socket} =
      Map.fetch!(@steps, action).mount(
        params,
        socket.assigns.flow_session,
        assign(socket, :step, action)
      )

    {:noreply, capture_step_view(socket, action)}
  end

  # A step the visitor may not see yet sends them on (`Navigation.guard/2`); the step they land on
  # counts.
  defp capture_step_view(%{redirected: redirected} = socket, _step) when not is_nil(redirected), do: socket

  # Every step the visitor enters counts, once each time they enter it, also when they come back
  # to it. Unlike the browser's pageviews, this does not wait for the cookie banner (see
  # `Analytics.capture_registration_step_viewed/2`).
  defp capture_step_view(socket, step) do
    if connected?(socket) and socket.assigns.counted_step != step do
      Analytics.capture_registration_step_viewed(%{step: step}, socket.assigns.visitor)
    end

    assign(socket, :counted_step, step)
  end

  @impl true
  def handle_event(event, params, socket), do: step(socket).handle_event(event, params, socket)

  @impl true
  def handle_async(name, result, %{assigns: %{step: :company}} = socket), do: Nip.handle_async(name, result, socket)

  def handle_async(_name, _result, socket), do: {:noreply, socket}

  # A step that pressed its stamp moves on once it has pressed, unless the visitor has meanwhile
  # left it: the timer names the step it was set on.
  @impl true
  def handle_info({:go_on, step}, %{assigns: %{step: step}} = socket),
    do: {:noreply, push_patch(socket, to: Navigation.next_path(step))}

  def handle_info({:go_on, _left_step}, socket), do: {:noreply, socket}

  def handle_info(message, %{assigns: %{step: step}} = socket) when step in [:industry, :ksef, :bank],
    do: Map.fetch!(@steps, step).handle_info(message, socket)

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns), do: Map.fetch!(@steps, assigns.step).render(assigns)

  defp step(socket), do: Map.fetch!(@steps, socket.assigns.step)
end
