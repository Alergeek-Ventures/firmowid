defmodule Firmowid.Finances.Changes.FetchAccessExpiry do
  @moduledoc """
  Sets `access_expires_at` of a requisition from its GoCardless agreement.

  The date stays empty when GoCardless does not know it, also because it no longer
  knows the requisition; the next transaction sync finds that out and expires it.
  """
  use Ash.Resource.Change

  alias Firmowid.ErrorKind
  alias Firmowid.Finances.GoCardless.ApiClient

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case ApiClient.with_token_refresh(fn -> ApiClient.get_access_expiry(changeset.data.id) end) do
        {:ok, nil} ->
          changeset

        {:ok, expires_at} ->
          Ash.Changeset.force_change_attribute(changeset, :access_expires_at, expires_at)

        {:error, :not_found} ->
          changeset

        {:error, reason} ->
          Ash.Changeset.add_error(changeset,
            field: :access_expires_at,
            message: "API error: #{ErrorKind.classify(reason)}"
          )
      end
    end)
  end
end
