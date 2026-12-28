defmodule Firmowid.Invoicing.Changes.AssignTransferAmounts do
  @moduledoc """
  Links the transactions to a sales invoice and records how much of each pays it: the stated
  `amount`, or as much as the transfer has left and the invoice still needs.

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

  Runs after `ValidateTransactionAvailability`, which locks the transactions. The invoice is locked
  here, so two links made at once cannot both take the same money.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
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
    invoice = locked_invoice(changeset.data.id, scope)
    ids = Enum.uniq(Ash.Changeset.get_argument(changeset, :transaction_ids))
    stated = Ash.Changeset.get_argument(changeset, :amount)

    transactions =
      Finances.list_transactions!(%{ids: ids},
        load: [:unassigned_amount, :cost_invoices, :sales_invoices_join_assoc],
        query: [sort: [booking_date: :asc, id: :asc]],
        scope: scope
      )

    link(changeset, transactions, invoice, stated, scope)
  end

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
        do: SalesInvoiceTransaction.set_amount!(link, %{amount: part}, scope: scope)
  end

  # Leaves out the amount of a link after which only a small rest stays, on the invoice or on the transfer.
  defp without_small_rests(parts, to_pay, invoice) do
    Enum.map(parts, fn
      {transaction, nil} ->
        {transaction, nil}

      {transaction, part} ->
        # A transfer keeps money only when the invoice needs no more, so one of the two is zero.
        rest = Money.add!(to_pay, Money.sub!(transaction.unassigned_amount, part))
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

  The invoice needs `:effective_amount_due`, `:outstanding_amount`, `:transactions_join_assoc` and
  `:expected_transactions`; the transactions `:unassigned_amount`, `:cost_invoices` and
  `:sales_invoices_join_assoc`.
  """
  @spec parts([Transaction.t()], SalesInvoice.t(), Money.t() | nil) ::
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
  @spec own_part(Transaction.t(), SalesInvoice.t()) :: Money.t() | nil
  def own_part(transaction, invoice) do
    with %{amount: amount} <- link_of(transaction, invoice), do: amount
  end

  defp link_of(transaction, invoice),
    do: Enum.find(invoice.transactions_join_assoc, &(&1.transaction_id == transaction.id))

  defp part(transaction, invoice, left, stated) do
    own = own_part(transaction, invoice)
    unassigned = transaction.unassigned_amount

    cond do
      not comparable?(transaction, invoice) ->
        if stated,
          do: {:error, gettext_noop("This transaction can only settle the whole invoice.")},
          else: {:ok, own, left}

      is_nil(own) and not Money.positive?(unassigned) ->
        {:error, gettext_noop("This transaction already pays other invoices and has nothing left.")}

      is_nil(stated) ->
        # Below zero when the bank lowered the transfer after it was split: the part stays then.
        more = unassigned |> smaller(left) |> at_least_zero()
        {:ok, plus(own, more), Money.sub!(left, more)}

      true ->
        room = room(transaction, invoice)

        if fits?(stated, smaller(plus(own, unassigned), room)),
          do: {:ok, stated, Money.sub!(room, stated)},
          else: {:error, gettext_noop("The amount is more than the transaction has left or the invoice still needs.")}
    end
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

  defp comparable?(transaction, invoice) do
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
  defp locked_invoice(id, scope) do
    id
    |> SalesInvoice.by_id!(query: [lock: :for_update], scope: scope)
    |> Ash.load!(
      [
        :effective_amount_due,
        :outstanding_amount,
        :transactions_join_assoc,
        :expected_transactions
      ],
      scope: scope
    )
  end
end
