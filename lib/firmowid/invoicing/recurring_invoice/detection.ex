defmodule Firmowid.Invoicing.RecurringInvoice.Detection do
  @moduledoc """
  Finds the clients who get the same invoice every month, so a cycle can be proposed for them.

  The rhythm comes from the invoices alone: exactly one in each of three months in a row, for the same
  amount, the last of them in this month or the previous one. Only Polish companies count, as they are
  told apart by their NIP, and only invoices issued by hand in Firmowid: what comes from another
  program, the API or Stripe keeps coming from there. A client with a cycle, also an ended one, or with
  an invoice already planned is left out.
  """
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.SystemActor

  require Ash.Query

  @months 3

  @type suggestion :: %{
          nip: String.t(),
          invoices: [SalesInvoice.t()],
          last: SalesInvoice.t(),
          issue_day: 1..31,
          planned: [Date.t()]
        }

  @doc "The cycles to propose on `today`, each with its three invoices, the oldest first."
  @spec suggestions(Ash.Scope.t(), Date.t()) :: [suggestion()]
  def suggestions(scope, today) do
    regular =
      for {nip, invoices} <- scope |> issued_by_hand(today) |> Enum.group_by(&nip/1),
          not is_nil(nip),
          three = last_three(invoices, today),
          do: {nip, Enum.map(three, & &1.id)}

    planned = if regular == [], do: MapSet.new(), else: planned_clients(scope)
    regular = Enum.reject(regular, fn {nip, _ids} -> MapSet.member?(planned, nip) end)
    ids = Enum.flat_map(regular, &elem(&1, 1))
    details = with_details(ids, scope)
    paid_in_stripe = paid_in_stripe(ids, scope)

    for {nip, three} <- regular,
        Enum.all?(three, &(is_map_key(details, &1) and &1 not in paid_in_stripe)),
        invoices = Enum.map(three, &details[&1]),
        same?(invoices),
        do: invoices |> suggestion(today) |> Map.put(:nip, nip)
  end

  # Read first and without details, as a store may issue thousands a month. Only an invoice sent to
  # KSeF from Firmowid has a session.
  defp issued_by_hand(scope, today) do
    from = today |> Date.beginning_of_month() |> Date.shift(month: -@months)

    Invoicing.list_sales_invoices!(%{kind: :vat, submission: :confirmed},
      scope: scope,
      query:
        SalesInvoice
        |> Ash.Query.filter(
          issue_date >= ^from and buyer_type == :company and buyer_country == "PL" and
            is_nil(external_id) and
            (is_nil(ksef_number) or not is_nil(ksef_session_reference_number))
        )
        |> Ash.Query.select([:id, :issue_date, :buyer_id])
    )
  end

  defp nip(document), do: IdentifierNormalization.normalize_tax_id(document.buyer_id, "PL")

  defp last_three(invoices, today) do
    by_month = Enum.group_by(invoices, &Date.beginning_of_month(&1.issue_date))
    this_month = Date.beginning_of_month(today)
    last = by_month |> Map.keys() |> Enum.max(Date)

    if not Date.before?(last, Date.shift(this_month, month: -1)) do
      case for(back <- (@months - 1)..0//-1, do: by_month[Date.shift(last, month: -back)]) do
        [[first], [second], [third]] -> [first, second, third]
        _no_rhythm -> nil
      end
    end
  end

  defp planned_clients(scope) do
    cycles = Invoicing.list_recurring_invoices!(scope: scope)

    open =
      Invoicing.list_expected_invoices!(%{open: true},
        scope: scope,
        page: false,
        query: Ash.Query.select(ExpectedInvoice, [:id, :buyer_id])
      )

    MapSet.new(cycles ++ open, &nip/1)
  end

  defp with_details([], _scope), do: %{}

  defp with_details(ids, scope) do
    %{ids: ids}
    |> Invoicing.list_sales_invoices!(
      scope: scope,
      load: [:is_cancelled, :effective_amount_due, :effective_buyer_display_name_label]
    )
    |> Map.new(&{&1.id, &1})
  end

  # An invoice issued for a Stripe payment has the payment's id. Only admins may read the payments, and
  # an accountant is not to be shown a client whom Stripe keeps invoicing.
  defp paid_in_stripe([], _scope), do: []

  defp paid_in_stripe(ids, scope) do
    StripePayment
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id])
    |> Ash.read!(
      actor: %SystemActor{org_id: scope.tenant, role: :stripe_invoicing},
      tenant: scope.tenant
    )
    |> Enum.map(& &1.id)
  end

  # As they stand after corrections; amounts in two currencies are never equal.
  defp same?([first | others] = invoices) do
    not Enum.any?(invoices, & &1.is_cancelled) and match?(%Money{}, first.effective_amount_due) and
      Money.positive?(first.effective_amount_due) and
      Enum.all?(
        others,
        &(Money.compare(&1.effective_amount_due, first.effective_amount_due) == :eq)
      )
  end

  defp suggestion(invoices, today) do
    last = List.last(invoices)
    issue_day = usual_day(Enum.map(invoices, & &1.issue_date))
    cycle = %{rhythm: :monthly, issue_day: issue_day, issue_date: last.issue_date, ends_on: nil}

    planned =
      for period <- cycle |> Schedule.periods(Occurrences.horizon()) |> Enum.drop(1),
          date = Schedule.date(cycle, period),
          not Date.before?(date, today),
          do: date

    %{invoices: invoices, last: last, issue_day: issue_day, planned: planned}
  end

  # The middle one, so an invoice issued late once does not move the others; the last day of a month
  # stays the last one.
  defp usual_day(dates) do
    if Enum.all?(dates, &(&1 == Date.end_of_month(&1))) do
      31
    else
      [_, day, _] = dates |> Enum.map(& &1.day) |> Enum.sort()
      day
    end
  end
end
