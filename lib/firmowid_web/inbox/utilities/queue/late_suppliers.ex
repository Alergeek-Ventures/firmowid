defmodule FirmowidWeb.Inbox.Utilities.Queue.LateSuppliers do
  @moduledoc """
  Suppliers who invoice nearly every month but have not in the month being closed, told from the
  dates of their invoices alone, so also when no transfer was sent to them.
  """

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format, only: [short_legal_forms: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Ksef
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  require Ash.Query

  # A regular supplier invoiced in this many of the months before the closed one.
  @rhythm_months 6
  @min_months 5

  # How long after the latest day a supplier has invoiced on the next invoice is still on its way.
  @margin_days 3

  @corrections [:kor, :kor_zal, :kor_roz]

  @doc """
  One question per supplier whose invoice is late. Only with KSeF connected: a company without it
  adds its cost invoices by hand, often all at once, so every supplier would seem late until then.
  """
  @spec items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(scope, today) do
    if Ksef.connected?(scope) do
      closed = Item.closing_month(today)

      for {nip, [last | _] = invoices} <- invoices_by_supplier(scope, closed, today),
          nip != nil,
          latest_day = late_since_day(Enum.map(invoices, & &1.issue_date), closed, today),
          do: item("late-supplier-#{nip}-#{closed}", last, latest_day, closed)
    else
      []
    end
  end

  # The latest invoice of each supplier comes first. Corrections follow no rhythm; the type is
  # compared here, as in SQL `not in` would also drop the invoices without one.
  defp invoices_by_supplier(scope, closed, today) do
    %{date_from: Date.shift(closed, month: -@rhythm_months), date_to: today}
    |> Invoicing.list_cost_invoices!(
      scope: scope,
      query:
        CostInvoice
        |> Ash.Query.filter(not is_nil(seller_nip))
        |> Ash.Query.select([
          :seller,
          :seller_display_name,
          :seller_nip,
          :issue_date,
          :invoice_type
        ])
        |> Ash.Query.sort(issue_date: :desc, id: :desc)
    )
    |> Enum.reject(&(&1.invoice_type in @corrections))
    |> Enum.group_by(&IdentifierNormalization.normalize_tax_id(&1.seller_nip, "PL"))
  end

  # The day of the month a regular supplier has always invoiced by, once it passed without an
  # invoice; `nil` for a supplier who is not late. One silent also in the month before is taken
  # for a former supplier.
  defp late_since_day([last_date | _] = dates, closed, today) do
    months = dates |> Enum.map(&Date.beginning_of_month/1) |> Enum.uniq()
    day = dates |> Enum.map(& &1.day) |> Enum.max()
    deadline = Date.add(closed, min(day, Date.days_in_month(closed)) - 1 + @margin_days)

    if Date.beginning_of_month(last_date) == Date.shift(closed, month: -1) and
         length(months) >= @min_months and Date.after?(today, deadline),
       do: day
  end

  defp item(id, last_invoice, latest_day, closed) do
    supplier = short_legal_forms(last_invoice.seller_display_name || last_invoice.seller)

    %{
      id: id,
      section: :month,
      category: :transactions,
      side: :cost,
      icon: "file-clock",
      # Without the month: an invoice issued in December is often the one for November.
      title: gettext("No monthly invoice yet"),
      context: nil,
      person: supplier,
      facts: [
        # The row may cut the name short.
        %{label: gettext("Supplier"), value: supplier},
        %{
          label: pgettext("supplier's invoices", "So far"),
          value: gettext("on day %{day} of the month at the latest", day: latest_day)
        },
        %{
          label: gettext("Last invoice"),
          value: TimeFormatter.format_date(last_invoice.issue_date)
        }
      ],
      note:
        gettext(
          "This supplier invoices nearly every month, and Firmowid has no invoice from them since the start of %{month}. Once one arrives, this item goes away on its own.",
          month: TimeFormatter.format_date(closed, "MMMM")
        ),
      not_this: gettext("There will be no invoice"),
      page: %{
        label: gettext("Open the last invoice"),
        href: InvoicingNavigation.cost_invoice_show_path(last_invoice)
      }
    }
  end
end
