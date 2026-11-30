defmodule FirmowidWeb.Settings.Controllers.StripeAppWebhook do
  @moduledoc """
  Receives the events of the Stripe accounts that installed the Firmowid app, from a Connect
  webhook endpoint of the app's developer account (https://docs.stripe.com/stripe-apps/events).

  Every event must carry a valid `Stripe-Signature` made with that endpoint's secret
  (`STRIPE_APP_WEBHOOK_SECRET`). `account.application.deauthorized` means the company uninstalled
  the app in Stripe, so its connection is removed (`Firmowid.Invoicing.StripeApp`); other events
  are acknowledged and ignored. A removal that fails raises, so Stripe sends the event again and
  the error reaches Sentry.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing.StripeApp

  require Logger

  @doc "Verifies the event's signature, applies it and answers Stripe."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, _params) do
    # A body that is not JSON is not parsed, so it has no raw body and is rejected.
    with %{raw_body: raw_body} <- conn.private,
         [signature] <- get_req_header(conn, "stripe-signature"),
         secret when is_binary(secret) <-
           Application.get_env(:firmowid, :stripe_app)[:webhook_secret],
         {:ok, event} <-
           Stripe.Webhook.construct_event(raw_body, signature, secret, response_as: :map) do
      :ok = apply_event(event)
      send_resp(conn, 200, "")
    else
      _invalid ->
        Logger.warning("Rejected a Stripe app event without a valid signature")
        send_resp(conn, 400, "")
    end
  end

  defp apply_event(%{"type" => "account.application.deauthorized", "account" => stripe_account_id}),
    do: StripeApp.remove_uninstalled(stripe_account_id)

  defp apply_event(_event), do: :ok
end
