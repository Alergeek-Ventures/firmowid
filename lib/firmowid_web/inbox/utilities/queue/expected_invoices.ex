defmodule FirmowidWeb.Inbox.Utilities.Queue.ExpectedInvoices do
  @moduledoc """
  Invoice forecasts whose day has come or comes within a week, issued with one click, those Firmowid
  could not issue by itself, and the invoices it did issue in the last week.

  Without a KSeF connection the click leads to the forecast's page, where the invoice can be issued
  outside KSeF.
  """
  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format, only: [money: 1, short_legal_forms: 1]
  import FirmowidWeb.Invoicing.FormHelpers, only: [messages_text: 1]

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice.IssueFailure
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.Ksef
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  @doc "The open forecasts a person has to issue by the end of the next week, and those issued automatically."
  @spec items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(scope, today), do: open_items(scope, today) ++ issued_items(scope, today)

  defp open_items(scope, today) do
    %{open: true, date_to: Date.add(today, Item.soon_days())}
    |> Invoicing.list_expected_invoices!(
      scope: scope,
      load: [:buyer_display_name_label, :recurring_invoice],
      page: false
    )
    |> with_automatic_nights(scope)
    # Its day has not come yet, so there is nothing for a person to do.
    |> Enum.reject(fn {expected, night} ->
      night && is_nil(expected.issue_failure) && Date.after?(expected.issue_date, today)
    end)
    |> case do
      [] ->
        []

      planned ->
        numbers =
          if Ksef.connected?(scope),
            do: planned |> Enum.map(&elem(&1, 0)) |> next_numbers(scope, today),
            else: %{}

        for {expected, night} <- planned,
            do: expected |> item(today, numbers[expected.buyer_type]) |> add_night(night)
    end
  end

  defp with_automatic_nights([], _scope), do: []

  defp with_automatic_nights(expected, scope) do
    plan = Core.get_organization!(scope.tenant, scope: scope).billing_plan
    Enum.map(expected, &{&1, Occurrences.automatic_on(&1, &1.recurring_invoice, plan)})
  end

  defp add_night(item, nil), do: item

  defp add_night(item, night) do
    automatic =
      gettext("Firmowid will also try to issue it by itself early on %{date}.",
        date: Calendar.strftime(night, "%d.%m.%Y")
      )

    Map.update!(item, :note, &"#{&1} #{automatic}")
  end

  # Nobody was there when it went to KSeF, so the inbox says it did.
  defp issued_items(scope, today) do
    issued = [
      issued_automatically: true,
      sales_invoice: [issue_date: [greater_than: Date.add(today, -Item.soon_days())]]
    ]

    for %{sales_invoice: %{invoice_number: number} = invoice} = expected when is_binary(number) <-
          Invoicing.list_expected_invoices!(%{open: false},
            scope: scope,
            load: [:buyer_display_name_label, :sales_invoice],
            page: false,
            query: [filter: issued]
          ) do
      %{
        id: "expected-invoice-issued-#{expected.id}",
        section: :info,
        category: :sales,
        side: :sales,
        icon: "repeat",
        title: gettext("Invoice %{number} was issued automatically", number: number),
        amount: money(expected.amount),
        income?: true,
        context: nil,
        person: short_legal_forms(expected.buyer_display_name_label),
        page: %{
          label: gettext("Open the invoice"),
          href: InvoicingNavigation.sales_invoice_show_path(invoice)
        }
      }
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

  defp item(%{issue_failure: [_ | _]} = expected, today, number) do
    page = InvoicingNavigation.expected_invoice_show_path(expected)
    by_hand = expected |> Map.put(:issue_failure, nil) |> item(today, number)

    reason = %{
      label: pgettext("sales invoice settlement", "Reason"),
      value: messages_text(IssueFailure.load(expected.issue_failure))
    }

    by_hand
    |> Map.merge(%{
      # Another reason is a new problem, also when the previous one was hidden.
      id: "expected-invoice-failure-#{expected.id}-#{:erlang.phash2(expected.issue_failure)}",
      section: :fix,
      title: gettext("The invoice could not be issued"),
      facts: [reason | by_hand.facts],
      page: %{label: gettext("Open the forecast"), href: page}
    })
    |> Map.merge(correction(expected, number))
    |> Map.replace_lazy(:decisions, fn decisions ->
      Enum.map(decisions, &%{&1 | primary?: false})
    end)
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

  # Without KSeF the reason is not in the forecast, so its page is where to go on.
  defp correction(_expected, nil), do: %{}

  defp correction(expected, _number) do
    %{
      note: gettext("The invoice got no number and did not go to KSeF. Correct the forecast, and then issue it."),
      action: pgettext("expected invoice", "Correct"),
      href: InvoicingNavigation.expected_invoice_edit_path(expected)
    }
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
