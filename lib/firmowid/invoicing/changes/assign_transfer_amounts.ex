defmodule Firmowid.Invoicing.Changes.AssignTransferAmounts do
  @moduledoc """
  Links the transactions to a sales invoice and records how much of each pays it: the stated
  `amount`, or as much as the transfer has left and the invoice still needs.

  A transfer linked to an invoice that others already paid is a double payment: it pays nothing and
  stays whole as an overpayment. The amount is left out, so that the link settles the whole invoice,
  where parts cannot be compared: another currency, a refund, an invoice paid on issue, and a side
  that already has a link without an amount, or where such a link is restored. Automatic matching leaves it out too, unless the payer
  stated it: it accepts small differences, such as a bank fee, and nobody would close such a rest.

  Runs after `ValidateTransactionAvailability`, which locks the transactions. The invoice is locked
  here, so two links made at once cannot both take the same money.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  @impl true
  def change(changeset, _opts, context) do
    # A company API key's account may run it too, which `Scope.new!/2` does not take.
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    Ash.Changeset.before_action(changeset, &assign(&1, scope))
  end

  defp assign(%{valid?: false} = changeset, _scope), do: changeset

  defp assign(changeset, scope) do
    invoice = locked_invoice(changeset.data.id, scope)
    linked = MapSet.new(invoice.transactions_join_assoc, & &1.transaction_id)
    ids = Enum.uniq(Ash.Changeset.get_argument(changeset, :transaction_ids))
    stated = Ash.Changeset.get_argument(changeset, :amount)

    transactions =
      Finances.list_transactions!(%{ids: Enum.reject(ids, &(&1 in linked))},
        load: [:unassigned_amount, :cost_invoices, :sales_invoices_join_assoc],
        query: [sort: [booking_date: :asc, id: :asc]],
        scope: scope
      )

    if stated && length(ids) > 1 do
      Ash.Changeset.add_error(changeset,
        field: :amount,
        message: gettext_noop("State the amount for one transaction at a time.")
      )
    else
      link(changeset, transactions, invoice, stated)
    end
  end

  defp link(changeset, transactions, invoice, stated) do
    automatic? =
      changeset.context[:ash_events_metadata][:source] in [:auto_match, :collective_identifier]

    whole? = is_nil(stated) and (automatic? or changeset.context[:settles_whole?] == true)

    parts =
      if whole?,
        do: {:ok, Enum.map(transactions, &{&1, nil})},
        else: parts(transactions, invoice, stated)

    case parts do
      {:ok, parts} ->
        links = Enum.map(parts, fn {transaction, part} -> %{id: transaction.id, amount: part} end)

        Ash.Changeset.manage_relationship(changeset, :transactions, links,
          type: :append,
          join_keys: [:amount]
        )

      {:error, message} ->
        Ash.Changeset.add_error(changeset, field: :transaction_ids, message: message)
    end
  end

  @doc """
  Works out how much of each transaction pays the invoice, in the order given: `nil` for one that can
  only settle it whole. The error is a Gettext message id.

  The invoice needs `:effective_amount_due`, `:outstanding_amount`, `:transactions_join_assoc` and
  `:expected_transactions`; the transactions `:unassigned_amount`, `:cost_invoices` and
  `:sales_invoices_join_assoc`.
  """
  @spec parts([Transaction.t()], SalesInvoice.t(), Money.t() | nil) ::
          {:ok, [{Transaction.t(), Money.t() | nil}]} | {:error, String.t()}
  def parts(transactions, invoice, stated) do
    transactions
    |> Enum.reduce_while({:ok, [], invoice.outstanding_amount}, fn transaction, {:ok, parts, left} ->
      case part(transaction, invoice, left, stated) do
        {:ok, nil} -> {:cont, {:ok, [{transaction, nil} | parts], left}}
        {:ok, part} -> {:cont, {:ok, [{transaction, part} | parts], Money.sub!(left, part)}}
        {:error, message} -> {:halt, {:error, message}}
      end
    end)
    |> case do
      {:ok, parts, _left} -> {:ok, Enum.reverse(parts)}
      {:error, message} -> {:error, message}
    end
  end

  defp part(transaction, invoice, left, stated) do
    cond do
      not comparable?(transaction, invoice) ->
        if stated,
          do: {:error, gettext_noop("This transaction can only settle the whole invoice.")},
          else: {:ok, nil}

      not Money.positive?(transaction.unassigned_amount) ->
        {:error, gettext_noop("This transaction already pays other invoices and has nothing left.")}

      is_nil(stated) ->
        {:ok, smaller(transaction.unassigned_amount, left)}

      fits?(stated, smaller(transaction.unassigned_amount, left)) ->
        {:ok, stated}

      true ->
        {:error, gettext_noop("The amount is more than the transaction has left or the invoice still needs.")}
    end
  end

  defp fits?(stated, most),
    do: stated.currency == most.currency and Money.positive?(stated) and Money.compare!(stated, most) != :gt

  defp comparable?(transaction, invoice) do
    due = invoice.effective_amount_due

    match?(%Money{}, due) and Money.positive?(due) and Money.positive?(transaction.amount) and
      due.currency == transaction.amount.currency and
      invoice.expected_transactions == [] and transaction.cost_invoices == [] and
      Enum.all?(
        invoice.transactions_join_assoc ++ transaction.sales_invoices_join_assoc,
        & &1.amount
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
