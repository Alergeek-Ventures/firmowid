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
  def mount(_params, session, socket), do: {:ok, assign(socket, step: nil, flow_session: session)}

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

    {:noreply, socket}
  end

  @impl true
  def handle_event(event, params, socket), do: step(socket).handle_event(event, params, socket)

  @impl true
  def handle_async(name, result, %{assigns: %{step: :company}} = socket), do: Nip.handle_async(name, result, socket)

  def handle_async(_name, _result, socket), do: {:noreply, socket}

  @impl true
  def handle_info(message, %{assigns: %{step: step}} = socket) when step in [:industry, :ksef, :bank],
    do: Map.fetch!(@steps, step).handle_info(message, socket)

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns), do: Map.fetch!(@steps, assigns.step).render(assigns)

  defp step(socket), do: Map.fetch!(@steps, socket.assigns.step)
end
