defmodule Firmowid.Invoicing.RepeatedInvoice do
  @moduledoc """
  Finds the cost invoices Firmowid has more than once: one added as a file and the same one fetched
  from KSeF, or a file added twice. Each copy waits for a payment of its own, so without this a
  person could pay the seller twice.

  Two invoices are the same one when the seller's NIP, the number and the issue date agree: some
  sellers number from 1 every month. Two invoices from KSeF are never the same.
  """

  import Ash.Expr, only: [expr: 1]

  alias Firmowid.Core.Nip
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope

  require Ash.Query

  @typedoc """
  What to do with an unpaid invoice that has copies: `:settled` has one that is already paid, or the
  transfers linked to the copies pay it together, `:copy` yields to a better one (that already paid in
  part, that from KSeF, or the first added), and `:first` is the best one.
  """
  @type role :: :settled | :copy | :first

  @doc """
  Returns the role of each invoice that has a copy, by its id. Needs `effective_amount`,
  `effective_paid_before_issue`, `outstanding_amount` and `unpaid_rest` loaded.
  """
  @spec roles([CostInvoice.t()], Scope.t()) :: %{Ash.UUID.t() => role()}
  def roles(invoices, scope) do
    keyed = for invoice <- invoices, key = key(invoice), do: {invoice, key}
    known = known(keyed, scope)

    for {invoice, key} <- keyed,
        copies = Enum.filter(known[key] || [], &same?(&1, invoice)),
        copies != [],
        into: %{},
        do: {invoice.id, role(invoice, copies)}
  end

  defp role(invoice, copies) do
    cond do
      Enum.any?(copies, &paid?(&1, invoice)) or paid_together?(invoice, copies) -> :settled
      Enum.any?(copies, &(rank(&1) < rank(invoice))) -> :copy
      true -> :first
    end
  end

  # What was paid on one copy counts only there, so the rest is to be paid on it.
  defp rank(invoice), do: {is_nil(invoice.unpaid_rest), is_nil(invoice.ksef_number), invoice.id}

  defp same?(other, invoice) do
    other.id != invoice.id and (is_nil(other.ksef_number) or is_nil(invoice.ksef_number)) and
      other.issue_date == invoice.issue_date
  end

  # What a copy says was paid has to cover the whole of both: a later correction may add to the invoice,
  # and a file may give only what was left to pay.
  defp paid?(copy, invoice) do
    due = Decimal.max(absolute(copy.amount), absolute(invoice.effective_amount))

    copy.calculations.matched? or
      (copy.paid_before_issue != nil and Decimal.gte?(copy.paid_before_issue, due))
  end

  # Whether the transfers linked to the copies pay all that those of the invoice left. When only some of
  # the copies say what was paid before the issue, a transfer of another may be that very payment, so what
  # the invoice says of it does not count.
  defp paid_together?(%{outstanding_amount: %Money{currency: currency} = left} = invoice, copies) do
    before = invoice.effective_paid_before_issue

    left =
      if Enum.all?(copies, &Decimal.equal?(&1.effective_paid_before_issue, before)),
        do: left,
        else: Money.add!(left, Money.new!(currency, before))

    paid = for %{transferred_amount: %Money{currency: ^currency} = paid} <- copies, do: paid
    Money.compare!(Enum.reduce(paid, Money.zero(left), &Money.add!/2), left) != :lt
  end

  defp absolute(money), do: money |> Money.to_decimal() |> Decimal.abs()

  defp key(invoice) do
    if invoice.invoice_identifier && Nip.valid?(invoice.seller_nip),
      do: {Nip.normalize_digits(invoice.seller_nip), number(invoice.invoice_identifier)}
  end

  # A file may be read with other spaces or letter case than KSeF has.
  defp number(identifier), do: identifier |> String.replace(~r/\s/u, "") |> String.upcase()

  defp known([], _scope), do: %{}

  # A person skips the copy they will not pay, and one that waits for the check of the history is not
  # listed: unless paid, neither may hide the invoice left. A skipped copy paid in part is settled, the rest
  # elsewhere. A correction from KSeF counts too: its amount is already in the invoice it
  # corrects, so the same one added as a file must not be paid again.
  defp known(keyed, scope) do
    numbers = keyed |> Enum.map(fn {_invoice, {_nip, number}} -> number end) |> Enum.uniq()

    %{}
    |> CostInvoice.query_to_list(scope: scope)
    |> Ash.Query.filter(
      ((skip_invoicing == false and awaiting_history_reconciliation == false) or
         reconciliation_status == :matched or
         (skip_invoicing == true and exists(transactions, true))) and
        fragment("upper(regexp_replace(?, '\\s', '', 'g'))", invoice_identifier) in ^numbers
    )
    |> Ash.Query.select([
      :issue_date,
      :amount,
      :paid_before_issue,
      :invoice_identifier,
      :seller_nip,
      :ksef_number
    ])
    |> Ash.Query.calculate(
      :matched?,
      :boolean,
      expr(
        reconciliation_status == :matched or
          (skip_invoicing == true and exists(transactions, true)) or
          exists(correction_invoices, exists(transactions, true))
      )
    )
    |> Ash.Query.load([:effective_paid_before_issue, :unpaid_rest, :transferred_amount])
    |> then(&CostInvoice.list!(query: &1, scope: scope))
    |> Enum.filter(&key/1)
    |> Enum.group_by(&key/1)
  end
end
