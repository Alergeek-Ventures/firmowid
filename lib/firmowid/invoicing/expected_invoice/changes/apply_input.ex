defmodule Firmowid.Invoicing.ExpectedInvoice.Changes.ApplyInput do
  @moduledoc """
  Saves the input of an expected invoice once an invoice with it, issued today, passes the same
  validation as any other invoice, and takes the amount from that invoice.

  On an update a null field keeps what is saved: a strict tool schema makes the model send every field.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.Services.ExpectedToInvoice
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.LocalDate

  # The invoice fills these in from the company's settings on the day it is issued, so only a value
  # somebody chose is saved.
  @chosen [:seller_account_number, :is_cash_account]

  @impl true
  def change(changeset, _opts, context) do
    case Ash.Changeset.get_argument(changeset, :expected_invoice) do
      # Missing only when Ash checks who may run the action, on a record without data.
      nil -> changeset
      input -> apply_input(changeset, given(input), context)
    end
  end

  defp apply_input(changeset, given, context) do
    data = Map.merge(saved(changeset), given)

    with :ok <- check_date(given[:issue_date], changeset),
         :ok <- check_term(data[:payment_days]),
         {:ok, preview} <-
           Invoicing.preview_sales_invoice(
             %{invoice: invoice(data)},
             Ash.Context.to_opts(context)
           ) do
      Ash.Changeset.force_change_attributes(changeset, attributes(preview, data))
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp given(input), do: Map.reject(input, fn {_field, value} -> is_nil(value) end)

  defp saved(%{action_type: :create}), do: %{}

  defp saved(%{data: expected}) do
    expected
    |> ExpectedToInvoice.fields()
    |> Map.merge(%{
      sales_invoice_items: ExpectedToInvoice.items(expected),
      issue_date: expected.issue_date,
      payment_days: expected.payment_days
    })
  end

  # One already overdue can still be corrected without moving it.
  defp check_date(nil, %{action_type: :create}),
    do: {:error, field: :issue_date, message: gettext_noop("Choose the planned issue date.")}

  defp check_date(nil, _changeset), do: :ok

  defp check_date(date, changeset) do
    if Date.before?(date, LocalDate.today()) and date != changeset.data.issue_date,
      do: {:error, field: :issue_date, message: gettext_noop("The planned issue date cannot be in the past.")},
      else: :ok
  end

  defp check_term(nil), do: {:error, field: :payment_days, message: gettext_noop("Provide the payment term in days.")}

  defp check_term(_days), do: :ok

  defp invoice(data) do
    data
    |> Map.drop([:issue_date, :payment_days])
    |> Map.merge(%{
      ksef_invoice_kind: :vat,
      sale_date: LocalDate.today(),
      due_date: Date.add(LocalDate.today(), data.payment_days)
    })
  end

  defp attributes(preview, data) do
    preview
    |> Map.take(ExpectedInvoice.document_fields() -- @chosen)
    |> Map.merge(Map.new(@chosen, &{&1, data[&1]}))
    |> Map.merge(%{
      issue_date: data.issue_date,
      payment_days: data.payment_days,
      amount: preview.amount_due,
      items: Enum.map(preview.sales_invoice_items, &Map.take(&1, ProFormaItem.fields())),
      settlement_entries: Enum.map(preview.settlement_entries, &Map.take(&1, [:kind, :amount, :reason])),
      third_parties: Enum.map(preview.third_parties, &Map.take(&1, ThirdPartyInput.fields()))
    })
  end
end
