defmodule FirmowidWeb.Onboarding.Views.Start do
  @moduledoc """
  The welcome screen of the sign-up flow (Figma "Test B / 03 – Start"): what the company card is
  for and the choice between setting up a company and joining a team. It needs no account.
  """
  use FirmowidWeb, :live_view

  import FirmowidWeb.Onboarding.Components.Option
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Onboarding.Navigation

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       # A page of its own, without the app's padding.
       focused: true,
       no_padding: true,
       page_title: pgettext("registration", "Welcome to Firmowid")
     )}
  end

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
      card={%{name: nil, legal_form: nil, rows: []}}
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-balance text-grey-900 lg:text-[42px]/[46.2px] lg:tracking-[-1.05px]">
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
          patch={Navigation.nip_path()}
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
