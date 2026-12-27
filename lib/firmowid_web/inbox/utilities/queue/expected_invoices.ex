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
        numbers = if Ksef.connected?(scope), do: next_numbers(expected, scope, today), else: %{}
        Enum.map(expected, &item(&1, today, numbers[&1.buyer_type]))
    end
  end

  # The numbers issuing gives (`Firmowid.Invoicing.Actions.InvoiceFromExpected`), by kind of buyer.
  # Each item names the next one, so after one is issued the others follow.
  defp next_numbers(expected, scope, today) do
    for buyer_type <- expected |> Enum.map(& &1.buyer_type) |> Enum.uniq(), into: %{} do
      [number | _] =
        Invoicing.get_next_numbers_for_series(today, [scope: scope], buyer_type: buyer_type)

      {buyer_type, number}
    end
  end

  defp item(expected, today, number) do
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
        note: note(expected, today, number),
        page: %{label: gettext("Open the forecast"), href: page}
      },
      steps(expected, page, number)
    )
  end

  defp steps(expected, _page, number) when is_binary(number) do
    %{
      decisions: [
        %{
          action: :issue_expected_invoice,
          record_id: expected.id,
          seen_updated_at: expected.updated_at,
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

  defp steps(_expected, page, nil), do: %{action: pgettext("expected invoice", "Issue"), href: page}

  defp note(_expected, _today, nil), do: gettext("KSeF is not connected, so check the invoice before you issue it.")

  defp note(expected, today, number) do
    gettext(
      "The invoice gets the number %{number}, today's date and the payment date %{due_date}, and goes to KSeF.",
      number: number,
      due_date: Calendar.strftime(Date.add(today, expected.payment_days), "%d.%m.%Y")
    )
  end
end
