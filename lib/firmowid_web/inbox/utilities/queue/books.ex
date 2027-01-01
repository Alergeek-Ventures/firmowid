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

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Agreement
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SellerAccount
  alias Firmowid.LocalDate
  alias FirmowidWeb.Inbox.Utilities.Queue.ExpectedInvoices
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
    {recommendations, expected, unmatched} = assign_transfers(scope, today)

    invoices =
      sales_invoice_items(scope, today, recommendations) ++
        cost_invoice_items(scope, today, recommendations)

    invoices ++
      Enum.map(expected, &ExpectedPayments.item(&1, today)) ++
      recommended_match_items(recommendations, invoices) ++
      MissingInvoices.items(unmatched, scope, today) ++
      ExpectedInvoices.items(scope, today) ++
      ProFormas.items(unmatched, scope, today) ++
      Stripe.items(scope, today) ++
      skipped_ksef_invoice_items(scope)
  end

  @doc """
  The missing invoices alone, as `items/2` has them, and the outgoing transfers that name no
  recipient, which the inbox does not show (`Firmowid.Invoicing.MissingInvoices`).
  """
  @spec missing_invoices(Ash.Scope.t(), Date.t()) :: {[Item.t()], [Transaction.t()]}
  def missing_invoices(scope, today) do
    {_recommendations, _expected, unmatched} = assign_transfers(scope, today)

    {MissingInvoices.items(unmatched, scope, today), MissingInvoices.unnamed(unmatched, scope, today)}
  end

  # The pending transfers by what they belong to: an invoice, an expected payment, or nothing yet.
  defp assign_transfers(scope, today) do
    pending = InvoiceMatching.list_pending_transactions(scope, [:bank_account])
    recommendations = recommendations(pending, scope)
    unmatched = without_taken(pending, recommendations)

    expected =
      ExpectedPayments.with_transfers(unmatched, Refusals.expected(scope).item_ids, scope, today)

    {recommendations, expected, without_taken(unmatched, expected)}
  end

  defp without_taken(transactions, pairs) do
    taken = for {_record, %{id: id}} <- pairs, into: MapSet.new(), do: id
    Enum.reject(transactions, &MapSet.member?(taken, &1.id))
  end

  # Pending invoices with the payment that fits each.
  defp recommendations(pending, scope) do
    pairs =
      for {invoice, transaction, _score} <-
            InvoiceMatching.recommendations(
              pending,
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
        :outstanding_amount,
        :effective_buyer_display_name_label,
        sales_invoice_items: [:name]
      ]
    )
    |> Enum.map(fn invoice ->
      case recommended[invoice.id] do
        nil ->
          Map.merge(overdue_action(invoice), %{
            id: "overdue-sales-#{invoice.id}",
            section: :today,
            category: :sales,
            side: :sales,
            due_on: invoice.effective_due_date,
            icon: "file-chart-column",
            title: overdue_title(invoice),
            amount: money(invoice_amount(invoice)),
            context: nil,
            person: counterparty_name(invoice),
            invoice: invoice_sheet(invoice, nil),
            decisions: [skip_decision(invoice)]
          })

        transaction ->
          invoice |> match_item(transaction) |> Map.merge(overdue_match(invoice, transaction))
      end
    end)
  end

  defp overdue_title(invoice) do
    if Money.equal?(invoice.outstanding_amount, invoice.effective_amount_due),
      do: gettext("The client has not paid %{number}", number: invoice_number(invoice)),
      else: gettext("The client has not paid all of %{number}", number: invoice_number(invoice))
  end

  # A correction gets no reminder (`Firmowid.Invoicing.Actions.PaymentReminder`).
  defp overdue_action(%{ksef_invoice_kind: kind} = invoice) when kind in [:vat, :settlement],
    do: %{action: gettext("Copy reminder"), reminder: invoice.id}

  defp overdue_action(invoice), do: %{action: gettext("Check"), href: invoice_show_path(invoice)}

  @cost_loads [
    :effective_due_date,
    :effective_amount,
    :outstanding_amount,
    :unpaid_rest,
    :effective_seller_display_name,
    :effective_seller,
    :effective_seller_nip,
    :effective_account_number,
    :invoice_source,
    :latest_correction_invoice
  ]

  @doc "What a cost invoice has to have loaded for `invoice_sheet/2`."
  @spec cost_loads() :: [atom()]
  def cost_loads, do: @cost_loads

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
    |> Enum.filter(
      &((&1.effective_due_date && Date.before?(&1.effective_due_date, today)) and
          Money.positive?(&1.outstanding_amount))
    )
    |> Enum.map(&payable_item(&1, nil, true, today))
  end

  defp overdue_match(invoice, transaction) do
    %{
      id: Refusals.overdue_inbox_id(invoice, transaction),
      section: :today,
      category: if(side(invoice) == :sales, do: :sales, else: :payments),
      due_on: invoice.effective_due_date
    }
  end

  # An overdue invoice is a new stage: putting it aside before its due date does not hide it after.
  defp payable_item(invoice, account_change, late?, today) do
    amount = money(invoice.outstanding_amount)

    %{
      id: if(late?, do: "overdue-cost-#{invoice.id}", else: "due-cost-#{invoice.id}"),
      section: Item.section_by_due(invoice.effective_due_date, today),
      category: :payments,
      side: :cost,
      due_on: invoice.effective_due_date,
      overdue_cost: if(late?, do: overdue_cost(invoice)),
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
              copy: plain_amount(invoice.outstanding_amount)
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
      decisions: [skip_decision(invoice)],
      action: gettext("Pay")
    }
  end

  # For an invoice settled outside the connected accounts, as on its page.
  defp skip_decision(invoice) do
    %{
      action: if(side(invoice) == :sales, do: :skip_sales_invoice, else: :skip_cost_invoice),
      record_id: invoice.id,
      label: gettext("Skip"),
      primary?: false
    }
  end

  # Details read from a document may be misread; those from KSeF are the seller's own. The warning
  # about a changed account says what to check, and nothing beside it may sound calm.
  defp payable_note(%{invoice_source: "document"}, nil),
    do: gettext("Always verify the copied details against the invoice!")

  defp payable_note(_invoice, nil), do: gettext("Once you pay, Firmowid matches the transfer on its own.")

  defp payable_note(_invoice, _account_change), do: nil

  # A cost long overdue when it reached Firmowid, mostly with a KSeF import, was often paid outside
  # of it, so the inbox folds such costs into one row (`Queue.group_id/1`). One a few days late is
  # as fresh as the others; KSeF invoices without a term are due on their issue date.
  @long_overdue_days 14

  defp overdue_cost(invoice) do
    %{
      id: invoice.id,
      arrived_late?:
        Date.diff(LocalDate.of(invoice.inserted_at), invoice.effective_due_date) >
          @long_overdue_days,
      changed_on: LocalDate.of(invoice.updated_at)
    }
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
        not MapSet.member?(offered, Refusals.overdue_inbox_id(invoice, transaction)),
        do: match_item(invoice, transaction)
  end

  defp match_item(invoice, transaction) do
    side = side(invoice)
    # Also when the seller of a cost invoice refunds it.
    incoming? = Money.positive?(transaction.amount)

    %{
      id: Refusals.inbox_id(invoice, transaction),
      section: :month,
      category: :transactions,
      side: side,
      icon: "arrow-left-right",
      bank: transaction.bank_account,
      title:
        cond do
          side == :sales ->
            gettext("Payment matches %{number}", number: invoice_number(invoice))

          incoming? ->
            gettext("Seller's refund matches %{number}", number: invoice_number(invoice))

          true ->
            gettext("Transfer matches %{number}", number: invoice_number(invoice))
        end,
      amount: money(transaction.amount),
      income?: incoming?,
      context: nil,
      person: counterparty_name(invoice),
      facts: transfer_facts(transaction, if(incoming?, do: :sales, else: :cost)),
      invoice: invoice_sheet(invoice, transaction),
      match: %{
        invoice_id: invoice.id,
        invoice_amount: Money.abs(invoice_amount(invoice)),
        transaction_id: transaction.id,
        transfer_amount: Money.abs(transaction.amount),
        transfer_party: if(incoming?, do: transaction.debtor_name, else: transaction.creditor_name),
        transfer_title: transaction.remittance_information_unstructured,
        booked_on: transaction.booking_date
      },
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

  # As many names as tell what the invoice is for.
  @sheet_lines 3

  @doc "What the opened row shows of the invoice; `matching` names what agrees with the transfer."
  @spec invoice_sheet(CostInvoice.t() | SalesInvoice.t(), Transaction.t() | nil) :: Item.invoice()
  def invoice_sheet(invoice, transaction) do
    %{
      number: invoice_number(invoice),
      issued_on: invoice.issue_date,
      side: side(invoice),
      party: counterparty_name(invoice),
      total: money(invoice_total(invoice, transaction)),
      due_on: invoice.effective_due_date,
      href: invoice_show_path(invoice),
      lines: invoice |> invoice_lines() |> Enum.take(@sheet_lines),
      refund?: refund?(invoice, transaction),
      matching: if(transaction, do: Agreement.parts(invoice, transaction), else: [])
    }
  end

  defp refund?(%CostInvoice{}, %Transaction{amount: amount}), do: Money.positive?(amount)
  defp refund?(_invoice, _transaction), do: false

  defp invoice_lines(%CostInvoice{items_list: items}), do: for(%{"name" => name} <- items, is_binary(name), do: name)

  defp invoice_lines(%SalesInvoice{sales_invoice_items: items}), do: Enum.map(items, & &1.name)

  defp side(%CostInvoice{}), do: :cost
  defp side(%SalesInvoice{}), do: :sales

  # A cost to pay shows what is left of it; beside a transfer, the amount the two were compared by.
  defp invoice_total(%SalesInvoice{} = invoice, _transaction), do: invoice.effective_amount_due
  defp invoice_total(%CostInvoice{} = invoice, nil), do: invoice.outstanding_amount
  defp invoice_total(%CostInvoice{} = invoice, _transaction), do: invoice_amount(invoice)

  # What a payment of the invoice is expected to be: earlier transfers may have paid a part.
  defp invoice_amount(%SalesInvoice{} = invoice), do: invoice.outstanding_amount
  defp invoice_amount(%CostInvoice{} = invoice), do: ParametrizedResult.invoice_amount(invoice)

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
