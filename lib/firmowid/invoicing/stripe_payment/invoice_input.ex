defmodule Firmowid.Invoicing.StripePayment.InvoiceInput do
  @moduledoc """
  What a successful Stripe payment puts on its invoice, read from the company's Stripe account.

  A payment comes from one of three places, tried in this order:

  - a Stripe invoice it paid (also a Checkout that creates invoices): its lines and buyer;
  - a Checkout Session: its line items, its shipping and the details the buyer typed;
  - neither: one line named by the payment's description, and the buyer of its customer or of
    the card's billing details.

  Every line carries what the buyer paid for it. Its VAT rate is the one Stripe charged (the KSeF
  rate nearest to Stripe's tax over the taxed amount). Firmowid does not guess a rate: a VAT
  payer's payment with a line Stripe charged no tax on (a zero tax included, which can be 0%, an
  exemption or a reverse charge) gets no invoice (`:untaxed`), so the company sets the tax in
  Stripe; a company outside VAT invoices every line `zw`. `Changes.IssueInvoice` checks that the
  invoice adds up to what Stripe took.

  A buyer with a tax ID, Polish or foreign, is a company; one without is a private person, invoiced
  only when the company chose so (`:skip` otherwise). A payment decides for itself with the
  `firmowid_invoice` metadata of its payment intent, Checkout Session or Stripe invoice (the payment
  intent's wins): `issue` or `skip`, and any other value is an error. The invoice is issued as paid by card on the day
  of the payment. KSeF delivers it to a Polish company; any other buyer gets it by email.
  """

  alias Firmowid.Billing.StripeTerms

  @rates [23, 8, 5]

  @doc """
  Returns the `:issue` input (without the invoice number) for the payment intent, `:skip` for a
  payment that gets no invoice, `:untaxed` for a VAT payer's payment with a line Stripe charged no
  tax on, or an error.
  """
  @spec build(String.t(), String.t(), %{
          invoice_consumers: boolean(),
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
         {:ok, {lines, buyer, metadata}} <- source(payment, request),
         {:ok, invoice?} <- invoice?(metadata, buyer, settings) do
      cond do
        not invoice? ->
          {:ok, :skip}

        settings.is_vat_payer and Enum.any?(lines, &is_nil(&1.tax)) ->
          {:ok, :untaxed}

        true ->
          with {:ok, items} <- items(lines), do: {:ok, input(payment, items, buyer)}
      end
    end
  end

  # An invoice an admin asked for is issued. Otherwise the payment's `firmowid_invoice` metadata
  # decides; without it, a buyer without a tax ID is invoiced only when the company invoices
  # private persons. Another value is not guessed at: an
  # invoice sent to KSeF cannot be taken back.
  defp invoice?(_metadata, _buyer, %{requested?: true}), do: {:ok, true}
  defp invoice?(%{"firmowid_invoice" => "issue"}, _buyer, _settings), do: {:ok, true}
  defp invoice?(%{"firmowid_invoice" => "skip"}, _buyer, _settings), do: {:ok, false}

  defp invoice?(%{"firmowid_invoice" => value}, _buyer, _settings),
    do: {:error, "the payment's firmowid_invoice metadata is #{inspect(value)}, not issue or skip"}

  defp invoice?(_metadata, buyer, settings), do: {:ok, buyer.tax_ids != [] or settings.invoice_consumers}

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
          {[], []} -> {:ok, {[payment_line(payment)], payment_buyer(payment)}}
        end

      with {:ok, {lines, buyer}} <- source,
           do: {:ok, {lines, buyer, metadata(invoice_payments, sessions, payment)}}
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

      {:ok, {Enum.map(lines, &invoice_line/1) ++ shipping_line(invoice["shipping_cost"]), buyer}}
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
          tax: {tax, taxed}
        }

      _none ->
        discounts = Enum.sum_by(line["discount_amounts"] || [], & &1["amount"])

        %{
          name: line["description"],
          quantity: line["quantity"] || 1,
          gross: line["amount"] - discounts,
          tax: nil
        }
    end
  end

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

      {:ok, {Enum.map(items, &session_line/1) ++ shipping_line(session["shipping_cost"]), buyer}}
    end
  end

  defp session_line(item) do
    %{
      name: item["description"],
      quantity: item["quantity"] || 1,
      gross: item["amount_total"],
      tax: tax(item)
    }
  end

  defp shipping_line(%{"amount_total" => gross} = shipping) when gross > 0,
    do: [%{name: "Wysyłka", quantity: 1, gross: gross, tax: tax(shipping)}]

  defp shipping_line(_none), do: []

  defp tax(%{"amount_tax" => tax, "amount_total" => gross}) when tax > 0, do: {tax, gross - tax}
  defp tax(_untaxed), do: nil

  defp payment_line(payment) do
    %{
      name: payment["description"] || "Płatność #{payment["id"]}",
      quantity: 1,
      gross: payment["amount_received"],
      tax: nil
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

  defp items(lines) do
    Enum.reduce_while(lines, {:ok, []}, fn line, {:ok, items} ->
      case item(line) do
        {:ok, item} -> {:cont, {:ok, items ++ [item]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp item(%{name: name}) when name in [nil, ""], do: {:error, "a Stripe line has no description"}

  # Only a company outside VAT gets here with an untaxed line.
  defp item(%{tax: nil} = line), do: {:ok, item(line, StripeTerms.pln(line.gross), "zw")}

  # Stripe gives the net it charged its tax on, so the line keeps it. Stripe rounds the tax to
  # the grosz, so the rate is the one nearest to it.
  defp item(%{tax: {tax, taxed}} = line) do
    rate = Enum.min_by(@rates, &abs(taxed * &1 - tax * 100))
    {:ok, item(line, StripeTerms.pln(taxed), Integer.to_string(rate))}
  end

  defp item(line, net, vat_rate) do
    %{
      name: line.name,
      quantity: Decimal.new(line.quantity),
      unit: "szt.",
      unit_price: Decimal.div(net, line.quantity),
      vat_rate: vat_rate
    }
  end

  defp input(payment, items, buyer) do
    case buyer.tax_ids do
      [] -> Map.merge(common(payment, items, buyer), individual(buyer.name))
      [tax_id | _rest] -> Map.merge(common(payment, items, buyer), company(buyer, tax_id))
    end
  end

  # The payment of a Stripe invoice can be made long after its payment intent was created; the
  # charge is the moment the buyer paid.
  defp common(payment, items, buyer) do
    paid_on = StripeTerms.warsaw_date(payment["latest_charge"]["created"])

    %{
      currency: String.upcase(payment["currency"]),
      sale_date: paid_on,
      paid_on: paid_on,
      payment_method: :card,
      buyer_address: address(buyer.address),
      buyer_country: country(buyer),
      buyer_email: buyer.email,
      should_send_emails: by_email?(buyer),
      sales_invoice_items: items
    }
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
