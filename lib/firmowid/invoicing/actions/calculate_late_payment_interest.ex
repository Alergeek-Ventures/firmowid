defmodule Firmowid.Invoicing.Actions.CalculateLatePaymentInterest do
  @moduledoc """
  Works out, as of today, the statutory interest and compensation for the given sales invoices
  that are overdue and not paid whole (`Firmowid.Invoicing.LatePayment`). An invoice it cannot answer
  for is listed with the reason instead of a guess. Only invoices in PLN to Polish businesses are
  computed: the act covers other buyers in part or not at all.

  Of an invoice paid in part, each part that came late bears interest until the day it was booked, and
  the rest until today. A payment counts toward the invoice, as Firmowid records it. The creditor may
  count it toward the interest first (art. 451 § 1 of the Civil Code), which would leave more to pay.
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Currencies.NbpApiClient
  alias Firmowid.Finances.BankDataGap
  alias Firmowid.Invoicing.LatePayment
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  require Ash.Query

  @impl true
  def run(input, _opts, context) do
    opts = Ash.Context.to_opts(context)
    today = LocalDate.today()
    ids = Enum.uniq(input.arguments.invoice_ids)
    medical_entity? = input.arguments.public_medical_entity

    with {:ok, invoices} <- overdue_invoices(ids, today, opts),
         {computed, refused} = compute(invoices, today, medical_entity?),
         {:ok, claims} <- add_compensation(computed) do
      found = MapSet.new(invoices, & &1.id)

      nothing_overdue =
        for id <- ids, id not in found, do: %{invoice_id: id, reason: :nothing_overdue}

      {:ok,
       %{
         calculated_on: today,
         invoices: claims,
         total_amount_due: total(claims, :amount_due),
         total_interest: total(claims, :interest),
         total_compensation: total(claims, :compensation),
         not_calculated: refused ++ nothing_overdue,
         bank_accounts: bank_accounts(%Scope{actor: context.actor, tenant: context.tenant})
       }}
    end
  end

  defp overdue_invoices(ids, today, opts) do
    query =
      SalesInvoice
      |> Ash.Query.filter(^SalesInvoice.payable_filter())
      |> Ash.Query.load([
        :effective_amount_due,
        :effective_buyer_display_name_label,
        transactions_join_assoc: [:transaction],
        corrections: [:issue_date, :due_date],
        latest_correction: [:buyer_type, :buyer_country, :buyer_other_tax_id]
      ])

    SalesInvoice.list(
      %{ids: ids, overdue_on: today, submission: :confirmed},
      [query: query, page: false] ++ opts
    )
  end

  defp compute(invoices, today, medical_entity?) do
    invoices
    |> Enum.map(&compute_one(&1, today, medical_entity?))
    |> Enum.split_with(&is_map_key(&1, :interest))
  end

  defp compute_one(invoice, today, medical_entity?) do
    opts = [public_medical_entity?: medical_entity?]

    with :ok <- covered(invoice.latest_correction || invoice, invoice.effective_amount_due),
         {:ok, rest} <- left_to_pay(invoice),
         {:ok, due_date} <- payment_term(invoice),
         last_day_to_pay = LatePayment.last_day_to_pay(due_date),
         :ok <- late(last_day_to_pay, today),
         {:ok, interest} <- LatePayment.interest(rest, last_day_to_pay, today, opts) do
      late_payments = late_payments(invoice, last_day_to_pay, today, opts)

      %{
        invoice_id: invoice.id,
        invoice_number: invoice.invoice_number,
        buyer: invoice.effective_buyer_display_name_label,
        amount_due: rest,
        due_date: due_date,
        last_day_to_pay: last_day_to_pay,
        days_late: Date.diff(today, last_day_to_pay),
        interest: Money.add!(interest.amount, total(late_payments, :interest)),
        interest_on_amount_due: interest.amount,
        interest_periods: interest.periods,
        late_payments: late_payments,
        compensation_eur: rest |> Money.add!(total(late_payments, :amount)) |> LatePayment.compensation_eur()
      }
    else
      {:error, reason} -> %{invoice_id: invoice.id, reason: reason}
    end
  end

  # A bank may book a transfer on a later day, and its interest then ends today too. So the rates are
  # known here: the delay of a payment is a part of the delay of the rest.
  defp late_payments(invoice, last_day_to_pay, today, opts) do
    invoice.transactions_join_assoc
    |> Enum.map(&{&1.amount, &1.transaction.booking_date})
    |> Enum.filter(fn {amount, paid_on} ->
      Money.positive?(amount) and Date.after?(paid_on, last_day_to_pay)
    end)
    |> Enum.sort_by(fn {_amount, paid_on} -> paid_on end, Date)
    |> Enum.map(fn {amount, paid_on} ->
      until = Enum.min([paid_on, today], Date)
      {:ok, interest} = LatePayment.interest(amount, last_day_to_pay, until, opts)

      %{
        amount: amount,
        paid_on: paid_on,
        days_late: Date.diff(until, last_day_to_pay),
        interest: interest.amount,
        interest_periods: interest.periods
      }
    end)
  end

  defp covered(%{buyer_type: :individual}, _amount_due), do: {:error, :private_buyer}

  defp covered(%{buyer_other_tax_id: true}, _amount_due), do: {:error, :foreign_buyer}

  # An invoice without a country is otherwise a domestic one, as in the rest of invoicing.
  defp covered(%{buyer_country: country}, _amount_due) when country not in [nil, "PL"], do: {:error, :foreign_buyer}

  defp covered(_invoice, %Money{currency: currency}) when currency != :PLN, do: {:error, :foreign_currency}

  defp covered(_invoice, _amount_due), do: :ok

  # Worked out from the links that give the late payments too. `outstanding_amount` comes from an
  # earlier query, so a transfer linked in between would be counted as paid and as still due.
  defp left_to_pay(%{effective_amount_due: due, transactions_join_assoc: links}) do
    # A link of zero paid nothing, whatever its currency.
    paid = for %{amount: amount} <- links, is_nil(amount) or not Money.zero?(amount), do: amount

    cond do
      # A link without an amount settles the whole invoice.
      nil in paid ->
        {:error, :nothing_overdue}

      # A correction can change the currency of an invoice after a part of it was paid in the old one.
      Enum.any?(paid, &(&1.currency != :PLN)) ->
        {:error, :foreign_currency}

      true ->
        left = Enum.reduce(paid, due, &Money.sub!(&2, &1))
        if Money.positive?(left), do: {:ok, left}, else: {:error, :nothing_overdue}
    end
  end

  # A document imported from KSeF without a term keeps its issue date as the due date, and later
  # corrections copy it, so such a date says nothing about what the parties agreed. Only one term
  # left in the invoice and its corrections is certain; two of them are for a person to judge.
  defp payment_term(invoice) do
    documents = [invoice | invoice.corrections]
    issue_dates = Enum.map(documents, & &1.issue_date)

    case Enum.uniq(Enum.map(documents, & &1.due_date)) -- [nil | issue_dates] do
      [due_date] -> {:ok, due_date}
      _none_or_many -> {:error, :payment_term_unclear}
    end
  end

  defp late(last_day_to_pay, today) do
    if Date.after?(today, last_day_to_pay), do: :ok, else: {:error, :nothing_overdue}
  end

  # Without the rate the call fails rather than leave the amount in PLN to be guessed.
  defp add_compensation(claims) do
    claims
    |> Enum.map(&LatePayment.compensation_rate_day(&1.last_day_to_pay))
    |> Enum.uniq()
    |> Enum.reduce_while({:ok, %{}}, fn day, {:ok, rates} ->
      case NbpApiClient.get_exchange_rate_on("EUR", day) do
        {:ok, rate} -> {:cont, {:ok, Map.put(rates, day, rate)}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, rates} ->
        {:ok, Enum.map(claims, &put_compensation(&1, rates))}

      {:error, _reason} ->
        {:error,
         InvalidArgument.exception(
           field: :invoice_ids,
           message: "cannot be computed now, because NBP does not give the euro rate; try again later"
         )}
    end
  end

  defp put_compensation(claim, rates) do
    %{rate: rate, table_number: table} =
      Map.fetch!(rates, LatePayment.compensation_rate_day(claim.last_day_to_pay))

    rate = Decimal.from_float(rate)
    compensation = rate |> Decimal.mult(claim.compensation_eur) |> Decimal.round(2)

    Map.merge(claim, %{
      compensation: Money.new(compensation, :PLN),
      euro_rate: rate,
      euro_rate_table: table
    })
  end

  # When the bank data ends: a transfer made later may already have paid an invoice. Whether that is
  # too long ago is told next to the answer over MCP and in the assistant's instructions (`BankDataGap`).
  defp bank_accounts(scope) do
    for account <- BankDataGap.connected_accounts(scope), account.currency == "PLN" do
      %{
        name: account.name || account.institution_name,
        last_synced_at: account.latest_successful_sync_at
      }
    end
  end

  defp total(claims, field) do
    Enum.reduce(claims, Money.new(0, :PLN), &Money.add!(&2, Map.fetch!(&1, field)))
  end
end
