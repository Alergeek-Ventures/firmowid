defmodule Firmowid.Finances.Actions.ListOnboardingInstitutions do
  @moduledoc """
  Lists the GoCardless banks for a visitor of the sign-up flow, who has no organization to ask as.

  The visitor holds a draft, which is why the list is offered; the list itself is the public one
  every picker shows (Polish banks, cached for six hours).
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Finances
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl true
  def run(_input, _opts, _context) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}

    Finances.list_institutions("pl", scope: scope)
  end
end
