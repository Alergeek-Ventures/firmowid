defmodule Firmowid.Invoicing.Matching.Windowing do
  @moduledoc """
  Pre-filters transactions to a broad candidate set for invoice matching.

  The filter is intentionally permissive and is meant only as the first
  narrowing step before detailed matching. `index/1` groups pending
  transactions by booking month so a pass over many invoices does not scan them
  all for every invoice.
  """

  alias Firmowid.Currencies.Converter, as: Currencies
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RateDate
  alias Firmowid.Invoicing.SalesInvoice

  defstruct by_month: %{}

  # As in `Matching.Certainty`: names of unrelated companies stay below it.
  @same_name 0.8

  @typep month :: {integer(), 1..12}

  @type t :: %__MODULE__{
          by_month: %{month() => [{Transaction.t(), non_neg_integer()}]}
        }

  @doc """
  Groups transactions by booking month, remembering each one's input position.

  Every transaction must have a booking date and an amount.
  """
  @spec index([Transaction.t()]) :: t()
  def index(transactions) do
    by_month =
      transactions
      |> Enum.with_index()
      |> Enum.group_by(fn {transaction, _position} ->
        {transaction.booking_date.year, transaction.booking_date.month}
      end)

    %__MODULE__{by_month: by_month}
  end

  @doc """
  Returns the first and the last booking date a payment of the invoice may have: 30 days
  before the issue date and 60 days after the due date. Without either date there is none.

  With a misread due date (`ParametrizedResult.misread_due_date?/1`) the last day counts from the issue
  date.
  """
  @spec date_window(CostInvoice.t() | SalesInvoice.t()) :: {Date.t(), Date.t()} | nil
  def date_window(%{issue_date: issue_date, due_date: due_date}) when is_nil(issue_date) or is_nil(due_date), do: nil

  def date_window(%{issue_date: issue_date, due_date: due_date} = invoice) do
    payable_until =
      if ParametrizedResult.misread_due_date?(invoice), do: issue_date, else: due_date

    {Date.shift(issue_date, day: -30), Date.shift(payable_until, day: 60)}
  end

  @doc """
  Returns the first and the last booking date of the transactions worth reading for the invoice.

  Later than `date_window/1` allows, only a payment whose title names the invoice is its candidate, up
  to 180 days after the due date. Not longer, because a seller who numbers invoices anew every year
  gives the same number again. The 30 days before it are for `pre_filter_proposals/2` only.
  """
  @spec search_window(CostInvoice.t() | SalesInvoice.t()) :: {Date.t(), Date.t()} | nil
  def search_window(invoice) do
    with {first_day, last_day} <- date_window(invoice),
         do: {Date.shift(first_day, day: -30), Date.shift(last_day, day: 120)}
  end

  @doc "Whether the transaction was booked after the last day of the invoice's `date_window/1`."
  @spec booked_late?(CostInvoice.t() | SalesInvoice.t(), Transaction.t()) :: boolean()
  def booked_late?(invoice, transaction) do
    case date_window(invoice) do
      nil -> false
      {_first_day, last_day} -> Date.after?(transaction.booking_date, last_day)
    end
  end

  @doc """
  Whether the transaction's amount is no reason to hesitate before linking it. An invoice keeps what is
  left to pay, so a part fits it, and so does a part of what a seller gives back: the rest stays owed. A
  transaction above what a cost invoice asks for may pay another one: nothing here shows what it has left.
  In another currency it settles the cost whole; the bank's own rate is not known, so about as much is
  enough.
  """
  @spec amount_fits_link?(CostInvoice.t() | SalesInvoice.t(), Transaction.t()) :: boolean()
  def amount_fits_link?(%CostInvoice{} = invoice, transaction) do
    cond do
      Money.positive?(transaction.amount) ->
        true

      same_currency?(invoice, transaction) ->
        asked = Money.abs(ParametrizedResult.invoice_amount(invoice))
        Money.compare!(Money.abs(transaction.amount), asked) != :gt

      true ->
        within_amount_window?(invoice, transaction)
    end
  end

  def amount_fits_link?(_sales_invoice, _transaction), do: true

  @doc """
  Keeps the transactions on the invoice's side (outgoing for a cost invoice,
  incoming for a sales invoice) booked within its `date_window/1`, whose amount
  is within 10% of the invoice's, in PLN when their currencies differ. One booked later, within
  `search_window/1`, stays when its title names the invoice.

  Takes a transaction list or an index built with `index/1`. Returns the
  candidates in their input order.
  """
  @spec pre_filter_invoice_transactions(
          CostInvoice.t() | SalesInvoice.t(),
          [Transaction.t()] | t()
        ) :: [Transaction.t()]
  def pre_filter_invoice_transactions(%{issue_date: issue_date, due_date: due_date}, _transactions)
      when is_nil(issue_date) or is_nil(due_date), do: []

  def pre_filter_invoice_transactions(%module{} = invoice, transactions) when module in [CostInvoice, SalesInvoice] do
    {first_day, last_day} = search_window(invoice)

    transactions
    |> within_dates(first_day, last_day)
    |> Enum.filter(&candidate?(invoice, module, &1))
  end

  @doc """
  The same as `pre_filter_invoice_transactions/2` for a list a person chooses from, which also keeps
  what is likely this invoice's though it must not be linked by itself:

    * a payment of any amount whose title names the invoice: a part of it, or several invoices at once,
    * one to or from a party of the same name when the invoice's amount is zero, as on one that shows
      nothing left to pay,
    * one booked up to 60 days before the issue date, of exactly the invoice's amount.
  """
  @spec pre_filter_proposals(CostInvoice.t() | SalesInvoice.t(), [Transaction.t()]) :: [
          Transaction.t()
        ]
  def pre_filter_proposals(%{issue_date: issue_date, due_date: due_date}, _transactions)
      when is_nil(issue_date) or is_nil(due_date), do: []

  def pre_filter_proposals(%module{} = invoice, transactions) when module in [CostInvoice, SalesInvoice] do
    {first_day, last_day} = search_window(invoice)

    transactions
    |> within_dates(first_day, last_day)
    |> Enum.filter(fn transaction ->
      candidate?(invoice, module, transaction) or
        (on_invoice_side?(module, transaction) and likely?(invoice, transaction))
    end)
  end

  # The amounts come last: a currency without a rate raises, which a transfer left out anyway must not do.
  defp candidate?(invoice, module, transaction) do
    on_invoice_side?(module, transaction) and
      in_window_or_named_later?(invoice, transaction) and
      within_amount_window?(invoice, transaction)
  end

  # Reading a title is slow, and a pass compares every open invoice with the transfers of half a year. In one
  # currency the amounts need no rate, so there they rule out nearly every late transfer first.
  defp in_window_or_named_later?(invoice, transaction) do
    case booked(invoice, transaction) do
      :in_window ->
        true

      :later ->
        (not same_currency?(invoice, transaction) or within_amount_window?(invoice, transaction)) and
          names_invoice?(invoice, transaction)

      :earlier ->
        false
    end
  end

  defp likely?(invoice, transaction) do
    names_invoice?(invoice, transaction) or
      case booked(invoice, transaction) do
        :in_window -> zero?(invoice) and same_party?(invoice, transaction)
        :earlier -> exact_amount?(invoice, transaction)
        :later -> false
      end
  end

  defp booked(invoice, transaction) do
    {first_day, last_day} = date_window(invoice)

    cond do
      Date.before?(transaction.booking_date, first_day) -> :earlier
      Date.after?(transaction.booking_date, last_day) -> :later
      true -> :in_window
    end
  end

  defp same_party?(invoice, transaction),
    do: ParametrizedResult.transaction_side_similarity(invoice, transaction) >= @same_name

  defp zero?(invoice), do: Money.zero?(ParametrizedResult.invoice_amount(invoice))

  # A card payment in another currency tells the invoice's amount in its title.
  defp exact_amount?(invoice, transaction) do
    Money.equal?(
      Money.abs(ParametrizedResult.invoice_amount(invoice)),
      Money.abs(transaction.amount)
    ) or
      ParametrizedResult.amount_in_title?(invoice, transaction)
  end

  defp names_invoice?(invoice, transaction) do
    InvoiceNumber.named?(
      transaction.remittance_information_unstructured,
      ParametrizedResult.invoice_identifier(invoice),
      invoice.ksef_number,
      ParametrizedResult.title_amounts(invoice, transaction)
    )
  end

  @doc """
  Whether the invoice could be compared with the transaction, by its side and `date_window/1` alone.
  The amounts are left out, so this answers also when they cannot be converted.
  """
  @spec comparable?(CostInvoice.t() | SalesInvoice.t(), Transaction.t()) :: boolean()
  def comparable?(%module{} = invoice, transaction) do
    case date_window(invoice) do
      nil ->
        false

      {first, last} ->
        within_time_window?(first, last, transaction.booking_date) and
          on_invoice_side?(module, transaction)
    end
  end

  # An index is read only in the months the window touches; the input positions
  # decide the scoring order and the ties.
  defp within_dates(%__MODULE__{} = index, past_cutoff, future_cutoff) do
    first_month = {past_cutoff.year, past_cutoff.month}
    last_month = {future_cutoff.year, future_cutoff.month}

    pairs =
      for {month, entries} <- index.by_month,
          month >= first_month,
          month <= last_month,
          {transaction, position} <- entries,
          within_time_window?(past_cutoff, future_cutoff, transaction.booking_date),
          do: {position, transaction}

    pairs
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp within_dates(transactions, past_cutoff, future_cutoff) do
    Enum.filter(transactions, fn transaction ->
      within_time_window?(past_cutoff, future_cutoff, transaction.booking_date)
    end)
  end

  defp within_amount_window?(invoice, transaction) do
    {invoice_amount, transaction_amount} = comparable_amounts(invoice, transaction)

    Decimal.gte?(transaction_amount, Decimal.mult(invoice_amount, Decimal.new("0.9"))) and
      Decimal.lte?(transaction_amount, Decimal.mult(invoice_amount, Decimal.new("1.1")))
  end

  # Amounts in one currency are compared as they are: in PLN, a change of the rate between the two days
  # would add to their difference.
  defp comparable_amounts(invoice, transaction) do
    invoice_amount = ParametrizedResult.invoice_amount(invoice)

    if same_currency?(invoice, transaction) do
      {absolute(invoice_amount), absolute(transaction.amount)}
    else
      {pln_amount(invoice_amount, invoice.issue_date), pln_amount(transaction.amount, transaction.booking_date)}
    end
  end

  defp same_currency?(invoice, transaction) do
    invoice_amount = ParametrizedResult.invoice_amount(invoice)
    Money.to_currency_code(invoice_amount) == Money.to_currency_code(transaction.amount)
  end

  defp within_time_window?(past_cutoff, future_cutoff, transaction_date) do
    Date.compare(transaction_date, past_cutoff) in [:gt, :eq] and
      Date.compare(transaction_date, future_cutoff) in [:lt, :eq]
  end

  defp on_invoice_side?(CostInvoice, transaction), do: Decimal.lt?(Money.to_decimal(transaction.amount), 0)

  defp on_invoice_side?(SalesInvoice, transaction), do: Decimal.gt?(Money.to_decimal(transaction.amount), 0)

  defp absolute(money), do: money |> Money.to_decimal() |> Decimal.abs()

  @doc """
  The amount in PLN without its sign, at the exchange rate of the date. Raises when there is no rate.
  """
  @spec pln_amount(Money.t(), Date.t()) :: Decimal.t()
  def pln_amount(%Money{currency: :PLN} = money, _date), do: absolute(money)

  def pln_amount(money, date) do
    money
    |> absolute()
    |> Currencies.normalize_amount_to_pln(
      money |> Money.to_currency_code() |> Atom.to_string(),
      RateDate.normalize_rate_date(date)
    )
  end
end
