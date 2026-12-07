defmodule Firmowid.Core.User.Changes.RevokeAuthentication do
  @moduledoc """
  Revokes a company's OAuth connections and personal API keys when the person leaves
  it, and all authentication before the account is deleted.

  Leaving also ends the connections without a company, but keeps other companies'
  connections and keys and the browser sessions. Password changes use `revoke/3` to
  revoke the sessions and keys, after ending every connection themselves (see
  `Firmowid.Core.User.Changes.RevokeAuthenticationOnPasswordChange`).

  Both run before the action writes the account row: ending the connections locks
  them before that row (see `Firmowid.Core.OauthConsent.Disconnection`).
  """

  use Ash.Resource.Change

  alias Ash.Resource.Change.Context
  alias Firmowid.Core.ApiKey
  alias Firmowid.Core.OauthConsent.Disconnection
  alias Firmowid.Core.Token

  require Ash.Query

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  def change(%{action_type: :destroy} = changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      user = changeset.data

      with :ok <- Disconnection.disconnect({:person, user.id}),
           :ok <- revoke(user, context) do
        changeset
      else
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      # The action has authorized the departure. The authentication context reaches
      # only credential resources, each filtered by this user's ID.
      user_id = changeset.data.id
      organization_id = Ash.Changeset.get_argument(changeset, :organization_id)

      with :ok <- Disconnection.disconnect({:departure, user_id, organization_id}),
           :ok <- destroy_api_keys(user_id, organization_id, authentication_opts(context)) do
        changeset
      else
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  @doc """
  Revokes the user's browser sessions and personal API keys within the current action.

  `keep_jti` leaves one stored token for the caller to revoke itself, such as the
  password reset token the reset action is consuming.
  """
  @spec revoke(Firmowid.Core.User.t(), Context.t(), String.t() | nil) ::
          :ok | {:error, term()}
  def revoke(user, context, keep_jti \\ nil) do
    opts = authentication_opts(context)

    with :ok <- revoke_sessions(user, keep_jti, opts) do
      destroy_api_keys(user.id, nil, opts)
    end
  end

  # Without the caller's tenant: the keys are filtered by organization explicitly.
  defp authentication_opts(context) do
    context
    |> Ash.Context.to_opts(context: %{private: %{ash_authentication?: true}})
    |> Keyword.delete(:tenant)
  end

  defp revoke_sessions(user, keep_jti, opts) do
    # Notifications make AshAuthentication disconnect the revoked sessions' LiveViews.
    Token
    |> then(fn query ->
      if keep_jti, do: Ash.Query.filter(query, jti != ^keep_jti), else: query
    end)
    |> Ash.bulk_update(
      :revoke_all_stored_for_subject,
      %{subject: AshAuthentication.user_to_subject(user)},
      Keyword.merge(opts, notify?: true, return_errors?: true, strategy: [:atomic])
    )
    |> result()
  end

  # Without `organization_id`, every key of the user.
  defp destroy_api_keys(user_id, organization_id, opts) do
    ApiKey
    |> keys(user_id, organization_id)
    |> Ash.bulk_destroy(
      :destroy,
      %{},
      Keyword.merge(opts, return_errors?: true, strategy: [:atomic])
    )
    |> result()
  end

  defp keys(resource, user_id, nil), do: Ash.Query.filter(resource, user_id == ^user_id)

  defp keys(resource, user_id, organization_id) do
    Ash.Query.filter(
      resource,
      user_id == ^user_id and (is_nil(organization_id) or organization_id == ^organization_id)
    )
  end

  defp result(%Ash.BulkResult{status: :success}), do: :ok
  defp result(%Ash.BulkResult{errors: errors}), do: {:error, Ash.Error.to_error_class(errors)}
end
