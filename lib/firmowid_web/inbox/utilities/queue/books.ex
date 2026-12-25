defmodule FirmowidWeb.Inbox.Utilities.Queue.Books do
  @moduledoc """
  What the company's books wait for: invoices to pay or to be paid, and transfers to match.

  Each transfer belongs to one item. An invoice takes the one that fits it first, then an expected
  payment (`ExpectedPayments`); those left miss an invoice (`MissingInvoices`) or pay a pro forma
  (`ProFormas`).
  """

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format,
    only: [money: 1, plain_amount: 1, short_legal_forms: 1, transfer_facts: 2]

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SellerAccount
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.LocalDate
  alias FirmowidWeb.Inbox.Utilities.Queue.ExpectedPayments
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Inbox.Utilities.Queue.MissingInvoices
  alias FirmowidWeb.Inbox.Utilities.Queue.ProFormas
  alias FirmowidWeb.Inbox.Utilities.Queue.Stripe
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  require Ash.Query

  @doc "The items of the books, for admins and accountants."
  @spec items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(scope, today) do
    pending = InvoiceMatching.list_pending_transactions(scope, [:bank_account])
    refused = refused(scope)
    recommendations = recommendations(pending, refused, scope)

    invoices =
      sales_invoice_items(scope, today, recommendations) ++
        cost_invoice_items(scope, today, recommendations)

    unmatched = without_taken(pending, recommendations)
    expected = ExpectedPayments.with_transfers(unmatched, refused, scope, today)
    unmatched = without_taken(unmatched, expected)

    invoices ++
      Enum.map(expected, &ExpectedPayments.item(&1, today)) ++
      recommended_match_items(recommendations, invoices) ++
      MissingInvoices.items(unmatched, scope, today) ++
      ProFormas.items(unmatched, scope, today) ++
      Stripe.items(scope, today) ++
      skipped_ksef_invoice_items(scope)
  end

  defp without_taken(transactions, pairs) do
    taken = for {_record, %{id: id}} <- pairs, into: MapSet.new(), do: id
    Enum.reject(transactions, &MapSet.member?(taken, &1.id))
  end

  # The items put aside for good; of a payment offered for a record, it means they do not belong
  # together.
  defp refused(scope) do
    for %{until: nil, item_id: id} <- Core.list_inbox_snoozes!(scope: scope),
        into: MapSet.new(),
        do: id
  end

  # Pending invoices with the payment that fits each.
  defp recommendations(pending, refused, scope) do
    refused? = fn invoice, transaction ->
      MapSet.member?(refused, match_id(invoice, transaction)) or
        MapSet.member?(refused, overdue_match_id(invoice, transaction))
    end

    pairs =
      for {invoice, transaction, _score} <-
            InvoiceMatching.recommendations(
              pending,
              refused?,
              scope,
              RecommendationThresholds.high_threshold()
            ),
          do: {invoice, transaction}

    # The lines are shown only of the invoices that got a payment.
    sales_invoices = for {%SalesInvoice{} = invoice, _transaction} <- pairs, do: invoice

    with_lines =
      sales_invoices
      |> Ash.load!([sales_invoice_items: [:name]], scope: scope)
      |> Map.new(&{&1.id, &1})

    Enum.map(pairs, fn {invoice, transaction} ->
      {Map.get(with_lines, invoice.id, invoice), transaction}
    end)
  end

  # An overdue sales invoice waits for the client's payment, or for a payment to be confirmed.
  defp sales_invoice_items(scope, today, recommendations) do
    recommended =
      Map.new(recommendations, fn {invoice, transaction} -> {invoice.id, transaction} end)

    %{overdue_on: today, submission: :confirmed}
    |> Invoicing.list_sales_invoices!(
      query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
      scope: scope,
      load: [
        :effective_due_date,
        :effective_amount_due,
        :effective_buyer_display_name_label,
        sales_invoice_items: [:name]
      ]
    )
    |> Enum.map(fn invoice ->
      case recommended[invoice.id] do
        nil ->
          %{
            id: "overdue-sales-#{invoice.id}",
            section: :today,
            category: :sales,
            side: :sales,
            due_on: invoice.effective_due_date,
            icon: "file-chart-column",
            title: gettext("The client has not paid %{number}", number: invoice_number(invoice)),
            amount: money(invoice_amount(invoice)),
            context: nil,
            person: counterparty_name(invoice),
            invoice: invoice_sheet(invoice, nil),
            action: gettext("Check"),
            href: invoice_show_path(invoice)
          }

        transaction ->
          invoice |> match_item(transaction) |> Map.merge(overdue_match(invoice, transaction))
      end
    end)
  end

  @cost_loads [
    :effective_due_date,
    :effective_amount,
    :effective_seller_display_name,
    :effective_seller,
    :effective_seller_nip,
    :effective_account_number,
    :invoice_source,
    :latest_correction_invoice
  ]

  # Cost invoices to pay, from a week before their due date until a payment is matched.
  # A payment that already arrived for one not due yet is only to be matched, with the others.
  defp cost_invoice_items(scope, today, recommendations) do
    recommended =
      Map.new(recommendations, fn {invoice, transaction} -> {invoice.id, transaction} end)

    invoices =
      Invoicing.list_cost_invoices!(
        %{overdue_on: Date.add(today, Item.soon_days() + 1), merge_corrections: true},
        scope: scope,
        load: @cost_loads
      )

    account_changes = SellerAccount.changes(invoices, scope)

    Enum.flat_map(invoices, fn invoice ->
      late? = Date.before?(invoice.effective_due_date, today)

      case recommended[invoice.id] do
        nil ->
          [payable_item(invoice, account_changes[invoice.id], late?, today)]

        transaction when late? ->
          [invoice |> match_item(transaction) |> Map.merge(overdue_match(invoice, transaction))]

        _matched_with_the_others ->
          []
      end
    end)
  end

  @doc """
  The skipped costs past their due date, last changed first, in the shape the inbox gives the ones
  it shows (`Firmowid.Invoicing.InboxCosts`).
  """
  @spec skipped_costs(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def skipped_costs(scope, today) do
    %{reconciliation: :skipped, merge_corrections: true}
    |> Invoicing.list_cost_invoices!(
      scope: scope,
      query: [sort: [updated_at: :desc]],
      load: @cost_loads
    )
    |> Enum.filter(&(&1.effective_due_date && Date.before?(&1.effective_due_date, today)))
    |> Enum.map(&payable_item(&1, nil, true, today))
  end

  defp overdue_match(invoice, transaction) do
    %{
      id: overdue_match_id(invoice, transaction),
      section: :today,
      category: if(side(invoice) == :sales, do: :sales, else: :payments),
      due_on: invoice.effective_due_date
    }
  end

  # An overdue invoice is a new stage: putting it aside before its due date does not hide it after.
  defp payable_item(invoice, account_change, late?, today) do
    amount = money(invoice_amount(invoice))

    %{
      id: if(late?, do: "overdue-cost-#{invoice.id}", else: "due-cost-#{invoice.id}"),
      section: Item.section_by_due(invoice.effective_due_date, today),
      category: :payments,
      side: :cost,
      due_on: invoice.effective_due_date,
      overdue_cost: if(late?, do: overdue_cost(invoice, today)),
      icon: "file-chart-column",
      title: payable_title(invoice),
      amount: amount,
      context: nil,
      person: counterparty_name(invoice),
      facts:
        Enum.filter(
          [
            copied(gettext("Recipient"), invoice.effective_seller),
            copied(gettext("Account"), invoice.effective_account_number),
            %{
              label: gettext("Amount"),
              value: amount,
              copy: plain_amount(invoice_amount(invoice))
            },
            copied(gettext("Title"), CostInvoice.transfer_title(invoice))
          ],
          & &1
        ),
      account_warning:
        account_change &&
          %{
            change: account_change,
            read_from_document?: invoice.invoice_source == "document"
          },
      note: payable_note(invoice, account_change),
      invoice: invoice_sheet(invoice, nil),
      action: gettext("Pay")
    }
  end

  # Details read from a document may be misread; those from KSeF are the seller's own. The warning
  # about a changed account says what to check, and nothing beside it may sound calm.
  defp payable_note(%{invoice_source: "document"}, nil),
    do: gettext("Always verify the copied details against the invoice!")

  defp payable_note(_invoice, nil), do: gettext("Once you pay, Firmowid matches the transfer on its own.")

  defp payable_note(_invoice, _account_change), do: nil

  # A cost already overdue when it reached Firmowid, mostly with a KSeF import, was often paid
  # outside of it. KSeF invoices without a term are due on their issue date, so for two weeks
  # an overdue one counts as fresh.
  defp overdue_cost(%{effective_due_date: due_on, inserted_at: inserted_at} = invoice, today) do
    arrived_on = LocalDate.of(inserted_at)
    late? = Date.before?(due_on, arrived_on) and Date.diff(today, due_on) > 14

    %{
      id: invoice.id,
      arrived_late_on: if(late?, do: arrived_on),
      changed_on: LocalDate.of(invoice.updated_at)
    }
  end

  # From how many costs that arrived overdue the inbox offers to go through them together.
  @many_arrived_late 5

  @doc """
  The offer to go through the waiting costs that arrived overdue with the assistant, when there are
  many: it explains them and skips those settled outside Firmowid together
  (`Firmowid.Invoicing.InboxCosts`). Its id names the day the last of them arrived, so an offer the
  company put aside comes back early only when another import brings such costs. `put_aside_ids`
  hold it aside also once the last to arrive is settled and older ones remain.
  """
  @spec arrived_late_offer([Item.t()], [String.t()]) :: [Item.t()]
  def arrived_late_offer(waiting, put_aside_ids) do
    late = Enum.filter(waiting, & &1[:overdue_cost][:arrived_late_on])

    if length(late) < @many_arrived_late do
      []
    else
      last = late |> Enum.map(& &1.overdue_cost.arrived_late_on) |> Enum.max(Date)
      # Ids that differ in an ISO date alone sort by that date.
      put_aside_ids = Enum.filter(put_aside_ids, &String.starts_with?(&1, "arrived-late-"))

      [
        %{
          id: Enum.max(["arrived-late-#{last}" | put_aside_ids]),
          section: :today,
          category: :payments,
          due_on: late |> Enum.map(& &1.due_on) |> Enum.min(Date),
          icon: "message-square",
          title:
            ngettext(
              "%{count} old overdue cost",
              "%{count} old overdue costs",
              length(late)
            ),
          context: gettext("The assistant will explain where they came from and help you skip those already paid."),
          person: nil,
          action: pgettext("inbox item, asks the assistant", "Ask"),
          question: gettext("Why does my inbox have old overdue costs, and what should I do with them?")
        }
      ]
    end
  end

  defp copied(_label, value) when value in [nil, ""], do: nil
  defp copied(label, value), do: %{label: label, value: value, copy: value}

  # The amount, term and seller come from the corrections (`CostInvoice.effective_*`), so the
  # title names the latest one next to the corrected invoice that payments are matched to.
  defp payable_title(%{latest_correction_invoice: %{} = correction} = invoice) do
    gettext("Invoice %{number} after correction %{correction}",
      number: invoice_number(invoice),
      correction: correction.invoice_identifier
    )
  end

  defp payable_title(invoice), do: gettext("Invoice %{number}", number: invoice_number(invoice))

  # Payments that fit an invoice so surely that its page would recommend them. Overdue invoices
  # offer theirs in their own rows.
  defp recommended_match_items(recommendations, invoices) do
    offered = MapSet.new(invoices, & &1.id)

    for {invoice, transaction} <- recommendations,
        not MapSet.member?(offered, overdue_match_id(invoice, transaction)),
        do: match_item(invoice, transaction)
  end

  defp match_item(invoice, transaction) do
    side = side(invoice)

    %{
      id: match_id(invoice, transaction),
      section: :month,
      category: :transactions,
      side: side,
      icon: "arrow-left-right",
      bank: transaction.bank_account,
      title:
        if(side == :sales,
          do: gettext("Payment matches %{number}", number: invoice_number(invoice)),
          else: gettext("Transfer matches %{number}", number: invoice_number(invoice))
        ),
      amount: money(transaction.amount),
      income?: side == :sales,
      context: nil,
      person: counterparty_name(invoice),
      facts: transfer_facts(transaction, side),
      invoice: invoice_sheet(invoice, transaction),
      not_this: gettext("Not this invoice"),
      decisions: [
        %{
          action: :confirm_match,
          record_id: "#{side}:#{invoice.id}:#{transaction.id}",
          label: gettext("Confirm"),
          primary?: true
        }
      ]
    }
  end

  defp match_id(invoice, transaction), do: "match-#{invoice.id}-#{transaction.id}"

  # The payment of an overdue invoice is a stage of its own, which putting either the invoice or
  # the earlier recommendation aside until a day does not hide.
  defp overdue_match_id(invoice, transaction), do: "overdue-#{side(invoice)}-#{invoice.id}-#{transaction.id}"

  # As many names as tell what the invoice is for.
  @sheet_lines 3

  # What the opened row shows of the invoice; `matching` names what agrees with the transfer.
  defp invoice_sheet(invoice, transaction) do
    %{
      number: invoice_number(invoice),
      issued_on: invoice.issue_date,
      side: side(invoice),
      party: counterparty_name(invoice),
      total: money(invoice_amount(invoice)),
      due_on: invoice.effective_due_date,
      href: invoice_show_path(invoice),
      lines: invoice |> invoice_lines() |> Enum.take(@sheet_lines),
      matching: if(transaction, do: matching(invoice, transaction), else: [])
    }
  end

  defp matching(invoice, transaction) do
    number = letters_and_digits(invoice_number(invoice))
    title = letters_and_digits(transaction.remittance_information_unstructured || "")
    party = CounterpartyDetection.normalize_name(counterparty_name(invoice))

    other_side =
      CounterpartyDetection.normalize_name(
        if(side(invoice) == :sales, do: transaction.debtor_name, else: transaction.creditor_name)
      )

    Enum.filter([:number, :party, :total], fn
      :number -> number != "" and String.contains?(title, number)
      :party -> party != nil and other_side != nil and String.contains?(other_side, party)
      :total -> Money.equal?(Money.abs(invoice_amount(invoice)), Money.abs(transaction.amount))
    end)
  end

  defp invoice_lines(%CostInvoice{items_list: items}), do: for(%{"name" => name} <- items, is_binary(name), do: name)

  defp invoice_lines(%SalesInvoice{sales_invoice_items: items}), do: Enum.map(items, & &1.name)

  defp letters_and_digits(text), do: text |> String.downcase() |> String.replace(~r/[^\p{L}\p{N}]/u, "")

  defp side(%CostInvoice{}), do: :cost
  defp side(%SalesInvoice{}), do: :sales

  # A sales invoice's buyer owes its amount due, which its charges and deductions adjust.
  defp invoice_amount(%SalesInvoice{} = invoice), do: invoice.effective_amount_due
  defp invoice_amount(%CostInvoice{} = invoice), do: invoice.effective_amount

  defp invoice_number(%SalesInvoice{} = invoice), do: invoice.invoice_number
  defp invoice_number(%CostInvoice{} = invoice), do: invoice.invoice_identifier || invoice.id

  defp invoice_show_path(%SalesInvoice{} = invoice), do: InvoicingNavigation.sales_invoice_show_path(invoice)

  defp invoice_show_path(%CostInvoice{} = invoice), do: InvoicingNavigation.cost_invoice_show_path(invoice)

  defp counterparty_name(%SalesInvoice{} = invoice), do: short_legal_forms(invoice.effective_buyer_display_name_label)

  defp counterparty_name(%CostInvoice{} = invoice),
    do: short_legal_forms(invoice.effective_seller_display_name || invoice.effective_seller)

  # A sales invoice issued outside Firmowid that the KSeF import could not record yet
  # (`Firmowid.Invoicing.SkippedKsefSalesInvoice`). Engineers get the cause and the
  # item goes away once a later import records the invoice, so it only tells the company that
  # the invoice arrived and is still being processed.
  defp skipped_ksef_invoice_items(scope) do
    [scope: scope]
    |> Invoicing.list_skipped_ksef_sales_invoices!()
    |> Enum.map(fn invoice ->
      %{
        id: "ksef-skipped-#{invoice.id}",
        section: :info,
        category: :sales,
        side: :sales,
        icon: "file-clock",
        # Its number, amount and buyer tell the company which invoice it is.
        title:
          Enum.join(
            [
              invoice.invoice_number,
              invoice.currency |> Money.new(invoice.gross_total) |> Money.to_string!()
            ],
            " · "
          ),
        context:
          gettext("from %{date} · processing, appears soon",
            date: Calendar.strftime(invoice.issue_date, "%d.%m.%Y")
          ),
        person: invoice.buyer_name
      }
    end)
  end
end
