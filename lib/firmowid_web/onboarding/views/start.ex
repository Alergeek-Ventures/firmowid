defmodule FirmowidWeb.Onboarding.Views.Start do
  @moduledoc """
  The welcome screen of the sign-up flow (Figma "03 – Start"): what the company card is for and
  the choice between setting up a company and joining a team. The header names the account, which
  a login with an address that had no account creates and brings here.
  """
  use FirmowidWeb, :live_view

  import FirmowidWeb.Onboarding.Components.Option
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CardData

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       # A page of its own, without the app's padding.
       focused: true,
       no_padding: true,
       page_title: pgettext("registration", "Welcome to Firmowid"),
       card: CardData.from_draft(socket.assigns[:onboarding_draft]),
       stamped: CardData.stamped(socket.assigns[:onboarding_draft]),
       company_path: company_path(socket.assigns)
     )}
  end

  # An account that has a company begins the next one on purpose, and the address of the NIP says so:
  # with nothing begun, a bare address is taken for the way back to a company already founded (see `Flow`).
  defp company_path(%{onboarding_draft: nil, current_user: user}) do
    if Core.list_owned_organizations(user) == [],
      do: Navigation.resume_path(nil),
      else: Navigation.new_company_path()
  end

  defp company_path(assigns), do: Navigation.resume_path(assigns[:onboarding_draft])

  # The welcome screen has nothing to answer.
  @impl true
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-start"
      drawer={false}
      current_user={assigns[:current_user]}
      bars={1}
      card={@card}
      stamped={@stamped}
      reserve_back={false}
    >
      <div class="flex flex-col gap-4 lg:mt-6">
        <h1 class="page-title">
          {pgettext("registration", "Welcome to Firmowid.")}
        </h1>
        <p class="text-base/[1.35] text-grey-700">
          {pgettext(
            "registration",
            "This is your company's card - the data you enter will appear on it. Every step is another stamp. This way you prepare the company for issuing invoices."
          )}
        </p>
      </div>

      <.tile_group
        id="start-choices"
        role="group"
        label={pgettext("registration", "How do you start?")}
        class="flex flex-col gap-6"
      >
        <.option
          id="start-company"
          icon="company"
          selected
          patch={@company_path}
          title={pgettext("registration", "I'm setting up a company in Firmowid")}
          description={pgettext("registration", "I run a company or take care of its administration")}
        />
        <.option
          id="start-team"
          icon="zespol"
          patch={Navigation.team_path()}
          title={pgettext("registration", "I'm joining a team")}
          description={pgettext("registration", "I have an invitation code from my employer")}
        />
      </.tile_group>
    </.step_page>
    """
  end
end
