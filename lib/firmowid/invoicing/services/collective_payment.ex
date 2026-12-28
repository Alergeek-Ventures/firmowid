defmodule Firmowid.Invoicing.Services.CollectivePayment do
  @moduledoc """
  Reads which sales invoices one incoming transfer pays from its title.

  From 2027 a payer names the invoices of a transfer either by their KSeF numbers or by collective
  identifiers created in KSeF. KSeF knows the exact list of invoices under an identifier. How much
  is paid on each is optional there, so an invoice without an amount is assumed to be paid in full
  when the transfer is enough for it. When it is not, the split proposed to a person pays what the
  payer stated first, then the invoices due the earliest, as article 451 of the Civil Code does with
  a payment its payer did not assign.

  Both kinds of numbers start with the seller's NIP. Only those with the organization's own NIP
  count: KSeF lists the invoices of any seller to whoever asks, and a supplier's refund may name
  the supplier's invoices.
  """

  alias Firmowid.Core
  alias Firmowid.ErrorKind
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  require Ash.Query
  require Logger

  # Seller's NIP, IZ with the year and month, a technical part and a checksum: the format of
  # `collectiveIdentifierNumber` in https://api.ksef.mf.gov.pl/docs/v2.
  @identifier ~r/(\d{10})-?(IZ\d{6})-?([0-9A-F]{12})-?([0-9A-F]{2})/

  # Seller's NIP, the day KSeF took the invoice, a technical part and a checksum. The technical part
  # has a hyphen in the middle in numbers of KSeF 1.0.
  @ksef_number ~r/(\d{10})-?(20\d{6})-?([0-9A-F]{6}-?[0-9A-F]{6})-?([0-9A-F]{2})/

  @ask_for_days 30

  @type line :: %{
          invoice: SalesInvoice.t(),
          due: Money.t(),
          paid: Money.t() | nil,
          part: Money.t() | nil
        }
  @type proposal :: %{
          lines: [line()],
          unresolved: [String.t()],
          total: Money.t() | nil,
          difference: Money.t() | nil
        }

  @doc """
  Splits transactions into the collective transfers, which come in and name a collective identifier
  or several KSeF numbers of the organization, and the others.
  """
  @spec split([Transaction.t()], Scope.t()) :: {[Transaction.t()], [Transaction.t()]}
  def split([], _scope), do: {[], []}

  def split(transactions, scope) do
    nip = own_nip(scope)
    Enum.split_with(transactions, &(&1 |> references(nip) |> collective?()))
  end

  defp collective?({[], numbers}), do: match?([_first, _second | _], numbers)
  defp collective?({_identifiers, _numbers}), do: true

  defp own_nip(scope), do: Core.get_organization!(scope.tenant, scope: scope).nip

  @doc """
  Asks KSeF about the collective identifiers in the titles that Firmowid has no answer for yet,
  one request each. A transfer booked over #{@ask_for_days} days ago is not asked about, so that a
  number KSeF refuses, such as a mistyped one, is not asked about for ever.

  A failure is only logged: the next pass asks again. Unless the number itself was the reason,
  the remaining ones wait for that pass too.
  """
  @spec fetch([Transaction.t()], Scope.t()) :: :ok
  def fetch([], _scope), do: :ok

  def fetch(transactions, scope) do
    oldest = Date.add(LocalDate.today(), -@ask_for_days)
    nip = own_nip(scope)

    transactions
    |> Enum.reject(&Date.before?(&1.booking_date, oldest))
    |> Enum.flat_map(&(&1 |> references(nip) |> elem(0)))
    |> Enum.uniq()
    |> Enum.reduce_while(:ok, fn identifier, :ok ->
      case Ksef.fetch_collective_identifier(identifier, scope) do
        :ok ->
          {:cont, :ok}

        {:error, reason} ->
          Logger.info("No KSeF list for a collective identifier: #{ErrorKind.classify(reason)}")
          if about_identifier?(reason), do: {:cont, :ok}, else: {:halt, :ok}
      end
    end)
  end

  defp about_identifier?(reason), do: reason in [:no_invoices, :too_many_invoices, :refused]

  @doc """
  Proposes the invoices a transfer pays, or `:none` when it is not collective or KSeF has not
  answered about an identifier in it yet (`fetch/2`).

    * `lines` are the invoices by due date, settled ones too (their `reconciliation_status` is
      loaded). `due` is what is left to pay on the invoice; `paid` is what KSeF says this transfer
      pays, `nil` when it does not say. `part` is what the proposed split gives it: zero for one
      that is settled or for which the transfer is not enough, `nil` when the currencies differ and
      the transfer can only settle all of it. A correction stands for the invoice it corrects.
    * `unresolved` are the KSeF numbers without a payable invoice in Firmowid. Every advance
      invoice and a correction with nothing to pay are among them.
    * `difference` is the transfer minus the `total` due on the lines. Both are `nil` when they
      cannot be told: no lines, a number unresolved, or different currencies.
  """
  @spec propose(Transaction.t(), Scope.t()) :: :none | {:ok, proposal()}
  def propose(%Transaction{organization_id: organization_id} = transaction, %Scope{tenant: organization_id} = scope) do
    {identifiers, numbers} = references = references(transaction, own_nip(scope))

    stored =
      if identifiers == [], do: %{}, else: Ksef.collective_identifier_invoices(identifiers, scope)

    if collective?(references) and Enum.all?(identifiers, &is_map_key(stored, &1)) do
      listed = Enum.flat_map(identifiers, &stored[&1])
      {:ok, proposal(listed, numbers, transaction.amount, scope)}
    else
      :none
    end
  end

  @doc """
  The title without spaces and breaks, in capital letters, to look for KSeF numbers in: banks break
  long titles, and the bank parser joins the parts with " | ".
  """
  @spec unbroken(String.t() | nil) :: String.t()
  def unbroken(title), do: (title || "") |> String.replace(~r/[\s|]/u, "") |> String.upcase()

  # Some banks drop the hyphens.
  defp references(%Transaction{amount: amount, remittance_information_unstructured: title}, nip) do
    if Money.positive?(amount) do
      title = unbroken(title)

      {scan(@identifier, title, nip), scan(@ksef_number, Regex.replace(@identifier, title, " "), nip)}
    else
      {[], []}
    end
  end

  defp scan(regex, title, nip) do
    for [^nip | _rest] = parts <- Regex.scan(regex, title, capture: :all_but_first),
        uniq: true,
        do: Enum.join(parts, "-")
  end

  # What KSeF lists counts before the title, which gives no amounts and may name the same invoice.
  defp proposal(listed, numbers, transferred, scope) do
    invoices = payable_invoices(Enum.map(listed, & &1["ksefNumber"]) ++ numbers, scope)
    payable = &if(invoice = invoices[&1], do: invoice.id, else: &1)
    listed_ids = MapSet.new(listed, &payable.(&1["ksefNumber"]))

    named =
      for number <- numbers, payable.(number) not in listed_ids, do: %{"ksefNumber" => number}

    {found, missing} =
      Enum.split_with(listed ++ named, &is_map_key(invoices, &1["ksefNumber"]))

    payments = Enum.group_by(found, &invoices[&1["ksefNumber"]].id, & &1["payment"])

    lines =
      found
      |> Enum.map(&invoices[&1["ksefNumber"]])
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(&{Date.to_gregorian_days(&1.effective_due_date || ~D[9999-12-31]), &1.invoice_number, &1.id})
      |> Enum.map(&%{invoice: &1, due: &1.outstanding_amount, paid: paid(payments[&1.id])})
      |> split_transfer(transferred)

    unresolved = missing |> Enum.map(& &1["ksefNumber"]) |> Enum.uniq()
    total = if unresolved == [], do: total(transferred, lines)

    %{
      lines: lines,
      unresolved: unresolved,
      total: total,
      difference: total && Money.sub!(transferred, total)
    }
  end

  # What the payer stated goes first, then the invoices due the earliest take what is left.
  defp split_transfer(lines, transferred) do
    {stated, others} =
      lines |> Enum.with_index() |> Enum.split_with(fn {line, _index} -> line.paid end)

    {lines, _left} =
      Enum.map_reduce(stated ++ others, transferred, fn {line, index}, left ->
        part = part(line, left)
        {{Map.put(line, :part, part), index}, if(part, do: Money.sub!(left, part), else: left)}
      end)

    lines |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
  end

  defp part(line, left) do
    cond do
      line.invoice.reconciliation_status != :pending -> Money.new!(left.currency, 0)
      line.due.currency != left.currency -> nil
      comparable?(line.paid, left) -> Enum.reduce([line.due, line.paid], left, &smaller/2)
      true -> smaller(line.due, left)
    end
  end

  defp comparable?(%Money{currency: currency} = paid, %Money{currency: currency}), do: Money.positive?(paid)

  defp comparable?(_paid, _left), do: false

  defp smaller(first, second), do: if(Money.compare!(first, second) == :gt, do: second, else: first)

  @doc "Whether the transfer pays every listed invoice in full, so that no person has to decide."
  @spec exact?(proposal()) :: boolean()
  def exact?(%{difference: nil}), do: false

  def exact?(%{lines: lines, difference: difference}) do
    Money.zero?(difference) and
      Enum.all?(lines, fn line ->
        line.invoice.reconciliation_status == :pending and
          (is_nil(line.paid) or Money.equal?(line.paid, line.due))
      end)
  end

  @doc """
  Whether the payer stated in KSeF a possible amount for every listed invoice and together they are
  the transfer. Some of the invoices may then be paid only in part, and no person has to decide.
  """
  @spec split_by_payer?(proposal()) :: boolean()
  def split_by_payer?(%{difference: nil}), do: false

  def split_by_payer?(%{lines: lines, total: total, difference: difference}) do
    Enum.all?(lines, fn line ->
      line.invoice.reconciliation_status == :pending and line.paid != nil and
        Money.equal?(line.paid, line.part)
    end) and
      lines
      |> Enum.map(& &1.part)
      |> Enum.reduce(&Money.add!/2)
      |> Money.equal?(Money.add!(total, difference))
  end

  @doc """
  The links of a transfer nobody has to decide about, for
  `Invoicing.connect_transaction_to_invoices/4`, each with its part.

  When the transfer pays every invoice in full and one of them has nothing to pay, such as a cancelled
  one, or awaits the reconciliation of its imported history, that one can only be settled whole. A
  transfer cannot have links of both kinds, so then all of them are, whatever the payer stated. A
  split that leaves something to pay keeps the stated amounts.
  """
  @spec certain_links(proposal()) :: [{:sales, Ash.UUID.t(), Money.t() | :all}]
  def certain_links(%{lines: lines} = proposal) do
    whole? = exact?(proposal) and Enum.any?(lines, &settled_only_whole?/1)
    Enum.map(lines, &{:sales, &1.invoice.id, if(whole?, do: :all, else: &1.part)})
  end

  defp settled_only_whole?(line), do: line.invoice.awaiting_history_reconciliation or not Money.positive?(line.part)

  @doc "The links the proposed split makes, for `Invoicing.connect_transaction_to_invoices/4`."
  @spec links(proposal()) :: [{:sales, Ash.UUID.t(), Money.t() | nil}]
  def links(%{lines: lines}) do
    for %{invoice: %{reconciliation_status: :pending} = invoice, part: part} <- lines,
        is_nil(part) or Money.positive?(part),
        do: {:sales, invoice.id, part}
  end

  # Keyed by every KSeF number that stands for the invoice: its own and its corrections'.
  defp payable_invoices(numbers, scope) do
    query =
      SalesInvoice
      |> Ash.Query.filter(do: SalesInvoice.payable_filter())
      |> Ash.Query.filter(ksef_number in ^numbers or exists(corrections, ksef_number in ^numbers))

    invoices =
      Invoicing.list_sales_invoices!(%{},
        query: query,
        load: [
          :corrections,
          :effective_amount_due,
          :outstanding_amount,
          :effective_due_date,
          :effective_buyer_display_name_label,
          :reconciliation_status
        ],
        scope: scope
      )

    for invoice <- invoices,
        %{ksef_number: number} when is_binary(number) <- [invoice | invoice.corrections],
        into: %{},
        do: {number, invoice}
  end

  # The parts of one invoice add up. One without an amount pays all of it.
  defp paid(payments) do
    if Enum.all?(payments), do: payments |> Enum.map(&payment/1) |> Enum.reduce(&Money.add!/2)
  end

  # JSON gives 100.5 as a float, which Money refuses.
  defp payment(%{"amount" => amount, "currency" => currency}),
    do: Money.new!(currency, amount |> to_string() |> Decimal.new())

  defp total(_transferred, []), do: nil

  defp total(transferred, lines) do
    if Enum.all?(lines, &(&1.due.currency == transferred.currency)),
      do: lines |> Enum.map(& &1.due) |> Enum.reduce(&Money.add!/2)
  end
end
