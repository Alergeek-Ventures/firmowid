defmodule Firmowid.Invoicing.StripeConnection.Changes.UninstallApp do
  @moduledoc """
  Uninstalls the Firmowid app from the company's Stripe account when a connection made with the
  app is disconnected (`Firmowid.Invoicing.StripeApp.uninstall/1`), so the app does not stay
  installed in Stripe with nothing behind it. A connection with a restricted key has no Stripe
  account id; the company deletes that key in Stripe itself.

  The call runs before the transaction: when Stripe fails, the connection stays and the admin
  can disconnect again.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.StripeApp

  @impl true
  def change(%{data: %{stripe_account_id: nil}} = changeset, _opts, _context), do: changeset

  def change(%{data: %{stripe_account_id: stripe_account_id}} = changeset, _opts, _context) do
    Ash.Changeset.before_transaction(changeset, fn changeset ->
      case StripeApp.uninstall(stripe_account_id) do
        :ok -> changeset
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
