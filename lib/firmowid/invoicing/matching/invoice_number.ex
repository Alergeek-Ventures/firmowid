defmodule Firmowid.Invoicing.Matching.InvoiceNumber do
  @moduledoc """
  Finds invoice numbers in transfer titles, the way people and banks write them.

  Letter case, separators and leading zeros do not matter ("fv-012-2026" names "FV 12/2026"), a
  common word for an invoice may be missing or differ ("Faktura nr 12/2026"), and a bank may have
  broken the number with a space. A number so short that it reads as a quantity or a month counts
  only after a word for an invoice, and never inside a longer one, such as the "12" of a date.
  """

  alias Firmowid.Invoicing.Services.CollectivePayment

  # The words an invoice's number follows or starts with. A series of the seller's own, such as
  # "KOR" of corrections, is a part of the number and is not listed.
  @invoice_words ~w(F FA FAK FAKT FAKTURA FAKTURĘ FAKTURE FAKTURY FS FV FVAT FVS INV INVOICE RACH RACHUNEK)
  @filler_words ~w(NO NR NUMER VAT)
  @generic_words @invoice_words ++ @filler_words

  # A number after one of these is of another document, even when an invoice has the same.
  @other_documents ~w(FORMA KOREKTA KOREKTY OFERTA OFERTY PROFORMA UMOWA UMOWY ZAMÓWIENIA ZAMÓWIENIE ZAMOWIENIA ZAMOWIENIE ZLECENIA ZLECENIE)

  # Its parts are as short as one digit, which would pass for another number. A bank may break it or
  # drop its hyphens, and numbers of KSeF 1.0 have one more in the technical part. Without hyphens
  # it has no spaces, so that a bank account in groups of digits is not taken for one, but a word
  # may be glued to it.
  @ksef_number ~r/(?:\d\s*){10}-\s*(?:\d\s*){8}-\s*(?:[0-9A-F]\s*){6}-?\s*(?:[0-9A-F]\s*){6}-\s*[0-9A-F]\s*[0-9A-F]|(?<!\d)\d{10}20\d{6}[0-9A-F]{14}(?!\d)/i

  # Digits written the way amounts are, with thousands apart as in `ParametrizedResult`, and no part of
  # a longer number, a date or a number with a series. Whether they are an amount, their value tells.
  @amount_start "(?<![\\d\\/\\p{L}])(?<!\\d[.,_\\\\-])(?<!\\p{L}[-._\\\\])"
  @amount_whole "\\d{1,3}(?:[\\s.,]?\\d{3})*"
  @amount_digits "#{@amount_whole}(?:[.,]\\d{1,2}|,-)?"
  @amount_digits_or_dash "#{@amount_whole}(?:[.,]\\d{1,2}|[.,]-)?"
  @amount_end "(?![.,\\/-]?\\d)(?![-.\\/_]?\\p{L})(?!\\s?%)"

  # How a title writes each currency. Words are read as one only in `named?/4`: in "FV 100 Euro Market" they
  # name a company. Those that several currencies share, such as "koron", are left out.
  @currency_codes Map.merge(
                    Map.new(~w(PLN EUR USD GBP CHF CZK SEK NOK DKK HUF UAH), &{&1, &1}),
                    %{"ZŁ" => "PLN", "ZL" => "PLN", "€" => "EUR", "$" => "USD", "£" => "GBP"}
                  )
  @currency_words for {code, words} <- %{
                        "PLN" =>
                          ~w(ZŁOTY ZŁOTE ZŁOTYCH ZŁOTEGO ZŁOTÓWKA ZŁOTÓWKĘ ZŁOTÓWKI ZŁOTÓWEK ZLOTY ZLOTE ZLOTYCH ZLOTEGO ZLOTOWKA ZLOTOWKE ZLOTOWKI ZLOTOWEK),
                        "EUR" => ~w(EURO EUROS),
                        "USD" => ~w(DOLAR DOLARA DOLARY DOLARÓW DOLAROW DOLLAR DOLLARS),
                        "GBP" => ~w(FUNT FUNTA FUNTY FUNTÓW FUNTOW POUND POUNDS),
                        "CHF" => ~w(FRANK FRANKA FRANKI FRANKÓW FRANKOW FRANC FRANCS)
                      },
                      word <- words,
                      into: %{},
                      do: {word, code}
  @currencies Map.merge(@currency_codes, @currency_words)
  @currency_code @currency_codes |> Map.keys() |> Enum.map_join("|", &Regex.escape/1)
  @currency @currencies |> Map.keys() |> Enum.map_join("|", &Regex.escape/1)

  @before_currency_code ~r/#{@amount_start}(#{@amount_digits})(?=\s?(#{@currency_code})(?!\p{L}))/iu
  @before_currency ~r/#{@amount_start}(#{@amount_digits_or_dash})(?=\s*(#{@currency})(?!\p{L}))/iu
  @after_currency ~r/(?<!\p{L})(#{@currency})\s*\K(#{@amount_digits_or_dash})#{@amount_end}/iu
  @bare ~r/#{@amount_start}#{@amount_digits}#{@amount_end}/u
  @bare_or_dash ~r/#{@amount_start}#{@amount_digits_or_dash}#{@amount_end}/u
  @grosze ~r/(?:,\d\d|[.,]-)$/

  # A lone group of digits shorter than this may be a year, an amount or a quantity.
  @min_lone_digits 5
  # A number without a word for an invoice needs as many digits altogether.
  @min_digits 4
  # The fields of a split payment's title: "/VAT/23,00/IDC/1234567890/INV/FV 1/2026/TXT/services".
  @transfer_fields ~w(IDC TXT)
  # What joins the numbers of a list.
  @list_words ~w(I ORAZ AND)
  # Words as short as a series that may follow a number, which nothing ends with.
  @joining_words @list_words ++
                   ~w(Z ZE ZA W WE U O OD DO NA PO POD NAD PRZY DLA WG WRAZ BY FOR FROM IN OF ON TO WITH
                      PLN ZŁ ZL EUR USD GBP CHF CZK SEK NOK DKK HUF UAH)
  # The key of a token that stands for the invoice's own number, which no text has.
  @own "#"

  # Letters that end a number name its series ("FV 1/2026/A"); longer ones are the next word.
  @max_series_letters 4

  # A word or a group of digits. The gap is what separates it from the token before; without a
  # space in it the two are glued. The key is what the text is compared by.
  @typep token :: %{
           text: String.t(),
           key: String.t(),
           digits?: boolean(),
           gap: String.t(),
           glued?: boolean()
         }

  @typedoc """
  What tells an amount in the title from a number: the amount of the transfer, the one left to pay on
  the invoice and the invoice's whole amount.
  """
  @type amounts :: [transferred: Money.t() | nil, due: Money.t() | nil, total: Money.t() | nil]

  @doc """
  Whether the title names the invoice by its number or by its KSeF number.

  An amount is not its number, as in `another_named?/4`: "Payment for invoice, 100 PLN" does not name
  the invoice "FV 100", but "FV 100, 100 PLN" does. Here an amount needs no currency when it is written
  with its grosze ("Faktura 100,00"), and `:total` counts too: in doubt the title names no invoice.
  """
  @spec named?(String.t() | nil, String.t() | nil, String.t() | nil, amounts()) :: boolean()
  def named?(title, number, ksef_number, amounts \\ [])

  def named?(nil, _number, _ksef_number, _amounts), do: false

  def named?(title, number, ksef_number, amounts) do
    digits_of?(title, number, ksef_number) and
      (ksef_named?(title, ksef_number) or number_named?(title, number, amounts))
  end

  # Reading a title is slow, a pass asks about each open invoice and each transfer of many months, and
  # nearly no title names the invoice. One that does has the digits of the number's longest group, also
  # when a bank broke it with a space, or those of the KSeF number. Any KSeF number is left out before the
  # title is read (`title_tokens/1`), so it may stand between the parts of a broken group.
  defp digits_of?(title, number, ksef_number) do
    digits = digits(title)

    longest =
      ~r/[0-9]+/
      |> Regex.scan(number || "")
      |> Enum.map(fn [group] -> digits_key(group) end)
      |> Enum.max_by(&String.length/1, fn -> nil end)

    (longest != nil and String.contains?(digits, longest)) or
      (ksef_number not in [nil, ""] and String.contains?(digits, digits(ksef_number))) or
      title =~ @ksef_number
  end

  defp digits(text), do: for(<<byte <- text>>, byte in ?0..?9, into: "", do: <<byte>>)

  @doc """
  The same as `named?/4`, for a title that alone tells what the payment is for. A number that reads as
  a month, a day or a date ("03/2027", "12/03", "7/03/2027") then counts only after a word for an
  invoice: "Subscription 03/2027" is of any payer.
  """
  @spec named_for_sure?(String.t() | nil, String.t() | nil, String.t() | nil, amounts()) ::
          boolean()
  def named_for_sure?(nil, _number, _ksef_number, _amounts), do: false

  def named_for_sure?(title, number, ksef_number, amounts) do
    own = tokens(number || "")
    essential = Enum.drop_while(own, &(&1.key in @generic_words))

    ksef_named?(title, ksef_number) or
      if month?(essential) or day_of_month?(essential) or full_date?(essential),
        do:
          title
          |> without_amounts(series_before(own), amounts, :any_sign)
          |> title_tokens()
          |> any_position?(fn before, rest ->
            after_invoice_word?(before) and find(before, rest, essential) != :error
          end),
        else: number_named?(title, number, amounts)
  end

  @doc """
  Whether the title names an invoice that is not this one: a KSeF number of another, or a number
  written like this invoice's that differs from it. False when the title names this one as well.

  An amount is not such a number: in "Payment for invoice, 100 PLN" it is the one `:transferred` or
  the one `:due` on this invoice, in whose currency a card payment names it. In doubt it stays a
  number, because a wrong link is worse than none: when it equals neither in the currency written,
  when neither is known, without a currency in "FV 100", and before a word that may be a name, as in
  "FV 100 Euro Market".
  """
  @spec another_named?(String.t() | nil, String.t() | nil, String.t() | nil, amounts()) ::
          boolean()
  def another_named?(title, number, ksef_number, amounts \\ [])

  def another_named?(nil, _number, _ksef_number, _amounts), do: false

  def another_named?(title, number, ksef_number, amounts) do
    not named?(title, number, ksef_number, amounts) and
      (title =~ @ksef_number or another_number_named?(title, number, amounts))
  end

  @doc """
  Whether the title has a number, beside this invoice's own, that may be of another one. Asked with
  more doubt than `another_named?/4`, also of a title that names this invoice as well: any other
  number after a word for an invoice counts, even a month or a date or with a series between them, the
  next numbers of such a list, this number in another series or with a suffix, and one written with the
  same separators as this one.
  """
  @spec another_beside?(String.t() | nil, String.t() | nil, String.t() | nil,
          transferred: Money.t() | nil,
          due: Money.t() | nil
        ) :: boolean()
  def another_beside?(nil, _number, _ksef_number, _amounts), do: false

  def another_beside?(title, number, ksef_number, amounts) do
    another_ksef_number?(title, ksef_number) or
      another_number_beside?(title, number || "", amounts)
  end

  @doc """
  The title without the invoice's number, so that `another_beside?/4` can be asked about a payment for
  several invoices. A number written in a way that is not read as this one's stays.
  """
  @spec without_number(String.t() | nil, String.t() | nil, String.t() | nil) :: String.t()
  def without_number(title, number, ksef_number) do
    number = tokens(number || "")
    prefix = series_before(number)
    own_ksef_number = letters_and_digits(ksef_number || "")

    @ksef_number
    |> Regex.replace(
      title || "",
      &if(letters_and_digits(&1) == own_ksef_number, do: " ", else: &1)
    )
    |> tokens()
    |> without_own([], Enum.drop_while(number, &(not &1.digits?)), prefix)
    |> without_series(Enum.reverse(prefix))
    |> Enum.map_join(&if(&1.key == @own, do: &1.gap, else: &1.gap <> &1.text))
  end

  # Leaves out the series before each own number, or it would pass for one that ends the number before.
  defp without_series([], _series), do: []

  defp without_series([token | next] = rest, series) do
    {words, others} = Enum.split(rest, length(series))

    if series != [] and Enum.map(words, & &1.key) == series and match?([%{key: @own} | _], others),
      do: without_series(others, series),
      else: [token | without_series(next, series)]
  end

  defp another_ksef_number?(title, ksef_number) do
    own = letters_and_digits(ksef_number || "")

    Enum.any?([title, CollectivePayment.unbroken(title)], fn title ->
      @ksef_number
      |> Regex.scan(title)
      |> Enum.any?(fn [written | _] -> letters_and_digits(written) != own end)
    end)
  end

  defp another_number_beside?(title, number, amounts) do
    number = tokens(number)
    own = Enum.drop_while(number, &(not &1.digits?))
    prefix = series_before(number)
    title = title |> without_amounts(prefix, amounts, :sure_signs) |> title_tokens()

    suffixed?(title, own) or after_another_series?(title, own, prefix) or
      title
      |> without_own([], own, prefix)
      |> any_position?(fn
        before, [%{digits?: true} = first | _] = rest ->
          starts? = not (first.glued? and match?([%{digits?: true} | _], before))

          (starts? and written_number(rest) != [] and
             (listed?(before, rest, prefix) or in_another_series?(before, rest, own) or
                same_length?(rest, own))) or alike?(rest, own)

        _before, _rest ->
          false
      end)
  end

  # "7/03/2027-B" and "7/03/2027 B" are not "7/03/2027".
  defp suffixed?(_title, []), do: false

  defp suffixed?(title, own) do
    any_position?(title, fn _before, rest ->
      case take(rest, own, []) do
        {:ok, _found, [%{text: text} | _] = next} when text != "" ->
          glued_suffix?(next) or spaced_series?(next)

        _no_suffix ->
          false
      end
    end)
  end

  # Whatever follows but the next field of the title.
  defp glued_suffix?([%{gap: gap, key: key} | _]), do: gap in ["-", "/", ".", "_", "\\"] and key not in @transfer_fields

  # "FV XYZ 7/03/2027" is not "FV ABC 7/03/2027". An invoice without a series has none to compare.
  defp after_another_series?(_title, _own, []), do: false
  defp after_another_series?(_title, [], _prefix), do: false

  defp after_another_series?(title, own, prefix) do
    any_position?(title, fn before, rest ->
      # "FV XYZ nr 7/03/2027".
      before = Enum.drop_while(before, &(&1.key in @filler_words))

      take(rest, own, []) != :error and another_series?(before, prefix)
    end)
  end

  defp another_series?([%{digits?: false} = word | _] = before, prefix) do
    not List.starts_with?(Enum.map(before, & &1.key), prefix) and
      word.key not in (@generic_words ++ @joining_words ++ @transfer_fields) and
      (series?(word) or after_series?(before))
  end

  defp another_series?(_before, _prefix), do: false

  # After a space only a short word, and none that joins the number with what follows.
  defp spaced_series?([%{gap: gap} = token | next]) do
    String.trim(gap) in ["", "-", "/"] and series?(token) and
      not (token.key in @joining_words and next != [])
  end

  # A word stands for each time the title names this invoice.
  defp without_own([], before, _own, _prefix), do: Enum.reverse(before)

  defp without_own([token | next] = rest, before, own, prefix) do
    with [_ | _] <- own,
         {:ok, found} <- find(before, rest, own),
         true <- introduced?(before, prefix) or not of_other_document?(before, token) do
      rest
      |> Enum.drop(length(found))
      |> without_own([%{token | key: @own, digits?: false} | before], own, prefix)
    else
      _another -> without_own(next, [token | before], own, prefix)
    end
  end

  # Whether the number comes after a word for an invoice, with a series between them or in a list
  # that starts there: "FS/ABC/123", "FV ABC 99/2026", "FV 7/2026 and 8/2026".
  defp listed?(before, rest, prefix) do
    before = Enum.drop_while(before, &(&1.digits? or &1.key in @list_words))

    introduced?(before, prefix) or match?([%{key: @own} | _], before) or
      (match?([%{glued?: true} | _], before) and after_invoice_word?(tl(before))) or
      (after_series?(before) and not lone_year?(rest))
  end

  # A word of any length and short ones before it.
  defp after_series?([]), do: false

  defp after_series?([_word | before]),
    do: before |> Enum.drop_while(&(&1.key != @own and series?(&1))) |> after_invoice_word?()

  # "Invoice for March 2027".
  defp lone_year?([%{text: text} | _] = rest), do: length(written_number(rest)) == 1 and year?(text)

  # The digits are this invoice's, but the letters before or after them are not.
  defp in_another_series?(before, rest, own) do
    own != [] and groups(written_number(rest)) == groups(own) and
      (of_other_document?(before, hd(rest)) or
         series(written_number(rest)) not in [[], series(own)])
  end

  # Numbers of one group, such as "123456".
  defp same_length?([first | _] = rest, [own]) do
    length(written_number(rest)) == 1 and String.length(first.text) >= @min_lone_digits and
      String.length(first.text) == String.length(own.text)
  end

  defp same_length?(_rest, _own), do: false

  # From here on the title has as many groups with the same separators, but other ones. A longer
  # group may be the customer's number.
  defp alike?(rest, own) do
    own = own |> Enum.reverse() |> Enum.drop_while(&(not &1.digits?)) |> Enum.reverse()
    written = Enum.take(rest, length(own))

    length(own) > 1 and Enum.map(written, & &1.digits?) == Enum.map(own, & &1.digits?) and
      gaps(written) == gaps(own) and Enum.map(written, & &1.key) != Enum.map(own, & &1.key) and
      longest(groups(written)) <= longest(groups(own)) + 1
  end

  # From 2027 a transfer between active VAT payers names the invoice by its KSeF number, often
  # without the seller's own one.
  defp ksef_named?(title, ksef_number) do
    number = letters_and_digits(ksef_number || "")
    number != "" and String.contains?(letters_and_digits(title), number)
  end

  defp letters_and_digits(text), do: text |> String.upcase() |> String.replace(~r/[^A-Z0-9]/, "")

  defp number_named?(title, number, amounts) do
    number = tokens(number || "")
    essential = Enum.drop_while(number, &(&1.key in @generic_words))

    Enum.any?(essential, & &1.digits?) and
      title
      |> without_amounts(series_before(number), amounts, :any_sign)
      |> title_tokens()
      |> any_position?(fn before, rest ->
        (not hd(number).digits? and match?({:ok, _found}, find(before, rest, number))) or
          essential_named?(before, find(before, rest, essential), essential, essential != number)
      end)
  end

  defp essential_named?(_before, :error, _essential, _shortened?), do: false

  defp essential_named?(before, {:ok, found}, essential, shortened?) do
    after_invoice_word?(before) or
      (not of_other_document?(before, hd(found)) and stands_alone?(found, essential, shortened?))
  end

  # Whether a number without a word for an invoice before it can only be the invoice's.
  defp stands_alone?(found, essential, shortened?) do
    case {Enum.map(found, & &1.text), essential} do
      # Two groups that a space separates are rather an amount.
      {[_first, _second], [_group]} ->
        false

      {[digits], _essential} ->
        String.length(digits) >= @min_lone_digits

      _more when shortened? ->
        digits_count(found) >= @min_digits and not month?(essential) and
          not date?(found, essential)

      _more ->
        not date?(found, essential) and not (month?(essential) and gaps(found) != gaps(essential))
    end
  end

  defp digits_count(tokens), do: tokens |> groups() |> Enum.map(&String.length/1) |> Enum.sum()

  # "12.12.2026" is a date, though the number "12/12/2026" has the same digits.
  defp date?(written, number), do: date?(groups(written)) and gaps(written) != gaps(number)

  # "KOR/77/2026" and "umowa nr 77/2026" are not the invoice "FV 77/2026".
  defp of_other_document?(before, first) do
    glued_to_letters? = first.digits? and first.glued? and match?([%{digits?: false} | _], before)

    glued_to_letters? or
      match?(
        [%{key: key} | _] when key in @other_documents,
        Enum.drop_while(before, &(&1.key in @filler_words))
      )
  end

  # The number's tokens at the start of the title's rest, unless they are a part of a longer number:
  # "1/2026" is not in "11/1/2026", nor "FV 1/2026" in "FV 1/2026/A".
  defp find(before, rest, number) do
    with {:ok, [first | _] = found, next} <- take(rest, number, []),
         false <- first.digits? and first.glued? and match?([%{digits?: true} | _], before),
         false <- List.last(found).digits? and continued?(next) do
      {:ok, found}
    else
      _not_found -> :error
    end
  end

  defp take(rest, [], found), do: {:ok, Enum.reverse(found), rest}

  defp take([%{key: key} = token | rest], [%{key: key} | number], found), do: take(rest, number, [token | found])

  # A bank broke the group of digits with a space.
  defp take([%{digits?: true} = first, %{digits?: true} = second | rest], [%{digits?: true} = group | number], found) do
    if String.trim(second.gap) == "" and digits_key(first.text <> second.text) == group.key,
      do: take(rest, number, [second, first | found]),
      else: :error
  end

  defp take(_rest, _number, _found), do: :error

  defp continued?([%{digits?: true, glued?: true} | _]), do: true
  defp continued?([%{gap: "/"} = token | _]), do: series?(token)
  defp continued?(next), do: percent?(next)

  # "23%" is a VAT rate.
  defp percent?([%{gap: gap} | _]), do: String.starts_with?(String.trim_leading(gap), "%")
  defp percent?([]), do: false

  defp series?(token),
    do:
      not token.digits? and String.length(token.key) in 1..@max_series_letters and
        token.key not in (@generic_words ++ @transfer_fields)

  defp another_number_named?(_title, nil, _amounts), do: false

  defp another_number_named?(title, number, amounts) do
    own = tokens(number)
    own_number = Enum.drop_while(own, &(not &1.digits?))
    prefix = series_before(own)

    own_number != [] and
      any_position?(title |> without_amounts(prefix, amounts, :sure_signs) |> title_tokens(), fn
        before, [%{digits?: true} | _] = rest ->
          written = written_number(rest)

          differs?(written, own_number) and
            (introduced?(before, prefix) or
               (not of_other_document?(before, hd(rest)) and written_alike?(written, own_number)))

        _before, _rest ->
          false
      end)
  end

  # The seller's own series that an invoice's number starts with, the nearest word to its digits first.
  defp series_before(number) do
    number
    |> Enum.take_while(&(not &1.digits?))
    |> Enum.map(& &1.key)
    |> Enum.drop_while(&(&1 in @generic_words))
    |> Enum.reverse()
  end

  # Whether a word for an invoice, or the seller's own series, stands before a number.
  defp introduced?(before, prefix) do
    after_invoice_word?(before) or
      (prefix != [] and List.starts_with?(Enum.map(before, & &1.key), prefix))
  end

  # A word stands for each amount, so that what follows it is not taken for the number after a word
  # for an invoice.
  #
  # Both callers read in doubt what keeps a pair from being linked. `:any_sign` is for the invoice's own
  # number, which is safer not found: a currency may be a word or stand before the amount, the invoice's
  # whole amount counts, and one written with its grosze needs no currency. `:sure_signs` is for another
  # invoice's number, which is safer found: only a currency's code or sign right after the amount tells.
  defp without_amounts(title, prefix, amounts, :any_sign) do
    transferred = List.wrap(amounts[:transferred])
    known = transferred ++ List.wrap(amounts[:due]) ++ List.wrap(amounts[:total])

    title = without_amounts_before(title, @before_currency, known)

    title =
      Regex.replace(@after_currency, title, fn _match, currency, digits ->
        # The seller's own series may read as a currency.
        if String.upcase(currency) not in prefix and amount?(digits, in_currency(known, currency)),
          do: "KWOTA",
          else: digits
      end)

    without_bare_amounts(title, @bare_or_dash, fn digits, before ->
      if digits =~ @grosze,
        do: amount?(digits, known),
        else: amount?(digits, transferred) and not introduced?(before, prefix)
    end)
  end

  defp without_amounts(title, prefix, amounts, :sure_signs) do
    transferred = List.wrap(amounts[:transferred])

    title
    |> without_amounts_before(@before_currency_code, transferred ++ List.wrap(amounts[:due]))
    |> without_bare_amounts(@bare, fn digits, before ->
      amount?(digits, transferred) and not introduced?(before, prefix)
    end)
  end

  defp without_amounts_before(title, currency, known) do
    Regex.replace(currency, title, fn _match, digits, currency ->
      if amount?(digits, in_currency(known, currency)), do: "KWOTA", else: digits
    end)
  end

  defp in_currency(amounts, written) do
    code = @currencies[String.upcase(written)]
    Enum.filter(amounts, &(&1 |> Money.to_currency_code() |> Atom.to_string() == code))
  end

  # Digits without a currency. `amount?` gets them with the tokens before them, the nearest first.
  defp without_bare_amounts(title, pattern, amount?) do
    pattern
    |> Regex.split(title, include_captures: true)
    |> Enum.chunk_every(2)
    |> Enum.reduce("", fn
      [text, digits], before ->
        before = before <> text

        if amount?.(digits, before |> tokens() |> Enum.reverse()),
          do: before <> "KWOTA",
          else: before <> digits

      [text], before ->
        before <> text
    end)
  end

  # "1 234,5" and "1.234,50" are 1234.50, "100", "100,-" and "100.-" are 100.00. A run of digits too
  # long for a `Decimal`, such as glued reference numbers, is no amount.
  defp amount?(written, amounts) do
    [whole | cents] = Regex.split(~r/[.,](?=(?:\d{1,2}|-)$)/, written)
    digits = &String.replace(&1, ~r/\D/, "")

    case Decimal.parse("#{digits.(whole)}.#{digits.(Enum.join(cents))}0") do
      {value, ""} ->
        Enum.any?(amounts, &(&1 |> Money.to_decimal() |> Decimal.abs() |> Decimal.equal?(value)))

      :error ->
        false
    end
  end

  # The number that starts here with the series that ends it.
  defp written_number([first | rest]) do
    {number, next} = Enum.split_while(rest, &(&1.glued? and (&1.digits? or series?(&1))))
    if percent?(next), do: [], else: [first | number]
  end

  defp differs?([], _own), do: false

  # Only a number the seller could have given an invoice tells something: a longer one may be the
  # customer's, and a month or a date may be what the invoice is for or when it was issued.
  defp differs?(written, own) do
    groups = groups(written)
    own_groups = groups(own)

    if groups == own_groups do
      series(written) not in [[], series(own)]
    else
      length(groups) <= length(own_groups) and
        longest(groups) <= longest(own_groups) + 1 and
        not (month?(written) and length(own_groups) > 2) and
        not date?(written, own) and
        groups not in Enum.chunk_every(own_groups, length(groups), 1, :discard)
    end
  end

  # Without a word for an invoice, only a number with the same separators and a common part, such
  # as the year, is another of the same seller.
  defp written_alike?(written, own) do
    groups = groups(written)

    length(groups) > 1 and gaps(written) == gaps(own) and not month?(written) and
      groups
      |> Enum.zip(groups(own))
      |> Enum.any?(fn {group, own_group} -> group == own_group end)
  end

  defp longest(groups), do: groups |> Enum.map(&String.length/1) |> Enum.max()

  defp series(tokens), do: for(token <- tokens, not token.digits?, do: token.key)

  defp groups(tokens), do: for(token <- tokens, token.digits?, do: token.key)

  defp gaps([_first | rest]), do: Enum.map(rest, & &1.gap)

  defp title_tokens(title), do: title |> String.replace(@ksef_number, " ") |> tokens()

  # What follows the last letter or digit is a token without a text.
  @spec tokens(String.t()) :: [token()]
  defp tokens(text) do
    ~r/([^\p{L}0-9]*)(\p{L}+|[0-9]+)|(%)/u
    |> Regex.scan(String.upcase(text), capture: :all_but_first)
    |> Enum.map(fn
      ["", "", percent] -> token("", percent)
      [gap, text] -> token(text, gap)
    end)
  end

  defp token(text, gap) do
    digits? = text =~ ~r/^[0-9]/

    %{
      text: text,
      key: if(digits?, do: digits_key(text), else: text),
      digits?: digits?,
      gap: gap,
      glued?: gap in ["", "/", "-", ".", "_", "\\"]
    }
  end

  defp digits_key(digits) do
    case String.trim_leading(digits, "0") do
      "" -> "0"
      trimmed -> trimmed
    end
  end

  # Calls the function with the tokens before each position, the nearest first, and those from it on.
  defp any_position?(tokens, fun), do: any_position?([], tokens, fun)

  defp any_position?(_before, [], _fun), do: false

  defp any_position?(before, [token | next] = rest, fun),
    do: fun.(before, rest) or any_position?([token | before], next, fun)

  defp after_invoice_word?(before),
    do: match?([%{key: key} | _] when key in @invoice_words, Enum.drop_while(before, &(&1.key in @filler_words)))

  # The tokens are a month alone, such as "12/2026".
  defp month?([%{key: first, digits?: true}, %{key: second, digits?: true}]),
    do: (month_number?(first) and year?(second)) or (year?(first) and month_number?(second))

  defp month?(_tokens), do: false

  # The tokens are a day of a month alone, in either order.
  defp day_of_month?([%{key: first, digits?: true}, %{key: second, digits?: true}]),
    do: (month_number?(first) and day?(second)) or (day?(first) and month_number?(second))

  defp day_of_month?(_tokens), do: false

  # The tokens are a whole date alone, with the month first too, its year also as two digits.
  defp full_date?([first, second, last]) do
    (day_of_month?([first, second]) and last.digits? and
       (year?(last.key) or String.length(last.text) == 2)) or
      (first.digits? and year?(first.key) and day_of_month?([second, last]))
  end

  defp full_date?(_tokens), do: false

  defp date?([first, month, last]),
    do: month_number?(month) and ((day?(first) and year?(last)) or (year?(first) and day?(last)))

  defp date?(_groups), do: false

  defp year?(group), do: group =~ ~r/^20\d\d$/
  defp month_number?(group), do: String.to_integer(group) in 1..12
  defp day?(group), do: String.to_integer(group) in 1..31
end
