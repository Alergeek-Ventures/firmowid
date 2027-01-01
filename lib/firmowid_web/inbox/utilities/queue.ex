defmodule FirmowidWeb.Inbox.Utilities.Queue do
  @moduledoc """
  The inbox: what a company has to settle to close its month, in sections by when it
  presses, and this month's income and costs.

  The sections (`t:FirmowidWeb.Inbox.Utilities.Queue.Item.section/0`) follow the deadline: what
  stopped working (`:fix`), what is due today or late or keeps an employee waiting (`:today`), what is
  due within a week (`:soon`) and what only has to be done before the month closes (`:month`). A
  payment due later than that is not in the inbox yet. A category says which part of the company an
  item concerns; the inbox filters by it.

  Transfers without an invoice from before that month (`:earlier`) are one matter, however many there
  are: they share a row, count as one and are put aside together.

  Each part of the company builds its own items, in the modules under this one. Reads are
  policy-scoped domain reads. Each item carries what its opened row shows (`:facts`, `:invoice`)
  and either a decision to take in place or the page where it is dealt with. Items for
  information only (`:info`) ask for nothing; an opened row may link to the details.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Analysis
  alias Firmowid.Core
  alias Firmowid.Core.InboxSnooze
  alias Firmowid.Core.Organization
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Queue.Books
  alias FirmowidWeb.Inbox.Utilities.Queue.Connections
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Inbox.Utilities.Queue.LateSuppliers
  alias FirmowidWeb.Inbox.Utilities.Queue.MonthlyInvoices
  alias FirmowidWeb.Inbox.Utilities.Queue.RegularInvoices
  alias FirmowidWeb.Inbox.Utilities.Queue.Settings
  alias FirmowidWeb.Inbox.Utilities.Queue.Team
  alias FirmowidWeb.Inbox.Utilities.Queue.UnreadFiles

  @sections [:fix, :today, :soon, :month, :earlier, :info]
  @categories [:sales, :transactions, :payments, :team, :settings]

  # The one item all of `:earlier` is. Constant, so that it stays aside until the chosen day also when
  # another month closes meanwhile.
  @earlier_id "earlier-missing-invoices"

  @doc """
  Items of one layer: the company's (`:company`) or the member's own (`:me`).
  Connections, settings, the team's requests and monthly invoices not issued yet are for admins; files that could not be read,
  books and suppliers' late invoices are for admins and accountants. Every role can see their own actionable items.
  """
  @spec items(:company | :me, Ash.Scope.t(), Organization.t(), Date.t()) :: [Item.t()]
  def items(:company, %{actor: %{member: %{role: :admin}}} = scope, organization, today) do
    Connections.items(scope, today) ++
      UnreadFiles.items(scope) ++
      Settings.items(scope, organization, today) ++
      Team.company_items(scope, today) ++
      Books.items(scope, today) ++
      LateSuppliers.items(scope, today) ++
      MonthlyInvoices.items(scope, organization, today) ++
      RegularInvoices.items(scope, organization, today)
  end

  def items(:company, %{actor: %{member: %{role: :accountant}}} = scope, organization, today) do
    UnreadFiles.items(scope) ++
      Books.items(scope, today) ++
      LateSuppliers.items(scope, today) ++
      RegularInvoices.items(scope, organization, today)
  end

  def items(:company, _scope, _organization, _today), do: []
  def items(:me, scope, _organization, today), do: Team.personal_items(scope, today)

  @doc """
  Splits items into those to show and those the company put aside
  (`Firmowid.Core.InboxSnooze`), each of the latter with its snooze. The transfers of earlier months
  put aside together are one item there (`earlier_item/1`).
  """
  @spec split_put_aside([Item.t()], Ash.Scope.t()) :: {[Item.t()], [{Item.t(), InboxSnooze.t()}]}
  def split_put_aside([], _scope), do: {[], []}

  def split_put_aside(items, scope) do
    snoozes = Map.new(Core.list_inbox_snoozes!(scope: scope), &{&1.item_id, &1})

    {put_aside, shown} = Enum.split_with(items, &Map.has_key?(snoozes, &1.id))
    put_aside = Enum.map(put_aside, &{&1, Map.fetch!(snoozes, &1.id)})

    case {snoozes[@earlier_id], Enum.split_with(shown, &(&1.section == :earlier))} do
      {%InboxSnooze{} = snooze, {[_ | _] = earlier, others}} ->
        {others, put_aside ++ [{earlier_item(length(earlier)), snooze}]}

      _none_or_shown ->
        {shown, put_aside}
    end
  end

  @doc "The item that `count` transfers of earlier months are together, to put aside or bring back."
  @spec earlier_item(pos_integer()) :: Item.t()
  def earlier_item(count) do
    %{
      id: @earlier_id,
      section: :earlier,
      category: :transactions,
      icon: "arrow-left-right",
      title: group_title(@earlier_id, count),
      context: nil,
      person: nil,
      # Removed for good, it would take every later transfer with it.
      returns?: true
    }
  end

  @doc """
  Items by the row they take: an item alone, or a group (`group_id/1`) with its items, in the place of
  the first of them. A single item of a group stands alone, except a transfer of an earlier month.
  """
  @spec rows([Item.t()]) :: [Item.t() | {String.t(), [Item.t(), ...]}]
  def rows(items) do
    row_id = &(group_id(&1) || &1.id)
    by_row = Enum.group_by(items, row_id)

    for id <- items |> Enum.map(row_id) |> Enum.uniq() do
      case by_row[id] do
        [item] when id != @earlier_id -> item
        group -> {id, group}
      end
    end
  end

  @doc """
  Groups items into sections. Within a section the longest overdue and the nearest deadlines come
  first, then the items without one, by category where that is equal. Today's section opens with
  what a click settles; the month's goes by category alone. New terms open their section: the item is
  how the owner learns of them, so a long section must not fold it away.
  """
  @spec by_section([Item.t()]) :: [{Item.section(), [Item.t()]}]
  def by_section(items) do
    for section <- @sections,
        section_items = Enum.filter(items, &(&1.section == section)),
        section_items != [],
        do: {section, Enum.sort_by(section_items, &order/1)}
  end

  defp order(item) do
    category = Enum.find_index(@categories, &(&1 == item.category))
    # An atom sorts after every number.
    due = if item[:due_on], do: Date.to_gregorian_days(item.due_on), else: :without_deadline

    case item.section do
      :today -> {if(primary_decision(item), do: 0, else: 1), due, category, item.id}
      :soon -> {if(item[:terms_amendment], do: 0, else: 1), due, category, item.id}
      _section -> {if(item[:terms_amendment], do: 0, else: 1), 0, category, 0}
    end
  end

  @doc "The decision the item's main button takes at once, without a page or a panel in between."
  @spec primary_decision(Item.t()) :: Item.decision() | nil
  def primary_decision(item), do: item |> Map.get(:decisions, []) |> Enum.find(& &1.primary?)

  @doc """
  The row an item shares with others of its kind: costs that reached Firmowid long overdue, payments
  recommended for invoices that are not overdue, and transfers without an invoice, those of earlier
  months apart. `nil` for the others.
  """
  @spec group_id(Item.t()) :: String.t() | nil
  def group_id(%{section: :earlier}), do: @earlier_id
  def group_id(%{overdue_cost: %{arrived_late?: true}}), do: "old-costs"
  def group_id(%{id: "match-" <> _id}), do: "matches"
  def group_id(%{id: "missing-invoice-" <> _id}), do: "missing-invoices"
  def group_id(_item), do: nil

  @doc "What a row shared by `count` items of a group (`group_id/1`) is called."
  @spec group_title(String.t(), pos_integer()) :: String.t()
  def group_title("old-costs", count), do: ngettext("%{count} old overdue cost", "%{count} old overdue costs", count)

  def group_title("matches", count),
    do: ngettext("%{count} transfer matches an invoice", "%{count} transfers match invoices", count)

  def group_title("missing-invoices", count),
    do: ngettext("%{count} transfer without an invoice", "%{count} transfers without invoices", count)

  # TODO(design-review): the name of this item and its place, a section of its own under the closed
  # month; alternative: the last row of that month's section.
  def group_title(@earlier_id, count) do
    ngettext(
      "Sort out the rest: %{count} transfer from earlier months",
      "Sort out the rest: %{count} transfers from earlier months",
      count
    )
  end

  @doc """
  What the shared row of a group offers to ask the assistant about all its items, and the note that
  says what for: it explains old costs and skips those settled outside Firmowid together
  (`Firmowid.Invoicing.InboxCosts`). `nil` for a group without such a question.
  """
  @spec group_question(String.t()) :: %{question: String.t(), note: String.t()} | nil
  def group_question("old-costs") do
    %{
      question: gettext("Why does my inbox have old overdue costs, and what should I do with them?"),
      note: gettext("The assistant will explain where they came from and help you skip those already paid.")
    }
  end

  def group_question(_id), do: nil

  @doc "How many items wait for someone; those for information only do not."
  @spec count([Item.t()]) :: non_neg_integer()
  def count(items), do: items |> Enum.reject(&(&1.section == :info)) |> size()

  @doc "How many items these are, with all the transfers of earlier months as one."
  @spec size([Item.t()]) :: non_neg_integer()
  def size(items) do
    {earlier, others} = Enum.split_with(items, &(&1.section == :earlier))
    length(others) + min(length(earlier), 1)
  end

  @doc "Every section, in order."
  @spec sections() :: [Item.section()]
  def sections, do: @sections

  @doc "Every category, in order."
  @spec categories() :: [Item.category()]
  def categories, do: @categories

  @doc "The categories the items fall into, in order, each with how many it has."
  @spec categories([Item.t()]) :: [{Item.category(), pos_integer()}]
  def categories(items) do
    by_category = items |> Enum.reject(&(&1.section == :info)) |> Enum.group_by(& &1.category)

    for category <- @categories,
        of_category = by_category[category],
        do: {category, size(of_category)}
  end

  @doc "Human name of a category."
  @spec category_label(Item.category()) :: String.t()
  def category_label(:sales), do: pgettext("inbox category", "Sales")
  def category_label(:transactions), do: pgettext("inbox category", "Transactions")
  def category_label(:payments), do: pgettext("inbox category", "To pay")
  def category_label(:team), do: pgettext("inbox category", "Team")
  def category_label(:settings), do: pgettext("inbox category", "Settings")

  @doc "Human name of a section. For its first ten days a month still closes the previous one."
  @spec section_label(Item.section(), Date.t()) :: String.t()
  def section_label(:fix, _today), do: pgettext("inbox section", "To fix")
  def section_label(:today, _today), do: pgettext("inbox section", "Today and overdue")
  def section_label(:soon, _today), do: pgettext("inbox section", "Coming days")
  def section_label(:earlier, _today), do: pgettext("inbox section", "Earlier months")
  def section_label(:info, _today), do: gettext("Information")

  def section_label(:month, today) do
    pgettext("inbox section", "Closing %{month}", month: TimeFormatter.format_date(Item.closing_month(today), "MMMM"))
  end

  @doc ~s(How far the deadline is, as short as its column: "3 days over", "today", "in 2 days".)
  @spec due_label(Date.t(), Date.t()) :: String.t()
  def due_label(due_on, today) do
    case Date.diff(due_on, today) do
      0 -> gettext("today")
      1 -> gettext("tomorrow")
      days when days > 1 -> ngettext("in %{count} day", "in %{count} days", days)
      days when days > -100 -> ngettext("%{count} day over", "%{count} days over", -days)
      days -> long_overdue_label(div(-days, 30))
    end
  end

  # Days no longer fit the column, nor do they tell more.
  defp long_overdue_label(months) when months < 12, do: ngettext("%{count} month over", "%{count} months over", months)

  defp long_overdue_label(months), do: ngettext("%{count} year over", "%{count} years over", div(months, 12))

  @doc """
  Income and costs of `today`'s whole month, the same totals the analysis
  shows for it, for admins and accountants, who see the company's finances;
  nothing for others.
  """
  @spec month(Ash.Scope.t(), Date.t()) :: [
          %{label: String.t(), value: String.t(), side: :sales | :cost}
        ]
  def month(%{actor: %{member: %{role: role}}} = scope, today) when role in [:admin, :accountant] do
    totals =
      Analysis.get_organization_totals(
        Date.beginning_of_month(today),
        Date.end_of_month(today),
        [],
        scope
      )

    [
      %{label: gettext("Income"), value: pln(totals.total_income), side: :sales},
      %{label: gettext("Costs"), value: pln(totals.total_expenses), side: :cost}
    ]
  end

  def month(_scope, _today), do: []

  # Grouped from four digits on, "7 011 zł", though Polish CLDR starts at five.
  defp pln(amount),
    do: Money.to_string!(Money.new(:PLN, Decimal.abs(amount)), fractional_digits: 0, minimum_grouping_digits: 1)

  @doc """
  A day as the inbox names it: "śr 18.11", with the year once it is another
  one, "wt 9.02.2027". The abbreviated weekday loses its dot ("śr." in CLDR).
  """
  @spec short_date(Date.t(), Date.t()) :: String.t()
  def short_date(date, today) do
    format = if date.year == today.year, do: "d.MM", else: "d.MM.y"
    weekday = date |> Firmowid.Cldr.Date.to_string!(format: "EEE") |> String.trim_trailing(".")

    "#{weekday} #{Firmowid.Cldr.Date.to_string!(date, format: format)}"
  end
end
