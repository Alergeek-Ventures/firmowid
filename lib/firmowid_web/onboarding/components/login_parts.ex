defmodule FirmowidWeb.Onboarding.Components.LoginParts do
  @moduledoc """
  The parts the sign-up flow's login screens share (Figma "Wejdź do Firmowida"): the sentence
  about the terms, the bordered ways to log in and the way to another address.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.Rendered

  @doc "The sentence that creating an account (or logging in) accepts the terms; its links open in a new tab."
  @spec terms(map()) :: Rendered.t()
  attr :kind, :atom, default: :account, values: [:account, :log_in]

  def terms(assigns) do
    parts =
      assigns.kind
      |> terms_sentence()
      |> String.split(~r/__TERMS__|__PRIVACY__/, include_captures: true)

    assigns = assign(assigns, :parts, parts)

    ~H"""
    <p class="text-sm/5 text-grey-600"><.terms_part :for={part <- @parts} part={part} /></p>
    """
  end

  defp terms_sentence(:account) do
    pgettext(
      "registration",
      "By creating an account, you accept the %{terms} and confirm that you have read the %{privacy}.",
      terms: "__TERMS__",
      privacy: "__PRIVACY__"
    )
  end

  defp terms_sentence(:log_in) do
    pgettext(
      "registration",
      "By logging in, you accept the %{terms} and confirm that you have read the %{privacy}.",
      terms: "__TERMS__",
      privacy: "__PRIVACY__"
    )
  end

  attr :part, :string, required: true

  defp terms_part(%{part: "__TERMS__"} = assigns) do
    ~H|<.doc_link href={~p"/regulamin"}>{pgettext("registration", "Terms")}</.doc_link>|
  end

  defp terms_part(%{part: "__PRIVACY__"} = assigns) do
    ~H|<.doc_link href={~p"/polityka-prywatnosci"}>{pgettext("registration", "Privacy Policy")}</.doc_link>|
  end

  defp terms_part(assigns), do: ~H"{@part}"

  attr :href, :string, required: true
  slot :inner_block, required: true

  defp doc_link(assigns) do
    ~H|<.link
  kind="unstyled"
  redirect={@href}
  target="_blank"
  class="font-medium text-grey-900 hover:underline"
>{render_slot(@inner_block)}</.link>|
  end

  @doc "A way to log in: a bordered button across the form column, 48px on a phone."
  @spec choice(map()) :: Rendered.t()
  attr :id, :string, default: nil
  attr :type, :string, default: "button"
  attr :disabled, :boolean, default: false
  attr :muted, :boolean, default: false, doc: "grey, as a way that is only a fallback"
  attr :rest, :global, include: ~w(phx-click)
  slot :inner_block, required: true

  def choice(assigns) do
    ~H"""
    <.button
      id={@id}
      variant="unstyled"
      type={@type}
      disabled={@disabled}
      class={[
        "flex h-9 w-full cursor-pointer items-center justify-center gap-1.5 rounded-sm border border-grey-200 px-2.5 py-1.5 text-base/none font-medium transition-colors duration-100 ease-out hover:bg-grey-200 disabled:cursor-default disabled:text-grey-500 disabled:hover:bg-transparent max-md:h-12",
        if(@muted, do: "text-grey-500", else: "text-grey-900")
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.button>
    """
  end

  @doc "The Google logo, in its own colours."
  @spec google_icon(map()) :: Rendered.t()
  def google_icon(assigns) do
    ~H"""
    <svg class="size-5" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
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

  @doc "\"Not this address? Change e-mail\": the way to write another one."
  @spec change_email(map()) :: Rendered.t()
  attr :navigate, :string, required: true

  def change_email(assigns) do
    ~H"""
    <p class="flex items-center gap-1 text-sm/5 text-grey-600">
      {pgettext("registration", "Not this address?")}
      <.link
        id="change-email"
        kind="text"
        size="small"
        patch={@navigate}
        class="max-md:min-h-12"
      >
        {pgettext("registration", "Change e-mail")}
      </.link>
    </p>
    """
  end
end
