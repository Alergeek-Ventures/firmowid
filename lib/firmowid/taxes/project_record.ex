defmodule Firmowid.Taxes.ProjectRecord do
  @moduledoc """
  A project's year for a talk with a tax adviser about reliefs such as IP Box or B+R: net revenue
  and costs by document and hours by person, month by month, with what is missing beside them.

  A proof of concept: nothing in the application calls it. It computes no tax and leaves out
  payouts, contributions, business trips and transfers without an invoice, so it is not a tax
  record. Its texts are Polish literals, as a Polish adviser reads the file.

  Amounts follow `Firmowid.Taxes.Forecast.IncomeEntries` (in PLN, on the day they count, costs gross
  where the VAT is not deducted), and a document shared by projects is divided the way the analysis
  divides it. A correction of an invoice from before the previous year, or of several invoices at
  once, shows as a document without a project unless it has one of its own.
  """

  alias Firmowid.Analysis.CategoryTotals
  alias Firmowid.Core
  alias Firmowid.Scope
  alias Firmowid.Taxes.Forecast.Documents
  alias Firmowid.Taxes.Forecast.IncomeEntries
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Project

  @type row :: %{
          month: Date.t(),
          name: String.t(),
          revenue: Decimal.t() | nil,
          cost: Decimal.t() | nil,
          project_hours: Decimal.t() | nil,
          all_hours: Decimal.t() | nil,
          note: String.t() | nil
        }

  @headers [
    "Miesiąc",
    "Dokument lub osoba",
    "Przychód netto (PLN)",
    "Koszt netto (PLN)",
    "Godziny w projekcie",
    "Wszystkie godziny",
    "Uwaga"
  ]

  @doc """
  Reads the project's year and lays it out as rows. It needs an administrator's scope: anyone else
  reads only their own sessions, so the hours of the others would silently be missing.
  """
  @spec read(Project.t(), integer(), Scope.t()) :: [row()]
  def read(%Project{tag_definition_id: tag_definition_id} = project, year, scope) when is_binary(tag_definition_id) do
    documents = Documents.read(year, scope: scope)
    tagged = &Ash.load!(&1, [entity_tags: :tag_definition], scope: scope)

    sessions =
      Timetracker.list_sessions!(
        %{
          started_from: DateTime.new!(Date.new!(year, 1, 1), ~T[00:00:00]),
          started_to: DateTime.new!(Date.new!(year + 1, 1, 1), ~T[00:00:00])
        },
        scope: scope,
        load: [member: [:display_name]]
      )

    build(%{
      tag_definition_id: tag_definition_id,
      project_id: project.id,
      year: year,
      organization: Core.get_organization!(scope.tenant, scope: scope),
      sales_invoices: tagged.(documents.sales_invoices),
      cost_invoices: tagged.(documents.cost_invoices),
      sessions: sessions
    })
  end

  @doc """
  Lays out documents and sessions as rows sorted by month, each month closed by its total. A row
  with a note and no numbers tells of a gap.
  """
  @spec build(map()) :: [row()]
  def build(input) do
    (document_rows(:sales_invoices, input) ++
       document_rows(:cost_invoices, input) ++ people_rows(input))
    |> Enum.group_by(& &1.month)
    |> Enum.sort_by(fn {month, _rows} -> month end, Date)
    |> Enum.flat_map(fn {month, rows} ->
      total = total(month, rows)
      rows ++ hours_gap(total) ++ [total]
    end)
  end

  @doc "Writes the rows as a CSV file with a title, headers and a closing note."
  @spec to_csv([row()]) :: String.t()
  def to_csv(rows) do
    ([["Zestawienie do omówienia z doradcą"], @headers] ++
       Enum.map(rows, &cells/1) ++
       [
         [
           "Nie ujęto wypłat, składek, delegacji ani przelewów bez faktury. " <>
             "To nie jest gotowa ewidencja podatkowa."
         ]
       ])
    |> CSV.encode()
    |> Enum.join()
  end

  defp document_rows(kind, input) do
    invoices = Map.fetch!(input, kind)
    by_id = Map.new(invoices, &{&1.id, &1})

    for invoice <- invoices,
        %{amount: amount, date: date} <- entries(kind, invoice, input.organization),
        date.year == input.year,
        share <- CategoryTotals.split(amount, tags(invoice, by_id)),
        not Decimal.eq?(share.amount, 0),
        row <- document_row(kind, invoice, share, amount, input),
        do: Map.merge(empty_row(date), row)
  end

  defp entries(kind, invoice, organization) do
    IncomeEntries.build(
      Map.put(
        %{
          sales_invoices: [],
          cost_invoices: [],
          salaries: [],
          delegations: [],
          skipped_transactions: [],
          categories: %{}
        },
        kind,
        [invoice]
      ),
      organization,
      %{ibans: MapSet.new(), name: nil}
    )
  end

  # A correction without tags belongs where the invoice it corrects does.
  defp tags(%{entity_tags: []} = invoice, by_id) do
    case Map.pop(by_id, corrected_id(invoice)) do
      {nil, _by_id} -> []
      {corrected, by_id} -> tags(corrected, by_id)
    end
  end

  defp tags(invoice, _by_id), do: invoice.entity_tags

  defp corrected_id(%{corrected_invoice_id: id}), do: id
  defp corrected_id(%{original_invoice: %{id: id}}), do: id
  defp corrected_id(_invoice), do: nil

  defp document_row(kind, invoice, %{key: :unassigned}, _amount, _input),
    do: [%{name: number(kind, invoice), note: "Faktura bez projektu"}]

  # A share is positive also when the document lowers its side.
  defp document_row(kind, invoice, %{key: {_kind, id}} = share, amount, %{tag_definition_id: id} = input) do
    share = if Decimal.negative?(amount), do: Decimal.negate(share.amount), else: share.amount

    case kind do
      :sales_invoices ->
        [%{name: number(kind, invoice), revenue: share}]

      :cost_invoices ->
        [%{name: number(kind, invoice), cost: share, note: vat_gap(invoice, input.organization)}]
    end
  end

  defp document_row(_kind, _invoice, _share, _amount, _input), do: []

  defp number(:sales_invoices, invoice), do: invoice.invoice_number
  defp number(:cost_invoices, invoice), do: invoice.invoice_identifier || "(bez numeru)"

  defp vat_gap(%{vat_amount: nil}, %{is_vat_payer: true}), do: "Brak kwoty VAT, koszt brutto"
  defp vat_gap(_invoice, _organization), do: nil

  # A session counts in the month it started in, by the UTC clock it is stored with.
  defp people_rows(input) do
    finished = Enum.filter(input.sessions, & &1.end_datetime)

    for {{month, _member_id}, sessions} <-
          Enum.group_by(finished, &{month(&1.start_datetime), &1.member_id}),
        in_project = Enum.filter(sessions, &(&1.project_id == input.project_id)),
        in_project != [] do
      Map.merge(empty_row(month), %{
        name: hd(sessions).member.display_name,
        project_hours: hours(in_project),
        all_hours: hours(sessions)
      })
    end
  end

  defp hours(sessions) do
    sessions |> Enum.sum_by(& &1.duration) |> Decimal.div(3600) |> Decimal.round(2)
  end

  defp hours_gap(%{month: month, revenue: revenue, project_hours: hours}) do
    if Decimal.positive?(revenue) and Decimal.eq?(hours, 0),
      do: [%{empty_row(month) | name: "", note: "Przychód bez godzin"}],
      else: []
  end

  defp total(month, rows) do
    sum = fn field ->
      for %{^field => %Decimal{} = value} <- rows,
          reduce: Decimal.new(0),
          do: (sum -> Decimal.add(sum, value))
    end

    %{
      empty_row(month)
      | name: "Razem",
        revenue: sum.(:revenue),
        cost: sum.(:cost),
        project_hours: sum.(:project_hours),
        all_hours: sum.(:all_hours)
    }
  end

  defp empty_row(date) do
    %{
      month: month(date),
      name: nil,
      revenue: nil,
      cost: nil,
      project_hours: nil,
      all_hours: nil,
      note: nil
    }
  end

  defp month(date), do: Date.new!(date.year, date.month, 1)

  defp cells(row) do
    [Calendar.strftime(row.month, "%Y-%m"), text(row.name)] ++
      Enum.map([row.revenue, row.cost, row.project_hours, row.all_hours], &number/1) ++
      [text(row.note)]
  end

  defp number(nil), do: ""
  defp number(value), do: value |> Decimal.round(2) |> Decimal.to_string(:normal)

  # A spreadsheet would run such a text as a formula. The option of `CSV.encode/2` against it would
  # also turn negative amounts into text.
  defp text(<<first, _rest::binary>> = text) when first in ~c"=-+@\t\r", do: "'" <> text
  defp text(text), do: text || ""
end
