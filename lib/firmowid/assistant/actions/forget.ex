defmodule Firmowid.Assistant.Actions.Forget do
  @moduledoc "Deletes the actor's notes and passes over what their conversations said until now."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Assistant.Conversation
  alias Firmowid.Assistant.Note

  require Ash.Query

  @bulk [strategy: [:atomic, :stream], return_errors?: true, stop_on_error?: true]

  @impl true
  def run(input, _opts, context) do
    ids = input.arguments.ids
    opts = [actor: context.actor, tenant: context.tenant, bulk_options: @bulk]

    # The policies narrow both to the actor's own.
    with %{status: :success} <- Note |> Ash.Query.filter(id in ^ids) |> Note.destroy(opts),
         %{status: :success} <-
           Conversation
           |> Ash.Query.filter(not is_nil(noted_until))
           |> Conversation.skip_notes(%{}, opts) do
      :ok
    else
      %{errors: errors} -> {:error, errors}
    end
  end
end
