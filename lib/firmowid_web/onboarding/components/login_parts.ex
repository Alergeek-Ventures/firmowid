defmodule FirmowidWeb.Onboarding.Components.LoginParts do
  @moduledoc """
  The parts the sign-up flow's account screens share (Figma "01a – E-mail"): the sentence about the
  terms and the way to another address.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.Rendered

  @doc "The sentence that creating an account accepts the terms; its links open in a new tab."
  @spec terms(map()) :: Rendered.t()
  def terms(assigns) do
    parts = String.split(terms_sentence(), ~r/__TERMS__|__PRIVACY__/, include_captures: true)

    assigns = assign(assigns, :parts, parts)

    ~H"""
    <p class="text-sm/5 text-grey-600"><.terms_part :for={part <- @parts} part={part} /></p>
    """
  end

  defp terms_sentence do
    pgettext(
      "registration",
      "By creating an account, you accept the %{terms} and confirm that you have read the %{privacy}.",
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
