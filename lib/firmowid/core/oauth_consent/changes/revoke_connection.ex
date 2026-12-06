defmodule Firmowid.Core.OauthConsent.Changes.RevokeConnection do
  @moduledoc """
  Revokes the access behind a consent inside its disconnect action: the person's
  live refresh tokens and unexchanged authorization codes for the client in the
  consent's company, the access tokens already stored for that client and
  company, and then the consent row itself.

  The action's policy allows only the consent's own user. Everything runs in the
  action's transaction: a failure leaves the connection as it was. It takes the
  user-row lock the token exchange takes, so an exchange in flight either commits
  before the revocation reads the grant tables or waits and runs after it. The stored
  access tokens are revoked for the consent's user, never for the caller. The
  authentication context reaches the grant resources, and each of them is
  filtered by the consent's company rather than the caller's tenant, because the
  connection may belong to another of the person's companies than the one the
  settings page is open in.
  """

  use Ash.Resource.Change

  alias Ash.Resource.Change.Context
  alias Firmowid.Core
  alias Firmowid.Core.OauthAuthorizationCode
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.OauthRefreshToken
  alias Firmowid.Core.Token
  alias Firmowid.Core.User

  require Ash.Query

  @internal_context %{private: %{ash_authentication?: true}}

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case revoke(changeset.data) do
        :ok -> changeset
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp revoke(%OauthConsent{} = consent) do
    lock_user(consent)

    with :ok <- revoke_refresh_tokens(consent),
         :ok <- destroy_codes(consent) do
      revoke_access_tokens(consent)
    end
  end

  # The token exchange, the code and consent issuance and the account changes that
  # revoke grants all hold this row lock (see `FirmowidMcp.Utilities.RefreshTokenTransaction`
  # and `RequireActiveOauthUser`). Without it, an exchange that committed after the
  # revocation's first statement snapshot could leave a refresh token the revocation
  # never saw.
  defp lock_user(%OauthConsent{user_id: user_id}) do
    Core.get_user!(user_id,
      actor: %User{id: user_id, member: nil},
      query: User |> Ash.Query.select([:id]) |> Ash.Query.lock(:for_update)
    )
  end

  defp revoke_refresh_tokens(%OauthConsent{} = consent) do
    OauthRefreshToken
    |> grants(consent)
    |> Ash.Query.filter(is_nil(revoked_at))
    |> OauthRefreshToken.revoke(%{},
      context: @internal_context,
      bulk_options: [return_errors?: true, strategy: [:atomic]]
    )
    |> result()
  end

  defp destroy_codes(%OauthConsent{} = consent) do
    OauthAuthorizationCode
    |> grants(consent)
    |> Ash.bulk_destroy(:destroy, %{},
      context: @internal_context,
      return_errors?: true,
      strategy: [:atomic]
    )
    |> result()
  end

  # The access token is a stateless JWT; the stored row is the only thing that can
  # take it away (see `FirmowidMcp.Utilities.AccessToken`). Each row carries the
  # claims the disconnect needs: the client identifier as the token exchange
  # presented it and the company baked into it.
  defp revoke_access_tokens(%OauthConsent{} = consent) do
    case OauthClient.get(consent.client_id,
           context: @internal_context,
           not_found_error?: false
         ) do
      # The metadata document of a Client ID Metadata Document client stopped being
      # used long ago and its row was removed. Only the consent row knows which app
      # these access tokens belong to, and it has no way to name them; the refresh
      # tokens and the code are already revoked, so the app cannot get a new one.
      {:ok, nil} ->
        :ok

      {:ok, %OauthClient{} = client} ->
        Token
        |> Ash.Query.filter(purpose == "oauth_access")
        |> Ash.Query.filter(extra_data["client_id"] in ^client_identifiers(client))
        |> with_tenant_claim(consent.organization_id)
        |> Ash.bulk_update(
          :revoke_all_stored_for_subject,
          %{subject: subject(consent)},
          context: @internal_context,
          return_errors?: true,
          strategy: [:atomic]
        )
        |> result()
    end
  end

  # Both grant tables hold the client row's id.
  defp grants(resource, %OauthConsent{} = consent) do
    resource
    |> Ash.Query.filter(user_id == ^consent.user_id and client_id == ^consent.client_id)
    |> with_organization(consent.organization_id)
  end

  defp with_organization(query, nil), do: Ash.Query.filter(query, is_nil(organization_id))

  defp with_organization(query, organization_id), do: Ash.Query.filter(query, organization_id == ^organization_id)

  # The organization is baked into the access token as its `tenant` claim, and the
  # stored row has no organization column of its own.
  defp with_tenant_claim(query, nil), do: Ash.Query.filter(query, is_nil(extra_data["tenant"]))

  defp with_tenant_claim(query, organization_id),
    do: Ash.Query.filter(query, extra_data["tenant"] == ^to_string(organization_id))

  # The stored access tokens belong to the person who granted the consent. Building
  # the subject from the consent's user id needs no load: `user_to_subject/1` only
  # reads the user's subject name and primary key.
  defp subject(%OauthConsent{user_id: user_id}), do: AshAuthentication.user_to_subject(%User{id: user_id})

  # The identifiers the token exchange may present for this client: the metadata
  # document URL for a Client ID Metadata Document client, the row's id for a
  # registered one, and its row id also resolves a metadata client that presents
  # it. A token names the app by whichever of them it presented.
  defp client_identifiers(%OauthClient{cimd_url: cimd_url, id: id}) do
    Enum.reject([id, cimd_url], &is_nil/1)
  end

  defp result(%Ash.BulkResult{status: :success}), do: :ok
  defp result(%Ash.BulkResult{errors: errors}), do: {:error, Ash.Error.to_error_class(errors)}
end
