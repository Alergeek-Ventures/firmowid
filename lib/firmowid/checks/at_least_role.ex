defmodule Firmowid.Checks.AtLeastRole do
  @moduledoc """
  Policy check that returns true when the actor is a `User` whose organization
  member has a role at least as privileged as the specified minimum role.

  ## Role Hierarchy (lowest to highest)

      :employee < :invoicing < :accountant < :admin

  The ranks come from `Firmowid.Core.UserRole.rank/1`, which ranks
  `:sales_invoicing` as `:employee`: that role passes only `role: :employee`
  policies and gets the rest of its access from explicit `ActorRole` policies.

  ## Options

  - `role` — the minimum required role (required)

  ## Usage

      policy action_type(:read) do
        authorize_if {AtLeastRole, role: :invoicing}
      end

      policy action_type([:create, :update]) do
        authorize_if {AtLeastRole, role: :accountant}
      end
  """
  use Ash.Policy.SimpleCheck

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Core.UserRole

  @impl true
  def describe(opts) do
    role = Keyword.get(opts, :role)
    "actor is a User with role >= #{inspect(role)}"
  end

  @impl true
  def match?(actor, context, opts) do
    case ActorRole.role(actor, context) do
      nil -> {:ok, false}
      role -> {:ok, UserRole.at_least?(role, Keyword.fetch!(opts, :role))}
    end
  end
end
