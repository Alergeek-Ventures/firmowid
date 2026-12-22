defmodule FirmowidWeb.Onboarding.Views.Flow do
  @moduledoc """
  The steps of the sign-up flow that follow the account (`FirmowidWeb.Onboarding.Views.Account`): the
  welcome screen, the company's NIP, KSeF, the bank and the plan. As in the first steps of a company, one LiveView holds them all and
  the steps move by `push_patch`, so the company card is never mounted anew: it stays on the page
  and its animations (the stamp pressing, the rows filling in) run on.

  Each step is a module of its own (`Start`, `Nip`, `Plan`) that answers for what it
  shows and does; this view enters the step the route names and hands it the events. The KSeF
  and bank steps go here too, between the NIP and the plan. A visitor without an account is sent to
  make it first.
  """
  use FirmowidWeb, :live_view

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Infrastructure.Utilities.TelemetryPath
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.DraftChanges
  alias FirmowidWeb.Onboarding.Views.Bank
  alias FirmowidWeb.Onboarding.Views.Ksef
  alias FirmowidWeb.Onboarding.Views.Nip
  alias FirmowidWeb.Onboarding.Views.Plan
  alias FirmowidWeb.Onboarding.Views.Start
  alias FirmowidWeb.Onboarding.Views.Team

  @steps %{
    start: Start,
    company: Nip,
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

  # The account comes first: a visitor without one is sent to make it.
  def handle_params(_params, _uri, %{assigns: assigns} = socket)
      when not is_map_key(assigns, :current_user) or is_nil(:erlang.map_get(:current_user, assigns)),
      do: {:noreply, push_navigate(socket, to: Navigation.account_path())}

  def handle_params(params, _uri, socket) do
    action = socket.assigns.live_action

    # The first step of this view is where the visitor came in from outside, as back from the bank.
    arrived? = is_nil(socket.assigns.step)

    case arrived? && params == %{} && founded_company(socket.assigns, action) do
      %{id: id} -> {:noreply, push_navigate(socket, to: Navigation.ready_path(id), replace: true)}
      _none -> {:noreply, enter_step(assign(socket, :arrived?, arrived?), action, params)}
    end
  end

  # Someone whose company is founded and who comes to a step of the card with nothing begun, as the browser's
  # way back from the last screen does, has nothing to fill in there: the last screen shows the company
  # instead. Another company is begun on the welcome screen, whose way to the NIP says so in the address.
  defp founded_company(%{onboarding_draft: nil, current_user: user}, action)
       when action in [:company, :ksef, :bank, :plan] do
    user
    |> Core.list_owned_organizations()
    |> Enum.max_by(& &1.inserted_at, DateTime, fn -> nil end)
  end

  defp founded_company(_assigns, _action), do: nil

  defp enter_step(socket, action, params) do
    {:ok, socket} =
      Map.fetch!(@steps, action).mount(
        params,
        socket.assigns.flow_session,
        assign(socket, :step, action)
      )

    capture_step_view(socket, action)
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

  # A button that goes on names its step: a second press that comes in after the step has changed does
  # nothing, instead of going through the next one too.
  @impl true
  def handle_event(event, %{"step" => pressed_on} = params, %{assigns: %{step: step}} = socket) do
    if pressed_on == Atom.to_string(step),
      do: step(socket).handle_event(event, params, socket),
      else: {:noreply, socket}
  end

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

  def handle_info(message, %{assigns: %{step: step}} = socket) when step in [:ksef, :bank, :plan],
    do: Map.fetch!(@steps, step).handle_info(message, socket)

  # A connection that answers while another step shows: the draft is read again, so the stamp is on
  # the card and the step entered next knows of it.
  def handle_info({:onboarding_draft_changed, _change}, %{assigns: %{step: step}} = socket)
      when step in [:start, :company] do
    DraftChanges.reload(socket, &assign(&1, onboarding_draft: &2, stamped: CardData.stamped(&2)))
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns), do: Map.fetch!(@steps, assigns.step).render(assigns)

  defp step(socket), do: Map.fetch!(@steps, socket.assigns.step)
end
