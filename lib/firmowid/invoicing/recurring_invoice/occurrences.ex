defmodule Firmowid.Invoicing.RecurringInvoice.Occurrences do
  @moduledoc """
  Keeps the expected invoices of a cycle in step with it.

  Runs in the transaction that changes the cycle and holds its row, so two changes cannot add the
  same occurrence. An occurrence that was issued, skipped or edited by a person is never touched.
  """
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.LocalDate

  @months_ahead 3

  @doc "The last day occurrences are shown for."
  @spec horizon() :: Date.t()
  def horizon, do: Date.shift(LocalDate.today(), month: @months_ahead)

  @doc "Links the invoice the cycle begins with as its first occurrence."
  @spec add_first(RecurringInvoice.t(), Ash.UUID.t(), keyword()) :: :ok
  def add_first(cycle, sales_invoice_id, opts) do
    period = Date.beginning_of_month(cycle.issue_date)
    create(cycle, %{period: period, sales_invoice_id: sales_invoice_id}, opts)
  end

  @doc "Adds the missing occurrences and brings the others, planned from `from` on, up to date."
  @spec sync(RecurringInvoice.t(), Date.t() | nil, keyword()) :: :ok
  def sync(%{paused_on: %Date{}}, _from, _opts), do: :ok

  def sync(cycle, from, opts) do
    today = LocalDate.today()
    from = Enum.max([from || today, today], Date)
    existing = list(cycle, opts)

    periods =
      Enum.reject(
        Schedule.periods(cycle, horizon()),
        &Date.before?(Schedule.date(cycle, &1), today)
      )

    for occurrence <- existing,
        untouched?(occurrence),
        not Date.before?(occurrence.issue_date, from) do
      if occurrence.period in periods,
        do: Invoicing.follow_recurring_invoice!(occurrence, opts),
        else: Invoicing.destroy_expected_invoice!(occurrence, opts)
    end

    # A plan without recurring invoices keeps what it has and gets no new ones.
    if includes_recurring?(cycle),
      do:
        for(
          period <- periods -- Enum.map(existing, & &1.period),
          do: create(cycle, %{period: period}, opts)
        )

    :ok
  end

  @doc "Skips what was planned while the cycle was paused, as nothing is issued retroactively."
  @spec skip_missed(RecurringInvoice.t(), keyword()) :: :ok
  def skip_missed(cycle, opts) do
    for occurrence <- list(cycle, opts),
        open?(occurrence),
        Date.before?(occurrence.issue_date, LocalDate.today()),
        do: Invoicing.skip_expected_invoice!(occurrence, opts)

    :ok
  end

  @doc "Removes every occurrence that was not issued."
  @spec remove_open(RecurringInvoice.t(), keyword()) :: :ok
  def remove_open(cycle, opts) do
    for occurrence <- list(cycle, opts),
        open?(occurrence),
        do: Invoicing.destroy_expected_invoice!(occurrence, opts)

    :ok
  end

  defp list(cycle, opts) do
    opts = Keyword.merge(opts, page: false, query: [filter: [recurring_invoice_id: cycle.id]])
    Invoicing.list_expected_invoices!(%{}, opts)
  end

  defp create(cycle, attributes, opts) do
    attributes
    |> Map.put(:recurring_invoice_id, cycle.id)
    |> Invoicing.create_invoice_occurrence!(opts)

    :ok
  end

  defp open?(occurrence), do: is_nil(occurrence.sales_invoice_id) and is_nil(occurrence.skipped_at)

  defp untouched?(occurrence), do: open?(occurrence) and is_nil(occurrence.edited_at)

  # The plan of the company, whoever acts: the daily run has no member to read it from.
  defp includes_recurring?(cycle) do
    organization = Core.get_organization!(cycle.organization_id, authorize?: false)
    PlanCatalog.includes?(organization.billing_plan, :expected_invoices)
  end
end
