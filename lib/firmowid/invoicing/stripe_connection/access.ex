defmodule Firmowid.Invoicing.StripeConnection.Access do
  @moduledoc """
  The key every read from the company's Stripe account uses: the restricted key it connected
  with, or the access token of the Firmowid app, renewed with the refresh token once it expires.

  A renewal replaces both tokens, so it is saved at once; the reads run one at a time in the
  `:invoicing` queue, so two renewals never race. A refresh token Stripe no longer takes means
  the company uninstalled the app: the connection is removed, as a disconnect would, and the
  company connects again from the Stripe page.
  """

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.StripeConnection
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @doc "Returns a key that works now, renewing the app's access token when it expired."
  @spec api_key(StripeConnection.t()) :: {:ok, String.t()} | {:error, term()}
  def api_key(%StripeConnection{refresh_token: nil, api_key: api_key}), do: {:ok, api_key}

  def api_key(%StripeConnection{} = connection) do
    if DateTime.after?(connection.api_key_expires_at, DateTime.utc_now()),
      do: {:ok, connection.api_key},
      else: renew(connection)
  end

  defp renew(connection) do
    scope =
      Scope.new!(
        %SystemActor{org_id: connection.organization_id, role: :stripe_invoicing},
        connection.organization_id
      )

    case Invoicing.refresh_stripe_access(connection, scope: scope) do
      {:ok, renewed} ->
        {:ok, renewed.api_key}

      {:error, error} ->
        if uninstalled?(error), do: Invoicing.disconnect_stripe(connection, scope: scope)
        {:error, error}
    end
  end

  # Stripe answers an exchange of a refresh token it revoked with an OAuth error (400 or 401).
  defp uninstalled?(%Ash.Error.Unknown{errors: errors}), do: Enum.any?(errors, &uninstalled?/1)
  defp uninstalled?(%Ash.Error.Unknown.UnknownError{error: error}), do: uninstalled?(error)
  defp uninstalled?(%Stripe.Error{extra: %{http_status: status}}), do: status in [400, 401]
  defp uninstalled?(_error), do: false
end
