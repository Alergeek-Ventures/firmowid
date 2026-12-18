defmodule FirmowidWeb.Infrastructure.Hooks.AccountMenu do
  @moduledoc """
  Saves the switches of the sidebar's account menu (`FirmowidWeb.Infrastructure.Layouts.account_menu/1`)
  in every LiveView, since the menu sits in the app layout: the company's payment reminders and
  the user's guidance emails. Each click saves at once and puts the saved value into
  `current_org` or `current_user`, so the open menu shows it.
  """

  import Phoenix.Component, only: [assign: 3]

  alias Firmowid.Core
  alias Phoenix.LiveView

  @doc false
  def on_mount(:default, _params, _session, socket),
    do: {:cont, LiveView.attach_hook(socket, __MODULE__, :handle_event, &handle_event/3)}

  defp handle_event("set_payment_reminders", %{"enabled" => enabled}, socket) when enabled in ["true", "false"] do
    %{current_org: org, ash_scope: scope} = socket.assigns
    saved = Core.set_organization_payment_reminders!(org, enabled == "true", scope: scope)

    {:halt,
     assign(socket, :current_org, %{
       org
       | payment_reminders_enabled: saved.payment_reminders_enabled
     })}
  end

  defp handle_event("set_guidance_emails", %{"enabled" => enabled}, socket) when enabled in ["true", "false"] do
    %{current_user: user, ash_scope: scope} = socket.assigns
    saved = Core.set_user_guidance_emails!(user, enabled == "true", scope: scope)

    {:halt,
     assign(socket, :current_user, %{
       user
       | guidance_emails_enabled: saved.guidance_emails_enabled
     })}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}
end
