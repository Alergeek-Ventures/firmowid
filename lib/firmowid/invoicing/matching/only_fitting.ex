defmodule Firmowid.Invoicing.Matching.OnlyFitting do
  @moduledoc """
  Tells that a cost invoice and a payment can only belong to each other, though the model's score
  alone is too low to link them, as when the title does not give the invoice's number.

  The payment has exactly the invoice's amount, or names it in the title when it was charged in
  another currency, names the seller and was booked right after the invoice was issued, as a card or
  an online payment is. Such a pair is still left for a person when anything speaks for another one:
  the seller has another invoice, or got another payment, for the same amount about that time (or an
  invoice without a date),
  whatever became of it, since it may have been settled wrongly; a person links this seller's
  invoices to payments of another time; the invoice says it was paid in part or not from the bank
  account; or one of the two came so recently that the other half may still be on its way.

  Only the pass over cost invoices uses it (`InvoiceMatching.match_cost_invoices/1`, and
  `InvoiceMatching.judge_pair/4`, which explains that pass). While the KSeF history of the company is
  being settled, its documents are not all here, so the rule links nothing.
  """

  alias Firmowid.Events
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.Matching.Certainty
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.StartDate
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  require Ash.Expr
  require Ash.Query

  defstruct invoices: [], transactions: [], linked: []

  @type t :: %__MODULE__{
          invoices: [CostInvoice.t()],
          transactions: [Transaction.t()],
          linked: [CostInvoice.t()]
        }

  # Payments booked before this rule wait for a person, as they did.
  @only_fitting_from ~D[2026-12-29]

  # When the payment is booked, in days after the invoice's issue.
  @days_to_pay -1..4

  # The same for an invoice that says it was paid in full: by a card charged before or on that day, and
  # a bank books the charge within three days. A later payment is of the next invoice. One from longer
  # before may be of the last one, while the own payment of a weekly charge is still to come.
  @days_when_paid -3..3

  # Which of the two it is, only the invoice as read again tells.
  @days_to_compare Enum.uniq(Enum.concat(@days_to_pay, @days_when_paid))

  # Less than a month with the days above to spare, or every payment of a subscription would compete
  # with the last one, but more than a week, in which some sellers charge the same again.
  @days_nearby 12

  # An invoice and its payment come in either order, and banks and people send them in batches.
  @hours_to_settle 24

  # How many of the seller's links by a person tell when it is paid, and how far back they are read:
  # a yearly invoice has its last one there.
  @habit_links 3
  @habit_days 400

  # The bank's rate for cards is up to 7% worse than the market's. A rate in the title is the one it
  # used, so only the rounding is left.
  @day_rate_band {Decimal.new("0.98"), Decimal.new("1.08")}
  @printed_rate_band {Decimal.new("0.99"), Decimal.new("1.01")}
  # A rival need not be as close.
  @rival_band {Decimal.new("0.9"), Decimal.new("1.1")}

  # Few names of one company are less alike.
  @maybe_same_name 0.5

  # A shorter word is found in the names of others by chance, and in a title, where anything may be
  # written, one word alone has to be longer still.
  @min_word_length 5
  @min_title_word_length 6
  @min_rival_word_length 3

  # These begin the names of many sellers: legal forms, trades, places and given names.
  @legal_words ~w(a akcyjna co company corp corporation fundacja gmbh group holding inc j jawna k komandytowa limited
                  llc ltd o odpowiedzialnoscia ograniczona oo plc s sa sp spk spolka spzoo stowarzyszenie www z zoo)
  @trade_words ~w(apteka biuro bracia center centre centrum cinema cloud digital drukarnia expert express firma galeria
                  global handlowe handlowy hosting hotel hurtownia international kancelaria ksiegarnia market markt
                  media online paliw piekarnia plaza poland polska polski polskie przedsiebiorstwo restauracja serwis
                  service services shop shopping sklep software solutions stacja store studio systems taxi uslugi
                  uslugowe zaklad)
  @places ~w(amsterdam berlin bydgoszcz cracow dublin gdansk gdynia katowice krakow london lublin poznan rzeszow
             szczecin torun warsaw warszawa wroclaw)
  @given_names ~w(agata agnieszka aleksandra alicja andrzej artur barbara bartosz beata dariusz dominik dorota
                  elzbieta grzegorz halina iwona jacek jakub janusz jerzy joanna jolanta justyna kamil karol karolina
                  katarzyna krystyna krzysztof lukasz maciej magdalena marcin marek maria mariusz marta mateusz michal
                  monika natalia patryk pawel piotr przemyslaw rafal renata robert ryszard sebastian stanislaw sylwia
                  szymon tadeusz teresa tomasz urszula wieslaw wojciech zbigniew zofia)
  @common_words MapSet.new(@legal_words ++ @trade_words ++ @places)
  # Instead of the seller, the bank shows whoever passes an online payment on. The seller is then in
  # the title ("BLIK acme.pl 02"). Any other creditor is the one who got the money.
  @gateways ~r/\b(adyen|autopay|blue media|cashbill|dotpay|ecard|hotpay|imoje|krajowy integrator platnosci|melements|mollie|paynow|paypal|paypro|payu|przelewy|stripe|tpay)\b/

  # The payment may be for a document that is no invoice yet, or for a part of an invoice.
  @other_purpose ~r/(?<!\p{L})(pro[\s.-]*form|zalicz|przedp[lł]a|kaucj|zadat|depozyt|deposit|advances?(?!\p{L})|pre-?pa(id|y)|rat[aąęy](?!\p{L})|ofert|zam[oó]wie|zam(?!\p{L})|order(?!\p{L})|zlece|umow|korekt)/iu

  # Ways an invoice may say it is paid: the money of the others does not come from the bank account.
  @bank_payment_methods [nil, :card, :bank_transfer]

  # What `paid_otherwise?/1` and `paid_before_issue/1` read.
  @paid_loads [
    :effective_amount,
    :unpaid_rest,
    correction_invoices: [:amount, :paid_before_issue]
  ]

  @doc """
  Reads what the pairs of these records are judged by, once for a whole pass and again before each
  link: the company's other invoices and payments of about that time and what people linked. Without
  a payment within the dates of one of the invoices, and of its amount or with its currency in the
  title, it reads nothing. Nothing else is compared here: what fails on one record fails in
  `judge/3`, which the pass asks for each invoice apart.
  """
  @spec load([struct()], [Transaction.t()], Scope.t()) :: t()
  def load(invoices, transactions, scope) do
    by_day =
      transactions
      |> Enum.filter(&StartDate.reached?(&1, @only_fitting_from))
      |> Enum.group_by(& &1.booking_date)

    candidates =
      for %CostInvoice{issue_date: %Date{} = issued} = invoice <- invoices,
          days <- @days_to_compare,
          transaction <- Map.get(by_day, Date.add(issued, days), []),
          equal_amounts?(invoice, transaction) or currency_in_title?(invoice, transaction),
          do: {invoice, transaction}

    if candidates == [], do: %__MODULE__{}, else: read(candidates, scope)
  end

  defp currency_in_title?(invoice, transaction) do
    not same_currency?(invoice, transaction) and
      String.contains?(
        transaction.remittance_information_unstructured || "",
        currency(invoice.effective_amount)
      )
  end

  defp read(candidates, scope) do
    {invoices, transactions} = Enum.unzip(candidates)
    ids = MapSet.new(invoices, & &1.id)

    if HistoryReconciliation.awaiting?(scope) do
      %__MODULE__{}
    else
      invoices = read_invoices(around(invoices, :issue_date), scope)

      %__MODULE__{
        invoices: invoices,
        transactions: read_transactions(around(transactions, :booking_date), scope),
        linked: invoices |> Enum.filter(&(&1.id in ids)) |> linked_by_people(scope)
      }
    end
  end

  # The condition that the same date is near the one of any of these records. They may be years apart,
  # so what is between them is left out.
  defp around(records, field) do
    records
    |> Enum.map(&Map.fetch!(&1, field))
    |> Enum.uniq()
    |> Enum.sort(Date)
    |> Enum.reduce([], fn date, ranges ->
      {first, last} = {Date.add(date, -@days_nearby), Date.add(date, @days_nearby)}

      case ranges do
        [{earliest, latest} | others] ->
          if Date.after?(first, latest),
            do: [{first, last} | ranges],
            else: [{earliest, last} | others]

        [] ->
          [{first, last}]
      end
    end)
    |> Enum.reduce(false, fn {first, last}, near ->
      Ash.Expr.expr(^near or (^Ash.Expr.ref(field) >= ^first and ^Ash.Expr.ref(field) <= ^last))
    end)
  end

  # With those that have no date, since they may be of any.
  defp read_invoices(near, scope) do
    query =
      Ash.Query.filter(
        CostInvoice,
        is_nil(issue_date) or ^near
      )

    Invoicing.list_cost_invoices!(%{},
      query: query,
      load: [:effective_payment_method | @paid_loads],
      scope: scope
    )
  end

  # Also those the pass left out, as without an exchange rate: any of them may be a rival.
  defp read_transactions(near, scope) do
    query = Ash.Query.filter(Transaction, ^near)
    Finances.list_transactions!(%{}, query: query, load: [:amount], scope: scope)
  end

  # The linked invoices of the sellers of these, also under other names that begin with the same telling
  # word, the latest first, each with the transactions a person linked it to. The oldest links have no
  # event, and automatic matching was not there yet.
  defp linked_by_people(invoices, scope) do
    names = invoices |> Enum.flat_map(&seller_names/1) |> Enum.uniq()
    nips = invoices |> Enum.map(& &1.seller_nip) |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq()
    words = names |> Enum.map(&first_telling_word/1) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    # The query writes Polish letters as `words/1` does. Without a word it gets NULL, which matches
    # nothing.
    word = if words != [], do: "(^|[^a-z])(#{Enum.join(words, "|")})([^a-z]|$)"

    query =
      Ash.Query.filter(
        CostInvoice,
        issue_date >= ^Date.add(LocalDate.today(), -@habit_days) and exists(transactions, true) and
          (seller in ^names or seller_display_name in ^names or seller_nip in ^nips or
             fragment(
               "lower(translate(concat_ws(' ', ?, ?), 'ąćęłńóśźżĄĆĘŁŃÓŚŹŻ', 'acelnoszzACELNOSZZ')) ~ ?::text",
               seller,
               seller_display_name,
               ^word
             ))
      )

    linked =
      Invoicing.list_cost_invoices!(%{},
        query: query,
        load: [:transactions | @paid_loads],
        scope: scope
      )

    events =
      %{
        record_ids: Enum.map(linked, & &1.id),
        resource: CostInvoice,
        actions: [:connect_transactions]
      }
      |> Events.list_events!(scope: scope)
      |> Enum.group_by(& &1.record_id)

    linked
    |> Enum.map(fn invoice ->
      by_person = &linked_by_person?(Map.get(events, invoice.id, []), &1.id)
      %{invoice | transactions: Enum.filter(invoice.transactions, by_person)}
    end)
    |> Enum.reject(&(&1.transactions == []))
    |> Enum.sort_by(& &1.issue_date, {:desc, Date})
  end

  # The events come the latest first.
  defp linked_by_person?(events, transaction_id) do
    case Enum.find(events, &(transaction_id in List.wrap(&1.data["transaction_ids"]))) do
      nil -> true
      event -> event.metadata["source"] in [nil, "manual"]
    end
  end

  @doc """
  Judges a pair the score leaves for a person: `:certain` when nothing else fits either of the two.
  Both are judged as `load/3` read them. Otherwise the reason is `:score` when the pair is not of the
  kinds this rule knows, was booked before the rule started or was not among the records read,
  `:paid_otherwise` when the invoice says it was paid in part or not from the bank account,
  `:same_amount_nearby` when the seller has another invoice or payment that fits, `:other_habit` when
  a person links the seller's invoices to payments of another time, and `:just_arrived` when a rival
  may still come.
  """
  @spec judge(t(), CostInvoice.t(), Transaction.t()) :: Certainty.judgement()
  def judge(%__MODULE__{} = fitting, %CostInvoice{id: invoice_id}, %Transaction{id: transaction_id}) do
    invoice = Enum.find(fitting.invoices, &(&1.id == invoice_id))
    transaction = Enum.find(fitting.transactions, &(&1.id == transaction_id))

    if invoice != nil and transaction != nil and likely?(invoice, transaction),
      do: judge_likely(fitting, invoice, transaction),
      else: {:uncertain, :score}
  end

  defp judge_likely(fitting, invoice, transaction) do
    cond do
      paid_otherwise?(invoice) -> {:uncertain, :paid_otherwise}
      not in_time?(invoice, transaction) -> {:uncertain, :score}
      same_amount_nearby?(fitting, invoice, transaction) -> {:uncertain, :same_amount_nearby}
      other_habit?(fitting, invoice) -> {:uncertain, :other_habit}
      just_arrived?(invoice) or just_arrived?(transaction) -> {:uncertain, :just_arrived}
      true -> :certain
    end
  end

  defp likely?(invoice, transaction) do
    pays_amount?(invoice, transaction) and names_seller?(invoice, transaction) and
      not other_purpose?(transaction.remittance_information_unstructured)
  end

  defp other_purpose?(title), do: (title || "") =~ @other_purpose

  # A part paid before the issue, or by the transfers linked already, was another payment, and the rest
  # is less than this one.
  defp paid_otherwise?(invoice) do
    invoice.effective_payment_method not in @bank_payment_methods or
      paid_before_issue(invoice) == :part or invoice.unpaid_rest != nil
  end

  defp in_time?(%{issue_date: nil}, _transaction), do: false

  defp in_time?(invoice, transaction) do
    days = if paid_before_issue(invoice) == :whole, do: @days_when_paid, else: @days_to_pay
    Date.diff(transaction.booking_date, invoice.issue_date) in days
  end

  # Corrections count as in `effective_amount`, when they are in the invoice's currency. More than the
  # invoice is for was paid by a payment of another amount.
  defp paid_before_issue(invoice) do
    paid =
      for %{paid_before_issue: %Decimal{} = paid, amount: amount} <- [
            invoice | invoice.correction_invoices
          ],
          amount.currency == invoice.amount.currency,
          reduce: Decimal.new(0),
          do: (sum -> Decimal.add(sum, paid))

    owed = invoice.effective_amount |> Money.to_decimal() |> Decimal.abs()

    cond do
      Decimal.eq?(paid, 0) -> :nothing
      Decimal.eq?(paid, owed) -> :whole
      true -> :part
    end
  end

  defp just_arrived?(%{inserted_at: at}), do: DateTime.diff(LocalDate.now(), at, :hour) < @hours_to_settle

  # Each name by its own latest links: those of another seller whose name begins with the same word do
  # not hide this one's.
  defp other_habit?(fitting, invoice) do
    fitting.linked
    |> Enum.filter(&same_seller?(&1, invoice))
    |> Enum.group_by(&seller_names/1)
    |> Enum.flat_map(fn {_names, linked} -> Enum.take(linked, @habit_links) end)
    |> Enum.any?(fn linked -> not Enum.all?(linked.transactions, &in_time?(linked, &1)) end)
  end

  defp same_seller?(invoice, other) do
    (invoice.seller_nip not in [nil, ""] and invoice.seller_nip == other.seller_nip) or
      Enum.any?(seller_names(invoice), fn name ->
        word = first_telling_word(name)

        Enum.any?(
          seller_names(other),
          &(&1 == name or (word != nil and first_telling_word(&1) == word))
        )
      end)
  end

  defp same_amount_nearby?(fitting, invoice, transaction) do
    Enum.any?(
      fitting.transactions,
      &(&1.id != transaction.id and nearby?(&1.booking_date, transaction.booking_date) and
          could_pay?(invoice, &1))
    ) or
      Enum.any?(
        fitting.invoices,
        &(&1.id != invoice.id and nearby?(&1.issue_date, invoice.issue_date) and
            could_pay?(&1, transaction))
      )
  end

  # An invoice without a date may be of any.
  defp nearby?(nil, _other), do: true
  defp nearby?(_date, nil), do: true
  defp nearby?(date, other), do: abs(Date.diff(date, other)) <= @days_nearby

  defp could_pay?(invoice, transaction),
    do: could_be_amount?(invoice, transaction) and maybe_names_seller?(invoice, transaction)

  # A fee may come on top of the amount the title names. In another currency about the same amount
  # will do, as the bank may not name the one charged.
  defp could_be_amount?(invoice, transaction) do
    equal_amounts?(invoice, transaction) or
      (Money.negative?(transaction.amount) and
         (amount_in_title(invoice, transaction) != nil or
            (not same_currency?(invoice, transaction) and could_convert?(invoice, transaction))))
  end

  # Without a rate nobody knows that it could not.
  defp could_convert?(invoice, transaction) do
    owed = in_pln(invoice.effective_amount, transaction.booking_date)
    paid = in_pln(transaction.amount, transaction.booking_date)

    owed == nil or paid == nil or within?(paid, owed, @rival_band)
  end

  defp pays_amount?(invoice, transaction) do
    if same_currency?(invoice, transaction),
      do: equal_amounts?(invoice, transaction),
      else: Money.negative?(transaction.amount) and charged?(invoice, transaction)
  end

  # The amount debited has to agree with the one in the title, by the rate there or by that day's.
  defp charged?(invoice, transaction) do
    owed = Money.abs(invoice.effective_amount)

    case amount_in_title(invoice, transaction) do
      nil -> false
      [_all, rate] -> debited_at?(rate, owed, transaction) or debited_that_day?(owed, transaction)
      [_all] -> debited_that_day?(owed, transaction)
    end
  end

  # The title of a card payment names the amount charged when it is not in the account's currency,
  # often with the rate, which is matched too ("Card 1234 87,50USD 4,2546").
  defp amount_in_title(invoice, transaction) do
    owed = Money.abs(invoice.effective_amount)
    currency = currency(owed)

    [whole, cents] =
      owed
      |> Money.to_decimal()
      |> Decimal.round(2)
      |> Decimal.to_string(:normal)
      |> String.split(".")

    whole = String.replace(whole, ~r/(?<=\d)(?=(?:\d{3})+$)/, fn _ -> "[\\s.,]?" end)
    amount = "(?<![\\d.,])#{whole}[.,]#{cents}"

    written =
      ~r/#{amount}\s?#{currency}(?!\p{L})(?:\s+(\d+[.,]\d{4})(?!\d))?|(?<!\p{L})#{currency}\s?#{amount}(?!\d)/u

    Regex.run(written, transaction.remittance_information_unstructured || "")
  end

  defp debited_at?(rate, owed, transaction) do
    rate = rate |> String.replace(",", ".") |> Decimal.new()
    debited = transaction.amount |> Money.to_decimal() |> Decimal.abs()
    within?(debited, owed |> Money.to_decimal() |> Decimal.mult(rate), @printed_rate_band)
  end

  defp debited_that_day?(owed, transaction) do
    owed = in_pln(owed, transaction.booking_date)
    debited = in_pln(transaction.amount, transaction.booking_date)
    owed != nil and debited != nil and within?(debited, owed, @day_rate_band)
  end

  defp within?(amount, base, {lowest, highest}) do
    Decimal.gte?(amount, Decimal.mult(base, lowest)) and
      Decimal.lte?(amount, Decimal.mult(base, highest))
  end

  # The amount without its sign, or nil when nobody has a rate of that day for the currency.
  defp in_pln(money, date) do
    Windowing.pln_amount(money, date)
  rescue
    Money.ExchangeRateError -> nil
  end

  defp same_currency?(invoice, transaction),
    do: Money.to_currency_code(invoice.effective_amount) == Money.to_currency_code(transaction.amount)

  defp currency(money), do: money |> Money.to_currency_code() |> Atom.to_string()

  defp equal_amounts?(invoice, transaction), do: Money.equal?(invoice.effective_amount, transaction.amount)

  # The names of the creditor and of the seller begin with the same word, leaving out those that many
  # names have. The word elsewhere in the name may be another company's, and similar names are not
  # enough: those of two shops or two people may be more alike than two spellings of one. Behind
  # whoever passes a payment on the seller may follow ("PAYPAL *ACME"), or be in the title.
  defp names_seller?(invoice, transaction) do
    creditor = transaction.creditor_name |> words() |> Enum.join(" ")
    payee = creditor |> String.replace(@gateways, " ") |> String.split()
    # A bank may write "N/A" for no name.
    passed_on? = creditor in ["", "n a"] or creditor =~ @gateways

    Enum.any?(seller_names(invoice), fn name ->
      seller = words(name)

      begins_with_seller?(payee, seller) or
        (passed_on? and
           title_names_seller?(words(transaction.remittance_information_unstructured), seller))
    end)
  end

  # A short word tells the seller only when the whole name is there.
  defp begins_with_seller?(payee, seller) do
    word = seller |> telling_words() |> List.first()

    word != nil and word not in @given_names and word == payee |> telling_words() |> List.first() and
      (String.length(word) >= @min_word_length or
         (length(seller) > 1 and List.starts_with?(payee, seller)))
  end

  defp title_names_seller?(title, seller) do
    case seller |> telling_words() |> Enum.take(2) do
      [] ->
        false

      [word] ->
        String.length(word) >= @min_title_word_length and word not in @given_names and
          word in title

      [first, second] ->
        String.length(first) >= @min_word_length and first not in @given_names and first in title and
          second in title
    end
  end

  defp first_telling_word(name), do: name |> words() |> telling_words() |> List.first()

  defp telling_words(words), do: Enum.reject(words, &(&1 in @common_words))

  # A rival is anything that may be of the same seller.
  defp maybe_names_seller?(invoice, transaction) do
    written =
      words(transaction.creditor_name) ++ words(transaction.remittance_information_unstructured)

    names_seller?(invoice, transaction) or
      ParametrizedResult.transaction_side_similarity(invoice, transaction) >= @maybe_same_name or
      Enum.any?(seller_names(invoice), fn name ->
        first = name |> words() |> List.first("")

        String.length(first) >= @min_rival_word_length and
          Enum.any?(written, &String.starts_with?(&1, first))
      end)
  end

  defp seller_names(invoice), do: Enum.reject([invoice.seller_display_name, invoice.seller], &(&1 in [nil, ""]))

  defp words(nil), do: []

  defp words(text) do
    text
    |> AnyAscii.transliterate()
    |> IO.iodata_to_binary()
    |> String.downcase()
    |> String.split(~r/[^a-z]+/, trim: true)
  end
end
