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

  @buyer_details [
    :counterparty_id,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_pesel,
    :buyer_display_name,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_other_tax_id,
    :buyer_email,
    :buyer_phone,
    :buyer_description
  ]

  @impl true
  def change(changeset, _opts, context) do
    case Ash.Changeset.get_argument(changeset, :expected_invoice) do
      # Missing only when Ash checks who may run the action, on a record without data.
      nil ->
        changeset

      input ->
        changeset
        |> apply_input(given(input), context)
        |> again_on_locked_row(given(input), context)
    end
  end

  # Another change may have been saved since the record was read; this one then adds to it.
  defp again_on_locked_row(%{action_type: :update} = changeset, given, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      if changeset.valid?, do: apply_input(changeset, given, context), else: changeset
    end)
  end

  defp again_on_locked_row(changeset, _given, _context), do: changeset

  defp apply_input(changeset, given, context) do
    data = changeset |> saved() |> without_replaced_buyer(given) |> Map.merge(given)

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

  # Another buyer takes nothing of the previous one, so the input has to describe them whole.
  defp without_replaced_buyer(saved, given) do
    if saved != %{} and another_buyer?(saved, given),
      do: Map.drop(saved, @buyer_details),
      else: saved
  end

  # A company with the same tax ID only had its name corrected.
  defp another_buyer?(%{buyer_type: :company, buyer_id: id} = saved, given) when is_binary(id),
    do: changed?(saved, given, [:buyer_type, :buyer_id, :buyer_country])

  defp another_buyer?(saved, given) do
    changed?(saved, given, [
      :buyer_type,
      :buyer_id,
      :buyer_pesel,
      :buyer_country,
      :buyer_full_name,
      :buyer_given_name,
      :buyer_surname
    ])
  end

  defp changed?(saved, given, fields), do: Enum.any?(fields, &(is_map_key(given, &1) and given[&1] != saved[&1]))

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
