defmodule Firmowid.Repo.Migrations.BackfillMisreadCostInvoiceIdentifiers do
  @moduledoc """
  Used to enqueue the one-off job that read again, from their files in S3, the seller's account
  and NIP of cost invoices read from documents before the reading verified them. The job ran in
  production on 2026-12-16 and its worker is removed, so the migration now does nothing:
  enqueuing would leave a job no worker can run.
  """

  use Ecto.Migration

  def up, do: :ok

  def down, do: :ok
end
