defmodule Firmowid.Invoicing.Matching.JointPayment do
  @moduledoc """
  Finds the payments that comparing one invoice with one transfer cannot: transfers that pay one
  invoice together, and a transfer that pays several invoices of one company.

  Some sums of a few amounts always equal another amount by chance, so it does not look for a
  combination that adds up. It takes a set that something else than the sum already names, and only
  asks whether that whole set adds up to the last cent. An invoice is paid by

    * all the transfers whose titles name it (instalments), or else
    * all the transfers to its seller since the seller's previous invoice, when that one is paid (card
      top-ups or orders with one invoice a month).

  A transfer pays the invoices of the company that its title names or, when it names none, all that
  are open.

  Of these four only the two that a title names are linked. The other two are off until a review finds
  nothing against them: they are not looked for, so they do not compete with a pair either. Only
  `mix reconciliation.evaluate --unnamed-groups` turns them on, with `config :firmowid, :unnamed_groups`.

  The largest number of sums compared for an invoice is five: a transfer booked on the very
  day of either invoice may belong to either of them.

  A bank and an invoice rarely write a company's name alike ("www.acme-mobile.example Warszawa"), and
  a similar name is no proof. The recipient is therefore known only from links that are already there:
  one the company's earlier invoice was paid to, and no other company's was. Only a transfer that
  names the invoice may be recognized by a similar name.

  A sales invoice counts with what is still owed on it, and an incoming transfer with what it has left.
  A partly paid invoice belongs to a set only when a title names it, as in `Matching.Certainty`: its
  rest is often small, so other payments of the client add up to it by chance.

  What speaks for a set must be sure, and what speaks against it need only be possible: a number that may
  be a date, a transfer in another currency, a company under another name. So whatever may be missing
  leaves a set to a person: another transfer that names the invoice, a title that names one more invoice,
  an older invoice still open or paid only in part, one without an issue date or a due date. What a
  transfer may pay instead of an invoice, such as a salary, `Matching.NeverInvoiced` tells.
  """

  alias Firmowid.Core.Nip
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.OnlyOwed
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.Party
  alias Firmowid.Invoicing.Matching.StartDate
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyDetection

  # Transfers booked before this rule wait for a person, as they did.
  @several_invoices_from ~D[2026-12-29]

  # As in `Firmowid.Invoicing.Matching.Certainty`.
  @same_name 0.8

  @enforce_keys [
    :invoices,
    :transactions,
    :open,
    :pending,
    :parties,
    :by_party,
    :by_payee,
    :payees,
    :digits,
    :number_digits
  ]
  defstruct [
    :invoices,
    :transactions,
    :open,
    :pending,
    :parties,
    :by_party,
    :by_payee,
    :payees,
    :digits,
    :number_digits
  ]

  @typep invoice :: CostInvoice.t() | SalesInvoice.t()
  # The seller of a cost invoice, the buyer of a sales one.
  @typep party :: %{tax_id: String.t() | nil, names: [String.t()]}

  @type t :: %__MODULE__{
          invoices: [invoice()],
          transactions: [Transaction.t()],
          # Of these no set is made, they only speak against one.
          open: [invoice()],
          pending: [Transaction.t()],
          parties: %{Ash.UUID.t() => party()},
          by_party: %{term() => [invoice()]},
          by_payee: %{term() => [invoice()]},
          payees: %{Ash.UUID.t() => [term()]},
          digits: %{Ash.UUID.t() => String.t()},
          number_digits: %{Ash.UUID.t() => [String.t()]}
        }

  @typedoc "An invoice with all its transactions, or a transaction with all its invoices, pair by pair."
  @type group :: [{invoice(), Transaction.t()}]

  @typedoc "Why nothing was found, for whoever asks what kept a pair from being linked."
  @type reason ::
          :sum_differs
          | :not_named
          | :unknown_payee
          | :no_previous_invoice
          | :invoices_of_one_day
          | :single_partner_fits
          | :several_sets_fit
          | :not_the_exact_rest
          | :title_names_another
          | :undated_invoice
          | :previous_not_paid
          | :another_open_invoice
          | :another_payment
          | :other_purpose

  @doc """
  Prepares the pending invoices of one side and the pending transactions to be asked about.
  `history` are all invoices of that side, settled ones too, with their transactions loaded, and
  `others` are pending ones that no set may have but that may be what a payment is for.

  Every invoice is compared with every transaction, so what a comparison needs of a name and a title
  is worked out here, once.
  """
  @spec new([invoice()], [Transaction.t()], [invoice()], [invoice()]) :: t()
  def new(invoices, pending, history, others) do
    open = Enum.uniq_by(invoices ++ others, & &1.id)
    parties = Map.new(history ++ open, &{&1.id, party(&1)})

    %__MODULE__{
      invoices: invoices,
      transactions: Enum.filter(pending, &Enum.any?(invoices, fn invoice -> comparable?(invoice, &1) end)),
      open: open,
      pending: pending,
      parties: parties,
      payees: Map.new(pending, &{&1.id, payee_keys(hd(invoices), &1)}),
      digits: Map.new(pending, &{&1.id, digits(&1.remittance_information_unstructured || "")}),
      number_digits: Map.new(open, &{&1.id, number_digits(&1)}),
      by_party: index(history, &party_keys(parties[&1.id])),
      by_payee:
        index(history, fn invoice ->
          Enum.flat_map(invoice.transactions, &payee_keys(invoice, &1))
        end)
    }
  end

  defp index(invoices, keys) do
    entries =
      for invoice <- invoices, key <- invoice |> keys.() |> Enum.uniq(), do: {key, invoice}

    Enum.group_by(entries, &elem(&1, 0), &elem(&1, 1))
  end

  @doc "Leaves out an invoice and transactions that were linked meanwhile."
  @spec claim(t(), [Ash.UUID.t()], [Ash.UUID.t()]) :: t()
  def claim(%__MODULE__{} = joint, invoice_ids, transaction_ids) do
    without = fn records, ids -> Enum.reject(records, &(&1.id in ids)) end

    %{
      joint
      | invoices: without.(joint.invoices, invoice_ids),
        open: without.(joint.open, invoice_ids),
        transactions: without.(joint.transactions, transaction_ids),
        pending: without.(joint.pending, transaction_ids)
    }
  end

  @doc """
  Every set found whose transactions were all booked since the rule started. Two of them may share an
  invoice or a transaction.
  """
  @spec groups(t()) :: [group()]
  def groups(%__MODULE__{} = joint) do
    # Asked before the search, which compares every invoice with every transfer.
    started = Enum.filter(joint.transactions, &started?/1)

    paid_together =
      for invoice <- if(started == [], do: [], else: joint.invoices),
          {:ok, transactions} <- [transactions(joint, invoice)],
          do: Enum.map(transactions, &{invoice, &1})

    paying_several =
      for transaction <- started,
          {:ok, invoices} <- [invoices(joint, transaction)],
          do: Enum.map(invoices, &{&1, transaction})

    Enum.filter(paid_together, fn group ->
      Enum.all?(group, fn {_invoice, transaction} -> started?(transaction) end)
    end) ++ paying_several
  end

  defp started?(transaction), do: StartDate.reached?(transaction, @several_invoices_from)

  @doc """
  Whether another pending transfer may name an invoice of the group, in any currency and direction. Such
  a group is not to be linked, but it keeps its claim to what is in it, so `groups/1` has it.
  """
  @spec named_by_another?(t(), group()) :: boolean()
  def named_by_another?(%__MODULE__{} = joint, group) do
    ids = Enum.map(group, fn {_invoice, transaction} -> transaction.id end)
    invoices = group |> Enum.map(&elem(&1, 0)) |> Enum.uniq_by(& &1.id)

    Enum.any?(joint.pending, fn transaction ->
      transaction.id not in ids and Enum.any?(invoices, &maybe_named?(joint, &1, transaction))
    end)
  end

  @doc "The pending transactions, two or more, that certainly pay the invoice together."
  @spec transactions(t(), invoice()) :: {:ok, [Transaction.t()]} | {:error, reason()}
  def transactions(%__MODULE__{} = joint, invoice) do
    candidates = Enum.filter(joint.transactions, &comparable?(invoice, &1))

    named =
      Enum.filter(candidates, &(named?(joint, invoice, &1) and recognized?(joint, invoice, &1)))

    found =
      cond do
        several?(named) -> exact(named, invoice)
        unnamed_groups?() -> since_previous_invoice(joint, invoice, candidates)
        true -> {:error, :not_named}
      end

    with {:ok, transactions} <- found do
      if Enum.any?(transactions, &names_more?(joint, [invoice], &1)),
        do: {:error, :title_names_another},
        else: found
    end
  end

  defp unnamed_groups?, do: Application.get_env(:firmowid, :unnamed_groups, false)

  defp exact(transactions, invoice) do
    if adds_up?(Enum.map(transactions, &left/1), amount(invoice)),
      do: {:ok, transactions},
      else: {:error, :sum_differs}
  end

  defp since_previous_invoice(joint, invoice, candidates) do
    others = of_same_party(joint, invoice)

    cond do
      partly_paid?(invoice) ->
        {:error, :not_the_exact_rest}

      not one_tax_id?(joint, [invoice | others]) ->
        {:error, :unknown_payee}

      # One without a date may be the previous one.
      Enum.any?([invoice | others], &is_nil(&1.issue_date)) ->
        {:error, :undated_invoice}

      Enum.any?(others, &(&1.issue_date == invoice.issue_date)) ->
        {:error, :invoices_of_one_day}

      true ->
        others |> previous_invoices(invoice) |> since(joint, invoice, candidates)
    end
  end

  # More than one when they were issued on one day.
  defp previous_invoices(others, invoice) do
    earlier = Enum.filter(others, &Date.before?(&1.issue_date, invoice.issue_date))
    last = earlier |> Enum.map(& &1.issue_date) |> Enum.max(Date, fn -> nil end)

    Enum.filter(earlier, &(&1.issue_date == last))
  end

  defp since([], _joint, _invoice, _candidates), do: {:error, :no_previous_invoice}

  defp since([previous | _] = all_previous, joint, invoice, candidates) do
    paid = Enum.filter(candidates, &known_payee?(joint, invoice, &1))

    cond do
      # The payments may be its.
      Enum.any?(all_previous, &(&1.transactions == [])) ->
        {:error, :previous_not_paid}

      paid == [] ->
        {:error, :unknown_payee}

      true ->
        between(joint, paid, closing_day(previous), closing_day(invoice), invoice, candidates)
    end
  end

  # The sums compared are those of all the transfers between the two days, and of all but the ones booked
  # on either day: such a transfer may be on that day's invoice or on the next one.
  defp between(joint, paid, from, to, invoice, candidates) do
    fitting =
      paid
      |> Enum.filter(&day_in?(&1.booking_date, from, to))
      |> with_and_without_days(from, to)
      |> Enum.filter(&(several?(&1) and match?({:ok, _}, exact(&1, invoice))))

    case fitting do
      [] -> {:error, :sum_differs}
      [transactions] -> unless_doubtful(joint, transactions, {from, to}, invoice, candidates)
      _several -> {:error, :several_sets_fit}
    end
  end

  defp with_and_without_days(transactions, from, to) do
    Enum.uniq(
      for left_out <- [[], [from], [to], [from, to]],
          do: Enum.reject(transactions, &(&1.booking_date in left_out))
    )
  end

  defp unless_doubtful(joint, transactions, days, invoice, candidates) do
    cond do
      Enum.any?(transactions, &OnlyOwed.other_purpose?/1) -> {:error, :other_purpose}
      Enum.any?(candidates, &pays_alone?(invoice, &1)) -> {:error, :single_partner_fits}
      another_waits?(joint, invoice) -> {:error, :previous_not_paid}
      another_paid?(joint, transactions, days, invoice) -> {:error, :another_payment}
      true -> {:ok, transactions}
    end
  end

  # The payments may be of an earlier invoice, also of one paid in part.
  defp another_waits?(joint, invoice) do
    Enum.any?(joint.open, fn other ->
      other.id != invoice.id and
        (is_nil(other.issue_date) or not Date.after?(other.issue_date, invoice.issue_date)) and
        maybe_same_party?(joint, other, invoice)
    end)
  end

  # The set is not all that the company got between the two days: one more transfer, in another currency
  # or to a name that is not known for sure, may be its.
  defp another_paid?(joint, transactions, {from, to}, invoice) do
    ids = Enum.map(transactions, & &1.id)

    Enum.any?(joint.pending, fn transaction ->
      transaction.id not in ids and Date.after?(transaction.booking_date, from) and
        Date.before?(transaction.booking_date, to) and
        sign(transaction.amount) == sign(amount(invoice)) and
        maybe_paid_to?(joint, invoice, transaction)
    end)
  end

  defp several?(records), do: match?([_first, _second | _], records)

  defp day_in?(day, from, to), do: not Date.before?(day, from) and not Date.after?(day, to)

  # An invoice for what was already paid is due when it is issued, or was before that.
  defp closing_day(%{issue_date: issue_date, due_date: nil}), do: issue_date

  defp closing_day(%{issue_date: issue_date, due_date: due_date}), do: Enum.min([issue_date, due_date], Date)

  @doc "The pending invoices of one company, two or more, that the transaction certainly pays."
  @spec invoices(t(), Transaction.t()) :: {:ok, [invoice()]} | {:error, reason()}
  def invoices(%__MODULE__{} = joint, transaction) do
    candidates =
      Enum.filter(joint.invoices, &(comparable?(&1, transaction) and in_window?(&1, transaction)))

    named =
      Enum.filter(
        candidates,
        &(named?(joint, &1, transaction) and recognized?(joint, &1, transaction))
      )

    found =
      cond do
        named != [] -> all_paid(joint, named, transaction)
        unnamed_groups?() -> all_open(joint, candidates, transaction)
        true -> {:error, :not_named}
      end

    with {:ok, invoices} <- found do
      if names_more?(joint, invoices, transaction),
        do: {:error, :title_names_another},
        else: found
    end
  end

  defp all_open(joint, candidates, transaction) do
    open = Enum.filter(candidates, &known_payee?(joint, &1, transaction))

    with {:ok, open} <- all_paid(joint, open, transaction),
         do: unless_doubtful_transfer(joint, open, transaction)
  end

  defp all_paid(_joint, [], _transaction), do: {:error, :unknown_payee}

  defp all_paid(joint, invoices, transaction) do
    cond do
      not several?(invoices) or not pay?(invoices, transaction) -> {:error, :sum_differs}
      one_party?(joint, invoices) -> {:ok, invoices}
      true -> {:error, :unknown_payee}
    end
  end

  defp unless_doubtful_transfer(joint, invoices, transaction) do
    cond do
      OnlyOwed.other_purpose?(transaction) -> {:error, :other_purpose}
      Enum.any?(invoices, &partly_paid?/1) -> {:error, :not_the_exact_rest}
      Enum.any?(joint.open, &pays_alone?(&1, transaction)) -> {:error, :single_partner_fits}
      another_open?(joint, invoices, transaction) -> {:error, :another_open_invoice}
      true -> {:ok, invoices}
    end
  end

  # Maybe of the same company and issued before the transfer or near it, but no candidate: too old, in
  # another currency, without a date or under another name.
  defp another_open?(joint, invoices, transaction) do
    ids = Enum.map(invoices, & &1.id)

    Enum.any?(joint.open, fn invoice ->
      invoice.id not in ids and
        (maybe_in_window?(invoice, transaction) or
           not Date.after?(invoice.issue_date, transaction.booking_date)) and
        Enum.any?(invoices, &maybe_same_party?(joint, invoice, &1))
    end)
  end

  defp pay?(invoices, transaction), do: adds_up?(Enum.map(invoices, &amount/1), left(transaction))

  defp one_party?(joint, [first | _] = invoices),
    do: one_tax_id?(joint, invoices) and Enum.all?(invoices, &same_party?(joint, &1, first))

  # An invoice without a tax ID is of either of two companies with its name.
  defp one_tax_id?(joint, invoices) do
    ids = for invoice <- invoices, id = joint.parties[invoice.id].tax_id, uniq: true, do: id
    length(ids) <= 1
  end

  # A foreign amount never adds up to the last cent, and neither does one lessened by a fee.
  defp comparable?(invoice, transaction) do
    {due, left} = {amount(invoice), left(transaction)}

    Money.to_currency_code(due) == Money.to_currency_code(left) and sign(due) == sign(left)
  end

  defp sign(money), do: Decimal.compare(Money.to_decimal(money), 0)

  defp in_window?(invoice, transaction) do
    case Windowing.date_window(invoice) do
      nil -> false
      {from, to} -> day_in?(transaction.booking_date, from, to)
    end
  end

  # An invoice without either date may be paid on any day.
  defp maybe_in_window?(invoice, transaction),
    do: Windowing.date_window(invoice) == nil or in_window?(invoice, transaction)

  defp pays_alone?(invoice, transaction) do
    comparable?(invoice, transaction) and Money.equal?(amount(invoice), left(transaction)) and
      maybe_in_window?(invoice, transaction)
  end

  defp adds_up?(amounts, total), do: amounts |> Enum.reduce(&Money.add!/2) |> Money.equal?(total)

  # What is still owed on a sales invoice. A cost invoice is not paid in parts.
  defp amount(invoice), do: ParametrizedResult.invoice_amount(invoice)

  # A pending transfer pays no invoice, but a part of an incoming one may have been given back. The pass
  # over sales invoices reads how much it has left.
  defp left(%Transaction{amount: amount, unassigned_amount: %Money{} = left}),
    do: if(Money.positive?(amount), do: left, else: amount)

  defp left(%Transaction{amount: amount}), do: amount

  defp partly_paid?(%CostInvoice{}), do: false

  defp partly_paid?(%SalesInvoice{outstanding_amount: left, effective_amount_due: due}), do: not Money.equal?(left, due)

  # Reading a title is slow and nearly no pair needs it: a title that names an invoice has all the
  # digits of the longest group of its number, or the date and the NIP its KSeF number starts with.
  # Without a pair's other evidence, neither an amount nor a month may pass for the number.
  defp named?(joint, invoice, transaction) do
    may_name?(joint, invoice, transaction) and
      InvoiceNumber.named_for_sure?(
        transaction.remittance_information_unstructured,
        ParametrizedResult.invoice_identifier(invoice),
        invoice.ksef_number,
        ParametrizedResult.title_amounts(invoice, transaction)
      )
  end

  # Here they may.
  defp maybe_named?(joint, invoice, transaction) do
    may_name?(joint, invoice, transaction) and
      InvoiceNumber.named?(
        transaction.remittance_information_unstructured,
        ParametrizedResult.invoice_identifier(invoice),
        invoice.ksef_number
      )
  end

  # Whether the title may name an invoice that is not among these, or only some of these.
  defp names_more?(joint, invoices, transaction) do
    named = for invoice <- joint.open, maybe_named?(joint, invoice, transaction), do: invoice.id

    (named != [] and Enum.sort(named) != invoices |> Enum.map(& &1.id) |> Enum.sort()) or
      names_beside?(invoices, transaction) or
      Enum.any?(invoices, &names_another?(&1, transaction))
  end

  defp may_name?(joint, invoice, transaction),
    do: String.contains?(joint.digits[transaction.id], joint.number_digits[invoice.id])

  # A title that names the invoice has one of these among its digits.
  defp number_digits(invoice) do
    longest =
      ~r/\d+/
      |> Regex.scan(ParametrizedResult.invoice_identifier(invoice) || "")
      |> Enum.map(fn [group] -> String.trim_leading(group, "0") end)
      |> Enum.max_by(&String.length/1, fn -> "" end)

    ksef_start = (invoice.ksef_number || "") |> digits() |> String.slice(0, 18)

    Enum.reject([longest, ksef_start], &(&1 == ""))
  end

  defp digits(text), do: String.replace(text, ~r/\D/, "")

  defp names_another?(invoice, transaction) do
    InvoiceNumber.another_named?(
      transaction.remittance_information_unstructured,
      ParametrizedResult.invoice_identifier(invoice),
      invoice.ksef_number,
      transferred: transaction.amount,
      due: amount(invoice)
    )
  end

  # Whether a title that names these invoices may name one more.
  defp names_beside?(invoices, transaction) do
    Enum.any?(invoices, fn invoice ->
      invoices
      |> List.delete(invoice)
      |> Enum.reduce(transaction.remittance_information_unstructured, fn other, title ->
        InvoiceNumber.without_number(
          title,
          ParametrizedResult.invoice_identifier(other),
          other.ksef_number
        )
      end)
      |> InvoiceNumber.another_beside?(
        ParametrizedResult.invoice_identifier(invoice),
        invoice.ksef_number,
        transferred: transaction.amount,
        due: amount(invoice)
      )
    end)
  end

  defp recognized?(joint, invoice, transaction),
    do: known_payee?(joint, invoice, transaction) or similar_name?(invoice, transaction)

  # Different sellers may give their invoices the same number.
  defp similar_name?(invoice, transaction) do
    ParametrizedResult.transaction_side_similarity(invoice, transaction) >= @same_name
  end

  # A payment service or a factor takes money for many companies, so it tells nothing about one.
  defp known_payee?(joint, invoice, transaction) do
    case Enum.flat_map(joint.payees[transaction.id], &Map.get(joint.by_payee, &1, [])) do
      [] ->
        false

      paid ->
        one_tax_id?(joint, [invoice | paid]) and Enum.all?(paid, &same_party?(joint, &1, invoice))
    end
  end

  # Whether the transfer may be to the invoice's company, or from it, by any sign of it.
  defp maybe_paid_to?(joint, invoice, transaction) do
    paid = Enum.flat_map(joint.payees[transaction.id], &Map.get(joint.by_payee, &1, []))

    name =
      if match?(%CostInvoice{}, invoice),
        do: transaction.creditor_name,
        else: transaction.debtor_name

    similar_name?(invoice, transaction) or
      maybe_same_name?([name], joint.parties[invoice.id].names) or
      Enum.any?(paid, &maybe_same_party?(joint, &1, invoice))
  end

  defp payee_keys(%CostInvoice{}, transaction), do: payee_keys(transaction.creditor_name, transaction.creditor_account)

  defp payee_keys(%SalesInvoice{}, transaction), do: payee_keys(transaction.debtor_name, transaction.debtor_account)

  defp payee_keys(name, account) when is_binary(name) or is_nil(name) do
    for {_kind, value} = key when value != nil <- [
          name: CounterpartyDetection.normalize_name(name),
          account: AccountNumber.key(account)
        ],
        do: key
  end

  # The other invoices of the company.
  defp of_same_party(joint, invoice) do
    joint.parties[invoice.id]
    |> party_keys()
    |> Enum.flat_map(&Map.get(joint.by_party, &1, []))
    |> Enum.uniq_by(& &1.id)
    |> Enum.filter(&(&1.id != invoice.id and same_party?(joint, &1, invoice)))
  end

  # A document may lack the tax ID that the same company's invoice from KSeF has.
  defp same_party?(joint, one, other) do
    case {joint.parties[one.id], joint.parties[other.id]} do
      {%{tax_id: id}, %{tax_id: other_id}} when id != nil and other_id != nil -> id == other_id
      {%{names: names}, %{names: other_names}} -> Enum.any?(names, &(&1 in other_names))
    end
  end

  # One company may be written in two ways, and have a tax ID in two countries. Only two NIPs tell for sure
  # that it is not one.
  defp maybe_same_party?(joint, one, other) do
    {one, other} = {joint.parties[one.id], joint.parties[other.id]}

    cond do
      one.tax_id != nil and one.tax_id == other.tax_id -> true
      nip?(one.tax_id) and nip?(other.tax_id) -> false
      true -> maybe_same_name?(one.names, other.names)
    end
  end

  defp maybe_same_name?(names, other_names) do
    others = Enum.map(other_names, &Party.named/1)
    Enum.any?(names, fn name -> Enum.any?(others, &Party.maybe_same?(Party.named(name), &1)) end)
  end

  defp party_keys(%{tax_id: tax_id, names: names}), do: [{:tax_id, tax_id} | Enum.map(names, &{:name, &1})]

  defp party(invoice), do: %{tax_id: tax_id(invoice), names: names(invoice)}

  # Of any country, though `seller_nip` is named after the Polish one.
  defp tax_id(%CostInvoice{seller_nip: id}), do: IdentifierNormalization.normalize_tax_id(id, "PL")

  defp tax_id(%SalesInvoice{buyer_id: id}), do: IdentifierNormalization.normalize_tax_id(id, "PL")

  defp nip?(tax_id), do: tax_id != nil and tax_id =~ ~r/^\d+$/ and Nip.valid?(tax_id)

  defp names(%CostInvoice{} = invoice), do: normalize([invoice.seller, invoice.seller_display_name])

  defp names(%SalesInvoice{} = invoice),
    do: normalize([invoice.buyer_full_name, invoice.effective_buyer_display_name_label])

  defp normalize(names) do
    for name <- names, name = CounterpartyDetection.normalize_name(name), name != nil, do: name
  end
end
