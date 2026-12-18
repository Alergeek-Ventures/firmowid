defmodule FirmowidWeb.Onboarding.Views.Start do
  @moduledoc """
  The welcome screen of the sign-up flow (Figma "Test B / 03 – Start"): what the company card is
  for and the choice between setting up a company and joining a team. It needs no account.

  A signed-in account without a company is told which one it is: a login with an address that had
  no account creates one and comes here, and its owner may have meant another address.
  """
  use FirmowidWeb, :live_view

  import FirmowidWeb.Onboarding.Components.Option
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CardData

  @impl true
  def mount(_params, session, socket) do
    {:ok,
     assign(socket,
       # A page of its own, without the app's padding.
       focused: true,
       no_padding: true,
       page_title: pgettext("registration", "Welcome to Firmowid"),
       card: CardData.from_draft(socket.assigns[:onboarding_draft]),
       stamped: CardData.stamped(socket.assigns[:onboarding_draft]),
       company_path: Navigation.resume_path(socket.assigns[:onboarding_draft]),
       account_email: account_without_company(socket.assigns[:current_user], session)
     )}
  end

  defp account_without_company(nil, _session), do: nil

  defp account_without_company(user, session) do
    case UserAuth.load_member(user, session) do
      # A company it cannot open now (no plan, blocked) is still its company.
      {%{member: nil}, []} -> to_string(user.email)
      _member_or_invalid -> nil
    end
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
      card={@card}
      stamped={@stamped}
      industry={(assigns[:onboarding_draft] && @onboarding_draft.industry) || :services}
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
        <p :if={@account_email} id="start-account" class="text-sm/[1.35] wrap-anywhere text-grey-600">
          {pgettext("registration", "You log in as %{email}. This account has no company yet.",
            email: @account_email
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
