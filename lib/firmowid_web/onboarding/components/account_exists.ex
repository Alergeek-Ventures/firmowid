defmodule FirmowidWeb.Onboarding.Components.AccountExists do
  @moduledoc """
  The message under an e-mail field whose address already has an account (a proposal, not in
  Figma): its link sends the visitor to log in, where another company is added (`click` when the
  caller stays in the flow, otherwise the ordinary login). It is a notice of the error kind that
  opens in place (`Reveal`).
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import FirmowidWeb.Onboarding.Components.Notice
  import FirmowidWeb.Onboarding.Components.Reveal
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.Rendered

  @doc "Renders the message in a live region that is always on the page; `show` opens it."
  @spec account_exists(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :show, :boolean, required: true
  attr :animate, :boolean, default: true

  attr :click, :string,
    default: nil,
    doc: "when set, the link sends this event instead of navigating"

  def account_exists(assigns) do
    parts =
      "registration"
      |> pgettext("%{log_in} to add another company.", log_in: "__LOG_IN__")
      |> String.split(~r/__LOG_IN__/, include_captures: true)

    assigns = assign(assigns, :parts, parts)

    ~H"""
    <div id={@id} role="alert">
      <.reveal :if={@show} id={"reveal-#{@id}"} animate={@animate}>
        <.notice
          id={"#{@id}-notice"}
          kind={:error}
          title={pgettext("registration", "You already have an account created for this address.")}
          body={body(assigns)}
        />
      </.reveal>
    </div>
    """
  end

  # Written without a gap between the pieces: the link stands right against the text that follows.
  defp body(assigns) do
    ~H"""
    <span :for={part <- @parts} phx-no-format><.link :if={part == "__LOG_IN__" && @click} kind="unstyled" phx-click={@click} class="font-medium underline underline-offset-2 hover:no-underline">{pgettext("registration", "Log in")}</.link><.link :if={part == "__LOG_IN__" && is_nil(@click)} kind="unstyled" redirect={~p"/zaloguj"} class="font-medium underline underline-offset-2 hover:no-underline">{pgettext("registration", "Log in")}</.link><%= if part != "__LOG_IN__" do %>{part}<% end %></span>
    """
  end
end
