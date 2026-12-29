defmodule Firmowid.Invoicing.Matching.OnlyOwed do
  @moduledoc """
  Finds the payments of sales invoices that may be linked although the model's score is too low:
  this buyer owes exactly this, and nothing else of theirs could be meant.

  The score judges a pair alone, so a payment weeks after the issue, with no number in its title,
  never passes, though a person links it at a glance. That person knows what this module reads: the
  other sales documents of the company and its payments, those that came and those expected. Any of
  them that fits as well leaves the pair to a person, and whether it fits is asked more loosely than
  whether the pair does (`Matching.Party`).

  Only the pass over sales invoices uses it (`InvoiceMatching.match_sales_invoices/1`, and
  `InvoiceMatching.judge_pair/4`, which explains that pass). While the KSeF history of the company is
  being settled, its documents are not all here, so the rule links nothing.
  """

  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.Party
  alias Firmowid.Invoicing.Matching.StartDate
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Scope

  require Ash.Query

  defstruct documents: [], expected: [], payments: [], own_accounts: nil

  @type t :: %__MODULE__{
          documents: [SalesInvoice.t()],
          expected: [ExpectedTransaction.t()],
          payments: [Transaction.t()],
          own_accounts: OwnAccounts.t() | nil
        }

  # Transfers booked before this rule wait for a person, as they did.
  @only_owed_from ~D[2026-12-29]

  # As in `Matching.Certainty`: names of unrelated companies stay below it.
  @same_name 0.8
  # Shorter names are found in titles by chance.
  @min_name_length 5

  # Banks on the way take their fee out of a transfer in a foreign currency.
  @max_fee Decimal.new(50)
  @max_fee_share Decimal.new("0.03")

  # A document this close for the same amount makes it a regular one, as a subscription's.
  @days_between_equal 95
  # Shorter than a month, or every payment of a subscription would be a twin of the last one.
  @days_between_twins 21

  # One payment may be for so many other documents together, sought among so many of the newest.
  @max_parts 3
  @max_open_parts 10

  # What `Matching.Party` compares of a document.
  @payer_fields [
    :effective_buyer_display_name_label,
    :effective_buyer_id,
    :effective_buyer_pesel,
    :effective_counterparty_id,
    :third_parties,
    latest_correction: [:third_parties]
  ]

  # The payment is for something that is no invoice yet, for a part of one, or is no payment at all.
  # Beginnings of words without Polish letters or punctuation (`CategoryReview.words/1`).
  @other_purpose ~r/\b(?:
    pro\ ?form | zalicz | przedpla | poczet\b | zadat(?:ek|k) | advances?\b | pre\ ?pa[iy] | down\ ?payment |
    kaucj | depozy | deposit | pozycz | loans?\b |
    rat(?:a|y|e|ie|om|ami|ach)?\b | instal | czesc | parts?\b | partial |
    zamowien | orders?\b | ofert |
    not[aey]\b | notes?\b | nocie\b | uznaniow | obciazeniow | korekt | kor\b | zwrot | refund | reimburs |
    storn | reversal | reversed\b | charge\ ?back | cofni | wycof
  )/x

  @doc """
  Reads what else could be meant, once for a whole pass and again before each link. Without a payment of the amount and within
  the dates of one of the given sales invoices it reads nothing. Nothing else is compared here: what
  fails on one record fails in `fits?/3`, which the pass asks for each invoice apart.

  It takes the documents that still wait for money, and of the others only those issued within
  #{@days_between_equal} days of the invoices such payments may be for: farther ones make no amount
  a regular one. The payments are those booked within #{@days_between_equal} days of these.
  """
  @spec load([struct()], [Transaction.t()], Scope.t()) :: t()
  def load(invoices, payments, scope) do
    payments = Enum.filter(payments, &StartDate.reached?(&1, @only_owed_from))

    candidates =
      for %SalesInvoice{} = invoice <- invoices,
          payment <- payments,
          in_window?(invoice, payment) and covers?(invoice.effective_amount_due, payment),
          do: {invoice, payment}

    if candidates == [], do: %__MODULE__{}, else: read(candidates, scope)
  end

  defp in_window?(invoice, payment) do
    case Windowing.date_window(invoice) do
      {_first, last} ->
        booked_since_issue?(invoice, payment) and not Date.after?(payment.booking_date, last)

      nil ->
        false
    end
  end

  defp read(candidates, scope) do
    {invoices, payments} = Enum.unzip(candidates)

    if HistoryReconciliation.awaiting?(scope) do
      %__MODULE__{}
    else
      %__MODULE__{
        documents: read_documents(range(invoices, & &1.issue_date), scope) ++ pro_formas(scope),
        expected: read_expected(payments, scope),
        payments: read_payments(payments, scope),
        own_accounts: OwnAccounts.load(scope)
      }
    end
  end

  defp range(records, date) do
    {first, last} = records |> Enum.map(date) |> Enum.min_max_by(&Date.to_gregorian_days/1)
    {Date.add(first, -@days_between_equal), Date.add(last, @days_between_equal)}
  end

  defp read_documents({first, last}, scope) do
    query =
      Ash.Query.filter(
        SalesInvoice,
        reconciliation_status == :pending or (issue_date >= ^first and issue_date <= ^last)
      )

    Invoicing.list_sales_invoices!(%{},
      query: query,
      load:
        @payer_fields ++
          [
            :amount_due,
            :effective_amount_due,
            :is_corrected,
            :outstanding_amount,
            :reconciliation_status,
            corrections: [:amount_due]
          ],
      scope: scope
    )
  end

  # The payments still to come of invoices paid on issue, which count as paid, and what a person
  # expects. In a foreign currency a payment may lack a fee, so all of these are read. So are those
  # of which something came, but no payment as large as the whole, or one that is for another too.
  defp read_expected(payments, scope) do
    amounts = payments |> Enum.map(&Money.to_decimal(&1.amount)) |> Enum.uniq()

    query =
      Ash.Query.filter(
        ExpectedTransaction,
        amount[:amount] > 0 and
          ((not exists(transactions, true) and
              (amount[:amount] in ^amounts or amount[:currency] != "PLN")) or
             (exists(transactions, true) and
                (not exists(
                   transactions,
                   amount[:currency] == parent(amount[:currency]) and
                     amount[:amount] >= parent(amount[:amount])
                 ) or
                   exists(
                     transactions.expected_transactions_join_assoc,
                     expected_transaction_id != parent(id)
                   ))))
      )

    Finances.list_expected_transactions!(%{},
      query: query,
      load: [sales_invoices: @payer_fields, transactions: [:expected_transactions_join_assoc]],
      scope: scope
    )
  end

  @doc "The pro formas that no invoice was issued for yet, as pending documents."
  @spec pro_formas(Scope.t()) :: [SalesInvoice.t()]
  def pro_formas(scope) do
    for pro_forma <- Invoicing.list_pro_formas_without_invoice!(scope: scope) do
      %{
        ProFormaInvoice.Document.for_matching(pro_forma)
        | reconciliation_status: :pending,
          is_corrected: false,
          counterparty_id: pro_forma.counterparty_id,
          effective_counterparty_id: pro_forma.counterparty_id,
          buyer_id: pro_forma.buyer_id,
          effective_buyer_id: pro_forma.buyer_id,
          buyer_pesel: pro_forma.buyer_pesel,
          effective_buyer_pesel: pro_forma.buyer_pesel,
          buyer_full_name: pro_forma.buyer_full_name,
          buyer_display_name: pro_forma.buyer_display_name,
          buyer_given_name: pro_forma.buyer_given_name,
          buyer_surname: pro_forma.buyer_surname,
          third_parties: pro_forma.third_parties || [],
          latest_correction: nil
      }
    end
  end

  # With the invoices that the accounts these came from paid before, whenever that was.
  defp read_payments(payments, scope) do
    {first, last} = range(payments, & &1.booking_date)

    accounts =
      for %{debtor_account: account} when is_binary(account) <- payments,
          key = AccountNumber.key(account),
          written <- [key, "PL" <> key],
          uniq: true,
          do: written

    query =
      Ash.Query.filter(
        Transaction,
        amount[:amount] > 0 and
          ((booking_date >= ^first and booking_date <= ^last) or
             (fragment("regexp_replace(upper(?), '[^0-9A-Z]', '', 'g')", debtor_account) in ^accounts and
                exists(sales_invoices, true)))
      )

    Finances.list_transactions!(%{},
      query: query,
      load: [
        :reconciliation_status,
        :unassigned_amount,
        sales_invoices: @payer_fields
      ],
      scope: scope
    )
  end

  @doc "Whether the payment can only be this invoice's."
  @spec fits?(t(), struct(), Transaction.t()) :: boolean()
  def fits?(%__MODULE__{} = owed, %SalesInvoice{} = invoice, payment) do
    # As the rule read it, with all it compares.
    document = Enum.find(owed.documents, &(&1.id == invoice.id))

    StartDate.reached?(payment, @only_owed_from) and document != nil and unpaid?(document) and
      unassigned?(owed, payment) and
      pays?(document, document.effective_amount_due, payment) and recognized?(document, payment) and
      in_time?(owed, document, payment) and not other_purpose?(payment) and
      nothing_else?(owed, document, payment)
  end

  def fits?(_owed, _cost_invoice, _payment), do: false

  @doc """
  Whether a payment of the group (`Matching.JointPayment`), given pair by pair, or all of them together may
  be an expected one of its buyer, as this rule asks about a pair.
  """
  @spec expected_payment?([{SalesInvoice.t(), Transaction.t()}], Scope.t()) :: boolean()
  def expected_payment?(group, scope) do
    payments = group |> Enum.map(&elem(&1, 1)) |> Enum.uniq_by(& &1.id)

    amounts = Enum.map(payments, & &1.amount)
    payments = [%{hd(payments) | amount: Enum.reduce(amounts, &Money.add!/2)} | payments]

    case read_expected(payments, scope) do
      [] ->
        false

      expected ->
        ids = Enum.map(group, fn {invoice, _payment} -> invoice.id end)
        query = Ash.Query.filter(SalesInvoice, id in ^ids)

        buyers =
          %{}
          |> Invoicing.list_sales_invoices!(query: query, load: @payer_fields, scope: scope)
          |> Enum.flat_map(&Party.payers_of/1)

        parties = Enum.flat_map(payments, &[Party.payer(&1), Party.titled(&1)]) ++ buyers

        Enum.any?(expected, fn expected ->
          Enum.any?(payments, &expected?(expected, &1, parties))
        end)
    end
  end

  defp nothing_else?(owed, invoice, payment) do
    parties = Party.payers_of(invoice) ++ payers(owed, payment)

    not OwnAccounts.transfer?(payment, owed.own_accounts) and not invoice.is_corrected and
      not other_number?(owed, invoice, payment) and
      not Enum.any?(owed.documents, &could_be_meant?(&1, invoice, payment, parties)) and
      not Enum.any?(owed.expected, &expected?(&1, payment, parties)) and
      not others_together?(owed, invoice, payment, parties) and
      not Enum.any?(owed.payments, &could_pay_too?(&1, invoice, payment, parties))
  end

  # Whoever may have paid: as the bank and the title name them, and the buyers of the invoices that
  # this account paid before.
  defp payers(owed, payment) do
    account = AccountNumber.key(payment.debtor_account)

    buyers =
      for %{id: id, sales_invoices: invoices} = earlier <- owed.payments,
          account != nil and id != payment.id and
            AccountNumber.key(earlier.debtor_account) == account,
          invoice <- invoices,
          party <- Party.payers_of(invoice),
          do: party

    Enum.uniq([Party.payer(payment), Party.titled(payment) | buyers])
  end

  # The rest of a partly paid invoice is for `Matching.Certainty` to judge.
  defp unpaid?(invoice), do: Money.equal?(invoice.outstanding_amount, invoice.effective_amount_due)

  # A transfer that already paid something or gave money back has less for this invoice.
  defp unassigned?(owed, payment) do
    Enum.any?(
      owed.payments,
      &(&1.id == payment.id and Money.equal?(&1.unassigned_amount, payment.amount))
    )
  end

  # The payment is of the whole amount and says who pays or what for.
  defp pays?(document, amount, payment) do
    (exactly?(amount, payment) and
       (from_buyer?(document, payment) or buyer_in_title?(document, payment) or
          number_in_title?(document, payment))) or
      (less_fee?(amount, payment) and from_buyer?(document, payment))
  end

  # A payer nobody recognizes needs a title that can be of no other payment.
  defp recognized?(document, payment) do
    from_buyer?(document, payment) or buyer_in_title?(document, payment) or
      InvoiceNumber.named_for_sure?(
        payment.remittance_information_unstructured,
        document.invoice_number,
        document.ksef_number,
        ParametrizedResult.title_amounts(document, payment)
      )
  end

  defp covers?(amount, payment), do: exactly?(amount, payment) or less_fee?(amount, payment)

  defp exactly?(amount, payment), do: amount != nil and Money.equal?(amount, payment.amount)

  defp less_fee?(%Money{currency: currency} = amount, %{amount: %Money{currency: currency} = paid})
       when currency != :PLN do
    owed = Money.to_decimal(amount)
    fee = Decimal.sub(owed, Money.to_decimal(paid))

    Decimal.positive?(fee) and Decimal.lte?(fee, @max_fee) and
      Decimal.lte?(fee, Decimal.mult(owed, @max_fee_share))
  end

  defp less_fee?(_amount, _payment), do: false

  defp from_buyer?(document, payment) do
    ParametrizedResult.transaction_side_similarity(document, payment) >= @same_name
  end

  # A payment institution sends the transfer in its own name.
  defp buyer_in_title?(document, payment) do
    name = CounterpartyDetection.normalize_name(document.effective_buyer_display_name_label)
    title = CounterpartyDetection.normalize_name(payment.remittance_information_unstructured)

    name != nil and title != nil and String.length(name) >= @min_name_length and
      String.contains?(" #{title} ", " #{name} ")
  end

  # Somebody else may pay for the buyer. The digits may also be an amount: here in doubt they are a
  # number, because another document found by it keeps the pair from being linked. Whether the title
  # names the invoice to link, `recognized?/2` tells.
  defp number_in_title?(document, payment) do
    InvoiceNumber.named?(
      payment.remittance_information_unstructured,
      document.invoice_number,
      document.ksef_number
    )
  end

  # A payment before the issue is likely of an older invoice. One after a month may be of the next
  # one, which is not here yet, unless only this invoice was ever for that amount.
  defp in_time?(owed, invoice, payment) do
    booked_since_issue?(invoice, payment) and
      (not Date.after?(payment.booking_date, Date.shift(invoice.issue_date, month: 1)) or
         (exactly?(invoice.effective_amount_due, payment) and not regular?(owed, invoice)))
  end

  defp booked_since_issue?(invoice, payment), do: not Date.before?(payment.booking_date, invoice.issue_date)

  defp regular?(owed, invoice) do
    parties = Party.payers_of(invoice)

    Enum.any?(owed.documents, fn document ->
      document.id != invoice.id and near?(document, invoice) and
        document.effective_amount_due != nil and
        Money.equal?(document.effective_amount_due, invoice.effective_amount_due) and
        payer_among?(document, parties)
    end)
  end

  @doc "Whether the title says that the payment is for something else than an issued invoice."
  @spec other_purpose?(Transaction.t()) :: boolean()
  def other_purpose?(%{remittance_information_unstructured: title}) do
    (title || "") |> CategoryReview.words() |> Enum.join(" ") =~ @other_purpose
  end

  # Also when the title names this invoice as well: the amount of one of two is for a person.
  defp other_number?(owed, invoice, payment) do
    title = payment.remittance_information_unstructured
    amounts = [transferred: payment.amount, due: invoice.effective_amount_due]

    InvoiceNumber.another_beside?(title, invoice.invoice_number, invoice.ksef_number, amounts) or
      Enum.any?(owed.documents, fn document ->
        document.id != invoice.id and document.invoice_number != invoice.invoice_number and
          number_in_title?(document, payment)
      end)
  end

  # Another document waits for this money. One settled without a payment, as when a person skipped it,
  # may still get one for a while.
  defp could_be_meant?(document, invoice, payment, parties) do
    document.id != invoice.id and Enum.any?(asked_for(document), &covers?(&1, payment)) and
      (document.reconciliation_status == :pending or near?(document, invoice)) and
      (payer_among?(document, parties) or
         Enum.any?(asked_for(document), &pays?(document, &1, payment)))
  end

  defp payer_among?(document, parties), do: any_same?(Party.payers_of(document), parties)

  defp any_same?(ones, others) do
    Enum.any?(ones, fn one -> Enum.any?(others, &Party.maybe_same?(one, &1)) end)
  end

  defp expected?(expected, payment, parties) do
    name =
      if expected.counterparty_name in [nil, ""],
        do: expected.description,
        else: expected.counterparty_name

    may_come?(expected, payment) and
      any_same?(
        [Party.named(name) | Enum.flat_map(expected.sales_invoices, &Party.payers_of/1)],
        parties
      )
  end

  defp may_come?(%{transactions: []} = expected, payment), do: covers?(expected.amount, payment)

  # By what is left of it. A payment in another currency or for several expected ones does not tell
  # how much that is, so it may be anything.
  defp may_come?(%{amount: %{currency: currency}, transactions: came} = expected, payment) do
    if Enum.all?(came, &(&1.amount.currency == currency)) do
      left = Enum.reduce(came, expected.amount, &Money.sub!(&2, &1.amount))

      shared? =
        Enum.any?(came, &match?([_one, _another | _], &1.expected_transactions_join_assoc))

      shared? or (Money.positive?(left) and covers?(left, payment))
    else
      true
    end
  end

  # Two or three smaller documents of the buyer that wait for money add up to the payment.
  defp others_together?(owed, invoice, payment, parties) do
    owed.documents
    |> Enum.filter(&(&1.id != invoice.id and &1.reconciliation_status == :pending))
    |> Enum.map(&{&1, Enum.filter(asked_for(&1), fn amount -> part?(amount, payment) end)})
    |> Enum.filter(fn {document, amounts} ->
      amounts != [] and payer_among?(document, parties)
    end)
    # A draft without a date is the newest.
    |> Enum.sort_by(
      fn {document, _amounts} -> document.issue_date || ~D[9999-12-31] end,
      {:desc, Date}
    )
    |> Enum.take(@max_open_parts)
    |> Enum.map(fn {_document, amounts} -> amounts end)
    |> add_up?(Money.new!(payment.amount.currency, 0), @max_parts, payment)
  end

  defp part?(%Money{currency: currency} = amount, %{amount: %Money{currency: currency} = paid}),
    do: Money.positive?(amount) and Money.compare!(amount, paid) == :lt

  defp part?(_amount, _payment), do: false

  defp add_up?([amounts | others], sum, count, payment) when count > 0 do
    add_up?(others, sum, count, payment) or
      Enum.any?(amounts, fn amount ->
        sum = Money.add!(sum, amount)
        covers?(sum, payment) or add_up?(others, sum, count - 1, payment)
      end)
  end

  defp add_up?(_documents, _sum, _count, _payment), do: false

  # What the buyer may believe is left: of a corrected document also as it was before each
  # correction. One cancelled asks for nothing, and its money goes to the invoice issued instead.
  defp asked_for(%{is_corrected: true, reconciliation_status: status} = document) when status != :matched do
    %{effective_amount_due: due, outstanding_amount: left} = document

    if Money.zero?(due) do
      []
    else
      paid = Money.sub!(due, left)

      earlier =
        for %{amount_due: %Money{} = amount} <- [document | document.corrections],
            {:ok, rest} <- [Money.sub(amount, paid)],
            do: rest

      [left | earlier]
    end
  end

  defp asked_for(document), do: [document.outstanding_amount]

  # A draft may have no date yet.
  defp near?(%{issue_date: nil}, _invoice), do: true

  defp near?(document, invoice), do: abs(Date.diff(document.issue_date, invoice.issue_date)) <= @days_between_equal

  # The bank may give one payment twice, or the buyer may have paid twice: one of the two belongs to
  # no invoice, whatever became of it. One that still waits may be this invoice's own, paid early,
  # and then this payment is the next invoice's.
  defp could_pay_too?(other, invoice, payment, parties) do
    days = abs(Date.diff(other.booking_date, payment.booking_date))

    other.id != payment.id and
      (days <= @days_between_twins or
         (days <= @days_between_equal and other.reconciliation_status == :pending)) and
      covers?(invoice.effective_amount_due, other) and
      (pays?(invoice, invoice.effective_amount_due, other) or same_account?(other, payment) or
         Enum.any?(parties, &Party.maybe_same?(&1, Party.payer(other))))
  end

  defp same_account?(other, payment) do
    key = AccountNumber.key(other.debtor_account)
    key != nil and key == AccountNumber.key(payment.debtor_account)
  end
end
