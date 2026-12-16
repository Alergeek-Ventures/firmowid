defmodule Firmowid.Core.User.Actions.EmailRegistered do
  @moduledoc """
  Answers whether an account exists for an e-mail address, and nothing else: the sign-up flow warns
  a visitor that the address has an account. The question is asked as the `:account_lookup` system
  actor, whose policies let it run only this action and the read of the address it names
  (`:with_email`), so no account data leaves the resource: the read selects only the id.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core

  @impl true
  def run(input, _opts, context) do
    users =
      Core.list_users_with_email!(input.arguments.email,
        actor: context.actor,
        query: [select: [:id], limit: 1]
      )

    {:ok, users != []}
  end
end
