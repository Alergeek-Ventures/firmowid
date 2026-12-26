defmodule Firmowid.Repo.Migrations.BackfillKsefCostInvoiceSplitPayment do
  @moduledoc """
  Used to enqueue the one-off job that filled, from the stored invoice XML, the split payment mark,
  what was paid before the issue and the factor's account of KSeF cost invoices imported before
  those columns existed. The job ran in production on 2026-12-26 and its worker is removed, so the
  migration now does nothing: enqueuing would leave a job no worker can run.
  """

  use Ecto.Migration

  def up, do: :ok

  def down, do: :ok
end
