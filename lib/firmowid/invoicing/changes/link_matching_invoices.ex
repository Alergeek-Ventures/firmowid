defmodule Firmowid.Invoicing.Changes.LinkMatchingInvoices do
  @moduledoc """
  Links the saved counterparty with the invoices that have no counterparty yet and
  name it without doubt: sales invoices whose buyer has its PESEL, or its type, country
  and tax ID, and cost invoices whose seller has its tax ID and country. A cost invoice
  read from a document has no seller country, so a Polish NIP stands for Poland.

  The other direction, an invoice saved for a known counterparty, is
  `Firmowid.Invoicing.Changes.BindInvoiceCounterparty`.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice

  require Ash.Query

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, counterparty ->
      # Whether an invoice names this counterparty does not depend on who saves it: a user who
      # cannot read cost invoices would otherwise leave them unlinked without a word.
      opts = context |> Ash.Context.to_opts() |> Keyword.put(:authorize?, false)

      with {:ok, sales_notifications} <-
             link(
               sales_invoices(counterparty),
               &Invoicing.link_sales_invoice_counterparty/3,
               counterparty,
               opts
             ),
           {:ok, cost_notifications} <-
             link(
               cost_invoices(counterparty),
               &Invoicing.link_cost_invoice_counterparty/3,
               counterparty,
               opts
             ) do
        {:ok, counterparty, sales_notifications ++ cost_notifications}
      end
    end)
  end

  defp link(nil, _link, _counterparty, _opts), do: {:ok, []}

  defp link(query, link, counterparty, opts) do
    bulk_options = [
      strategy: [:stream],
      return_errors?: true,
      stop_on_error?: true,
      return_notifications?: true
    ]

    case link.(query, counterparty.id, Keyword.put(opts, :bulk_options, bulk_options)) do
      %Ash.BulkResult{status: :success, notifications: notifications} ->
        {:ok, notifications || []}

      %Ash.BulkResult{errors: errors} ->
        {:error, Ash.Error.to_error_class(errors)}
    end
  end

  defp sales_invoices(%{pesel: pesel, type: type}) when is_binary(pesel) do
    Ash.Query.filter(
      SalesInvoice,
      is_nil(counterparty_id) and buyer_type == ^type and
        fragment("regexp_replace(coalesce(?, ''), '\\D', '', 'g')", buyer_pesel) == ^pesel
    )
  end

  defp sales_invoices(%{normalized_tax_id: tax_id, country: country, type: type}) when is_binary(tax_id) do
    Ash.Query.filter(
      SalesInvoice,
      is_nil(counterparty_id) and buyer_type == ^type and buyer_country == ^country and
        fragment("regexp_replace(upper(coalesce(?, '')), '[^0-9A-Z]', '', 'g')", buyer_id) in ^written_forms(
          tax_id,
          country
        )
    )
  end

  defp sales_invoices(_counterparty), do: nil

  defp cost_invoices(%{normalized_tax_id: tax_id, country: "PL"}) when is_binary(tax_id) do
    Ash.Query.filter(
      CostInvoice,
      is_nil(counterparty_id) and (is_nil(seller_country_code) or seller_country_code == "PL") and
        fragment("regexp_replace(upper(coalesce(?, '')), '[^0-9A-Z]', '', 'g')", seller_nip) in ^written_forms(
          tax_id,
          "PL"
        )
    )
  end

  defp cost_invoices(%{normalized_tax_id: tax_id, country: country}) when is_binary(tax_id) do
    Ash.Query.filter(
      CostInvoice,
      is_nil(counterparty_id) and seller_country_code == ^country and
        fragment("regexp_replace(upper(coalesce(?, '')), '[^0-9A-Z]', '', 'g')", seller_nip) ==
          ^tax_id
    )
  end

  defp cost_invoices(_counterparty), do: nil

  # Invoices write a Polish NIP with or without the PL prefix.
  defp written_forms(tax_id, "PL"), do: [tax_id, "PL" <> tax_id]
  defp written_forms(tax_id, _country), do: [tax_id]
end
