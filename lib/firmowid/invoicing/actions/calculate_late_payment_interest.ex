defmodule Firmowid.Invoicing.Actions.CalculateLatePaymentInterest do
  @moduledoc """
  Works out, as of today, the statutory interest and compensation for the given sales invoices
  that are overdue and unpaid (`Firmowid.Invoicing.LatePayment`). An invoice it cannot answer for
  is listed with the reason instead of a guess. Only invoices in PLN to Polish businesses are
  computed: the act covers other buyers in part or not at all.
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
        :outstanding_amount,
        :effective_buyer_display_name_label,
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
    amount_due = invoice.effective_amount_due

    with :ok <- covered(invoice.latest_correction || invoice, amount_due),
         {:ok, due_date} <- payment_term(invoice),
         last_day_to_pay = LatePayment.last_day_to_pay(due_date),
         :ok <- late(last_day_to_pay, today),
         :ok <- wholly_unpaid(invoice),
         {:ok, interest} <-
           LatePayment.interest(amount_due, last_day_to_pay, today, public_medical_entity?: medical_entity?) do
      %{
        invoice_id: invoice.id,
        invoice_number: invoice.invoice_number,
        buyer: invoice.effective_buyer_display_name_label,
        amount_due: amount_due,
        due_date: due_date,
        last_day_to_pay: last_day_to_pay,
        days_late: Date.diff(today, last_day_to_pay),
        interest: interest.amount,
        interest_periods: interest.periods,
        compensation_eur: LatePayment.compensation_eur(amount_due)
      }
    else
      {:error, reason} -> %{invoice_id: invoice.id, reason: reason}
    end
  end

  defp covered(%{buyer_type: :individual}, _amount_due), do: {:error, :private_buyer}

  defp covered(%{buyer_other_tax_id: true}, _amount_due), do: {:error, :foreign_buyer}

  # An invoice without a country is otherwise a domestic one, as in the rest of invoicing.
  defp covered(%{buyer_country: country}, _amount_due) when country not in [nil, "PL"], do: {:error, :foreign_buyer}

  defp covered(_invoice, %Money{currency: currency}) when currency != :PLN, do: {:error, :foreign_currency}

  defp covered(_invoice, _amount_due), do: :ok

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

  # Each part paid late bears its own interest until its day, which is not computed here.
  defp wholly_unpaid(invoice) do
    if Money.equal?(invoice.outstanding_amount, invoice.effective_amount_due),
      do: :ok,
      else: {:error, :partially_paid}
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
