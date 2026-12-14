defmodule Firmowid.Repo.Migrations.BackfillKsefCostInvoiceSaleDate do
  @moduledoc """
  Used to enqueue the one-off job that re-derived, from their XML in S3, the sale date of KSeF
  cost invoices imported before the parser read it from the whole document. The job ran in
  production on 2026-12-14 and its worker is removed, so the migration now does nothing:
  enqueuing would leave a job no worker can run.
  """

  use Ecto.Migration

  def up, do: :ok

  def down, do: :ok
end
