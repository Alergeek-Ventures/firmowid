defmodule FirmowidWeb.Inbox.Utilities.Queue.Stripe do
  @moduledoc "Stripe payments and refunds whose invoices the integration could not settle, or just corrected."

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format,
    only: [short_legal_forms: 1]

  alias Firmowid.Invoicing
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation

  # Every unresolved Stripe problem is listed; a thousand is more than a company leaves open.
  @problems_limit 1000

  @doc """
  The payments without an invoice and refunds without a correction, and for a week each
  correction the integration issued, to look over; each stays until the company puts it aside.
  """
  @spec items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(scope, today) do
    payments =
      Invoicing.list_stripe_payments!(
        scope: scope,
        query: [filter: [status: [in: [:untaxed, :failed]]]],
        page: [limit: @problems_limit]
      ).results

    refunds =
      Invoicing.list_stripe_refunds!(
        scope: scope,
        query: [filter: [status: [in: [:manual, :failed]]]],
        load: [stripe_payment: [:sales_invoice]],
        page: [limit: @problems_limit]
      ).results

    # A corrected refund is written last when its correction is issued, so `updated_at` is when
    # the integration corrected it.
    corrections =
      Invoicing.list_stripe_refunds!(
        scope: scope,
        query: [
          filter: [
            status: :corrected,
            updated_at: [greater_than: DateTime.new!(Date.add(today, -7), ~T[00:00:00])]
          ]
        ],
        load: [stripe_payment: [:sales_invoice]],
        page: [limit: 50]
      ).results

    Enum.map(payments, &payment_item/1) ++
      Enum.map(refunds ++ corrections, &refund_item/1)
  end

  defp payment_item(payment) do
    %{
      id: "stripe-payment-#{payment.id}-#{payment.status}",
      section: :month,
      category: :sales,
      side: :sales,
      icon: "credit-card",
      title: gettext("Stripe payment of %{amount} without an invoice", amount: amount(payment)),
      context: payment_problem(payment.status),
      person: nil,
      action: gettext("Check"),
      href: SettingsNavigation.stripe_history_path(:problems, "platnosc-#{payment.id}")
    }
  end

  defp payment_problem(:untaxed),
    do: gettext("no invoice: Stripe charged no VAT, set the tax in Stripe and issue it by hand")

  defp payment_problem(:failed),
    do: gettext("the invoice could not be issued: fix the cause in Stripe and issue it again, or issue it by hand")

  defp refund_item(%{status: :corrected} = refund) do
    %{
      id: "stripe-correction-#{refund.id}",
      section: :month,
      category: :sales,
      side: :sales,
      icon: "credit-card",
      title:
        gettext("Correction %{number} after a Stripe refund",
          number: refund.sales_invoice.invoice_number
        ),
      context:
        gettext("refunded %{amount} on %{date}",
          amount: amount(refund),
          date: Calendar.strftime(refund.refunded_at, "%d.%m.%Y")
        ),
      person: buyer(refund.stripe_payment),
      action: gettext("Check"),
      href: InvoicingNavigation.sales_invoice_show_path(refund.sales_invoice)
    }
  end

  defp refund_item(refund) do
    %{
      id: "stripe-refund-#{refund.id}-#{refund.status}",
      section: :month,
      category: :sales,
      side: :sales,
      icon: "credit-card",
      title: gettext("Stripe refund of %{amount} without a correction", amount: amount(refund)),
      context: refund_problem(refund),
      person: buyer(refund.stripe_payment),
      action: gettext("Check"),
      href: SettingsNavigation.stripe_history_path(:problems, "zwrot-#{refund.id}")
    }
  end

  defp refund_problem(%{status: :failed}), do: gettext("the correction could not be issued, correct the invoice by hand")

  defp refund_problem(%{manual_reason: :no_invoice}),
    do: gettext("correct the invoice by hand: Firmowid did not issue it")

  defp refund_problem(%{manual_reason: :no_credit_note}),
    do: gettext("correct the invoice by hand: Stripe does not say which lines went back without a credit note")

  defp refund_problem(%{manual_reason: :credit_note_lines}),
    do: gettext("correct the invoice by hand: the credit note has lines the invoice does not have")

  defp refund_problem(%{manual_reason: :advance_invoice}),
    do: gettext("correct the invoice by hand: Firmowid does not correct advance invoices")

  defp amount(record), do: record.currency |> Money.new(record.amount) |> Money.to_string!(minimum_grouping_digits: 1)

  defp buyer(%{sales_invoice: %{buyer_display_name: name}}), do: short_legal_forms(name)
  defp buyer(_payment), do: nil
end
