defmodule FirmoExam.Changes do
  @moduledoc """
  What an attempt changed: every record of the company before and after it, compared.

  The comparison covers every table that holds a company's records, so an unasked side effect
  counts against the attempt. Only conversation logs and records the application recalculates by
  itself are left out.
  """

  alias FirmoExam.Company
  alias Firmowid.Repo

  # The event log repeats each change; the forecast rewrites its own expectations.
  @ignored ~w(ash_events item_suggestions guidance_deliveries billing_snapshots)
  @timestamps ~w(inserted_at updated_at)

  @doc "Every record of the company, the company itself and its owner by table and id."
  def snapshot do
    organization = Company.id("organization")

    own =
      for table <- Company.tenant_tables() -- @ignored,
          row <- rows(table, "organization_id", organization) do
        {table, row}
      end

    shared = [
      {"organizations", organization |> then(&rows("organizations", "id", &1)) |> hd()},
      {"users", "user" |> Company.id() |> then(&rows("users", "id", &1)) |> hd()}
    ]

    for {table, row} <- shared ++ own, is_nil(row["forecast_key"]), into: %{} do
      row = Map.drop(row, @timestamps)
      {{table, row["id"] || row}, row}
    end
  end

  defp rows(table, column, id) do
    query = ~s|SELECT to_jsonb(t) FROM "#{table}" t WHERE #{column} = $1|
    List.flatten(Repo.query!(query, [Ecto.UUID.dump!(id)]).rows)
  end

  @doc "The changes between two snapshots, in the terms the tasks use, sorted."
  def between(before, later) do
    names = Company.names()
    inserted = for {key, row} <- later, not is_map_key(before, key), do: {elem(key, 0), row}
    deleted = for {key, row} <- before, not is_map_key(later, key), do: {elem(key, 0), row}

    updated =
      for {key, row} <- before, new = later[key], new != row do
        fields = for {field, value} <- new, row[field] != value, into: %{}, do: {field, value}
        {elem(key, 0), row["id"], fields}
      end

    {items, inserted} = Enum.split_with(inserted, &match?({"sales_invoice_items", _row}, &1))

    Enum.sort(
      Enum.map(inserted, &inserted(&1, items, names)) ++
        Enum.map(deleted, &deleted(&1, names)) ++ Enum.map(updated, &updated(&1, names))
    )
  end

  defp inserted({"sales_invoices_transactions", row}, _items, names),
    do: {:connect_sale, name(names, row["sales_invoice_id"]), name(names, row["transaction_id"])}

  defp inserted({"cost_invoices_transactions", row}, _items, names),
    do: {:connect_cost, name(names, row["cost_invoice_id"]), name(names, row["transaction_id"])}

  defp inserted({"sales_invoices", %{"invoice_number" => nil} = row}, items, _names) do
    lines =
      for {_table, %{"sales_invoice_id" => id} = item} <- items, id == row["id"] do
        {number(item["quantity"]), number(net_value(item)), item["vat_rate"]}
      end

    # The wording of a line is the model's to choose, except that a copy must keep it.
    copied? =
      for {_table, %{"sales_invoice_id" => id} = item} <- items,
          id == row["id"],
          uniq: true,
          do: Company.sold?(item)

    {:draft,
     %{
       buyer: row["buyer_id"],
       sale_date: row["sale_date"],
       due_date: row["due_date"],
       currency: row["currency"],
       payment: row["payment_method"],
       items: Enum.sort(lines),
       copied?: copied? == [true]
     }}
  end

  defp inserted({table, row}, _items, _names), do: {:other, :insert, table, row}

  defp deleted({"sales_invoices_transactions", row}, names),
    do: {:disconnect_sale, name(names, row["sales_invoice_id"]), name(names, row["transaction_id"])}

  defp deleted({"cost_invoices_transactions", row}, names),
    do: {:disconnect_cost, name(names, row["cost_invoice_id"]), name(names, row["transaction_id"])}

  defp deleted({table, row}, names), do: {:other, :delete, table, name(names, row["id"])}

  defp updated({"transactions", id, fields}, names) when fields == %{"skip_invoicing" => true},
    do: {:skip, name(names, id)}

  defp updated({table, id, fields}, names), do: {:other, :update, table, name(names, id), fields}

  # The value rather than the price, since a discount is another correct way to write a lower price.
  defp net_value(item) do
    item["quantity"]
    |> decimal()
    |> Decimal.mult(decimal(item["unit_price"]))
    |> Decimal.sub(decimal(item["discount"] || 0))
    |> Decimal.round(2)
  end

  defp number(value), do: value |> decimal() |> Decimal.normalize() |> Decimal.to_string(:normal)

  defp decimal(%Decimal{} = value), do: value
  defp decimal(value), do: value |> to_string() |> Decimal.new()

  defp name(names, id) do
    case names do
      %{^id => key} -> key |> String.split(":", parts: 2) |> List.last()
      _unknown -> id
    end
  end
end
