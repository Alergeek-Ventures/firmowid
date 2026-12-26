defmodule FirmowidWeb.Terms.Views.Amendment do
  @moduledoc """
  The amendment of the legal texts (`Firmowid.Core.Terms`): what changes, the texts
  to read in full and the owner's decision on behalf of their company.

  Until the new version takes effect, the owner may accept it or refuse and go back
  into the app; the inbox leads here too. From that day every member of a company
  whose owner has not accepted it is held here (see `RequireOrganization`'s `:terms`
  hook): the owner can accept it or delete their account, the other members learn
  that access is suspended until the owner accepts. Anyone else is led into the app.

  A page of its own, without the app navigation, like the plan limit page.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.CoreComponents, only: [show_modal: 1]
  import FirmowidWeb.Organization.Components.OnboardingHeader
  import FirmowidWeb.Settings.Components.AccountTab, only: [close_account_modal: 1]
  import FirmowidWeb.Terms.Components.Amendment
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Forbidden.Policy
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Terms.Utilities.Amendment
  alias FirmowidWeb.Terms.Utilities.Navigation

  @impl true
  def mount(_params, _session, socket) do
    %{current_user: user, ash_scope: scope} = socket.assigns
    organization = user.member.organization
    owner? = organization.owner_id == user.id
    suspended? = Core.terms_suspended?(user, organization)
    app_path = UserAuth.signed_in_path_for_user(user, scope.tenant)

    if suspended? or (owner? and free_to_decide?(organization)) do
      {:ok,
       socket
       |> assign(
         page_title: gettext("New terms"),
         # A page of its own, without the app navigation.
         focused: true,
         no_padding: true,
         owner?: owner?,
         suspended?: suspended?,
         organization: organization,
         # Without a decision, an owner who registered under the current version accepted it.
         decision:
           Ash.load!(organization, :terms_decision, scope: scope).terms_decision ||
             if(organization.terms_accepted?, do: :accepted),
         # A suspended company is left by logging out or for another company.
         exit_path: if(not suspended?, do: app_path),
         other_organizations:
           Enum.filter(
             socket.assigns.organizations,
             &(&1.id != organization.id and Core.usable_organization?(user, &1))
           )
       )
       |> assign_account_closure(owner? and suspended?)}
    else
      {:ok, push_navigate(socket, to: app_path)}
    end
  end

  # Refusing would hold a company that did not accept the previous version at once, so its owner
  # is not offered a change of mind after accepting.
  defp free_to_decide?(organization), do: organization.previous_terms_accepted? and not Terms.in_effect?()

  # Only the owner held here may delete their account instead of accepting, never a
  # superuser working as them.
  defp assign_account_closure(%{assigns: %{current_user: user}} = socket, true) do
    if Core.impersonator_id(user),
      do: assign_account_closure(socket, false),
      else: assign(socket, can_close?: true, owned_organizations: Core.list_owned_organizations(user))
  end

  defp assign_account_closure(socket, false), do: assign(socket, can_close?: false, owned_organizations: [])

  @impl true
  def handle_event("delete_account", _params, socket) do
    case Core.destroy_user(socket.assigns.current_user, scope: socket.assigns.ash_scope) do
      :ok ->
        {:noreply, redirect(socket, to: ~p"/")}

      # The sign-in grew stale while the page was open: reloading it shows the way to
      # sign in again (see the User destroy policy).
      {:error, %Policy{}} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Log in again to close your account."))
         |> push_navigate(to: Navigation.amendment_path())}
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        changes: Amendment.changes(assigns.organization),
        date: if(assigns.suspended?, do: Amendment.binding_since(), else: Amendment.effective_date())
      )

    ~H"""
    <div class="mx-auto flex w-full max-w-7xl flex-col gap-4 px-4 pb-8 sm:px-8 lg:px-20 lg:pb-10">
      <.onboarding_header exit_path={@exit_path} />
      <div class="mx-auto w-full max-w-2xl">
        <h1 class="page-title">
          {heading(@owner?, @suspended?, @organization.display_name, @date)}
        </h1>
        <p class="mt-4 role-lead text-grey-700">
          {lead(@owner?, @suspended?, @decision, @organization.display_name, @date)}
        </p>

        <section
          id="terms-amendment"
          class="mt-8 rounded-2xl border border-grey-300 bg-white p-5 sm:p-6"
        >
          <div :for={change <- @changes} class="not-first:mt-5">
            <h2 class="text-xl font-semibold text-grey-900">{change.title}</h2>
            <p class="mt-1.5 text-sm text-grey-700">{change.body}</p>
          </div>
          <.document_links class="mt-4 text-sm" />
          <.decision_form
            :if={@owner?}
            id="terms-decision"
            choices={choices(@suspended?, @decision)}
            class="mt-6"
          />
        </section>

        <p :if={@can_close?} class="mt-6 text-sm text-grey-700">
          {gettext("If you do not agree to the new terms, you can delete your account.")}
          <.button
            id="terms-close-account"
            type="button"
            variant="unstyled"
            phx-click={show_modal("confirm_modal")}
            class="cursor-pointer text-grey-900 underline underline-offset-4 hover:text-black"
          >
            {gettext("Delete account")}
          </.button>
        </p>
        <.close_account_modal
          :if={@can_close?}
          current_user={@current_user}
          owned_organizations={@owned_organizations}
        />

        <%!-- While held here, the way to the user's other companies (see `Organization.Controllers.Switch`). --%>
        <.form
          :if={@suspended? and @other_organizations != []}
          for={%{}}
          id="terms-switch"
          action={~p"/organizacja/przelacz"}
          class="mt-10 flex flex-wrap items-baseline gap-x-3 gap-y-1 text-sm text-grey-700"
        >
          {gettext("Go to another company:")}
          <.button
            :for={organization <- @other_organizations}
            id={"terms-switch-#{organization.id}"}
            type="submit"
            variant="unstyled"
            name="organizacja"
            value={organization.id}
            class="min-w-0 cursor-pointer truncate text-left text-grey-900 underline underline-offset-4 hover:text-black"
          >
            {organization.display_name}
          </.button>
        </.form>
      </div>
    </div>
    """
  end

  # Once the version is in effect only accepting is left; before, the other choice than the last.
  defp choices(true, _decision), do: [:accepted]
  defp choices(false, :accepted), do: [:rejected]
  defp choices(false, :rejected), do: [:accepted]
  defp choices(false, nil), do: [:accepted, :rejected]

  defp heading(true, true, organization, _date),
    do: gettext("Accept the new terms to keep working in %{organization}", organization: organization)

  defp heading(true, false, _organization, date), do: gettext("New terms from %{date}", date: date)

  defp heading(false, true, organization, _date),
    do: gettext("%{organization} is waiting for the new terms to be accepted", organization: organization)

  defp lead(true, true, _decision, _organization, date),
    do:
      gettext(
        "Working in Firmowid has required accepting the terms since %{date}. Once you accept them, you and your team can get right back to work.",
        date: date
      )

  defp lead(true, false, :accepted, organization, date),
    do:
      gettext("You accepted them, so they already apply to %{organization}. You can change your decision until %{date}.",
        organization: organization,
        date: date
      )

  defp lead(true, false, :rejected, _organization, date),
    do: gettext("You did not accept them. From %{date}, working in Firmowid will require accepting them.", date: date)

  defp lead(true, false, nil, organization, date),
    do:
      gettext("Accept them on behalf of %{organization} by %{date} to keep using Firmowid.",
        organization: organization,
        date: date
      )

  defp lead(false, true, _decision, _organization, date),
    do:
      gettext(
        "Working in Firmowid has required accepting the terms since %{date}. You will be back to work once the company's owner accepts them.",
        date: date
      )
end
