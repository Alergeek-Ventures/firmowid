defmodule Firmowid.Repo.Migrations.BackfillSalesInvoiceCurrencyRates do
  @moduledoc """
  Used to enqueue the one-off job that filled the exchange rates of foreign-currency sales
  invoices saved before invoices kept them, from the NBP API. The job ran in production on
  2026-12-11 and its worker is removed, so the migration now does nothing: enqueuing would leave
  a job no worker can run.
  """

  use Ecto.Migration

  def up, do: :ok

  def down, do: :ok
end
