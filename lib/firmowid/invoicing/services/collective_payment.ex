defmodule Firmowid.Invoicing.Services.CollectivePayment do
  @moduledoc """
  Reads which sales invoices one incoming transfer pays from its title.

  From 2027 a payer names the invoices of a transfer either by their KSeF numbers or by collective
  identifiers created in KSeF. KSeF knows the exact list of invoices under an identifier. How much
  is paid on each is optional there, so an invoice without an amount is assumed to be paid in full.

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

  @type line :: %{invoice: SalesInvoice.t(), due: Money.t(), paid: Money.t() | nil}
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

    * `lines` are the invoices, settled ones too (their `reconciliation_status` is loaded).
      `due` is the invoice's amount after corrections, whatever was paid on it before; `paid` is
      what KSeF says this transfer pays, `nil` when it does not say. A correction stands for the
      invoice it corrects.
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

  # Banks break long titles, and the bank parser joins the parts with " | ". Some drop the hyphens.
  defp references(%Transaction{amount: amount, remittance_information_unstructured: title}, nip) do
    if Money.positive?(amount) do
      title = (title || "") |> String.replace(~r/[\s|]/u, "") |> String.upcase()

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
      |> Enum.map(&%{invoice: &1, due: &1.effective_amount_due, paid: paid(payments[&1.id])})

    unresolved = missing |> Enum.map(& &1["ksefNumber"]) |> Enum.uniq()
    total = if unresolved == [], do: total(transferred, lines)

    %{
      lines: lines,
      unresolved: unresolved,
      total: total,
      difference: total && Money.sub!(transferred, total)
    }
  end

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
