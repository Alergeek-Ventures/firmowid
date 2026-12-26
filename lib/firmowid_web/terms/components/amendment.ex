defmodule FirmowidWeb.Terms.Components.Amendment do
  @moduledoc """
  The parts of an amendment of the legal texts shared by the inbox and the
  amendment's page: the links to read the texts in full and the owner's decision.
  The decision is a plain form post, not a LiveView event, so its record gets the
  browser's address (see `FirmowidWeb.Terms.Controllers.Decision`).
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core.Terms
  alias FirmowidWeb.Terms.Utilities.Navigation
  alias Phoenix.LiveView.Rendered

  @doc "The links to the texts the amendment changes, each opening in a new tab."
  @spec document_links(map()) :: Rendered.t()
  attr :class, :any, default: nil

  def document_links(assigns) do
    ~H"""
    <ul class={["flex flex-wrap gap-x-4 gap-y-1", @class]}>
      <li :for={{title, path} <- Navigation.documents()}>
        <.link
          kind="unstyled"
          redirect={path}
          target="_blank"
          class="font-medium text-grey-900 underline underline-offset-4 hover:text-black"
        >
          {title}
        </.link>
      </li>
    </ul>
    """
  end

  @doc """
  The owner's decision: accepting, and refusing while the version is not in effect
  yet. Each choice the owner can still make is a button. The form names the version whose
  changes are shown beside it, so a page left open cannot decide on a later one.
  """
  @spec decision_form(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :choices, :list, default: [:accepted, :rejected], doc: "the decisions offered"
  attr :class, :any, default: nil
  attr :button_class, :any, default: nil

  def decision_form(assigns) do
    ~H"""
    <.form
      for={%{}}
      id={@id}
      action={Navigation.decision_path()}
      method="post"
      class={["flex flex-wrap items-center gap-2", @class]}
    >
      <input type="hidden" name="wersja" value={Terms.version()} />
      <.button
        :if={:accepted in @choices}
        id={"#{@id}-accept"}
        type="submit"
        size="small"
        variant="special"
        name="decyzja"
        value={Navigation.decision_param(:accepted)}
        class={@button_class}
      >
        {pgettext("terms decision", "Accept")}
      </.button>
      <.button
        :if={:rejected in @choices}
        id={"#{@id}-reject"}
        type="submit"
        size="small"
        variant="outline"
        name="decyzja"
        value={Navigation.decision_param(:rejected)}
        class={@button_class}
      >
        {pgettext("terms decision", "Do not accept")}
      </.button>
    </.form>
    """
  end
end
