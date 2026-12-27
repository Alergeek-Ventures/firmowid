defmodule Firmowid.Invoicing.Services.ExpectedToInvoice do
  @moduledoc """
  The data a VAT invoice takes from the expected invoice it is made from, the same for the browser
  wizard and for a saved draft.
  """
  alias Ash.Error.Changes.InvalidChanges
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.LocalDate

  @doc "Reads an expected invoice that is still to be issued; `:query` in the options may lock it."
  @spec fetch(String.t(), keyword()) :: {:ok, ExpectedInvoice.t()} | {:error, term()}
  def fetch(id, opts) do
    with {:ok, expected} <- Invoicing.get_expected_invoice(id, opts),
         {:ok, expected} <-
           Ash.load(expected, :recurring_invoice, Keyword.delete(opts, :query)) do
      case ExpectedInvoice.unissuable_message(expected) do
        nil -> {:ok, expected}
        message -> {:error, InvalidChanges.exception(message: message)}
      end
    end
  end

  @doc "The invoice's fields without its lines and dates."
  @spec fields(ExpectedInvoice.t() | RecurringInvoice.t()) :: map()
  def fields(expected) do
    expected
    |> Map.take(ExpectedInvoice.document_fields())
    |> Map.merge(%{
      ksef_invoice_kind: :vat,
      settlement_entries: Enum.map(expected.settlement_entries, &Map.take(&1, [:kind, :amount, :reason])),
      third_parties: Enum.map(expected.third_parties, &Map.take(&1, ThirdPartyInput.fields()))
    })
  end

  @doc "The invoice's lines."
  @spec items(ExpectedInvoice.t() | RecurringInvoice.t()) :: [map()]
  def items(expected), do: Enum.map(expected.items, &Map.take(&1, ProFormaItem.fields()))

  @doc """
  The dates of the invoice issued today: sold on the planned day, or today when it is issued ahead
  of that day, and due the whole payment term from today.
  """
  @spec dates(ExpectedInvoice.t()) :: %{sale_date: Date.t(), due_date: Date.t()}
  def dates(expected) do
    today = LocalDate.today()

    %{
      sale_date: Enum.min([expected.issue_date, today], Date),
      due_date: Date.add(today, expected.payment_days)
    }
  end

  @doc "The complete input of the invoice's draft."
  @spec draft_input(ExpectedInvoice.t()) :: map()
  def draft_input(expected) do
    expected
    |> fields()
    |> Map.put(:sales_invoice_items, items(expected))
    |> Map.merge(dates(expected))
  end
end
