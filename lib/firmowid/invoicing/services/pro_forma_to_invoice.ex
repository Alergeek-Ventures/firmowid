defmodule Firmowid.Invoicing.Services.ProFormaToInvoice do
  @moduledoc """
  The data a VAT invoice takes from the pro forma it is made from, the same for the browser wizard
  and for a draft saved by the AI tools and the public API.
  """
  alias Ash.Error.Changes.InvalidChanges
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.LocalDate

  @doc "Reads a pro forma an invoice can be made from: one that has none yet."
  @spec fetch(String.t(), keyword()) :: {:ok, ProFormaInvoice.t()} | {:error, term()}
  def fetch(id, opts) do
    case Invoicing.get_pro_forma(id, opts) do
      {:ok, %{sales_invoice_id: nil} = pro_forma} ->
        {:ok, pro_forma}

      {:ok, _invoiced} ->
        {:error, InvalidChanges.exception(message: ProFormaInvoice.already_invoiced_message())}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  The invoice's fields without its lines and sale date. The payment term keeps its length, counted
  from today.
  """
  @spec fields(ProFormaInvoice.t()) :: map()
  def fields(pro_forma) do
    pro_forma
    |> Map.take(ProFormaInvoice.document_fields())
    |> Map.delete(:issue_date)
    |> Map.merge(%{
      ksef_invoice_kind: :vat,
      due_date: Date.add(LocalDate.today(), Date.diff(pro_forma.due_date, pro_forma.issue_date)),
      settlement_entries: Enum.map(pro_forma.settlement_entries, &Map.take(&1, [:kind, :amount, :reason])),
      third_parties: Enum.map(pro_forma.third_parties, &Map.take(&1, ThirdPartyInput.fields()))
    })
  end

  @doc "The invoice's lines."
  @spec items(ProFormaInvoice.t()) :: [map()]
  def items(pro_forma), do: Enum.map(pro_forma.items, &Map.take(&1, ProFormaItem.fields()))

  @doc "The complete input of the invoice's draft. A null due date leaves the one of `fields/1`."
  @spec draft_input(ProFormaInvoice.t(), %{
          required(:sale_date) => Date.t(),
          optional(:due_date) => Date.t() | nil
        }) :: map()
  def draft_input(pro_forma, dates) do
    pro_forma
    |> fields()
    |> Map.put(:sales_invoice_items, items(pro_forma))
    |> Map.merge(Map.reject(dates, fn {_field, date} -> is_nil(date) end))
  end
end
