defmodule Firmowid.Repo.Migrations.ReferenceCounterpartyOfInvoiceDrafts do
  @moduledoc """
  An invoice draft belongs to the organization of its counterparty, and deleting the counterparty
  leaves the draft without one, as the application already did.

  A draft that names a counterparty which is gone could not be issued, so it loses that name here.
  `NOT VALID` leaves the check of the existing rows to
  `ValidateCounterpartyOfInvoiceDrafts`, which does not block writes. The migration waits up to 5 s for
  the counterparties and only 250 ms for the drafts, less than the 1 s after which PostgreSQL looks for
  a deadlock: when other code locks them the other way round, the migration gives up and the next
  deploy runs it again.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE counterparties IN SHARE ROW EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")
    execute("LOCK TABLE wizard_states IN SHARE ROW EXCLUSIVE MODE")

    execute("""
    UPDATE wizard_states AS draft
    SET counterparty_id = NULL
    WHERE counterparty_id IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM counterparties
        WHERE counterparties.id = draft.counterparty_id
          AND counterparties.organization_id = draft.organization_id
      )
    """)

    execute("""
    ALTER TABLE wizard_states
      ADD CONSTRAINT wizard_states_counterparty_id_fkey
        FOREIGN KEY (counterparty_id, organization_id)
        REFERENCES counterparties (id, organization_id)
        MATCH SIMPLE ON DELETE SET NULL (counterparty_id) NOT VALID
    """)

    create index(:wizard_states, [:organization_id, :counterparty_id])
  end

  def down do
    drop_if_exists index(:wizard_states, [:organization_id, :counterparty_id])
    drop constraint(:wizard_states, "wizard_states_counterparty_id_fkey")
  end
end
