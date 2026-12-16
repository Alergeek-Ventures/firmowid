defmodule FirmowidWeb.Onboarding.Utilities.DraftChanges do
  @moduledoc """
  What a step does when the draft it shows changes under it (see `Firmowid.Core.subscribe_onboarding_draft/1`):
  it reads the draft again, by the visitor's token, and hands it to the step. A draft that is gone changes nothing.
  """
  alias Firmowid.Core
  alias Phoenix.LiveView.Socket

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
