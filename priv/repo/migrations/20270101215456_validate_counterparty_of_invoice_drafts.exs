defmodule Firmowid.Repo.Migrations.ValidateCounterpartyOfInvoiceDrafts do
  @moduledoc """
  Checks the drafts that existed before the foreign key of the previous migration.
  """

  use Ecto.Migration

  def up do
    execute("ALTER TABLE wizard_states VALIDATE CONSTRAINT wizard_states_counterparty_id_fkey")
  end

  def down, do: :ok
end
