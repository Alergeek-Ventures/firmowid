defmodule Firmowid.Repo.Migrations.ClearCollectiveCorrectionOriginals do
  @moduledoc """
  A cost invoice that corrects several invoices at once has no single original. Its
  `original_invoice_ksef_number` held their KSeF numbers run together, which names no invoice;
  it is cleared, as `Firmowid.Ksef.Services.InvoiceParser` now leaves it. A KSeF number has at
  most 36 characters, so a longer value is such a run. Like a document of its own, such a
  correction is due on issue unless it states a term.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE cost_invoices
    SET original_invoice_ksef_number = NULL, due_date = COALESCE(due_date, issue_date)
    WHERE length(original_invoice_ksef_number) > 36
    """)
  end

  def down, do: :ok
end
