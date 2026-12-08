defmodule Firmowid.Core.OauthConsent.Disconnection do
  @moduledoc """
  Ends OAuth connections: the one transition through which every connection ends
  (see `Firmowid.Core.OauthConsent` for the lifecycle and `Firmowid.Core` for the
  lock order).

  A scope names the connections to end:

    * `{:connection, consent}`: one app in one company, which its person disconnects;
    * `{:departure, user_id, organization_id}`: the person's connections in a company
      they left, with those made before a company was chosen on the consent screen;
    * `{:person, user_id}`: all of a person's connections, when their password changes
      or their account is deleted;
    * `{:organization, organization_id}`: every connection in a deleted company.

  Inside the caller's transaction it locks the connections, then the person, and
  only then revokes the refresh tokens, deletes the codes, revokes the registered
  access tokens and deletes the consents. Grants are matched by the scope rather
  than consent by consent, so a grant whose consent is already gone is revoked too.
  A rotated refresh token is revoked as well, so presenting it again answers that it
  was revoked rather than that it was reused.

  Everything runs with the authentication context: the caller has authorized the
  ending, and each query is limited to the scope.
  """

  alias Firmowid.Core
  alias Firmowid.Core.OauthAuthorizationCode
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.OauthRefreshToken
  alias Firmowid.Core.Token
  alias Firmowid.Core.User

  require Ash.Query

  @internal_context %{private: %{ash_authentication?: true}}

  @type scope ::
          {:connection, OauthConsent.t()}
          | {:departure, Ecto.UUID.t(), Ecto.UUID.t()}
          | {:person, Ecto.UUID.t()}
          | {:organization, Ecto.UUID.t()}

  @doc "Ends the connections in the scope, deleting their consents."
  @spec disconnect(scope()) :: :ok | {:error, term()}
  def disconnect(scope) do
    with :ok <- revoke_grants(scope) do
      OauthConsent
      |> in_scope(scope)
      |> OauthConsent.destroy(context: @internal_context, bulk_options: bulk_options())
      |> result()
    end
  end

  @doc """
  Locks by id, in one statement, every connection deleting an account ends: the
  person's and all those in the companies they own, which the companies' deletions
  end later in the same transaction. Ending them company by company would lock
  another person's connections in an order other than theirs.
  """
  @spec lock_account(Ecto.UUID.t(), [Ecto.UUID.t()]) :: :ok | {:error, term()}
  def lock_account(user_id, organization_ids) do
    with {:ok, _consents} <-
           OauthConsent
           |> Ash.Query.filter(user_id == ^user_id or organization_id in ^organization_ids)
           |> Ash.Query.select([:id])
           |> Ash.Query.sort(id: :asc)
           |> Ash.Query.lock(:for_update)
           |> Ash.read(context: @internal_context),
         do: :ok
  end

  @doc """
  Ends the connections in the scope but leaves their consents to the caller: the
  `:disconnect` action deletes its own.
  """
  @spec revoke_grants(scope()) :: :ok | {:error, term()}
  def revoke_grants(scope) do
    with {:ok, consents} <- lock(scope),
         :ok <- revoke_refresh_tokens(scope),
         :ok <- destroy_codes(scope) do
      revoke_access_tokens(scope, consents)
    end
  end

  # The connections first, in id order so that two endings sharing some of them
  # queue on the first one, then the person. An approval holds its connection
  # before it locks the person (`Authorize.grant_consent!/5`), so an ending that
  # held the person first could wait for that connection while the approval waits
  # for the person. Organization deletion takes no person: the organization row's
  # lock and its cascade remove a code, refresh token or consent saved after these
  # statements. The registered access tokens have no column naming the company, so
  # one saved after them stays registered (see `Firmowid.Core.OauthConsent`).
  defp lock(scope) do
    with {:ok, consents} <-
           OauthConsent
           |> in_scope(scope)
           |> Ash.Query.sort(id: :asc)
           |> Ash.Query.lock(:for_update)
           |> Ash.read(context: @internal_context) do
      lock_person(person(scope))
      {:ok, consents}
    end
  end

  defp lock_person(nil), do: :ok

  defp lock_person(user_id) do
    Core.get_user!(user_id,
      actor: %User{id: user_id, member: nil},
      query: User |> Ash.Query.select([:id]) |> Ash.Query.lock(:for_update)
    )
  end

  defp revoke_refresh_tokens(scope) do
    OauthRefreshToken
    |> in_scope(scope)
    |> Ash.Query.filter(is_nil(revoked_at))
    |> OauthRefreshToken.revoke(%{}, context: @internal_context, bulk_options: bulk_options())
    |> result()
  end

  defp destroy_codes(scope) do
    OauthAuthorizationCode
    |> in_scope(scope)
    |> OauthAuthorizationCode.destroy(context: @internal_context, bulk_options: bulk_options())
    |> result()
  end

  # The access token is a stateless JWT; its stored registration is the only thing
  # that can take it away (see `FirmowidMcp.Utilities.AccessToken`). The registration
  # has no columns of its own for the connection: it carries the client identifier
  # the token exchange presented and the company baked into the token as claims.
  defp revoke_access_tokens({:connection, consent} = scope, _consents) do
    case OauthClient.get(consent.client_id, context: @internal_context, not_found_error?: false) do
      # The metadata document of a Client ID Metadata Document client stopped being
      # used long ago and its row was removed. Only the consent knew which app these
      # access tokens belong to, and it has no way to name them; the refresh tokens
      # and the codes are revoked, so the app cannot get a new one.
      {:ok, nil} ->
        :ok

      {:ok, %OauthClient{} = client} ->
        Token
        |> Ash.Query.filter(extra_data["client_id"] in ^client_identifiers(client))
        |> revoke_access_tokens_of(consent.user_id, scope)
    end
  end

  defp revoke_access_tokens({:organization, _organization_id} = scope, consents) do
    consents
    |> Enum.map(& &1.user_id)
    |> Enum.uniq()
    |> Enum.reduce_while(:ok, fn user_id, :ok ->
      case revoke_access_tokens_of(Token, user_id, scope) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp revoke_access_tokens(scope, _consents), do: revoke_access_tokens_of(Token, person(scope), scope)

  defp revoke_access_tokens_of(query, user_id, scope) do
    query
    |> Ash.Query.filter(purpose == "oauth_access")
    |> with_tenant_claim(scope)
    |> Token.revoke_all_stored_for_subject(
      # Building the subject needs no load: `user_to_subject/1` only reads the
      # subject name and the primary key.
      %{subject: AshAuthentication.user_to_subject(%User{id: user_id})},
      context: @internal_context,
      bulk_options: bulk_options()
    )
    |> result()
  end

  # The identifiers the token exchange may present for this client: the metadata
  # document URL for a Client ID Metadata Document client, the row's id for a
  # registered one, and its row id also resolves a metadata client that presents
  # it. A token names the app by whichever of them it presented.
  defp client_identifiers(%OauthClient{cimd_url: cimd_url, id: id}), do: Enum.reject([id, cimd_url], &is_nil/1)

  # Consents, codes and refresh tokens all name the person, the client row and the
  # company; those made before the company was chosen on the consent screen have none.
  defp in_scope(resource, {:connection, %OauthConsent{organization_id: nil} = consent}),
    do:
      Ash.Query.filter(
        resource,
        user_id == ^consent.user_id and client_id == ^consent.client_id and is_nil(organization_id)
      )

  defp in_scope(resource, {:connection, %OauthConsent{} = consent}),
    do:
      Ash.Query.filter(
        resource,
        user_id == ^consent.user_id and client_id == ^consent.client_id and organization_id == ^consent.organization_id
      )

  defp in_scope(resource, {:departure, user_id, organization_id}),
    do:
      Ash.Query.filter(resource, user_id == ^user_id and (is_nil(organization_id) or organization_id == ^organization_id))

  defp in_scope(resource, {:person, user_id}), do: Ash.Query.filter(resource, user_id == ^user_id)

  defp in_scope(resource, {:organization, organization_id}),
    do: Ash.Query.filter(resource, organization_id == ^organization_id)

  # The company is baked into the access token as its `tenant` claim.
  defp with_tenant_claim(query, {:connection, %OauthConsent{organization_id: nil}}),
    do: Ash.Query.filter(query, is_nil(extra_data["tenant"]))

  defp with_tenant_claim(query, {:connection, %OauthConsent{organization_id: organization_id}}),
    do: Ash.Query.filter(query, extra_data["tenant"] == ^to_string(organization_id))

  defp with_tenant_claim(query, {:departure, _user_id, organization_id}),
    do: Ash.Query.filter(query, is_nil(extra_data["tenant"]) or extra_data["tenant"] == ^to_string(organization_id))

  defp with_tenant_claim(query, {:person, _user_id}), do: query

  defp with_tenant_claim(query, {:organization, organization_id}),
    do: Ash.Query.filter(query, extra_data["tenant"] == ^to_string(organization_id))

  defp person({:connection, %OauthConsent{user_id: user_id}}), do: user_id
  defp person({:departure, user_id, _organization_id}), do: user_id
  defp person({:person, user_id}), do: user_id
  defp person({:organization, _organization_id}), do: nil

  defp bulk_options, do: [return_errors?: true, strategy: [:atomic]]

  defp result(%Ash.BulkResult{status: :success}), do: :ok
  defp result(%Ash.BulkResult{errors: errors}), do: {:error, Ash.Error.to_error_class(errors)}
end
