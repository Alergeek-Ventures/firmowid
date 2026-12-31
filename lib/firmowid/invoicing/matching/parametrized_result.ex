defmodule Firmowid.Invoicing.Matching.ParametrizedResult do
  @moduledoc """
  For each transaction that might be relevant to the invoice we are matching
  for - we calculate set of parameters, that will be used to rank the transactions.
  """

  alias Firmowid.Currencies.Converter, as: Currencies
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.RateDate
  alias Firmowid.Invoicing.SalesInvoice

  # How long before the issue date a due date is still believed.
  @misread_due_date_days 30

  @enforce_keys [
    :days_lag_le_3,
    :days_lag_le_7,
    :days_lag_le_30,
    :days_lag_gt_30,
    :relative_amount_difference,
    :signed_amount_match,
    :transaction_side_similarity,
    :bank_account_similarity,
    :is_same_currency,
    :amount_present_in_remittance_information_unstructured,
    :invoice_identifier_present_in_remittance_information_unstructured
  ]

  defstruct [
    # days lag buckets
    :days_lag_le_3,
    :days_lag_le_7,
    :days_lag_le_30,
    :days_lag_gt_30,
    # signed ratio of tx.amount / inv.amount, clipped
    :signed_amount_match,
    # relative to the total invoice amount
    :relative_amount_difference,
    # similarity between transaction creditor name and invoice seller name
    :transaction_side_similarity,
    # IBAN similarity (overlap coefficient)
    :bank_account_similarity,
    # whether invoice and transaction are in the same currency
    :is_same_currency,
    # if in the description of the transaction there is a mention of the invoice amount
    :amount_present_in_remittance_information_unstructured,
    # if the invoice identifier (invoice number or KSeF number) is present in the transaction description
    :invoice_identifier_present_in_remittance_information_unstructured
  ]

  @doc """
  Calculate a set of parameters for a given invoice and transaction pair.
  It is later used to rank the transactions (logistic regression).
  """
  @spec generate_parametrized_result(CostInvoice.t() | SalesInvoice.t(), map()) ::
          %__MODULE__{}
  def generate_parametrized_result(invoice, transaction) do
    days_diff =
      invoice
      |> get_invoice_date()
      |> calculate_difference_in_days(transaction.booking_date)
      |> abs()

    {le_3, le_7, le_30, gt_30} = days_lag_buckets(days_diff)

    %__MODULE__{
      days_lag_le_3: boolean_to_float(le_3),
      days_lag_le_7: boolean_to_float(le_7),
      days_lag_le_30: boolean_to_float(le_30),
      days_lag_gt_30: boolean_to_float(gt_30),
      signed_amount_match: calculate_signed_amount_match(invoice, transaction),
      relative_amount_difference: calculate_relative_amount_difference(invoice, transaction),
      transaction_side_similarity: transaction_side_similarity(invoice, transaction),
      bank_account_similarity: bank_account_similarity(invoice, transaction),
      is_same_currency:
        boolean_to_float(
          invoice_currency(invoice) ==
            transaction.amount |> Money.to_currency_code() |> Atom.to_string()
        ),
      amount_present_in_remittance_information_unstructured:
        amount_present_in_remittance_information_unstructured(
          transaction.remittance_information_unstructured,
          invoice_amount(invoice),
          invoice_currency(invoice)
        ),
      invoice_identifier_present_in_remittance_information_unstructured:
        boolean_to_float(
          InvoiceNumber.named?(
            transaction.remittance_information_unstructured,
            invoice_identifier(invoice),
            invoice.ksef_number,
            title_amounts(invoice, transaction)
          )
        )
    }
  end

  # The display name may show a franchise brand ("Stacja paliw Orlen w Krakowie")
  # while the bank shows the franchisee, so the legal seller name is compared too.
  @doc "How alike the names of the invoice's other party and of the transaction's are, from 0.0 to 1.0."
  @spec transaction_side_similarity(CostInvoice.t() | SalesInvoice.t(), map()) :: float()
  def transaction_side_similarity(invoice, transaction) do
    transaction_side_name = get_transaction_side_name(invoice, transaction)

    invoice
    |> get_invoice_side_names()
    |> Enum.map(&calculate_transaction_side_similarity(transaction_side_name, &1))
    |> Enum.max()
  end

  # Helper functions to extract the correct fields for each invoice type
  defp get_invoice_date(%CostInvoice{due_date: due_date}), do: due_date
  defp get_invoice_date(%SalesInvoice{issue_date: issue_date}), do: issue_date

  @doc """
  Whether the due date is more than 30 days before the issue date, which makes it a misread one. One
  closer to the issue date is of an invoice paid in advance.
  """
  @spec misread_due_date?(CostInvoice.t() | SalesInvoice.t()) :: boolean()
  def misread_due_date?(%{issue_date: issue_date, due_date: due_date}),
    do: Date.diff(issue_date, due_date) > @misread_due_date_days

  # The day whose exchange rate turns the invoice's amount into PLN. A misread due date may be a day
  # that has no rate, so the issue date stands in for it.
  defp rate_date(%CostInvoice{issue_date: %Date{} = issue_date, due_date: %Date{} = due_date} = invoice),
    do: if(misread_due_date?(invoice), do: issue_date, else: due_date)

  defp rate_date(invoice), do: get_invoice_date(invoice)

  defp get_invoice_side_names(%CostInvoice{seller_display_name: name, seller: seller}), do: [name, seller]

  defp get_invoice_side_names(%SalesInvoice{} = invoice) do
    [invoice.effective_buyer_display_name_label]
  end

  @doc "The number the invoice's issuer gave it."
  @spec invoice_identifier(CostInvoice.t() | SalesInvoice.t()) :: String.t() | nil
  def invoice_identifier(%CostInvoice{invoice_identifier: id}), do: id
  def invoice_identifier(%SalesInvoice{invoice_number: id}), do: id

  defp get_transaction_side_name(%CostInvoice{}, %{creditor_name: name}), do: name
  defp get_transaction_side_name(%SalesInvoice{}, %{debtor_name: name}), do: name

  # The account on a sales invoice is our own, so it cannot confirm who paid.
  defp bank_account_similarity(%SalesInvoice{}, _transaction), do: 0.0

  defp bank_account_similarity(%CostInvoice{account_number: account_number}, %{creditor_account: creditor_account}),
    do: calculate_bank_account_similarity(creditor_account, account_number)

  @doc "Whether the transaction's title states the invoice's amount with its currency."
  @spec amount_in_title?(CostInvoice.t() | SalesInvoice.t(), map()) :: boolean()
  def amount_in_title?(invoice, transaction) do
    amount_present_in_remittance_information_unstructured(
      transaction.remittance_information_unstructured,
      invoice_amount(invoice),
      invoice_currency(invoice)
    ) == 1.0
  end

  @spec amount_present_in_remittance_information_unstructured(
          String.t() | nil,
          Money.t(),
          String.t()
        ) ::
          float()
  defp amount_present_in_remittance_information_unstructured(nil, _, _), do: 0.0

  defp amount_present_in_remittance_information_unstructured(remittance_information_unstructured, amount, currency) do
    boolean_to_float(
      String.contains?(remittance_information_unstructured, currency) and
        remittance_information_unstructured =~ written_amount(amount)
    )
  end

  # The amount as a number of its own, not digits of a longer number, a date, an invoice number or
  # a percentage. Its cents may be missing or lack their last zero ("1234,5"), but others make it
  # another amount. A space may separate its thousands or two numbers, so "234 567" also holds 567
  # and 234.
  defp written_amount(amount) do
    [whole, cents] =
      amount
      |> Money.to_decimal()
      |> Decimal.abs()
      |> Decimal.round(2)
      |> Decimal.to_string(:normal)
      |> String.split(".")

    whole = String.replace(whole, ~r/(?<=\d)(?=(?:\d{3})+$)/, fn _ -> "[\\s.,]?" end)
    cents = if String.ends_with?(cents, "0"), do: "#{cents}|#{String.first(cents)}", else: cents

    ~r/(?<![\d\/])(?<!\d[.,-])#{whole}(?:[.,](?:#{cents}))?(?![.,\/-]?\d)(?!\s?%)/u
  end

  @spec calculate_difference_in_days(Date.t(), Date.t()) :: integer()
  defp calculate_difference_in_days(due_date, booking_date) do
    Date.diff(booking_date, due_date)
  end

  @spec calculate_relative_amount_difference(CostInvoice.t() | SalesInvoice.t(), map()) ::
          float()
  defp calculate_relative_amount_difference(invoice, transaction) do
    # 1. Bring both amounts to PLN
    inv_pln =
      invoice
      |> invoice_amount()
      |> Money.to_decimal()
      |> Currencies.normalize_amount_to_pln(
        invoice_currency(invoice),
        invoice |> rate_date() |> RateDate.normalize_rate_date()
      )

    tx_pln =
      Currencies.normalize_amount_to_pln(
        Money.to_decimal(transaction.amount),
        transaction.amount |> Money.to_currency_code() |> Atom.to_string(),
        RateDate.normalize_rate_date(transaction.booking_date)
      )

    # 2. Work with absolute values (sign irrelevant for *size* of mismatch)
    abs_inv = Decimal.abs(inv_pln)
    abs_tx = Decimal.abs(tx_pln)

    abs_diff = abs_tx |> Decimal.sub(abs_inv) |> Decimal.abs()

    # 3. Guard tiny invoices using absolute value
    denom =
      if Decimal.lt?(abs_inv, Decimal.new("0.01")),
        do: Decimal.new("0.01"),
        else: abs_inv

    rel =
      abs_diff
      |> Decimal.div(denom)
      |> Decimal.to_float()

    # 4. Clip outliers just before feeding to the model
    rel |> Nx.clip(0.0, 5.0) |> Nx.to_number()
  end

  @doc """
  The amount a payment of the invoice transfers: a cost invoice's effective amount, or the rest of it
  once transfers paid a part, a sales invoice's outstanding amount, so that the rest of a partly paid one
  finds its transfer. A paid one is still compared with its own transfer by the whole amount due.
  """
  @spec invoice_amount(CostInvoice.t() | SalesInvoice.t()) :: Money.t()
  def invoice_amount(%CostInvoice{unpaid_rest: %Money{} = rest}), do: Money.negate!(rest)
  def invoice_amount(%CostInvoice{} = ci), do: ci.effective_amount

  def invoice_amount(%SalesInvoice{outstanding_amount: %Money{} = left} = si),
    do: if(Money.zero?(left), do: si.effective_amount_due, else: left)

  @doc "The amounts a title of the transaction may tell, by which `InvoiceNumber` knows them from numbers."
  @spec title_amounts(CostInvoice.t() | SalesInvoice.t(), map()) :: InvoiceNumber.amounts()
  def title_amounts(invoice, transaction),
    do: [transferred: transaction.amount, due: invoice_amount(invoice), total: whole_amount(invoice)]

  defp whole_amount(%CostInvoice{} = invoice), do: invoice.effective_amount
  defp whole_amount(%SalesInvoice{} = invoice), do: invoice.effective_amount_due

  defp invoice_currency(invoice), do: invoice |> invoice_amount() |> Money.to_currency_code() |> Atom.to_string()

  @spec calculate_transaction_side_similarity(String.t() | nil, String.t() | nil) :: float()

  defp calculate_transaction_side_similarity(left, right) when left in [nil, ""] or right in [nil, ""], do: 0.0

  defp calculate_transaction_side_similarity(transaction_side_name, seller_display_name)
       when is_binary(transaction_side_name) and is_binary(seller_display_name) do
    transaction_side_name
    |> corpus()
    |> Akin.compare(corpus(seller_display_name), algorithms: ["jaro_winkler"])
    |> Map.get(:jaro_winkler, 0.0)
  end

  @spec calculate_bank_account_similarity(String.t() | nil, String.t() | nil) :: float()
  defp calculate_bank_account_similarity("", ""), do: calculate_bank_account_similarity(nil, nil)
  defp calculate_bank_account_similarity("", nil), do: calculate_bank_account_similarity(nil, nil)
  defp calculate_bank_account_similarity(nil, ""), do: calculate_bank_account_similarity(nil, nil)

  defp calculate_bank_account_similarity(nil, nil), do: 0.0

  defp calculate_bank_account_similarity(creditor_account, account_number) do
    creditor_account = letters_and_digits(creditor_account)
    account_number = letters_and_digits(account_number)

    creditor_account
    |> corpus()
    |> Akin.compare(corpus(account_number), algorithms: ["overlap"])
    |> Map.get(:overlap, 0.0)
  end

  # What `Akin.Util.compose/1` makes of a text, without the word stems: neither algorithm reads
  # them, and stemming takes nearly all the time of scoring a company's invoices.
  defp corpus(text) do
    string =
      text
      |> String.downcase()
      |> :unicode.characters_to_nfkc_binary()
      |> String.replace("'", "")
      |> String.replace(~r/[\p{P}\p{S}]/u, " ")
      |> :unicode.characters_to_nfd_binary()
      |> String.replace(~r/\W/u, "")

    %Akin.Corpus{string: string}
  end

  @spec letters_and_digits(String.t() | nil) :: String.t()
  defp letters_and_digits(nil), do: ""

  defp letters_and_digits(text) do
    text
    |> String.upcase()
    |> String.replace(~r/[^A-Z0-9]/, "")
  end

  @spec calculate_signed_amount_match(CostInvoice.t() | SalesInvoice.t(), map()) ::
          float()
  defp calculate_signed_amount_match(invoice, transaction) do
    inv_amount_pln =
      invoice
      |> invoice_amount()
      |> Money.to_decimal()
      |> Currencies.normalize_amount_to_pln(
        invoice_currency(invoice),
        invoice |> rate_date() |> RateDate.normalize_rate_date()
      )

    tx_amount_pln =
      Currencies.normalize_amount_to_pln(
        Money.to_decimal(transaction.amount),
        transaction.amount |> Money.to_currency_code() |> Atom.to_string(),
        RateDate.normalize_rate_date(transaction.booking_date)
      )

    ratio =
      if Decimal.lt?(Decimal.abs(inv_amount_pln), Decimal.new("0.01")) do
        0.0
      else
        tx_amount_pln
        |> Decimal.div(inv_amount_pln)
        |> Decimal.to_float()
      end

    ratio |> Nx.clip(-5.0, 5.0) |> Nx.to_number()
  end

  # Returns {le_3, le_7, le_30, gt_30} as booleans
  @spec days_lag_buckets(integer()) :: {boolean(), boolean(), boolean(), boolean()}
  defp days_lag_buckets(days_diff) do
    {
      days_diff <= 3,
      days_diff > 3 and days_diff <= 7,
      days_diff > 7 and days_diff <= 30,
      days_diff > 30
    }
  end

  defp boolean_to_float(bool) do
    if bool, do: 1.0, else: 0.0
  end
end
