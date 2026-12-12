defmodule Firmowid.Invoicing.StripePayment.InvoiceInput do
  @moduledoc """
  What a successful Stripe payment puts on its invoice, read from the company's Stripe account.

  A payment comes from one of four places, tried in this order:

  - a Stripe invoice it paid (also a Checkout that creates invoices): its lines and buyer;
  - a Checkout Session: its line items, its shipping and the details the buyer typed;
  - a shop's own checkout: the payment intent's line items and its shipping amount, which carries
    no tax, so a shop sends taxed shipping as a line, and its discounts and tax on the lines too,
    as an order's are not split across them;
  - none of these: one line named by the payment's description.

  The last two take the buyer of the payment's customer or of the card's billing details.

  Every line carries what the buyer paid for it. Its VAT rate is the one Stripe charged (the KSeF
  rate nearest to Stripe's tax over the taxed amount). Firmowid does not guess a rate: a VAT
  payer's payment with a line Stripe charged no tax on (a zero tax included, which can be 0%, an
  exemption or a reverse charge) gets no invoice (`:untaxed`), so the company sets the tax in
  Stripe; a company outside VAT invoices every line `zw`. `Changes.IssueInvoice` checks that the
  invoice adds up to what Stripe took.

  A buyer with a tax ID, Polish or foreign, is a company; one without is a private person, invoiced
  only when the company chose so (`:skip` otherwise). A payment decides for itself with the
  `firmowid_invoice` metadata, `issue` or `skip`; any other value is an error. The payment's own
  (its payment intent's, Checkout Session's or Stripe invoice's, the payment intent's winning) comes
  first; without it, the products it sold decide, and products that disagree are an error, so the
  company sets it on the payment. The invoice is issued as paid on the day of the payment, by the
  method the charge names: a card, BLIK as a mobile payment, any other method by its name
  (`:payment_description`, which `Changes.IssueInvoice` passes on). The company's `:invoice_kind`
  makes it either a VAT invoice paid on that day, as above, or an advance invoice (KSeF ZAL)
  documenting a payment received before the sale: it keeps the payment's day as its sale date and
  states no payment date of its own. KSeF delivers it to a Polish company; any other buyer gets it
  by email.
  """

  alias Firmowid.Billing.StripeTerms

  @rates [23, 8, 5]

  # The names of Stripe's payment methods without an FA(3) code that Polish shops offer; another
  # one keeps Stripe's own name.
  @method_names %{
    "p24" => "Przelewy24",
    "paypal" => "PayPal",
    "klarna" => "Klarna",
    "revolut_pay" => "Revolut Pay",
    "link" => "Link",
    "customer_balance" => "Saldo klienta w Stripe"
  }

  @doc """
  Returns the `:issue` input (without the invoice number) for the payment intent, `:skip` for a
  payment that gets no invoice, `:untaxed` for a VAT payer's payment with a line Stripe charged no
  tax on, or an error.
  """
  @spec build(String.t(), String.t(), %{
          invoice_consumers: boolean(),
          invoice_kind: :vat | :advance,
          is_vat_payer: boolean(),
          requested?: boolean()
        }) ::
          {:ok, map() | :skip | :untaxed} | {:error, term()}
  def build(payment_intent_id, api_key, settings) do
    request = &StripeTerms.request(:get, &1, &2, api_key: api_key)

    with {:ok, payment} <-
           request.("/v1/payment_intents/#{payment_intent_id}", %{
             expand: ["customer", "customer.tax_ids", "latest_charge"]
           }),
         {:ok, {lines, buyer, metadata, problem}} <- source(payment, request),
         {:ok, invoice?} <- invoice?(metadata, lines, buyer, settings, request) do
      cond do
        not invoice? ->
          {:ok, :skip}

        # Only a payment that gets an invoice needs its lines to be right.
        problem ->
          {:error, problem}

        settings.is_vat_payer and Enum.any?(lines, &is_nil(&1.tax)) ->
          {:ok, :untaxed}

        true ->
          with {:ok, items} <- items(lines, payment["currency"]),
               do:
                 {:ok,
                  input(
                    payment,
                    kind_items(items, settings.invoice_kind),
                    buyer,
                    settings.invoice_kind
                  )}
      end
    end
  end

  # An advance invoice states its lines in FA(3)'s Zamowienie, which has no discount (P_10), so a
  # discounted line keeps only its price after the discount.
  defp kind_items(items, :vat), do: items
  defp kind_items(items, :advance), do: Enum.map(items, &without_discount/1)

  defp without_discount(%{discount: nil} = item), do: item

  defp without_discount(item) do
    net = item.unit_price |> Decimal.mult(item.quantity) |> Decimal.sub(item.discount)
    %{item | unit_price: Decimal.div(net, item.quantity), discount: nil}
  end

  # An invoice an admin asked for is issued. Otherwise the payment's `firmowid_invoice` metadata
  # decides, then its products'; without either, a buyer without a tax ID is invoiced only when the
  # company invoices private persons. Another value, or products that disagree, is not guessed at:
  # an invoice sent to KSeF cannot be taken back.
  defp invoice?(_metadata, _lines, _buyer, %{requested?: true}, _request), do: {:ok, true}

  defp invoice?(%{"firmowid_invoice" => value}, _lines, _buyer, _settings, _request), do: choice(value, "the payment's")

  defp invoice?(_metadata, lines, buyer, settings, request) do
    with {:ok, values} <- product_choices(lines, request) do
      case Enum.uniq(values) do
        [] ->
          {:ok, buyer.tax_ids != [] or settings.invoice_consumers}

        [value] ->
          choice(value, "its products'")

        values ->
          {:error,
           "its products' firmowid_invoice metadata differ (#{Enum.map_join(values, ", ", &inspect/1)}); set issue or skip on the payment"}
      end
    end
  end

  defp choice("issue", _whose), do: {:ok, true}
  defp choice("skip", _whose), do: {:ok, false}

  defp choice(value, whose), do: {:error, "#{whose} firmowid_invoice metadata is #{inspect(value)}, not issue or skip"}

  # The `firmowid_invoice` metadata of the products the lines sold, those without it left out.
  defp product_choices(lines, request) do
    lines
    |> Enum.map(& &1.product)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.reduce_while({:ok, []}, fn product, {:ok, values} ->
      case request.("/v1/products/#{product}", %{}) do
        {:ok, %{"metadata" => %{"firmowid_invoice" => value}}} -> {:cont, {:ok, [value | values]}}
        {:ok, _product} -> {:cont, {:ok, values}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp source(payment, request) do
    with {:ok, %{"data" => invoice_payments}} <-
           request.("/v1/invoice_payments", %{
             payment: %{type: "payment_intent", payment_intent: payment["id"]},
             expand: ["data.invoice"]
           }),
         {:ok, %{"data" => sessions}} <-
           request.("/v1/checkout/sessions", %{payment_intent: payment["id"]}) do
      source =
        case {invoice_payments, sessions} do
          {[%{"invoice" => invoice} | _rest], _sessions} -> invoice_source(invoice, request)
          {[], [session | _rest]} -> session_source(session, request)
          {[], []} -> payment_source(payment, request)
        end

      with {:ok, {lines, buyer, problem}} <- source,
           do: {:ok, {lines, buyer, metadata(invoice_payments, sessions, payment), problem}}
    end
  end

  # The metadata of the Stripe invoice, the Checkout Session and the payment intent together; the
  # payment intent's own wins.
  defp metadata(invoice_payments, sessions, payment) do
    invoices = invoice_payments |> Enum.take(1) |> Enum.map(& &1["invoice"])

    sources = invoices ++ Enum.take(sessions, 1) ++ [payment]
    Enum.reduce(sources, %{}, &Map.merge(&2, &1["metadata"] || %{}))
  end

  defp invoice_source(invoice, request) do
    with {:ok, lines} <- StripeTerms.list(request, "/v1/invoices/#{invoice["id"]}/lines") do
      buyer = %{
        name: invoice["customer_name"],
        email: invoice["customer_email"],
        address: invoice["customer_address"],
        tax_ids: invoice["customer_tax_ids"] || []
      }

      {:ok, {Enum.map(lines, &invoice_line/1) ++ shipping_line(invoice["shipping_cost"]), buyer, nil}}
    end
  end

  # The tax Stripe charged on a line is given with the amount it was charged on; a line without
  # tax charges its amount less its discounts. A zero tax is no tax charged; a credit line of a
  # plan change carries a negative one.
  defp invoice_line(line) do
    case line["taxes"] do
      [%{"amount" => tax, "taxable_amount" => taxed} | _rest] when tax != 0 ->
        %{
          name: line["description"],
          quantity: line["quantity"] || 1,
          gross: taxed + tax,
          tax: {tax, taxed},
          product: invoice_line_product(line)
        }

      _none ->
        discounts = Enum.sum_by(line["discount_amounts"] || [], & &1["amount"])

        %{
          name: line["description"],
          quantity: line["quantity"] || 1,
          gross: line["amount"] - discounts,
          tax: nil,
          product: invoice_line_product(line)
        }
    end
  end

  # A line of a price names its product; an invoice item without a price has none.
  defp invoice_line_product(line), do: get_in(line, ["pricing", "price_details", "product"])

  defp session_source(session, request) do
    with {:ok, items} <-
           StripeTerms.list(request, "/v1/checkout/sessions/#{session["id"]}/line_items") do
      details = session["customer_details"] || %{}

      buyer = %{
        name: details["business_name"] || details["name"],
        email: details["email"],
        address: details["address"],
        tax_ids: details["tax_ids"] || []
      }

      {:ok, {Enum.map(items, &session_line/1) ++ shipping_line(session["shipping_cost"]), buyer, nil}}
    end
  end

  defp session_line(item) do
    %{
      name: item["description"],
      quantity: item["quantity"] || 1,
      gross: item["amount_total"],
      tax: tax(item),
      product: get_in(item, ["price", "product"])
    }
  end

  defp shipping_line(%{"amount_total" => gross} = shipping) when gross > 0,
    do: [%{name: "Wysyłka", quantity: 1, gross: gross, tax: tax(shipping), product: nil}]

  defp shipping_line(_none), do: []

  defp tax(%{"amount_tax" => tax, "amount_total" => gross}) when tax > 0, do: {tax, gross - tax}
  defp tax(_untaxed), do: nil

  defp payment_source(payment, request) do
    with {:ok, items} <-
           StripeTerms.list(
             request,
             "/v1/payment_intents/#{payment["id"]}/amount_details_line_items"
           ) do
      lines =
        case items do
          [] ->
            [payment_line(payment)]

          # A line worth nothing, such as free shipping, has no tax to show and is left out.
          items ->
            items
            |> Enum.map(&payment_intent_line/1)
            |> Enum.reject(&(&1.gross == 0))
            |> Enum.concat(payment_shipping_line(payment["amount_details"]))
        end

      {:ok, {lines, payment_buyer(payment), order_problem(payment["amount_details"], items)}}
    end
  end

  # Stripe can state an order's discount or tax, or a mismatch with its amount, without saying which
  # lines they belong to. Firmowid does not split them across the lines, so the shop sends them on
  # the lines. Without line items the description's line is already what the buyer paid after an
  # order's discount, but it still has no tax.
  defp order_problem(%{"error" => %{} = error}, _items),
    do: "Stripe's line items of the payment do not add up: #{error["message"] || error["code"]}"

  defp order_problem(%{"discount_amount" => discount}, [_item | _rest]) when is_integer(discount) and discount > 0,
    do: "the payment's discount is the whole order's; send it as the discount of its line items"

  defp order_problem(%{"tax" => %{"total_tax_amount" => tax}}, _items) when is_integer(tax) and tax > 0,
    do: "the payment's tax is the whole order's; send it as the tax of its line items"

  defp order_problem(_amount_details, _items), do: nil

  # A line item gives the net unit cost, the discount of the whole line and the tax on what is left;
  # the invoice keeps the discount apart from the unit cost, as Stripe does. A zero tax is no tax
  # charged, as on a Stripe invoice's line.
  defp payment_intent_line(item) do
    discount = item["discount_amount"] || 0
    taxed = item["unit_cost"] * item["quantity"] - discount

    line = %{
      name: item["product_name"],
      quantity: item["quantity"],
      discount: discount,
      product: nil
    }

    case get_in(item, ["tax", "total_tax_amount"]) do
      tax when tax in [nil, 0] -> Map.merge(line, %{gross: taxed, tax: nil})
      tax -> Map.merge(line, %{gross: taxed + tax, tax: {tax, taxed}})
    end
  end

  # Stripe takes no tax with the payment intent's shipping amount, which can also be missing.
  defp payment_shipping_line(%{"shipping" => %{"amount" => gross}}) when is_integer(gross) and gross > 0,
    do: [%{name: "Wysyłka", quantity: 1, gross: gross, tax: nil, product: nil}]

  defp payment_shipping_line(_none), do: []

  defp payment_line(payment) do
    %{
      name: payment["description"] || "Płatność #{payment["id"]}",
      quantity: 1,
      gross: payment["amount_received"],
      tax: nil,
      product: nil
    }
  end

  defp payment_buyer(%{"customer" => %{"name" => name} = customer}) when is_binary(name) do
    %{
      name: name,
      email: customer["email"],
      address: customer["address"],
      tax_ids: get_in(customer, ["tax_ids", "data"]) || []
    }
  end

  defp payment_buyer(payment) do
    details = payment["latest_charge"]["billing_details"]
    %{name: details["name"], email: details["email"], address: details["address"], tax_ids: []}
  end

  defp items(lines, currency) do
    Enum.reduce_while(lines, {:ok, []}, fn line, {:ok, items} ->
      case item(line, currency) do
        {:ok, item} -> {:cont, {:ok, items ++ [item]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp item(%{name: name}, _currency) when name in [nil, ""], do: {:error, "a Stripe line has no description"}

  # FA(3) takes a line's name of up to 512 characters (P_7); KSeF would reject a longer one.
  defp item(%{name: name} = line, currency) do
    # The XSD counts code points, not graphemes.
    if length(String.to_charlist(name)) > 512,
      do: {:error, "a Stripe line's name is longer than the 512 characters KSeF takes: #{String.slice(name, 0, 60)}…"},
      else: priced_item(line, currency)
  end

  # Only a company outside VAT gets here with an untaxed line.
  defp priced_item(%{tax: nil} = line, currency), do: {:ok, item(line, line.gross, "zw", currency)}

  # Stripe gives the net it charged its tax on, so the line keeps it. Stripe rounds the tax to
  # the currency's smallest unit, so the rate is the one nearest to it.
  defp priced_item(%{tax: {tax, taxed}} = line, currency) do
    rate = Enum.min_by(@rates, &abs(taxed * &1 - tax * 100))
    {:ok, item(line, taxed, Integer.to_string(rate), currency)}
  end

  # Only a payment intent's line item states its discount (FA(3) P_10); the other sources give
  # what is left after theirs.
  defp item(line, net, vat_rate, currency) do
    discount = Map.get(line, :discount, 0)

    %{
      name: line.name,
      quantity: Decimal.new(line.quantity),
      unit: "szt.",
      unit_price: Decimal.div(StripeTerms.amount(net + discount, currency), line.quantity),
      discount: if(discount > 0, do: StripeTerms.amount(discount, currency)),
      vat_rate: vat_rate
    }
  end

  # How the buyer paid, as the charge says. A card in a wallet (Apple Pay, Google Pay, Link) is a
  # card, and BLIK, also through Przelewy24, a mobile payment (FA(3) code 7). Any other method is
  # named rather than coded: a transfer code would put the company's own account on the invoice,
  # though the buyer paid Stripe.
  defp payment_method(%{"type" => "card"}), do: %{payment_method: :card}
  defp payment_method(%{"type" => "blik"}), do: %{payment_method: :mobile}

  defp payment_method(%{"type" => "p24", "p24" => %{"bank" => "blik"}}), do: %{payment_method: :mobile}

  defp payment_method(%{"type" => type}), do: %{payment_description: Map.get(@method_names, type, type)}

  defp input(payment, items, buyer, invoice_kind) do
    case buyer.tax_ids do
      [] ->
        Map.merge(common(payment, items, buyer, invoice_kind), individual(buyer.name))

      [tax_id | _rest] ->
        Map.merge(common(payment, items, buyer, invoice_kind), company(buyer, tax_id))
    end
  end

  # The payment of a Stripe invoice can be made long after its payment intent was created; the
  # charge is the moment the buyer paid.
  defp common(payment, items, buyer, invoice_kind) do
    paid_on = StripeTerms.warsaw_date(payment["latest_charge"]["created"])

    Map.merge(payment_method(payment["latest_charge"]["payment_method_details"]), %{
      ksef_invoice_kind: invoice_kind,
      currency: String.upcase(payment["currency"]),
      sale_date: paid_on,
      paid_on: paid_on,
      buyer_address: address(buyer.address),
      buyer_country: country(buyer),
      buyer_email: buyer.email,
      should_send_emails: by_email?(buyer),
      sales_invoice_items: items
    })
  end

  # Only a Polish company receives its invoices from KSeF; a private person or a foreign buyer
  # gets it at the email Stripe has.
  defp by_email?(%{email: nil}), do: false
  defp by_email?(buyer), do: buyer.tax_ids == [] or country(buyer) != "PL"

  defp company(buyer, tax_id) do
    %{
      buyer_type: :company,
      buyer_id: tax_id_number(tax_id),
      buyer_full_name: buyer.name,
      buyer_display_name: buyer.name
    }
  end

  # Stripe writes an EU VAT number with its country prefix (a Polish NIP too, "EL" for Greece);
  # the invoice keeps the number and the buyer's country apart. Other tax IDs stay as written.
  defp tax_id_number(%{"type" => "eu_vat", "value" => value}), do: String.slice(value, 2..-1//1)
  defp tax_id_number(%{"value" => value}), do: value

  # The buyer's address names the country; without one, the prefix of an EU VAT number does.
  defp country(%{address: %{"country" => country}}) when is_binary(country), do: country
  defp country(%{tax_ids: [%{"type" => "eu_vat", "value" => "EL" <> _number} | _rest]}), do: "GR"

  defp country(%{tax_ids: [%{"type" => "eu_vat", "value" => <<prefix::binary-2, _number::binary>>} | _rest]}), do: prefix

  defp country(_buyer), do: "PL"

  # Stripe keeps one name; its last word is the surname.
  defp individual(name) do
    {given_name, surname} =
      case name |> to_string() |> String.split() do
        [] -> {nil, nil}
        [surname] -> {nil, surname}
        words -> {words |> Enum.drop(-1) |> Enum.join(" "), List.last(words)}
      end

    %{
      buyer_type: :individual,
      buyer_given_name: given_name,
      buyer_surname: surname,
      buyer_display_name: name
    }
  end

  defp address(%{"line1" => line1, "postal_code" => postal_code, "city" => city} = address) when is_binary(line1) do
    street = if address["line2"], do: "#{line1} #{address["line2"]}", else: line1
    "#{street}, #{postal_code} #{city}"
  end

  defp address(_none), do: nil
end
