defmodule FirmowidWeb.Onboarding.Views.Team do
  @moduledoc """
  The step of a person joining a team (Figma "Zespół – kod"): they write the code of the invitation
  and the card shows the company they would join. A step of `FirmowidWeb.Onboarding.Views.Flow`, so
  the card stays where it is. Someone signed in joins at once and enters the app; anyone else goes
  on to log in (`FirmowidWeb.Onboarding.Views.TeamLogin`), and the code is used up only then.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Onboarding.Components.Field
  import FirmowidWeb.Onboarding.Components.Notice
  import FirmowidWeb.Onboarding.Components.StepPage

  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.TeamInvite

  @impl true
  def mount(params, _session, socket) do
    code = params["kod"] || ""

    {:ok,
     socket
     |> assign(
       focused: true,
       no_padding: true,
       page_title: pgettext("registration", "Join the team"),
       switch_to: nil
     )
     |> assign_code(code)}
  end

  defp assign_code(socket, code) do
    invite = TeamInvite.find(code)

    assign(socket,
      code: code,
      invite: invite,
      card: TeamInvite.card(invite),
      error: if(is_nil(invite) and String.trim(code) != "", do: TeamInvite.invalid_message())
    )
  end

  @impl true
  def handle_event("kod", %{"code" => code}, socket), do: {:noreply, assign_code(socket, code)}

  def handle_event("zamknij", _params, socket), do: {:noreply, assign(socket, error: nil)}

  def handle_event("dolacz", %{"code" => code}, socket) do
    socket = assign_code(socket, code)
    join(socket, socket.assigns.invite, socket.assigns[:current_user])
  end

  defp join(socket, nil, _user), do: {:noreply, assign(socket, :error, TeamInvite.invalid_message())}

  # Not logged in: the invitation is not used up yet.
  defp join(socket, _invite, nil),
    do: {:noreply, push_navigate(socket, to: Navigation.team_login_path(String.trim(socket.assigns.code)))}

  defp join(socket, _invite, user) do
    case TeamInvite.join(String.trim(socket.assigns.code), user) do
      {:ok, organization_id} -> {:noreply, assign(socket, :switch_to, organization_id)}
      {:error, message} -> {:noreply, assign(socket, :error, message)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-team"
      current_user={assigns[:current_user]}
      bars={nil}
      back={Navigation.start_path()}
      back_id="team-back"
      back_patch
      card={@card}
      drawer={not is_nil(@card.name)}
      stamps?={false}
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]">
          {pgettext("registration", "Join the team.")}
        </h1>
        <p class="text-base/[22px] text-grey-700">
          {pgettext(
            "registration",
            "Enter the code from your employer's invitation. You'll find it in the email from Firmowid."
          )}
        </p>
      </div>

      <.form for={%{}} id="team-form" phx-change="kod" phx-submit="dolacz" class="flex flex-col gap-3">
        <.onboarding_field
          id="invite-code"
          name="code"
          label={pgettext("registration", "Invitation code")}
          value={@code}
          placeholder="FRM-7K2Q-91"
          autocomplete="off"
          phx-debounce="400"
        />
        <div role="status" class="not-has-[*]:hidden">
          <.notice :if={@error} id="team-notice" kind={:error} body={@error} dismiss="zamknij" />
          <.notice
            :if={@invite && is_nil(@error)}
            id="team-notice"
            kind={:success}
            title={pgettext("registration", "Invitation to %{company}", company: company_name(@card))}
            body={
              pgettext(
                "registration",
                "You join as %{role}: you'll see your time tracking, leave and business trips.",
                role: String.downcase(Firmowid.Core.UserRole.label(@invite.role))
              )
            }
          />
        </div>
        <.join_button invite={@invite} class="max-lg:hidden" />
      </.form>

      <.form
        :if={@switch_to}
        for={%{}}
        id="switch-form"
        action={~p"/organizacja/przelacz"}
        phx-trigger-action={true}
      >
        <input type="hidden" name="organizacja" value={@switch_to} />
      </.form>

      <:action>
        <.join_button invite={@invite} />
      </:action>
    </.step_page>
    """
  end

  # The invitation names the company in full, the button by its short name (Figma).
  defp company_name(%{name: name, legal_form: nil}), do: name
  defp company_name(%{name: name, legal_form: form}), do: name <> " " <> form

  attr :invite, :any, default: nil
  attr :class, :any, default: nil

  defp join_button(assigns) do
    ~H"""
    <.button
      variant="special"
      type="submit"
      form="team-form"
      disabled={is_nil(@invite)}
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {if @invite,
        do: pgettext("registration", "Join %{company}", company: @invite.organization_name),
        else: pgettext("registration", "Join the team")}
      <.figma_icon :if={@invite} name="chevron_right" class="size-5" />
    </.button>
    """
  end
end
