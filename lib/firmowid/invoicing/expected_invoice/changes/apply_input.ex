defmodule Firmowid.Invoicing.ExpectedInvoice.Changes.ApplyInput do
  @moduledoc """
  Saves the input of an expected invoice once an invoice with it, issued today, passes the same
  validation as any other invoice, and takes the amount from that invoice.

  On an update a null field keeps what is saved: a strict tool schema makes the model send every field.
  A form empties one by naming it in the `cleared` argument.

  With `past?: true` the date may have passed, as when a cycle begins with an earlier invoice.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.IdentifierNormalization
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
  def change(changeset, opts, context) do
    case Ash.Changeset.get_argument(changeset, :expected_invoice) do
      # Missing only when Ash checks who may run the action, on a record without data.
      nil ->
        changeset

      input ->
        changeset
        |> apply_input(given(input), context, opts[:past?])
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

  defp apply_input(changeset, given, context, past? \\ false) do
    saved = saved(changeset)
    cleared = Map.new(Ash.Changeset.get_argument(changeset, :cleared) || [], &{&1, nil})
    data = saved |> without_replaced_buyer(given) |> Map.merge(cleared) |> Map.merge(given)

    with :ok <- if(past?, do: :ok, else: check_date(given[:issue_date], changeset)),
         :ok <- check_term(data[:payment_days]),
         :ok <- check_country(saved, given),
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
    if another_buyer?(saved, given), do: Map.drop(saved, @buyer_details), else: saved
  end

  defp another_buyer?(saved, given) do
    fields = [:buyer_type, :buyer_country, :buyer_id, :buyer_pesel, :counterparty_id]
    # With the same ID, only the spelling of the name was corrected.
    names =
      if same_id?(saved, given),
        do: [],
        else: [:buyer_full_name, :buyer_given_name, :buyer_surname]

    Enum.any?(fields ++ names, &replaced?(saved, given, &1))
  end

  defp same_id?(%{buyer_type: :company, buyer_id: id}, _given) when is_binary(id), do: true

  defp same_id?(saved, given) do
    Enum.any?(
      [:buyer_id, :buyer_pesel],
      &(is_map_key(given, &1) and comparable(given, &1) == comparable(saved, &1))
    )
  end

  # Filling in what was missing replaces nothing.
  defp replaced?(saved, given, field) do
    not is_nil(saved[field]) and is_map_key(given, field) and
      comparable(given, field) != comparable(saved, field)
  end

  defp comparable(data, :buyer_id),
    do: IdentifierNormalization.normalize_tax_id(data[:buyer_id], data[:buyer_country] || "PL")

  defp comparable(data, :buyer_pesel), do: IdentifierNormalization.normalize_pesel(data[:buyer_pesel])

  defp comparable(data, :buyer_country), do: data[:buyer_country] && CountryCodes.normalize(data[:buyer_country])

  defp comparable(data, field), do: data[field]

  # A missing country becomes Poland, a wrong guess when the buyer is replaced on a foreign invoice.
  defp check_country(%{buyer_country: country} = saved, given) when country not in [nil, "PL"] do
    if another_buyer?(saved, given) and not is_map_key(given, :buyer_country),
      do: {:error, field: :buyer_country, message: gettext_noop("Country is required")},
      else: :ok
  end

  defp check_country(_saved, _given), do: :ok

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
