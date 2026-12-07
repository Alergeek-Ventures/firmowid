defmodule Firmowid.Core.Changes.RequireOauthConsent do
  @moduledoc """
  Requires the consent an authorization code is issued for to still be granted.

  The OAuth server reads the consent and then issues the code in a separate
  transaction, so an ending that commits between the two would leave a code the
  client can still exchange for a new refresh chain while the consent is gone. This
  check runs as a `before_action` after `RequireActiveOauthUser` took the user-row
  lock, inside the issuing action's transaction. Every ending of a person's
  connections takes the same lock (see `Firmowid.Core.OauthConsent.Disconnection`):
  it either committed before this read, so the consent is gone, or it waits for the
  lock and then deletes the code this action inserts. Deleting the company removes
  the code with the company's row. The OAuth server raises on the refused code, so
  the request losing that race fails.
  """

  use Ash.Resource.Change

  alias Ash.Error.Query.NotFound
  alias Firmowid.Core.OauthConsent

  require Ash.Query

  @internal_context %{private: %{ash_authentication?: true}}

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) ::
          Ash.Changeset.t()
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      user_id = Ash.Changeset.get_attribute(changeset, :user_id)
      client_id = Ash.Changeset.get_attribute(changeset, :client_id)
      scope = Ash.Changeset.get_attribute(changeset, :scope)

      organization_id =
        Ash.Changeset.get_attribute(changeset, :organization_id) || changeset.tenant

      if covered?(user_id, client_id, scope, organization_id) do
        changeset
      else
        Ash.Changeset.add_error(
          changeset,
          NotFound.exception(
            resource: OauthConsent,
            primary_key: %{user_id: user_id, client_id: client_id}
          )
        )
      end
    end)
  end

  # `Authorize.consented?/5` cannot be reused: it reads the consent by user and client
  # only and relies on the tenant, so without one it reads every organization's consent
  # and returns an error when there are several. The consent a code belongs to is the
  # one in the code's organization, or the one without an organization for a code
  # issued before it was chosen on the consent screen (see `RequireGrantTenant`).
  defp covered?(user_id, client_id, scope, organization_id) do
    OauthConsent
    |> Ash.Query.filter(user_id == ^user_id and client_id == ^client_id)
    |> filter_by_organization(organization_id)
    |> Ash.read_one(context: @internal_context)
    |> case do
      {:ok, %OauthConsent{scope: stored}} -> covers?(stored, scope)
      _missing -> false
    end
  end

  defp filter_by_organization(query, nil), do: Ash.Query.filter(query, is_nil(organization_id))

  defp filter_by_organization(query, organization_id), do: Ash.Query.filter(query, organization_id == ^organization_id)

  # The same scope coverage the library applies before rendering the consent screen
  # (`Authorize.scope_covers?/2`, private there).
  defp covers?(stored, requested) do
    MapSet.subset?(scopes(requested), scopes(stored))
  end

  defp scopes(scope), do: scope |> String.split(" ", trim: true) |> MapSet.new()
end
