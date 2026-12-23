defmodule FirmowidWeb.Inbox.Utilities.Queue.ProFormas do
  @moduledoc """
  Pro formas without an invoice made from them.

  A pro forma is no invoice: once the client pays it, one has to be issued by the 15th of the
  next month (art. 106i of the VAT Act). One past its date without a payment is only cleaned up.
  """

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format,
    only: [money: 1, short_legal_forms: 1, transfer_facts: 2]

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.RecommendationThresholds
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  @doc "The pro formas that one of the `unmatched` transfers pays, and those past their date."
  @spec items([Transaction.t()], Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(unmatched, scope, today) do
    pro_formas =
      Invoicing.list_pro_formas!(%{},
        scope: scope,
        query: [filter: [sales_invoice_id: [is_nil: true]]],
        load: [:buyer_display_name_label]
      )

    payments =
      for {document, transaction, _score} <-
            InvoiceMatching.recommendations_for(
              Enum.map(pro_formas, &Document.for_matching/1),
              unmatched,
              fn _pro_forma, _transaction -> false end,
              RecommendationThresholds.high_threshold()
            ),
          into: %{},
          do: {document.id, transaction}

    pro_formas
    |> Enum.filter(&(is_map_key(payments, &1.id) or Date.before?(&1.due_date, today)))
    |> Enum.map(&item(&1, payments[&1.id], today))
  end

  defp item(pro_forma, nil, _today) do
    amount = money(pro_forma.amount)

    %{
      id: "pro-forma-unpaid-#{pro_forma.id}",
      section: :month,
      category: :sales,
      side: :sales,
      icon: "file-chart-column",
      title: gettext("Pro forma %{number} without a payment", number: pro_forma.number),
      amount: amount,
      context: nil,
      person: short_legal_forms(pro_forma.buyer_display_name_label),
      facts: [
        %{label: gettext("Issued"), value: Calendar.strftime(pro_forma.issue_date, "%d.%m.%Y")},
        %{
          label: gettext("Payment date"),
          value: Calendar.strftime(pro_forma.due_date, "%d.%m.%Y")
        },
        %{label: gettext("Amount"), value: amount}
      ],
      note: gettext("If the client gave up, delete it. It counts neither towards sales nor taxes."),
      page: %{
        label: gettext("Open the pro forma"),
        href: InvoicingNavigation.pro_forma_show_path(pro_forma)
      },
      decisions: [
        %{
          action: :delete_pro_forma,
          record_id: pro_forma.id,
          label: gettext("Delete"),
          confirm: gettext("Delete pro forma %{number}?", number: pro_forma.number),
          primary?: true
        }
      ]
    }
  end

  defp item(pro_forma, payment, today) do
    invoice_by = %{Date.shift(Date.beginning_of_month(payment.booking_date), month: 1) | day: 15}
    urgent? = Date.diff(invoice_by, today) <= Item.soon_days()

    %{
      id: "pro-forma-paid-#{pro_forma.id}-#{payment.id}",
      section: if(urgent?, do: Item.section_by_due(invoice_by, today), else: :month),
      category: :sales,
      side: :sales,
      due_on: if(urgent?, do: invoice_by),
      icon: "file-chart-column",
      title: gettext("Issue an invoice for the payment"),
      amount: money(payment.amount),
      income?: true,
      context: nil,
      person: short_legal_forms(pro_forma.buyer_display_name_label),
      facts:
        [
          %{label: gettext("Pro forma"), value: pro_forma.number},
          %{label: gettext("Issue by"), value: Calendar.strftime(invoice_by, "%d.%m.%Y")}
        ] ++ transfer_facts(payment, :sales),
      action: gettext("Issue"),
      href: InvoicingNavigation.pro_forma_show_path(pro_forma)
    }
  end
end
