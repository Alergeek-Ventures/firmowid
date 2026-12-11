defmodule Firmowid.Invoicing.Workers.BackfillSalesInvoiceCurrencyRatesWorker do
  @moduledoc """
  One-off fill of the exchange rates of foreign-currency sales invoices saved before invoices kept
  them. Each invoice gets the NBP rate its PDF and FA(3) document were made with: the average rate
  (table A) of the last business day before the earlier of its issue and sale dates, a correction
  by its own dates too.

  Enqueued by the `BackfillSalesInvoiceCurrencyRates` migration, because the rates come from the
  NBP API, which a migration cannot call. Remove this worker once the job has run in production.
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Repo

  require Logger

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT id, currency, issue_date, sale_date
        FROM sales_invoices
        WHERE currency <> 'PLN' AND currency_rate_source IS NULL AND issue_date IS NOT NULL
        """,
        [],
        skip_organization_id: true
      )

    counts = Enum.reduce(rows, %{filled: 0, unpublished: 0}, &fill_rates/2)

    Logger.info(
      "Backfilled sales invoice currency rates: checked=#{length(rows)} filled=#{counts.filled} " <>
        "unpublished=#{counts.unpublished}"
    )

    :ok
  end

  # A currency NBP's table A lacks keeps no rate; any other NBP failure fails the job, whose retry
  # sees only the invoices left unfilled.
  defp fill_rates([id, currency, issue_date, sale_date], counts) do
    case CurrencyRates.nbp_rate(currency, issue_date, sale_date) do
      {:ok, nbp} ->
        # One statement fills the invoice and its lines together.
        Repo.query!(
          """
          WITH items AS (
            UPDATE sales_invoice_items SET currency_rate = $2 WHERE sales_invoice_id = $1
          )
          UPDATE sales_invoices SET currency_rate_source = 'nbp', nbp_table = $3, nbp_table_date = $4
          WHERE id = $1
          """,
          [id, nbp.rate, nbp.table, nbp.table_date],
          skip_organization_id: true
        )

        Map.update!(counts, :filled, &(&1 + 1))

      {:error, {:no_rates_found, _currency, _date}} ->
        Map.update!(counts, :unpublished, &(&1 + 1))

      {:error, reason} ->
        raise "NBP exchange rate unavailable for #{currency} on #{issue_date}: #{inspect(reason)}"
    end
  end
end
