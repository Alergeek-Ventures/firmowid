defmodule Firmowid.Repo.Migrations.ConfirmAccountsInOrganizations do
  @moduledoc """
  Password sign-in never required a confirmed address, so many working accounts were never
  confirmed. A sign-in code now takes an unconfirmed account over like a password reset
  (`Firmowid.Core.User.Changes.ClaimUnconfirmedAccount`): it drops the password, its sessions,
  API keys and connections, in case someone registered an address they do not own. An account
  that has been a member of an organization, archived or not, is in real use, so it is
  confirmed once here; the takeover stays for accounts without one.

  Only accounts registered before the sign-in code was published are confirmed: later, someone
  who read this migration could register an address they do not own and create an
  organization to keep its rightful owner out.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE users AS u
    SET confirmed_at = (now() AT TIME ZONE 'utc')
    WHERE u.confirmed_at IS NULL
      AND u.inserted_at < TIMESTAMP '2026-12-14 18:20:48'
      AND EXISTS (SELECT 1 FROM members AS m WHERE m.user_id = u.id)
    """)
  end

  def down, do: :ok
end
