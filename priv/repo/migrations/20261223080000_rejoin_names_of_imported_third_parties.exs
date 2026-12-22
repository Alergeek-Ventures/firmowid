defmodule Firmowid.Repo.Migrations.RejoinNamesOfImportedThirdParties do
  @moduledoc """
  The KSeF import used to read every third party in Poland without an identifier as a person, so a
  buyer's branch or school was saved with its name split into a given name and a surname. Such a
  party becomes a company named by the two joined again, as `SalesInvoiceParser` now reads it.

  The roles a person may have (additional buyer, payer, employee) stay as they are. An imported
  invoice is known by being locked at the moment KSeF stored it; a correction or a later invoice
  that copied the party is corrected with it.

  Ash generates only the changes of the schema, so this is written by hand.
  """

  use Ecto.Migration

  def up do
    execute("""
    WITH misread AS (
      SELECT DISTINCT party.organization_id, party.role, party.given_name, party.surname
      FROM sales_invoice_third_parties AS party
      JOIN sales_invoices AS invoice ON invoice.id = party.sales_invoice_id
      WHERE party.type = 'individual'
        AND party.role NOT IN ('co_buyer', 'payer', 'employee')
        AND party.country = 'PL'
        AND party.tax_id IS NULL
        AND party.internal_id IS NULL
        AND invoice.locked_at = invoice.ksef_permanent_storage_date
    )
    UPDATE sales_invoice_third_parties AS party
    SET type = 'company',
        full_name = concat_ws(' ', party.given_name, party.surname),
        given_name = NULL,
        surname = NULL
    FROM misread
    WHERE party.type = 'individual'
      AND party.country = 'PL'
      AND party.tax_id IS NULL
      AND party.internal_id IS NULL
      AND party.counterparty_id IS NULL
      AND party.organization_id = misread.organization_id
      AND party.role = misread.role
      AND party.given_name IS NOT DISTINCT FROM misread.given_name
      AND party.surname IS NOT DISTINCT FROM misread.surname
    """)
  end

  def down, do: :ok
end
