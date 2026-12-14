defmodule FirmowidWeb.Auth.Views.ExpiredSubscription do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Infrastructure.UserAuth

  @contact_email "contact@alergeek.ventures"

  # Shown after the owner of an organization without a billing plan signs in; the
  # account gets no session, so the sign-in callback passes the organization name.
  @impl true
  def mount(params, _session, socket) do
    case socket.assigns[:current_user] do
      nil ->
        organization_name = params["organizacja"]

        {:ok,
         socket
         |> assign(:page_title, gettext("Subscription expired"))
         |> assign(:no_padding, true)
         |> assign(:organization_name, organization_name)
         |> assign(:contact_email, @contact_email)
         |> assign(:contact_mailto, contact_mailto(organization_name))}

      user ->
        {:ok, redirect(socket, to: UserAuth.signed_in_path_for_user(user))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- The benefits of a new account do not fit an expired subscription, so the black
    panel keeps the drawing alone. --%>
    <.auth_page title={gettext("Subscription expired")} panel={:plain}>
      <div class="flex items-start gap-3 rounded border border-grey-700/10 bg-white px-4 py-3 text-sm/[19px] text-grey-900 shadow-[0_1px_6px_0_rgba(0,0,0,0.02)]">
        <Lucideicons.circle_alert class="mt-0.5 size-4 shrink-0" aria-hidden="true" />
        <div class="flex min-w-0 flex-1 flex-col gap-1">
          <p :if={@organization_name} class="font-medium">{@organization_name}</p>
          <p>
            {gettext(
              "Access to the organization has been temporarily blocked because the subscription has expired. Write to us to renew access."
            )}
          </p>
        </div>
      </div>

      <div class="flex flex-col gap-3">
        <.link kind="button" mailto={@contact_mailto} variant="special" class="w-full">
          {gettext("Contact us about the subscription")}
        </.link>

        <p class="text-sm/normal text-grey-600">
          {gettext("If the button does not work, write to:")}
          <.link
            kind="unstyled"
            mailto={@contact_email}
            class="font-semibold wrap-break-word text-black underline"
          >
            {@contact_email}
          </.link>
        </p>
      </div>
    </.auth_page>
    """
  end

  defp contact_mailto(nil), do: "#{@contact_email}?subject=#{encode_subject(gettext("Subscription expired"))}"

  defp contact_mailto(org_name) do
    subject = gettext("Subscription expired - %{organization}", organization: org_name)
    "#{@contact_email}?subject=#{encode_subject(subject)}"
  end

  # The organization name comes from the sign-in link, so it is encoded: it must not add
  # headers such as `&cc=` to the message, and the client shows the subject as written
  # (in mailto a plus stays a plus, hence the space's own escape).
  defp encode_subject(subject) do
    subject
    |> URI.encode_www_form()
    |> String.replace("+", "%20")
  end
end
