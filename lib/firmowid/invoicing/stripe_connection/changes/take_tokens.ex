defmodule Firmowid.Invoicing.StripeConnection.Changes.TakeTokens do
  @moduledoc """
  Exchanges the app's installation code (`:connect_app`) or the connection's refresh token
  (`:refresh_access`) for new tokens and keeps them: the access token in `api_key`, which every
  read from Stripe uses, with its expiry, and the refresh token that replaces the old one.

  The exchange runs before the transaction. Production takes only a live installation, as it
  takes only a live restricted key.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.StripeApp

  # Stripe's access token lasts an hour; it is replaced a few minutes early.
  @access_seconds 55 * 60

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_transaction(changeset, fn changeset ->
      with {:ok, tokens} <- changeset |> grant() |> StripeApp.token(),
           :ok <- live?(tokens) do
        changeset
        |> Ash.Changeset.force_change_attribute(:api_key, tokens["access_token"])
        |> Ash.Changeset.force_change_attribute(:refresh_token, tokens["refresh_token"])
        |> Ash.Changeset.force_change_attribute(:stripe_account_id, tokens["stripe_user_id"])
        |> Ash.Changeset.force_change_attribute(
          :api_key_expires_at,
          DateTime.shift(DateTime.utc_now(), second: @access_seconds)
        )
      else
        {:invalid, message} -> Ash.Changeset.add_error(changeset, field: :base, message: message)
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp grant(%{action: %{name: :connect_app}} = changeset),
    do: %{grant_type: "authorization_code", code: Ash.Changeset.get_argument(changeset, :code)}

  defp grant(%{data: connection}), do: %{grant_type: "refresh_token", refresh_token: connection.refresh_token}

  defp live?(%{"livemode" => false}) do
    if Application.get_env(:firmowid, :environment) == :prod,
      do: {:invalid, gettext_noop("Install the app in live mode, not in a test environment.")},
      else: :ok
  end

  defp live?(_tokens), do: :ok
end
