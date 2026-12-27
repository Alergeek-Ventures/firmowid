defmodule FirmowidWeb.Invoicing.ExpectedInvoices.Components.PlannedInvoiceForm do
  @moduledoc """
  The fields of an invoice still to be issued, shared by the edit page of a forecast and by the
  settings of a cycle, with the input their params make.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  alias Firmowid.Finances.BankAccount
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Ksef.VatRate

  @item_fields ~w(name quantity unit unit_price discount vat_rate)

  @doc "The params the form starts with."
  @spec params(struct()) :: map()
  def params(planned) do
    %{
      "payment_days" => to_string(planned.payment_days),
      "seller_account_number" => planned.seller_account_number || "",
      "internal_note" => planned.internal_note || "",
      "items" => Enum.map(planned.items, &item_params/1)
    }
  end

  defp item_params(item), do: Map.new(@item_fields, &{&1, item |> Map.get(String.to_existing_atom(&1)) |> text()})

  defp text(nil), do: ""
  defp text(%Decimal{} = number), do: number |> Decimal.normalize() |> Decimal.to_string(:normal)
  defp text(value), do: to_string(value)

  @doc "The submitted params, with the items as the list they are shown in."
  @spec merge(map(), map()) :: map()
  def merge(params, submitted) do
    items =
      submitted
      |> Map.get("items", %{})
      |> Enum.sort_by(fn {index, _item} -> String.to_integer(index) end)
      |> Enum.map(fn {_index, item} -> Map.take(item, @item_fields) end)

    params |> Map.merge(submitted) |> Map.put("items", items)
  end

  @doc "Adds an empty item, taxed like the last one."
  @spec add_item(map()) :: map()
  def add_item(params) do
    last = List.last(params["items"])

    item =
      Map.merge(Map.new(@item_fields, &{&1, ""}), %{
        "quantity" => "1",
        "unit" => last["unit"],
        "vat_rate" => last["vat_rate"]
      })

    Map.update!(params, "items", &(&1 ++ [item]))
  end

  @doc "Removes the item of the given index."
  @spec remove_item(map(), non_neg_integer()) :: map()
  def remove_item(params, index), do: Map.update!(params, "items", &List.delete_at(&1, index))

  @doc "The input of the update action, and the optional fields left empty, which it clears."
  @spec to_input(map()) :: {map(), [atom()]}
  def to_input(params) do
    optional = [
      seller_account_number: params["seller_account_number"],
      internal_note: String.trim(params["internal_note"])
    ]

    {filled, empty} = Enum.split_with(optional, fn {_field, value} -> value != "" end)

    input =
      Map.merge(Map.new(filled), %{
        # An empty term would keep the saved one, which the form no longer shows.
        payment_days: if(params["payment_days"] == "", do: -1, else: params["payment_days"]),
        sales_invoice_items:
          for {item, index} <- Enum.with_index(params["items"]) do
            %{
              index: index,
              name: item["name"],
              quantity: decimal(item["quantity"]),
              unit: item["unit"],
              unit_price: decimal(item["unit_price"]),
              discount: decimal(item["discount"]),
              vat_rate: item["vat_rate"]
            }
          end
      })

    {input, Keyword.keys(empty)}
  end

  # As people write prices: "2 600,00". One that is not a number all through is refused, not cut short.
  defp decimal(value) do
    case value
         |> to_string()
         |> String.replace(~r/\s/u, "")
         |> String.replace(",", ".")
         |> Decimal.parse() do
      {number, ""} -> number
      _not_a_number -> nil
    end
  end

  attr :params, :map, required: true
  attr :planned, :map, required: true, doc: "the saved forecast or cycle"
  attr :show_vat, :boolean, required: true

  def items(assigns) do
    assigns =
      assign(assigns,
        vat_rates: vat_rates(assigns.planned, assigns.show_vat),
        removable?: length(assigns.params["items"]) > 1
      )

    ~H"""
    <div id="planned-invoice-items" class="flex flex-col gap-4">
      <div
        :for={{item, index} <- Enum.with_index(@params["items"])}
        id={"planned-invoice-item-#{index}"}
        class={[
          "grid grid-cols-2 items-end gap-4 max-sm:border-b max-sm:border-grey-100 max-sm:pb-4",
          @vat_rates && !@removable? && "sm:grid-cols-[minmax(0,1fr)_5rem_8.5rem_6rem]",
          @vat_rates && @removable? && "sm:grid-cols-[minmax(0,1fr)_5rem_8.5rem_6rem_2rem]",
          !@vat_rates && !@removable? && "sm:grid-cols-[minmax(0,1fr)_5rem_8.5rem]",
          !@vat_rates && @removable? && "sm:grid-cols-[minmax(0,1fr)_5rem_8.5rem_2rem]"
        ]}
      >
        <input
          :for={field <- hidden_fields(@vat_rates)}
          type="hidden"
          name={"form[items][#{index}][#{field}]"}
          value={item[field]}
        />
        <div class="max-sm:col-span-2">
          <.input
            id={"planned-invoice-item-#{index}-name"}
            name={"form[items][#{index}][name]"}
            value={item["name"]}
            label={gettext("Item")}
            phx-debounce="300"
            required
          />
        </div>
        <.input
          id={"planned-invoice-item-#{index}-quantity"}
          name={"form[items][#{index}][quantity]"}
          value={item["quantity"]}
          label={gettext("Quantity")}
          inputmode="decimal"
          phx-debounce="300"
          required
        />
        <.input
          id={"planned-invoice-item-#{index}-price"}
          name={"form[items][#{index}][unit_price]"}
          value={item["unit_price"]}
          label={price_label(@show_vat, @planned.currency)}
          inputmode="decimal"
          phx-debounce="300"
          required
        />
        <.input
          :if={@vat_rates}
          id={"planned-invoice-item-#{index}-vat"}
          type="select"
          name={"form[items][#{index}][vat_rate]"}
          value={item["vat_rate"]}
          label={gettext("VAT")}
          options={VatRate.select_options_short(Enum.uniq([item["vat_rate"] | @vat_rates]))}
        />
        <.button
          :if={@removable?}
          type="button"
          variant="icon"
          class="size-8 justify-self-end"
          phx-click="remove_item"
          phx-value-index={index}
          aria-label={gettext("Remove item %{number}", number: index + 1)}
        >
          <Lucideicons.x class="size-4" />
        </.button>
      </div>
      <.button
        id="add-planned-invoice-item"
        type="button"
        variant="tertiary"
        size="small"
        class="self-start"
        phx-click="add_item"
      >
        <Lucideicons.plus class="size-4" /> {gettext("Add an item")}
      </.button>
    </div>
    """
  end

  attr :params, :map, required: true
  attr :planned, :map, required: true
  attr :bank_accounts, :list, required: true

  @doc "The payment term and the account to pay to; the account only for a bank transfer."
  def payment(assigns) do
    ~H"""
    <.input
      id="planned-invoice-payment-days"
      name="form[payment_days]"
      type="number"
      min="0"
      value={@params["payment_days"]}
      label={gettext("Payment term in days")}
      phx-debounce="300"
      required
    />
    <.input
      :if={@planned.payment_method == :transfer}
      id="planned-invoice-account"
      name="form[seller_account_number]"
      type="select"
      value={@params["seller_account_number"]}
      label={gettext("Account")}
      options={account_options(@bank_accounts, @planned)}
    />
    <input
      :if={@planned.payment_method != :transfer}
      type="hidden"
      name="form[seller_account_number]"
      value={@params["seller_account_number"]}
    />
    """
  end

  attr :params, :map, required: true

  def note(assigns) do
    ~H"""
    <.input
      id="planned-invoice-note"
      name="form[internal_note]"
      type="textarea"
      value={@params["internal_note"]}
      label={gettext("Internal description")}
      phx-debounce="300"
    />
    """
  end

  defp hidden_fields(nil), do: ~w(unit discount vat_rate)
  defp hidden_fields(_rates), do: ~w(unit discount)

  defp price_label(true, currency), do: gettext("Net price, %{currency}", currency: currency)
  defp price_label(false, currency), do: gettext("Price, %{currency}", currency: currency)

  # Nil where there is nothing to choose: no VAT, reverse charge or a single rate for the buyer.
  defp vat_rates(_planned, false), do: nil
  defp vat_rates(%{is_reverse_charge: true}, _show_vat), do: nil

  defp vat_rates(planned, true) do
    id_type =
      CountryCodes.tax_id_type(
        planned.buyer_country,
        planned.buyer_pesel,
        planned.buyer_type,
        planned.buyer_other_tax_id
      )

    case VatRate.available_rates(planned.buyer_country, id_type) do
      {:select, rates, _default} -> rates
      {:fixed, _rate} -> nil
    end
  end

  defp account_options(accounts, %{seller_account_number: saved, currency: currency}) do
    options =
      for account <- accounts,
          BankAccount.normalize_currency(account.currency) ==
            BankAccount.normalize_currency(currency),
          do: {"#{account.name || account.institution_name} · #{String.slice(account.iban, -4, 4)}", account.iban}

    other =
      if saved && not Enum.any?(options, &same_account?(&1, saved)),
        do: [{saved, saved}],
        else: []

    # The saved number may be written differently than the bank's, so its option takes its value.
    options =
      Enum.map(options, fn option ->
        if same_account?(option, saved), do: {elem(option, 0), saved}, else: option
      end)

    [{gettext("Default account of the currency"), ""} | options ++ other]
  end

  defp same_account?({_label, iban}, saved), do: BankAccount.normalize_iban(iban) == BankAccount.normalize_iban(saved)
end
