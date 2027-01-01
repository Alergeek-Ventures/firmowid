defmodule Firmowid.Invoicing.Changes.AssignTransferAmounts do
  @moduledoc """
  Links the transactions to an invoice and records how much of each pays it: the stated
  `amount`, or as much as the transfer has left and the invoice still needs. Parts have no sign, also those
  of a cost invoice, which like its transfers is below zero.

  A transfer linked to an invoice that others already paid is a double payment: it pays nothing and
  stays whole as an overpayment. The amount is left out, so that the link settles the whole invoice,
  where parts cannot be compared: another currency, a refund, an invoice paid on issue, and a side
  that already has a link without an amount, or where such a link is restored.

  An automatic link, unless the amount is stated, leaves it out in two more cases. When what stays to
  pay or on the transfer is at most 1% of the amount due and no more than 20.00 in its currency, it is
  a difference such as a bank fee, and nobody would close such a rest. And an invoice awaiting the
  reconciliation of its imported history was settled before Firmowid saw it, so none of it is asked for.

  A transfer linked already keeps its link, and only the part changes: a stated amount replaces it, and
  without one it grows by what the transfer has left and the invoice still needs. So repeating a call
  changes nothing, and a split a person stated stays while the transfer has nothing left. Such transfers
  come before the new ones. A link without an amount stays as it is and takes none.

  An outgoing transfer never pays costs above its own amount, so on it a link without an amount counts as
  all that its invoice asks for (`cost_left/1`). A cost invoice that says a part was paid before its issue
  asks for the rest only, so a transfer booked before that day pays nothing of it. One of the same day does
  only when it is exactly the rest, and not also exactly what was paid before.

  Undoing an unlinking states the part the link had (`restored?` in the context). A correction may have
  lowered the invoice since, so the link comes back with no more than the invoice still needs.

  Runs after `ValidateTransactionAvailability`, which locks the transactions. The invoice is locked
  here, so two links made at once cannot both take the same money.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  # The most an automatic link lets go of: the smaller of a share of the amount due and a sum in its
  # currency.
  @small_rest %{share: Decimal.new("0.01"), sum: Decimal.new("20.00")}

  @impl true
  def change(changeset, _opts, context) do
    # A company API key's account may run it too, which `Scope.new!/2` does not take.
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    Ash.Changeset.before_action(changeset, &assign(&1, scope))
  end

  defp assign(%{valid?: false} = changeset, _scope), do: changeset

  defp assign(changeset, scope) do
    invoice = locked_invoice(changeset.data, scope)
    ids = Enum.uniq(Ash.Changeset.get_argument(changeset, :transaction_ids))
    stated = Ash.Changeset.get_argument(changeset, :amount)

    transactions =
      Finances.list_transactions!(%{ids: ids},
        load: transaction_loads(invoice),
        query: [sort: [booking_date: :asc, id: :asc]],
        scope: scope
      )

    link(changeset, transactions, invoice, stated, scope)
  end

  defp transaction_loads(%SalesInvoice{}), do: [:unassigned_amount, :cost_invoices, :sales_invoices_join_assoc]

  defp transaction_loads(%CostInvoice{}),
    do: [:cost_invoices_join_assoc, :sales_invoices_join_assoc, cost_invoices: [:effective_amount_due]]

  defp link(changeset, transactions, invoice, stated, scope) do
    # Not `:joint_payment`: its links together leave no rest, and what one of them leaves pays the next.
    automatic? =
      changeset.context[:ash_events_metadata][:source] in [
        :auto_match,
        :only_owed,
        :collective_identifier
      ]

    case link_parts(transactions, invoice, stated, changeset.context, automatic?) do
      {:ok, parts, left} ->
        {linked, new} =
          Enum.split_with(parts, fn {transaction, _part} -> link_of(transaction, invoice) end)

        new =
          if automatic? and is_nil(stated), do: without_small_rests(new, left, invoice), else: new

        change_parts(linked, invoice, scope)
        add_links(changeset, new)

      {:error, message} ->
        Ash.Changeset.add_error(changeset, field: :transaction_ids, message: message)
    end
  end

  defp link_parts(
         transactions,
         %{outstanding_amount: %Money{currency: currency} = left} = invoice,
         %Money{currency: currency} = stated,
         %{restored?: true},
         _automatic?
       ) do
    if Money.positive?(left),
      do: parts(transactions, invoice, smaller(stated, left)),
      else: given_parts(transactions, invoice, fn _transaction -> Money.zero(left) end)
  end

  defp link_parts(transactions, invoice, stated, _context, _automatic?) when stated != nil,
    do: parts(transactions, invoice, stated)

  # A link that is restored was without an amount or paid nothing, and is again.
  defp link_parts(transactions, invoice, nil, %{settles_whole?: true}, _automatic?),
    do: given_parts(transactions, invoice, fn _transaction -> nil end)

  defp link_parts(transactions, invoice, nil, %{pays_nothing?: true}, _automatic?),
    do: given_parts(transactions, invoice, &Money.zero(&1.amount))

  defp link_parts(transactions, %{awaiting_history_reconciliation: true} = invoice, nil, _context, true),
    do: given_parts(transactions, invoice, fn _transaction -> nil end)

  defp link_parts(transactions, invoice, nil, _context, _automatic?), do: parts(transactions, invoice, nil)

  # The links that are there already stay as they are.
  defp given_parts(transactions, invoice, part) do
    parts =
      for transaction <- transactions do
        case link_of(transaction, invoice) do
          nil -> {transaction, part.(transaction)}
          link -> {transaction, link.amount}
        end
      end

    {:ok, parts, invoice.outstanding_amount}
  end

  defp add_links(changeset, parts) do
    links = Enum.map(parts, fn {transaction, part} -> %{id: transaction.id, amount: part} end)

    Ash.Changeset.manage_relationship(changeset, :transactions, links,
      type: :append,
      join_keys: [:amount]
    )
  end

  # `manage_relationship` does not touch a link that is there already. None gets a part below zero:
  # `part/4` only adds to the one it has, or takes a stated amount above zero.
  defp change_parts(parts, invoice, scope) do
    for {transaction, %Money{} = part} <- parts,
        link = link_of(transaction, invoice),
        not Money.equal?(link.amount, part),
        do: link.__struct__.set_amount!(link, %{amount: part}, scope: scope)
  end

  # Leaves out the amount of a link after which only a small rest stays, on the invoice or on the transfer.
  defp without_small_rests(parts, to_pay, invoice) do
    Enum.map(parts, fn
      {transaction, nil} ->
        {transaction, nil}

      {transaction, part} ->
        # A transfer keeps money only when the invoice needs no more, so one of the two is zero.
        rest = Money.add!(to_pay, Money.sub!(left(transaction, invoice), part))
        {transaction, if(small_rest?(rest, invoice.effective_amount_due), do: nil, else: part)}
    end)
  end

  defp small_rest?(rest, due) do
    most = smaller(Money.mult!(due, @small_rest.share), Money.new!(due.currency, @small_rest.sum))
    Money.positive?(rest) and Money.compare!(rest, most) != :gt
  end

  @doc """
  Works out how much of each transaction pays the invoice, and what the invoice then still needs. The
  transactions keep the order given, those linked to the invoice already first; a part is `nil` for one
  that can only settle it whole. The error is a Gettext message id.

  The invoice needs `:effective_amount_due`, `:outstanding_amount` and `:transactions_join_assoc`, a sale
  `:expected_transactions` and a cost `:effective_paid_before_issue` too. The transactions need
  `:sales_invoices_join_assoc` and `:cost_invoices`, for a sale `:unassigned_amount`, and for a cost what
  `cost_left/1` lists.
  """
  @spec parts([Transaction.t()], CostInvoice.t() | SalesInvoice.t(), Money.t() | nil) ::
          {:ok, [{Transaction.t(), Money.t() | nil}], left :: Money.t() | nil}
          | {:error, String.t()}
  def parts([_first, _second | _others], _invoice, %Money{}),
    do: {:error, gettext_noop("State the amount for one transaction at a time.")}

  def parts(transactions, invoice, stated) do
    {linked, new} = Enum.split_with(transactions, &link_of(&1, invoice))

    (linked ++ new)
    |> Enum.reduce_while({:ok, [], invoice.outstanding_amount}, fn transaction, {:ok, parts, left} ->
      case part(transaction, invoice, left, stated) do
        {:ok, part, left} -> {:cont, {:ok, [{transaction, part} | parts], left}}
        {:error, message} -> {:halt, {:error, message}}
      end
    end)
    |> case do
      {:ok, parts, left} -> {:ok, Enum.reverse(parts), left}
      {:error, message} -> {:error, message}
    end
  end

  @doc "The part of the invoice an existing link of the transaction pays: `nil` without a link or its amount."
  @spec own_part(Transaction.t(), CostInvoice.t() | SalesInvoice.t()) :: Money.t() | nil
  def own_part(transaction, invoice) do
    with %{amount: amount} <- link_of(transaction, invoice), do: amount
  end

  defp link_of(transaction, invoice),
    do: Enum.find(invoice.transactions_join_assoc, &(&1.transaction_id == transaction.id))

  defp part(transaction, invoice, left, stated) do
    cond do
      is_nil(link_of(transaction, invoice)) and spent?(transaction, invoice) ->
        {:error, gettext_noop("This transaction already pays other invoices and has nothing left.")}

      comparable?(transaction, invoice) ->
        compared_part(transaction, invoice, left, stated)

      stated ->
        {:error, gettext_noop("This transaction can only settle the whole invoice.")}

      true ->
        {:ok, own_part(transaction, invoice), left}
    end
  end

  defp compared_part(transaction, invoice, left, nil) do
    own = own_part(transaction, invoice)

    if prepayment?(transaction, invoice) do
      {:ok, own || Money.zero(left), left}
    else
      # Below zero when the bank lowered the transfer after it was split: the part stays then.
      more = transaction |> left(invoice) |> smaller(left) |> at_least_zero()
      {:ok, plus(own, more), Money.sub!(left, more)}
    end
  end

  defp compared_part(transaction, invoice, _left, stated) do
    room = room(transaction, invoice)
    most = plus(own_part(transaction, invoice), left(transaction, invoice))

    if fits?(stated, smaller(most, room)),
      do: {:ok, stated, Money.sub!(room, stated)},
      else: {:error, gettext_noop("The amount is more than the transaction has left or the invoice still needs.")}
  end

  # What the invoice needs without the transaction's own link. Below zero when a correction lowered it.
  defp room(transaction, invoice) do
    invoice.transactions_join_assoc
    |> List.delete(link_of(transaction, invoice))
    |> Enum.reduce(invoice.effective_amount_due, &Money.sub!(&2, &1.amount))
  end

  defp at_least_zero(amount), do: if(Money.negative?(amount), do: Money.zero(amount), else: amount)

  defp plus(nil, amount), do: amount
  defp plus(own, amount), do: Money.add!(own, amount)

  defp fits?(stated, most),
    do: stated.currency == most.currency and Money.positive?(stated) and Money.compare!(stated, most) != :gt

  # What the transfer has for another invoice of this kind, `nil` when that is not known.
  defp left(transaction, %SalesInvoice{}), do: transaction.unassigned_amount
  defp left(transaction, %CostInvoice{}), do: cost_left(transaction)

  @doc """
  What an outgoing transfer has left after the cost invoices it pays, without a minus: `nil` when that is
  not known, as for one that also has a sales invoice or an invoice in another currency. A link without an
  amount takes all its invoice asks for.

  The transaction needs `:sales_invoices_join_assoc`, `:cost_invoices_join_assoc` and `:cost_invoices` with
  `:effective_amount_due`.
  """
  @spec cost_left(Transaction.t()) :: Money.t() | nil
  def cost_left(%Transaction{amount: %Money{currency: currency} = amount} = transaction) do
    asked = Map.new(transaction.cost_invoices, &{&1.id, &1.effective_amount_due})

    taken =
      Enum.map(transaction.cost_invoices_join_assoc, &(&1.amount || asked[&1.cost_invoice_id]))

    if Money.negative?(amount) and transaction.sales_invoices_join_assoc == [] and
         Enum.all?(taken, &match?(%Money{currency: ^currency}, &1)),
       do: taken |> Enum.reduce(Money.abs(amount), &Money.sub!(&2, &1)) |> at_least_zero()
  end

  # A sale takes any transfer it cannot be compared with.
  defp spent?(transaction, %SalesInvoice{} = invoice),
    do: comparable?(transaction, invoice) and not Money.positive?(transaction.unassigned_amount)

  defp spent?(transaction, %CostInvoice{}) do
    left = cost_left(transaction)
    left != nil and not Money.positive?(left)
  end

  defp prepayment?(_transaction, %SalesInvoice{}), do: false

  defp prepayment?(transaction, %CostInvoice{issue_date: issue_date, effective_paid_before_issue: before} = invoice) do
    paid = Money.abs(transaction.amount)

    Decimal.positive?(before) and issue_date != nil and
      case Date.compare(transaction.booking_date, issue_date) do
        :lt ->
          true

        :eq ->
          not Money.equal?(paid, invoice.outstanding_amount) or
            Decimal.equal?(Money.to_decimal(paid), before)

        :gt ->
          false
      end
  end

  defp comparable?(transaction, %CostInvoice{} = invoice) do
    %{currency: currency} = due = invoice.effective_amount_due
    left = cost_left(transaction)

    left != nil and left.currency == currency and Money.positive?(due) and
      Enum.all?(invoice.transactions_join_assoc, &match?(%Money{currency: ^currency}, &1.amount))
  end

  defp comparable?(transaction, %SalesInvoice{} = invoice) do
    due = invoice.effective_amount_due
    currency = transaction.amount.currency

    match?(%Money{}, due) and Money.positive?(due) and Money.positive?(transaction.amount) and
      due.currency == currency and
      invoice.expected_transactions == [] and transaction.cost_invoices == [] and
      Enum.all?(
        invoice.transactions_join_assoc ++ transaction.sales_invoices_join_assoc,
        # A correction may have changed the invoice's currency since a link was made.
        &match?(%Money{currency: ^currency}, &1.amount)
      )
  end

  defp smaller(first, second), do: if(Money.compare!(first, second) == :gt, do: second, else: first)

  # Postgres cannot lock a row together with the joins its calculations need.
  defp locked_invoice(%resource{id: id}, scope) do
    own =
      if resource == CostInvoice, do: :effective_paid_before_issue, else: :expected_transactions

    id
    |> resource.by_id!(query: [lock: :for_update], scope: scope)
    |> Ash.load!([:effective_amount_due, :outstanding_amount, :transactions_join_assoc, own],
      scope: scope
    )
  end
end
