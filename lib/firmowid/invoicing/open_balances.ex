defmodule Firmowid.Invoicing.OpenBalances do
  @moduledoc """
  Tells what customers owed the organization, and what it owed its suppliers, on a past day.

  An invoice counts from its issue date with the amount it had on that day, less the linked bank
  transfers booked by then. What the stored dates do not settle, such as an invoice excluded from
  matching with transfers, is listed apart with the reason instead of being guessed. Costs and the transfers
  that pay them are negative, sales and theirs positive.

  This is not an accounting balance: it knows only the invoices and transfers in Firmowid.

  A proof of concept, shown only on `/development/rozrachunki`.
  """

  alias Firmowid.Invoicing
  alias Firmowid.Scope

  @type reason ::
          :no_issue_date
          | :no_payment_date
          | :no_transfer
          | :shared_transfer
          | :other_currency
          | :undated_correction
          | :collective_correction
          | :paid_correction
          | :corrected_correction
          | :corrections_on_both_sides
          | :wrong_sign
          | :overpaid

  @typedoc "`corrected?` marks a correction that has corrections of its own."
  @type correction :: %{
          issue_date: Date.t() | nil,
          currency: atom(),
          paid?: boolean(),
          corrected?: boolean()
        }

  @typedoc """
  An invoice as `on/2` reads it: `original` is its amount before corrections and `effective`
  after all of them. `unmatched?` marks one excluded from matching with transfers or still
  waiting for its history to be matched, and
  `other_payment?` one to be paid by other means than a transfer.
  """
  @type document :: %{
          side: :sales | :cost,
          number: String.t() | nil,
          counterparty: String.t() | nil,
          issue_date: Date.t() | nil,
          original: Money.t(),
          effective: Money.t(),
          corrections: [correction()],
          collective_correction?: boolean(),
          transfers: [%{date: Date.t(), amount: Money.t(), shared?: boolean()}],
          unmatched?: boolean(),
          other_payment?: boolean()
        }

  @type open_row :: %{
          document: document(),
          amount: Money.t(),
          paid: Money.t(),
          open: Money.t(),
          paid_later: [%{date: Date.t(), amount: Money.t(), shared?: boolean()}]
        }

  @doc """
  Reads the issued sales invoices and the cost invoices of the organization for `on/2`. The actor
  needs at least the invoicing role, which reads costs and transactions.
  """
  @spec documents(Scope.t()) :: [document()]
  def documents(scope) do
    sales =
      Invoicing.list_sales_invoices!(%{submission: :confirmed},
        load: [
          :amount_due,
          :effective_amount_due,
          :effective_buyer_display_name_label,
          :effective_payment_method,
          :is_paid_on_issue,
          :is_paid_advance_correction,
          :latest_correction,
          :collective_correction_shares,
          corrections: [:transactions],
          transactions: [:sales_invoices, :cost_invoices]
        ],
        scope: scope
      )

    costs =
      Invoicing.list_cost_invoices!(%{merge_corrections: true},
        load: [
          :effective_amount,
          :effective_seller_display_name,
          :effective_payment_method,
          correction_invoices: [:transactions, :correction_invoices],
          transactions: [:sales_invoices, :cost_invoices]
        ],
        scope: scope
      )

    sales = Enum.reject(sales, &(&1.is_paid_on_issue or &1.is_paid_advance_correction))
    Enum.map(sales, &sales_document/1) ++ Enum.map(costs, &cost_document/1)
  end

  @doc """
  Splits the documents issued by `day` into those `open` on it and those `to_check`, both by
  counterparty. Documents settled by then are left out.
  """
  @spec on([document()], Date.t()) :: %{
          open: [open_row()],
          to_check: [%{document: document(), reason: reason()}]
        }
  def on(documents, day) do
    rows =
      documents
      |> Enum.reject(&(&1.issue_date && Date.after?(&1.issue_date, day)))
      |> Enum.sort_by(&{String.downcase(&1.counterparty || ""), to_string(&1.issue_date)})
      |> Enum.map(&row(&1, day))

    {to_check, rows} = Enum.split_with(rows, &is_map_key(&1, :reason))
    %{open: Enum.reject(rows, &Money.zero?(&1.open)), to_check: to_check}
  end

  @doc "Sums what is open in the rows, one total for each currency."
  @spec totals([open_row()]) :: [Money.t()]
  def totals(rows) do
    rows
    |> Enum.group_by(& &1.open.currency, & &1.open)
    |> Enum.sort()
    |> Enum.map(fn {_currency, amounts} -> Enum.reduce(amounts, &Money.add!/2) end)
  end

  defp row(document, day) do
    case unclear(document, day) do
      nil -> balance(document, day)
      reason -> %{document: document, reason: reason}
    end
  end

  # The reason the balance of the document cannot be told from what is stored.
  defp unclear(document, day),
    do: unclear_invoice(document) || unclear_correction(document, day) || unclear_transfer(document)

  defp unclear_invoice(document) do
    cond do
      is_nil(document.issue_date) -> :no_issue_date
      document.unmatched? -> :no_payment_date
      document.collective_correction? -> :collective_correction
      document.other_payment? and document.transfers == [] -> :no_transfer
      true -> nil
    end
  end

  defp unclear_correction(%{corrections: corrections} = document, day) do
    cond do
      Enum.any?(corrections, &is_nil(&1.issue_date)) -> :undated_correction
      Enum.any?(corrections, & &1.paid?) -> :paid_correction
      Enum.any?(corrections, & &1.corrected?) -> :corrected_correction
      Enum.any?(corrections, &(&1.currency != document.original.currency)) -> :other_currency
      corrected_by(document, day) == :partly -> :corrections_on_both_sides
      true -> nil
    end
  end

  defp unclear_transfer(%{transfers: transfers} = document) do
    cond do
      Enum.any?(transfers, & &1.shared?) -> :shared_transfer
      Enum.any?(transfers, &(&1.amount.currency != document.original.currency)) -> :other_currency
      true -> nil
    end
  end

  defp balance(document, day) do
    amount =
      if corrected_by(document, day) == :fully, do: document.effective, else: document.original

    {by_day, later} = Enum.split_with(document.transfers, &(not Date.after?(&1.date, day)))
    paid = Enum.reduce(by_day, Money.zero(amount), &Money.add!(&2, &1.amount))
    open = Money.sub!(amount, paid)

    cond do
      wrong_sign?(document.side, amount) -> %{document: document, reason: :wrong_sign}
      wrong_sign?(document.side, open) -> %{document: document, reason: :overpaid}
      true -> %{document: document, amount: amount, paid: paid, open: open, paid_later: later}
    end
  end

  # Only the original amount and the one after all corrections are known.
  defp corrected_by(%{corrections: corrections}, day) do
    case Enum.split_with(corrections, &Date.after?(&1.issue_date, day)) do
      {_later, []} -> :not_yet
      {[], _by_day} -> :fully
      _both -> :partly
    end
  end

  defp wrong_sign?(:sales, amount), do: Money.negative?(amount)
  defp wrong_sign?(:cost, amount), do: Money.positive?(amount)

  defp sales_document(invoice) do
    %{
      side: :sales,
      number: invoice.invoice_number,
      counterparty: invoice.effective_buyer_display_name_label,
      issue_date: invoice.issue_date,
      original: invoice.amount_due,
      effective: invoice.effective_amount_due,
      corrections:
        for correction <- issued_corrections(invoice) do
          %{
            issue_date: correction.issue_date,
            currency: String.to_existing_atom(correction.currency),
            paid?: correction.transactions != [],
            corrected?: false
          }
        end,
      collective_correction?: invoice.collective_correction_shares != [],
      transfers: transfers(invoice),
      unmatched?: invoice.skip_invoicing or invoice.awaiting_history_reconciliation,
      other_payment?: other_payment?(invoice)
    }
  end

  defp cost_document(invoice) do
    %{
      side: :cost,
      number: invoice.invoice_identifier,
      counterparty: invoice.effective_seller_display_name,
      issue_date: invoice.issue_date,
      original: invoice.amount,
      effective: invoice.effective_amount,
      corrections:
        for correction <- invoice.correction_invoices do
          %{
            issue_date: correction.issue_date,
            currency: correction.amount.currency,
            paid?: correction.transactions != [],
            corrected?: correction.correction_invoices != []
          }
        end,
      collective_correction?: false,
      transfers: transfers(invoice),
      unmatched?: invoice.skip_invoicing or invoice.awaiting_history_reconciliation,
      other_payment?: invoice.effective_payment_method not in [nil, :bank_transfer]
    }
  end

  # A method FA(3) has no code for is stored as a description instead.
  defp other_payment?(%{effective_payment_method: nil} = invoice), do: invoice.payment_description != nil

  defp other_payment?(%{effective_payment_method: method}), do: method != :transfer

  # A correction still on its way to KSeF comes after the latest issued one and does not count.
  defp issued_corrections(%{latest_correction: nil}), do: []

  defp issued_corrections(%{corrections: corrections, latest_correction: %{id: id}}),
    do: corrections |> Enum.reverse() |> Enum.drop_while(&(&1.id != id))

  defp transfers(invoice) do
    for transaction <- invoice.transactions do
      %{
        date: transaction.booking_date,
        amount: transaction.amount,
        shared?: length(transaction.sales_invoices) + length(transaction.cost_invoices) > 1
      }
    end
  end
end
