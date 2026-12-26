defmodule Firmowid.Repo.Migrations.ExtendKsefTokenValidity do
  @moduledoc """
  Every KSeF token connection was stored as valid until 1 January 2027, when tokens were to end.
  Dz.U. 2026 poz. 1771 keeps a token made before that day valid until 30 November 2027, so the
  stored date follows. `Firmowid.Ksef.CredentialMetadata.expires_on/1` writes the same date from
  now on, and once more on each renewal of the KSeF session.

  Ash generates only the changes of the schema, so this is written by hand.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE ksef_credentials
    SET expires_on = '2027-11-30'
    WHERE auth_type = 'token' AND expires_on = '2027-01-01'
    """)
  end

  # The code before this change reads the later date as well.
  def down, do: :ok
end
