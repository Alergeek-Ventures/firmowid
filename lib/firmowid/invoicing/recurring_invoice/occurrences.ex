defmodule Firmowid.Invoicing.RecurringInvoice.Occurrences do
  @moduledoc """
  Keeps the expected invoices of a cycle in step with it.

  Runs in the transaction that changes the cycle and holds its row, so two changes cannot add the
  same occurrence. An occurrence that was issued, skipped or edited by a person is never touched.
  """
  alias Ash.Error.Invalid
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ExpectedInvoice.IssueFailure
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.Invoicing.Services.ExpectedToInvoice
  alias Firmowid.LocalDate

  @months_ahead 3

  # How long after its day an occurrence may still be issued without a person.
  @catch_up_days 3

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

  @doc "What the cycle, which applies from its `changes_from` on, does to its open occurrences, by period."
  @spec plan(RecurringInvoice.t(), [ExpectedInvoice.t()]) :: [step()]
  def plan(cycle, existing) do
    today = LocalDate.today()
    from = Enum.max([cycle.changes_from || today, today], Date)
    scheduled = Schedule.periods(cycle, horizon())

    kept = for occurrence <- existing, open?(occurrence), do: step(occurrence, scheduled, from)

    added =
      for period <- scheduled -- Enum.map(existing, & &1.period),
          not Date.before?(Schedule.date(cycle, period), from),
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

    create(
      cycle,
      %{period: period, sales_invoice_id: sales_invoice_id, issued_automatically: false},
      opts
    )
  end

  @doc "Adds the occurrences that came into view and leaves the others as they are."
  @spec add_missing(RecurringInvoice.t(), keyword()) :: :ok
  def add_missing(%{paused_on: %Date{}}, _opts), do: :ok

  def add_missing(cycle, opts) do
    # A plan without recurring invoices keeps what it has and gets no new ones.
    if includes_recurring?(cycle, opts) do
      for {:add, period, nil} <- plan(cycle, list(cycle, opts)),
          do: create(cycle, %{period: period}, opts)
    end

    :ok
  end

  @doc "Brings the open occurrences in step with a changed cycle and adds the missing ones."
  @spec sync(RecurringInvoice.t(), keyword()) :: :ok
  def sync(cycle, opts) do
    for {action, _period, occurrence} <- plan(cycle, list(cycle, opts)) do
      case action do
        :follow -> Invoicing.follow_recurring_invoice!(occurrence, opts)
        :remove -> Invoicing.remove_invoice_occurrence!(occurrence, opts)
        _left_alone -> :ok
      end
    end

    add_missing(cycle, opts)
  end

  @doc """
  The night Firmowid will issue an open occurrence by itself, or nil when a person has to.

  An occurrence that failed is tried again each night, but only for a few days: an old one, as after a
  break in the plan, is no longer issued without a person. Neither is one whose draft was deleted.
  """
  @spec automatic_on(ExpectedInvoice.t(), RecurringInvoice.t() | nil, atom()) :: Date.t() | nil
  def automatic_on(
        %{issued_automatically: nil, issue_date: date},
        %{automatic_from: %Date{} = from, paused_on: nil},
        billing_plan
      ) do
    night = Enum.max([date, Date.add(LocalDate.today(), 1)], Date)

    if PlanCatalog.includes?(billing_plan, :expected_invoices) and
         not Date.before?(date, from) and Date.diff(night, date) <= @catch_up_days,
       do: night
  end

  def automatic_on(_occurrence, _by_hand, _billing_plan), do: nil

  @doc """
  Issues the occurrences whose day has come, when the cycle is automatic. One that is refused keeps
  the reason. Returns the unexpected errors, so one invoice does not hold back the others.
  """
  @spec issue_due(RecurringInvoice.t(), keyword()) :: [Exception.t()]
  def issue_due(%{automatic_from: %Date{} = from, paused_on: nil} = cycle, opts) do
    if includes_recurring?(cycle, opts) do
      today = LocalDate.today()

      due = [
        recurring_invoice_id: cycle.id,
        issue_date: [
          greater_than_or_equal: Enum.max([from, Date.add(today, -@catch_up_days)], Date)
        ],
        issued_automatically: [is_nil: true]
      ]

      %{open: true, date_to: today}
      |> Invoicing.list_expected_invoices!(Keyword.merge(opts, page: false, query: [filter: due]))
      |> Enum.flat_map(&issue(&1, opts))
    else
      []
    end
  end

  def issue_due(_by_hand, _opts), do: []

  defp issue(occurrence, opts) do
    seen = %{seen_updated_at: occurrence.updated_at}

    # Read again, as somebody can pause the cycle or take over issuing while the job runs.
    with true <- automatic_now?(occurrence, opts),
         {:error, error} <- Invoicing.issue_expected_invoice(occurrence.id, seen, opts) do
      refused(occurrence, error, opts)
    else
      _issued_or_by_hand -> []
    end
  end

  defp automatic_now?(occurrence, opts) do
    query = [filter: [id: occurrence.recurring_invoice_id]]

    match?(
      [%{automatic_from: %Date{}, paused_on: nil}],
      Invoicing.list_recurring_invoices!(Keyword.put(opts, :query, query))
    )
  end

  # Only a refusal of the invoice's data is the person's to settle, and not when somebody issued,
  # skipped, changed or paused it just now.
  defp refused(occurrence, %Invalid{} = error, opts) do
    current = Invoicing.get_expected_invoice!(occurrence.id, opts)
    failure = IssueFailure.dump(error)

    if open?(current) and current.issue_failure != failure and automatic_now?(occurrence, opts) and
         DateTime.compare(current.updated_at, occurrence.updated_at) == :eq do
      Invoicing.record_expected_invoice_failure!(current, %{issue_failure: failure}, opts)
    end

    []
  end

  defp refused(_occurrence, error, _opts), do: [error]

  @doc "Skips what was planned while the cycle was paused, as nothing is issued retroactively."
  @spec skip_missed(RecurringInvoice.t(), Date.t(), keyword()) :: :ok
  def skip_missed(cycle, paused_on, opts) do
    for occurrence <- list(cycle, opts),
        open?(occurrence),
        not Date.before?(occurrence.issue_date, paused_on),
        Date.before?(occurrence.issue_date, LocalDate.today()),
        do: Invoicing.skip_expected_invoice!(occurrence, opts)

    :ok
  end

  @doc "Removes every occurrence that was not issued."
  @spec remove_open(RecurringInvoice.t(), keyword()) :: :ok
  def remove_open(cycle, opts) do
    # Also the skipped ones, which someone could otherwise bring back into an ended cycle.
    for occurrence <- list(cycle, opts),
        is_nil(occurrence.sales_invoice_id),
        do: Invoicing.remove_invoice_occurrence!(occurrence, opts)

    :ok
  end

  @doc "Whether an occurrence was neither issued nor skipped, also while its cycle is paused."
  @spec open?(ExpectedInvoice.t()) :: boolean()
  def open?(occurrence), do: is_nil(occurrence.sales_invoice_id) and is_nil(occurrence.skipped_at)

  # Locked, so an occurrence edited or issued at the same time is neither overwritten nor removed.
  defp list(cycle, opts) do
    query = [filter: [recurring_invoice_id: cycle.id], lock: :for_update]
    opts = Keyword.merge(opts, page: false, query: query)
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
