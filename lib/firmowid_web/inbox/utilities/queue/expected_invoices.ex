defmodule FirmowidWeb.Inbox.Utilities.Queue.ExpectedInvoices do
  @moduledoc """
  Invoice forecasts whose day has come or comes within a week, issued with one click.

  Without a KSeF connection the click leads to the forecast's page, where the invoice can be issued
  outside KSeF.
  """
  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format, only: [money: 1, short_legal_forms: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Ksef
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  @doc "The open forecasts planned for `today`, earlier or within the next week."
  @spec items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(scope, today) do
    case Invoicing.list_expected_invoices!(
           %{open: true, date_to: Date.add(today, Item.soon_days())},
           scope: scope,
           load: [:buyer_display_name_label],
           page: false
         ) do
      [] ->
        []

      expected ->
        connected? = Ksef.connected?(scope)
        Enum.map(expected, &item(&1, today, connected?))
    end
  end

  defp item(expected, today, connected?) do
    page = InvoicingNavigation.expected_invoice_show_path(expected)

    Map.merge(
      %{
        id: "expected-invoice-#{expected.id}",
        section: Item.section_by_due(expected.issue_date, today),
        category: :sales,
        side: :sales,
        due_on: expected.issue_date,
        icon: if(expected.recurring_invoice_id, do: "repeat", else: "file-text"),
        title: gettext("Invoice to issue"),
        amount: money(expected.amount),
        income?: true,
        context: nil,
        person: short_legal_forms(expected.buyer_display_name_label),
        facts: [
          %{
            label: gettext("Planned issue date"),
            value: Calendar.strftime(expected.issue_date, "%d.%m.%Y")
          },
          %{label: gettext("Item"), value: Enum.map_join(expected.items, ", ", & &1.name)},
          %{
            label: gettext("Payment term"),
            value: ngettext("%{count} day", "%{count} days", expected.payment_days)
          }
        ],
        note: note(expected, today, connected?),
        page: %{label: gettext("Open the forecast"), href: page}
      },
      steps(expected, page, connected?)
    )
  end

  defp steps(expected, _page, true) do
    %{
      decisions: [
        %{
          action: :issue_expected_invoice,
          record_id: expected.id,
          label: pgettext("expected invoice", "Issue"),
          primary?: true
        },
        %{
          action: :skip_expected_invoice,
          record_id: expected.id,
          label: gettext("Skip this invoice"),
          primary?: false
        }
      ]
    }
  end

  defp steps(_expected, page, false), do: %{action: pgettext("expected invoice", "Issue"), href: page}

  defp note(_expected, _today, false), do: gettext("KSeF is not connected, so check the invoice before you issue it.")

  defp note(expected, today, true) do
    gettext(
      "The invoice gets today's issue date, %{date}, the payment date %{due_date} and goes to KSeF.",
      date: Calendar.strftime(today, "%d.%m.%Y"),
      due_date: Calendar.strftime(Date.add(today, expected.payment_days), "%d.%m.%Y")
    )
  end
end
