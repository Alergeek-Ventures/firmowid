defmodule FirmowidWeb.Settings.Controllers.StripeApp do
  @moduledoc """
  Where Stripe brings an admin back after installing the Firmowid app (see
  `Firmowid.Invoicing.StripeApp`).

  The `state` the Stripe page signed for the admin's company proves that this admin started the
  installation, so a link from someone else cannot connect another Stripe account; the code is
  exchanged for the app's tokens and the admin returns to the Stripe page.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Settings.Components.StripeSection
  alias FirmowidWeb.Settings.Utilities.Navigation

  @salt "stripe app installation"
  # Installing the app takes a minute or two; a state older than this is not taken.
  @max_age 30 * 60

  @doc "Signs the `state` an installation link carries for the admin's company."
  @spec state(Ash.Scope.t()) :: String.t()
  def state(%{tenant: organization_id, actor: %{id: user_id}}),
    do: Phoenix.Token.sign(Endpoint, @salt, %{organization_id: organization_id, user_id: user_id})

  @doc "Connects Stripe with the installation's code and returns to the Stripe page."
  @spec connect(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def connect(conn, %{"code" => code, "state" => state}) do
    scope = conn.assigns.ash_scope

    {kind, message} =
      with {:ok, %{organization_id: organization_id, user_id: user_id}} <-
             Phoenix.Token.verify(Endpoint, @salt, state, max_age: @max_age),
           true <- organization_id == scope.tenant and user_id == scope.actor.id,
           {:ok, _connection} <- Invoicing.connect_stripe_app(code, scope: scope) do
        {:success, gettext("Stripe is connected.")}
      else
        {:error, %Ash.Error.Invalid{} = error} -> {:error, StripeSection.error_message(error)}
        _invalid_state -> {:error, gettext("Could not connect Stripe. Try again.")}
      end

    conn
    |> LiveToast.put_toast(kind, message)
    |> redirect(to: Navigation.integration_path(:stripe))
  end

  def connect(conn, _params) do
    conn
    |> LiveToast.put_toast(:error, gettext("Stripe did not install the app. Try again."))
    |> redirect(to: Navigation.integration_path(:stripe))
  end
end
