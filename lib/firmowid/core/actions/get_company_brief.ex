defmodule Firmowid.Core.Actions.GetCompanyBrief do
  @moduledoc """
  Builds the brief of `Firmowid.Core.CompanyBrief`: the inbox as the actor sees it, without what the
  company put aside, shortened to what names each matter. The rest of an item, such as account
  numbers, tax numbers and the reason of a leave, stays in the inbox.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.CompanyQueue
  alias FirmowidWeb.Inbox.Utilities.Queue

  require Ash.Query

  # Rows of a section and new records that are named; the rest is only counted.
  @named 5

  # Oban keeps the finished fetches this long (`Ksef.last_cost_fetch_at/2`).
  @ksef_fetch_days 30

  @impl true
  def run(input, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)
    today = LocalDate.today()
    since = input.arguments[:since] || Date.add(today, -1)
    items = waiting(scope, today)

    {:ok,
     %{
       waiting_count: length(items),
       waiting: Enum.map(Queue.by_section(items), &section(&1, today)),
       since: since,
       new_cost_invoices: new_cost_invoices(scope, since),
       new_transactions: new_transactions(scope, since),
       bank_accounts: bank_accounts(scope),
       ksef: ksef(scope)
     }}
  end

  # What is only there to read asks for nothing.
  defp waiting(scope, today) do
    organization = Core.get_organization!(scope.tenant, scope: scope)
    %{items: items} = CompanyQueue.build(scope, organization, today)
    Enum.reject(items, &(&1.section == :info))
  end

  defp section({section, items}, today) do
    %{
      section: Queue.section_label(section, today),
      count: length(items),
      first: items |> rows() |> Enum.take(@named)
    }
  end

  # As in the inbox, items of one group share a row, where the first of them stands, unless there is
  # only one.
  defp rows(items) do
    row_id = &(Queue.group_id(&1) || &1.id)
    by_row = Enum.group_by(items, row_id)

    for id <- items |> Enum.map(row_id) |> Enum.uniq() do
      case by_row[id] do
        [item] ->
          row(item)

        [first | _] = group ->
          %{
            title: Queue.group_title(id, length(group)),
            category: Queue.category_label(first.category)
          }
      end
    end
  end

  # The inbox writes days without their year, which a model would have to guess, so whole dates leave.
  defp row(item) do
    {starts_on, ends_on} = item[:period] || {nil, nil}

    %{
      title: item.title,
      category: Queue.category_label(item.category),
      who: item.person,
      amount: item[:amount],
      due_on: item[:due_on],
      paid_on: item[:paid_on],
      starts_on: starts_on,
      ends_on: ends_on
    }
  end

  defp new_cost_invoices(scope, since) do
    %{results: invoices, count: count} =
      Invoicing.list_cost_invoices!(%{inserted_from: LocalDate.start_of(since)},
        scope: scope,
        query: [sort: [inserted_at: :desc, id: :desc]],
        page: [limit: @named, count: true]
      )

    %{
      count: count,
      latest:
        Enum.map(invoices, fn invoice ->
          %{
            seller: invoice.seller_display_name || invoice.seller,
            number: invoice.invoice_identifier,
            amount: signed(invoice.amount),
            due_on: invoice.due_date
          }
        end)
    }
  end

  defp new_transactions(scope, since) do
    from = LocalDate.start_of(since)

    page = fn arguments, limit ->
      Finances.list_transactions!(arguments,
        scope: scope,
        query:
          Transaction
          |> Ash.Query.filter(inserted_at >= ^from)
          |> Ash.Query.sort(booking_date: :desc, id: :desc),
        load: [:signed_amount, :counterparty_name],
        page: [limit: limit, count: true]
      )
    end

    %{results: transactions, count: count} = page.(%{}, @named)

    %{
      count: count,
      matched: page.(%{reconciliation: :matched}, 1).count,
      latest:
        Enum.map(transactions, fn transaction ->
          %{
            counterparty: transaction.counterparty_name,
            amount: signed(transaction.signed_amount),
            booked_on: transaction.booking_date
          }
        end)
    }
  end

  defp signed(amount), do: Money.to_string!(amount, minimum_grouping_digits: 1)

  # An account added by hand is never fetched.
  defp bank_accounts(scope) do
    [scope: scope, load: [:latest_successful_sync_at, :sync_stopped?]]
    |> Finances.list_bank_accounts!()
    |> Enum.filter(& &1.gocardless_id)
    |> Enum.map(fn account ->
      %{
        name: account.name || account.institution_name,
        currency: account.currency,
        last_fetched_at: polish_time(account.latest_successful_sync_at),
        stopped: account.sync_stopped? or account.suspended_by_plan_at != nil
      }
    end)
  end

  defp ksef(scope) do
    since = DateTime.shift(DateTime.utc_now(), day: -@ksef_fetch_days)

    %{
      status: Ksef.connection_status!(scope: scope).status,
      last_fetched_at: scope |> Ksef.last_cost_fetch_at(since) |> polish_time()
    }
  end

  defp polish_time(nil), do: nil

  defp polish_time(at), do: at |> DateTime.shift_zone!("Europe/Warsaw") |> Calendar.strftime("%Y-%m-%d %H:%M")
end
