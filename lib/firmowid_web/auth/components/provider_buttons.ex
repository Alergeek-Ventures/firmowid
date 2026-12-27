defmodule FirmowidWeb.Auth.Components.ProviderButtons do
  @moduledoc """
  The buttons that sign in, or up, with an account of another service (see
  `Firmowid.Core.IdentityProvider`): Google's own across the form, and the others offered in this
  environment in one row under it.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  alias Firmowid.Core.IdentityProvider
  alias FirmowidWeb.Auth.Utilities.Navigation
  alias Phoenix.LiveView.Rendered

  @doc "Renders the button of every offered provider."
  @spec provider_buttons(map()) :: Rendered.t()
  attr :label, :string, required: true, doc: "the text of Google's button"

  attr :page, :atom,
    values: [:registration, :login, :onboarding],
    required: true,
    doc: "the page the buttons are on, sent with the attempt so each is counted apart"

  def provider_buttons(assigns) do
    assigns = assign(assigns, :others, IdentityProvider.enabled() -- [:google])

    ~H"""
    <div class="flex flex-col gap-3">
      <.provider_form provider={:google} page={@page}>
        <.button variant="outline" class="w-full gap-1.5 bg-white text-base/none font-medium">
          <.provider_icon provider={:google} />
          {@label}
        </.button>
      </.provider_form>
      <div :if={@others != []} class="grid auto-cols-fr grid-flow-col gap-3">
        <.provider_form :for={provider <- @others} provider={provider} page={@page}>
          <.button
            variant="outline"
            class="w-full gap-1.5 bg-white px-2 text-sm/none font-medium"
            aria-label={
              gettext("Continue with %{provider}", provider: IdentityProvider.name(provider))
            }
          >
            <.provider_icon provider={provider} />
            <%!-- Three names do not fit side by side on a phone; the label above still says them. --%>
            <span class="max-sm:hidden">{IdentityProvider.name(provider)}</span>
          </.button>
        </.provider_form>
      </div>
    </div>
    """
  end

  attr :provider, :atom, required: true
  attr :page, :atom, required: true
  slot :inner_block, required: true

  defp provider_form(assigns) do
    ~H"""
    <.form
      for={%{}}
      id={"sign-in-with-#{@provider}"}
      action={Navigation.provider_auth_path(@provider, @page)}
      method="post"
    >
      {render_slot(@inner_block)}
    </.form>
    """
  end

  @doc "Renders the provider's mark."
  @spec provider_icon(map()) :: Rendered.t()
  attr :provider, :atom, required: true

  def provider_icon(%{provider: :google} = assigns) do
    ~H"""
    <svg
      class="size-5 shrink-0"
      viewBox="0 0 24 24"
      xmlns="http://www.w3.org/2000/svg"
      aria-hidden="true"
    >
      <path
        d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z"
        fill="#4285F4"
      />
      <path
        d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"
        fill="#34A853"
      />
      <path
        d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"
        fill="#FBBC05"
      />
      <path
        d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"
        fill="#EA4335"
      />
    </svg>
    """
  end

  def provider_icon(%{provider: :facebook} = assigns) do
    ~H"""
    <svg
      class="size-5 shrink-0"
      viewBox="0 0 24 24"
      xmlns="http://www.w3.org/2000/svg"
      aria-hidden="true"
    >
      <path
        d="M24 12.073C24 5.405 18.627 0 12 0S0 5.405 0 12.073C0 18.1 4.388 23.094 10.125 24v-8.437H7.078v-3.49h3.047V9.413c0-3.026 1.792-4.697 4.533-4.697 1.312 0 2.686.236 2.686.236v2.971H15.83c-1.491 0-1.956.93-1.956 1.886v2.264h3.328l-.532 3.49h-2.796V24C19.612 23.094 24 18.1 24 12.073z"
        fill="#1877F2"
      />
    </svg>
    """
  end

  def provider_icon(%{provider: :microsoft} = assigns) do
    ~H"""
    <svg
      class="size-5 shrink-0"
      viewBox="0 0 24 24"
      xmlns="http://www.w3.org/2000/svg"
      aria-hidden="true"
    >
      <path d="M2 2h9.5v9.5H2z" fill="#F25022" />
      <path d="M12.5 2H22v9.5h-9.5z" fill="#7FBA00" />
      <path d="M2 12.5h9.5V22H2z" fill="#00A4EF" />
      <path d="M12.5 12.5H22V22h-9.5z" fill="#FFB900" />
    </svg>
    """
  end

  def provider_icon(%{provider: :apple} = assigns) do
    ~H"""
    <svg
      class="size-5 shrink-0"
      viewBox="0 0 24 24"
      xmlns="http://www.w3.org/2000/svg"
      aria-hidden="true"
    >
      <path
        d="M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701"
        fill="currentColor"
      />
    </svg>
    """
  end
end
