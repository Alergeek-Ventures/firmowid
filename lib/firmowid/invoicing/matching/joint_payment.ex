defmodule Firmowid.Invoicing.Matching.JointPayment do
  @moduledoc """
  Finds the payments that comparing one invoice with one transfer cannot: transfers that pay one
  invoice together, and a transfer that pays several invoices of one company.

  Some sums of a few amounts always equal another amount by chance, so it does not look for a
  combination that adds up. It takes a set that something else than the sum already names, and only
  asks whether that whole set adds up to the last cent. An invoice is paid by all the transfers
  whose titles name it (instalments), and a transfer pays the invoices its title names.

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

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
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
          | :title_names_another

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
      if several?(named), do: exact(named, invoice), else: {:error, :not_named}

    with {:ok, transactions} <- found do
      if Enum.any?(transactions, &names_more?(joint, [invoice], &1)),
        do: {:error, :title_names_another},
        else: found
    end
  end

  defp exact(transactions, invoice) do
    if adds_up?(Enum.map(transactions, &left/1), amount(invoice)),
      do: {:ok, transactions},
      else: {:error, :sum_differs}
  end

  defp several?(records), do: match?([_first, _second | _], records)

  defp day_in?(day, from, to), do: not Date.before?(day, from) and not Date.after?(day, to)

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
      if named == [], do: {:error, :not_named}, else: all_paid(joint, named, transaction)

    with {:ok, invoices} <- found do
      if names_more?(joint, invoices, transaction),
        do: {:error, :title_names_another},
        else: found
    end
  end

  defp all_paid(joint, invoices, transaction) do
    cond do
      not several?(invoices) or not pay?(invoices, transaction) -> {:error, :sum_differs}
      one_party?(joint, invoices) -> {:ok, invoices}
      true -> {:error, :unknown_payee}
    end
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

  defp adds_up?(amounts, total), do: amounts |> Enum.reduce(&Money.add!/2) |> Money.equal?(total)

  # What is still owed on a sales invoice. A cost invoice is not paid in parts.
  defp amount(invoice), do: ParametrizedResult.invoice_amount(invoice)

  # A pending transfer pays no invoice, but a part of an incoming one may have been given back. The pass
  # over sales invoices reads how much it has left.
  defp left(%Transaction{amount: amount, unassigned_amount: %Money{} = left}),
    do: if(Money.positive?(amount), do: left, else: amount)

  defp left(%Transaction{amount: amount}), do: amount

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

  defp payee_keys(%CostInvoice{}, transaction), do: payee_keys(transaction.creditor_name, transaction.creditor_account)

  defp payee_keys(%SalesInvoice{}, transaction), do: payee_keys(transaction.debtor_name, transaction.debtor_account)

  defp payee_keys(name, account) when is_binary(name) or is_nil(name) do
    for {_kind, value} = key when value != nil <- [
          name: CounterpartyDetection.normalize_name(name),
          account: AccountNumber.key(account)
        ],
        do: key
  end

  # A document may lack the tax ID that the same company's invoice from KSeF has.
  defp same_party?(joint, one, other) do
    case {joint.parties[one.id], joint.parties[other.id]} do
      {%{tax_id: id}, %{tax_id: other_id}} when id != nil and other_id != nil -> id == other_id
      {%{names: names}, %{names: other_names}} -> Enum.any?(names, &(&1 in other_names))
    end
  end

  defp party(invoice), do: %{tax_id: tax_id(invoice), names: names(invoice)}

  # Of any country, though `seller_nip` is named after the Polish one.
  defp tax_id(%CostInvoice{seller_nip: id}), do: IdentifierNormalization.normalize_tax_id(id, "PL")

  defp tax_id(%SalesInvoice{buyer_id: id}), do: IdentifierNormalization.normalize_tax_id(id, "PL")

  defp names(%CostInvoice{} = invoice), do: normalize([invoice.seller, invoice.seller_display_name])

  defp names(%SalesInvoice{} = invoice),
    do: normalize([invoice.buyer_full_name, invoice.effective_buyer_display_name_label])

  defp normalize(names) do
    for name <- names, name = CounterpartyDetection.normalize_name(name), name != nil, do: name
  end
end
