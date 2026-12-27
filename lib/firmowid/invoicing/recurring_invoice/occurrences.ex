defmodule Firmowid.Invoicing.RecurringInvoice.Occurrences do
  @moduledoc """
  Keeps the expected invoices of a cycle in step with it.

  Runs in the transaction that changes the cycle and holds its row, so two changes cannot add the
  same occurrence. An occurrence that was issued, skipped or edited by a person is never touched.
  """
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.Invoicing.Services.ExpectedToInvoice
  alias Firmowid.LocalDate

  @months_ahead 3

  @typedoc """
  What a change of the cycle does to an occurrence: `:follow` takes the new data, `:add` and
  `:remove` it, `:edited` and `:earlier` (planned before the change applies) leave it as it is.
  """
  @type step ::
          {:follow | :add | :remove | :edited | :earlier, period :: Date.t(), ExpectedInvoice.t() | nil}

  @doc "The last day occurrences are shown for."
  @spec horizon() :: Date.t()
  def horizon, do: Date.shift(LocalDate.today(), month: @months_ahead)

  @doc "The data the cycle gives its occurrence of `period`, as `ExpectedInvoice` attributes."
  @spec planned(RecurringInvoice.t(), Date.t()) :: map()
  def planned(cycle, period) do
    date = Schedule.date(cycle, period)

    cycle
    |> ExpectedToInvoice.fields()
    |> Map.delete(:ksef_invoice_kind)
    |> Map.merge(%{
      issue_date: date,
      payment_days: cycle.payment_days,
      amount: cycle.amount,
      items:
        for(
          item <- ExpectedToInvoice.items(cycle),
          do: %{item | name: MonthInName.fill(item.name, date)}
        )
    })
  end

  @doc "What the cycle, changed from `from` on, does to its open occurrences, by period."
  @spec plan(RecurringInvoice.t(), [ExpectedInvoice.t()], Date.t() | nil) :: [step()]
  def plan(cycle, existing, from) do
    today = LocalDate.today()
    from = Enum.max([from || today, today], Date)
    scheduled = Schedule.periods(cycle, horizon())

    kept = for occurrence <- existing, open?(occurrence), do: step(occurrence, scheduled, from)

    added =
      for period <- scheduled -- Enum.map(existing, & &1.period),
          not Date.before?(Schedule.date(cycle, period), today),
          do: {:add, period, nil}

    Enum.sort_by(kept ++ added, &elem(&1, 1), Date)
  end

  defp step(occurrence, scheduled, from) do
    action =
      cond do
        not is_nil(occurrence.edited_at) -> :edited
        Date.before?(occurrence.issue_date, from) -> :earlier
        occurrence.period in scheduled -> :follow
        true -> :remove
      end

    {action, occurrence.period, occurrence}
  end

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
    # A plan without recurring invoices keeps what it has and gets no new ones.
    add? = includes_recurring?(cycle, opts)

    for {action, period, occurrence} <- plan(cycle, list(cycle, opts), from) do
      case action do
        :follow -> Invoicing.follow_recurring_invoice!(occurrence, opts)
        :remove -> Invoicing.remove_invoice_occurrence!(occurrence, opts)
        :add when add? -> create(cycle, %{period: period}, opts)
        _left_alone -> :ok
      end
    end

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
        do: Invoicing.remove_invoice_occurrence!(occurrence, opts)

    :ok
  end

  @doc "Whether an occurrence was neither issued nor skipped, also while its cycle is paused."
  @spec open?(ExpectedInvoice.t()) :: boolean()
  def open?(occurrence), do: is_nil(occurrence.sales_invoice_id) and is_nil(occurrence.skipped_at)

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

  # The plan of the company, whoever acts: the daily run has no member to read it from.
  defp includes_recurring?(cycle, opts) do
    organization = Core.get_organization!(cycle.organization_id, opts)
    PlanCatalog.includes?(organization.billing_plan, :expected_invoices)
  end
end
