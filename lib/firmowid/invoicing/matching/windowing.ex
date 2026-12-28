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
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RateDate
  alias Firmowid.Invoicing.SalesInvoice

  defstruct by_month: %{}

  # How long before the issue date a due date is still believed.
  @misread_due_date_days 30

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

  A due date more than 30 days before the issue date is a misread one, so the last day counts from the
  issue date then. One closer to it is of an invoice paid in advance.
  """
  @spec date_window(CostInvoice.t() | SalesInvoice.t()) :: {Date.t(), Date.t()} | nil
  def date_window(%{issue_date: issue_date, due_date: due_date}) when is_nil(issue_date) or is_nil(due_date), do: nil

  def date_window(%{issue_date: issue_date, due_date: due_date}) do
    misread? = Date.diff(issue_date, due_date) > @misread_due_date_days
    payable_until = if misread?, do: issue_date, else: due_date

    {Date.shift(issue_date, day: -30), Date.shift(payable_until, day: 60)}
  end

  @doc """
  Keeps the transactions on the invoice's side (outgoing for a cost invoice,
  incoming for a sales invoice) booked within its `date_window/1`, whose amount
  in PLN is within 10% of the invoice's.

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
    {past_cutoff, future_cutoff} = date_window(invoice)

    case within_dates(transactions, past_cutoff, future_cutoff) do
      # An empty window needs neither the invoice amount nor an exchange rate.
      [] -> []
      window -> filter_window(invoice, module, window)
    end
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

  defp filter_window(invoice, module, window) do
    invoice_amount = ParametrizedResult.invoice_amount(invoice)

    # A PLN invoice needs no exchange rate, so its bounds are computed once per
    # call; another currency still converts the invoice for every pair.
    matches_amount? =
      if Money.to_currency_code(invoice_amount) == :PLN do
        bounds = amount_bounds(pln_amount(invoice_amount, invoice.issue_date))
        fn transaction -> within_amount_window?(bounds, transaction) end
      else
        # The invoice goes first, so the rate reads and their order do not change.
        fn transaction ->
          bounds = amount_bounds(pln_amount(invoice_amount, invoice.issue_date))
          within_amount_window?(bounds, transaction)
        end
      end

    Enum.filter(window, fn transaction ->
      matches_amount?.(transaction) and on_invoice_side?(module, transaction)
    end)
  end

  defp within_amount_window?({lower, upper}, transaction) do
    transaction_amount = pln_amount(transaction.amount, transaction.booking_date)

    Decimal.gte?(transaction_amount, lower) and Decimal.lte?(transaction_amount, upper)
  end

  defp amount_bounds(invoice_amount_pln) do
    {Decimal.mult(invoice_amount_pln, Decimal.new("0.9")), Decimal.mult(invoice_amount_pln, Decimal.new("1.1"))}
  end

  defp within_time_window?(past_cutoff, future_cutoff, transaction_date) do
    Date.compare(transaction_date, past_cutoff) in [:gt, :eq] and
      Date.compare(transaction_date, future_cutoff) in [:lt, :eq]
  end

  defp on_invoice_side?(CostInvoice, transaction), do: Decimal.lt?(Money.to_decimal(transaction.amount), 0)

  defp on_invoice_side?(SalesInvoice, transaction), do: Decimal.gt?(Money.to_decimal(transaction.amount), 0)

  @doc """
  The amount in PLN without its sign, at the exchange rate of the date. Raises when there is no rate.
  """
  @spec pln_amount(Money.t(), Date.t()) :: Decimal.t()
  def pln_amount(%Money{currency: :PLN} = money, _date), do: money |> Money.to_decimal() |> Decimal.abs()

  def pln_amount(money, date) do
    money
    |> Money.to_decimal()
    |> Decimal.abs()
    |> Currencies.normalize_amount_to_pln(
      money |> Money.to_currency_code() |> Atom.to_string(),
      RateDate.normalize_rate_date(date)
    )
  end
end
