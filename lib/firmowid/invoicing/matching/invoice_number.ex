defmodule Firmowid.Invoicing.Matching.InvoiceNumber do
  @moduledoc """
  Finds invoice numbers in transfer titles, the way people and banks write them.

  Letter case, separators and leading zeros do not matter ("fv-012-2026" names "FV 12/2026"), a
  common word for an invoice may be missing or differ ("Faktura nr 12/2026"), and a bank may have
  broken the number with a space. A number so short that it reads as a quantity or a month counts
  only after a word for an invoice, and never inside a longer one, such as the "12" of a date.
  """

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
  @amount_digits "\\d{1,3}(?:[\\s.,]?\\d{3})*(?:[.,]\\d{1,2}|,-)?"
  @before_currency ~r/#{@amount_start}#{@amount_digits}(?=\s?(PLN|ZŁ|ZL|EUR|€|USD|\$|GBP|£|CHF|CZK|SEK|NOK|DKK|HUF|UAH)(?!\p{L}))/iu
  @currency_signs %{"ZŁ" => "PLN", "ZL" => "PLN", "€" => "EUR", "$" => "USD", "£" => "GBP"}
  @without_currency ~r/#{@amount_start}#{@amount_digits}(?![.,\/-]?\d)(?![-.\/_]?\p{L})(?!\s?%)/u

  # A lone group of digits shorter than this may be a year, an amount or a quantity.
  @min_lone_digits 5
  # A number without a word for an invoice needs as many digits altogether.
  @min_digits 4
  # The fields of a split payment's title: "/VAT/23,00/IDC/1234567890/INV/FV 1/2026/TXT/services".
  @transfer_fields ~w(IDC TXT)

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

  @doc "Whether the title names the invoice by its number or by its KSeF number."
  @spec named?(String.t() | nil, String.t() | nil, String.t() | nil) :: boolean()
  def named?(nil, _number, _ksef_number), do: false

  def named?(title, number, ksef_number), do: ksef_named?(title, ksef_number) or number_named?(title, number)

  @doc """
  Whether the title names an invoice that is not this one: a KSeF number of another, or a number
  written like this invoice's that differs from it. False when the title names this one as well.

  An amount is not such a number: in "Payment for invoice, 100 PLN" it is the one `:transferred` or
  the one `:due` on this invoice, in whose currency a card payment names it. In doubt it stays a
  number, because a wrong link is worse than none: when it equals neither in the currency written,
  when neither is known, and without a currency in "FV 100".
  """
  @spec another_named?(String.t() | nil, String.t() | nil, String.t() | nil,
          transferred: Money.t() | nil,
          due: Money.t() | nil
        ) :: boolean()
  def another_named?(title, number, ksef_number, amounts \\ [])

  def another_named?(nil, _number, _ksef_number, _amounts), do: false

  def another_named?(title, number, ksef_number, amounts) do
    not named?(title, number, ksef_number) and
      (title =~ @ksef_number or another_number_named?(title, number, amounts))
  end

  # From 2027 a transfer between active VAT payers names the invoice by its KSeF number, often
  # without the seller's own one.
  defp ksef_named?(title, ksef_number) do
    number = letters_and_digits(ksef_number || "")
    number != "" and String.contains?(letters_and_digits(title), number)
  end

  defp letters_and_digits(text), do: text |> String.upcase() |> String.replace(~r/[^A-Z0-9]/, "")

  defp number_named?(title, number) do
    number = tokens(number || "")
    essential = Enum.drop_while(number, &(&1.key in @generic_words))

    Enum.any?(essential, & &1.digits?) and
      any_position?(title_tokens(title), fn before, rest ->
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
    {letters, own_number} = Enum.split_while(own, &(not &1.digits?))

    prefix =
      letters |> Enum.map(& &1.key) |> Enum.drop_while(&(&1 in @generic_words)) |> Enum.reverse()

    own_number != [] and
      any_position?(title |> without_amounts(prefix, amounts) |> title_tokens(), fn
        before, [%{digits?: true} | _] = rest ->
          written = written_number(rest)

          differs?(written, own_number) and
            (introduced?(before, prefix) or
               (not of_other_document?(before, hd(rest)) and written_alike?(written, own_number)))

        _before, _rest ->
          false
      end)
  end

  # Whether a word for an invoice, or the seller's own series, stands before a number.
  defp introduced?(before, prefix) do
    after_invoice_word?(before) or
      (prefix != [] and List.starts_with?(Enum.map(before, & &1.key), prefix))
  end

  # A word stands for each amount, so that what follows it is not taken for the number after a word
  # for an invoice.
  defp without_amounts(title, prefix, amounts) do
    transferred = List.wrap(amounts[:transferred])
    known = transferred ++ List.wrap(amounts[:due])

    @before_currency
    |> Regex.replace(title, fn digits, currency ->
      if amount?(digits, in_currency(known, currency)), do: "KWOTA", else: digits
    end)
    |> without_transferred(prefix, transferred)
  end

  defp in_currency(amounts, written) do
    written = String.upcase(written)
    code = Map.get(@currency_signs, written, written)

    Enum.filter(amounts, &(&1 |> Money.to_currency_code() |> Atom.to_string() == code))
  end

  # Without a currency only the amount of the transfer counts, and only where no number is expected.
  defp without_transferred(title, prefix, transferred) do
    @without_currency
    |> Regex.split(title, include_captures: true)
    |> Enum.chunk_every(2)
    |> Enum.reduce("", fn
      [text, digits], before ->
        before = before <> text

        if amount?(digits, transferred) and
             not introduced?(before |> tokens() |> Enum.reverse(), prefix),
           do: before <> "KWOTA",
           else: before <> digits

      [text], before ->
        before <> text
    end)
  end

  # "1 234,5" and "1.234,50" are 1234.50, "100" and "100,-" are 100.00.
  defp amount?(written, amounts) do
    [whole | cents] = Regex.split(~r/[.,](?=(?:\d{1,2}|-)$)/, written)
    digits = &String.replace(&1, ~r/\D/, "")
    value = Decimal.new("#{digits.(whole)}.#{digits.(Enum.join(cents))}0")

    Enum.any?(amounts, &(&1 |> Money.to_decimal() |> Decimal.abs() |> Decimal.equal?(value)))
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

  defp date?([first, month, last]),
    do: month_number?(month) and ((day?(first) and year?(last)) or (year?(first) and day?(last)))

  defp date?(_groups), do: false

  defp year?(group), do: group =~ ~r/^20\d\d$/
  defp month_number?(group), do: String.to_integer(group) in 1..12
  defp day?(group), do: String.to_integer(group) in 1..31
end
