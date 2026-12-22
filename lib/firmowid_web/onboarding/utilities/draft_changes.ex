defmodule FirmowidWeb.Onboarding.Utilities.DraftChanges do
  @moduledoc """
  What a step does when the draft it shows changes under it (see `Firmowid.Core.subscribe_onboarding_draft/1`):
  it reads the draft again, by the visitor's token, and hands it to the step. A draft that is gone changes nothing.
  """
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1]

  alias Firmowid.Core
  alias Phoenix.LiveView.Socket

  @doc "Subscribes the connected view of `socket` to the changes of `draft`, once for all its steps."
  @spec subscribe(Socket.t(), struct()) :: Socket.t()
  def subscribe(socket, draft) do
    if connected?(socket) and not Map.get(socket.assigns, :subscribed?, false) do
      Core.subscribe_onboarding_draft(draft.id)
      assign(socket, :subscribed?, true)
    else
      socket
    end
  end

  @doc "Reads the draft of `socket` again and gives it to `fun`, which returns the socket."
  @spec reload(Socket.t(), (Socket.t(), struct() ->
                              Socket.t())) ::
          {:noreply, Socket.t()}
  def reload(socket, fun) do
    case Core.get_onboarding_draft(socket.assigns.onboarding_draft_token) do
      {:ok, %{} = draft} -> {:noreply, fun.(socket, draft)}
      _gone -> {:noreply, socket}
    end
  end
end
