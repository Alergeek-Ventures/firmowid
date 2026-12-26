defmodule Firmowid.Invoicing.SalesInvoice.Numbering do
  @moduledoc """
  Sales invoice numbers: the organization's existing numbers, the format a new invoice continues,
  and the next free number of a format (see `NumberFormat`).
  """

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.NumberFormat
  alias Firmowid.Repo

  require Ash.Query

  # How many formats already in use are offered next to the standard ones.
  @used_formats 5

  @typedoc """
  The organization's choices: a number that shows the format of new invoices, of those to private
  persons and of those from Stripe, each nil when not chosen, and whether private persons have
  a numbering of their own.
  """
  @type settings :: %{
          required(:invoice_number_example) => String.t() | nil,
          required(:individual_invoice_number_example) => String.t() | nil,
          required(:stripe_invoice_number_example) => String.t() | nil,
          required(:separate_individual_numbering) => boolean(),
          optional(atom()) => term()
        }

  @legal_form_words ~w(
    SP SPOLKA Z OO O OGRANICZONA ODPOWIEDZIALNOSCIA SA AKCYJNA SK SKA SPK SJ JAWNA
    KOMANDYTOWA KOMANDYTOWO PARTNERSKA SPP SC CYWILNA
  )

  @doc """
  Makes the organization's issuances run one at a time until the current transaction ends, so
  a number found free, or the next one, stays so until its invoice is saved.
  """
  @spec lock_issuance(Ash.UUID.t()) :: :ok
  def lock_issuance(organization_id) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
      "sales_invoice_issuance:#{organization_id}"
    ])

    :ok
  end

  @doc """
  Derives uppercase ASCII initials from an organization name, used as the
  prefix of the `INITIALS/N/YYYY` yearly numbering.

  The name is split into words on whitespace and hyphens. Words that are a
  Polish legal form (`sp.`, `z`, `o.o.`, `spółka`, `ograniczoną`,
  `odpowiedzialnością`, `S.A.`, `sp.k.`, `sp.j.`, `s.c.`, …, compared without
  dots, diacritics and case) are skipped. The first letter of every remaining
  word is transliterated to ASCII and upcased; words starting with a
  non-letter contribute nothing. For example
  `"Bytecraft Collective spółka z ograniczoną odpowiedzialnością"` and
  `"Bytecraft Collective sp. z o.o."` both give `"BC"`. Returns `nil` when no
  letter remains.
  """
  @spec organization_initials(String.t()) :: String.t() | nil
  def organization_initials(name) do
    name
    |> AnyAscii.transliterate()
    |> IO.iodata_to_binary()
    |> String.upcase()
    |> String.split(~r/[\s\-]+/, trim: true)
    |> Enum.reject(&(String.replace(&1, ".", "") in @legal_form_words))
    |> Enum.map_join(&String.slice(&1, 0, 1))
    |> String.replace(~r/[^A-Z]/, "")
    |> case do
      "" -> nil
      initials -> initials
    end
  end

  @doc """
  Returns the visible numbered documents, the newest first, with what `new_invoice_format/3` reads
  from them, optionally omitting one invoice.
  """
  @spec read_numbered(keyword(), Ash.UUID.t() | nil) :: [SalesInvoice.t()]
  def read_numbered(opts, omit_invoice_id \\ nil) do
    query =
      SalesInvoice
      |> Ash.Query.filter(not is_nil(invoice_number))
      |> Ash.Query.select([
        :invoice_number,
        :buyer_type,
        :external_id,
        :ksef_invoice_kind,
        :issue_date,
        :inserted_at
      ])
      |> Ash.Query.sort(issue_date: :desc_nils_last, inserted_at: :desc, id: :desc)

    query = if omit_invoice_id, do: Ash.Query.filter(query, id != ^omit_invoice_id), else: query

    SalesInvoice.list!(%{documents: true}, Keyword.put(opts, :query, query))
  end

  @doc """
  Returns visible non-nil invoice numbers, the newest first, optionally omitting one invoice.
  """
  @spec read_all_invoice_numbers(keyword(), Ash.UUID.t() | nil) :: [String.t()]
  def read_all_invoice_numbers(opts, omit_invoice_id \\ nil),
    do: opts |> read_numbered(omit_invoice_id) |> Enum.map(& &1.invoice_number)

  @doc """
  The format of a new invoice's number, given the organization's `settings` and its `documents`,
  the newest first (`read_numbered/2`). `:buyer_type` is the new invoice's, and `stripe?: true`
  marks one that Stripe's payment issues.

  The first of these that exists: the format chosen for this kind of invoice, the one the last
  invoice to this kind of buyer has, the one chosen for all invoices, the last invoice's, and the
  monthly `NN/MM/YYYY`. Private persons are a kind of their own unless the organization turned
  that off. Corrections are not continued, nor is the format chosen for Stripe outside Stripe;
  an invoice an integration issued through the API is continued only when there is no other.
  """
  @spec new_invoice_format([SalesInvoice.t()], settings(), keyword()) :: NumberFormat.t()
  def new_invoice_format(documents, settings, options \\ []) do
    own_series? = options[:buyer_type] == :individual and settings.separate_individual_numbering

    invoices =
      for %{ksef_invoice_kind: kind} = invoice <- documents,
          not SalesInvoice.correction?(kind),
          {:ok, %{format: format}} <- [NumberFormat.parse(invoice.invoice_number)],
          not stripe_format?(format, settings),
          do: {invoice, format}

    format =
      format_of(chosen_example(settings, own_series?, options[:stripe?])) ||
        last_format(same_buyers(invoices, own_series?, settings)) ||
        format_of(settings.invoice_number_example) ||
        last_format(invoices) || NumberFormat.standard(:monthly)

    NumberFormat.with_padding_of(format, formats(Enum.map(documents, & &1.invoice_number)))
  end

  defp chosen_example(%{stripe_invoice_number_example: example}, _own_series?, true) when is_binary(example), do: example

  defp chosen_example(settings, true, _stripe?), do: settings.individual_invoice_number_example
  defp chosen_example(settings, false, _stripe?), do: settings.invoice_number_example

  defp same_buyers(invoices, _own_series?, %{separate_individual_numbering: false}), do: invoices

  defp same_buyers(invoices, own_series?, _settings),
    do: Enum.filter(invoices, fn {invoice, _format} -> invoice.buyer_type == :individual == own_series? end)

  defp stripe_format?(format, settings) do
    case format_of(settings.stripe_invoice_number_example) do
      nil -> false
      stripe -> NumberFormat.sequence(format) == NumberFormat.sequence(stripe)
    end
  end

  defp last_format(invoices) do
    by_hand = Enum.find(invoices, fn {invoice, _format} -> is_nil(invoice.external_id) end)

    with {_invoice, format} <- by_hand || List.first(invoices), do: format
  end

  defp format_of(example) do
    case NumberFormat.parse(example) do
      {:ok, %{format: format}} -> format
      :error -> nil
    end
  end

  @doc """
  Returns the next free number of each format on `date`, in the given order and once for
  a sequence: one above the highest counter among `numbers` in the date's month (monthly) or year
  (yearly), skipping numbers already in `numbers`.
  """
  @spec next_numbers([String.t()], Date.t(), [NumberFormat.t()]) :: [String.t()]
  def next_numbers(numbers, date, formats) do
    counters = current_counters(numbers, date)
    occupied = MapSet.new(numbers)

    formats
    |> Enum.uniq_by(&NumberFormat.sequence/1)
    |> Enum.map(fn format ->
      counters
      |> Map.get(NumberFormat.sequence(format), 0)
      |> Kernel.+(1)
      |> Stream.iterate(&(&1 + 1))
      |> Stream.map(&NumberFormat.number(format, &1, date))
      |> Enum.find(&(not MapSet.member?(occupied, &1)))
    end)
  end

  @doc "Returns the next free number of one format on `date`, see `next_numbers/3`."
  @spec next_number([String.t()], NumberFormat.t(), Date.t()) :: String.t()
  def next_number(numbers, format, date), do: numbers |> next_numbers(date, [format]) |> hd()

  @doc """
  Returns the numbers of a format's next two invoices in the month of `date` and in each of the two
  months after it, as if all of them were issued: it shows when the format starts counting anew.
  """
  @spec upcoming_numbers([String.t()], NumberFormat.t(), Date.t()) :: [{Date.t(), [String.t()]}]
  def upcoming_numbers(numbers, format, date) do
    next_month = date |> Date.beginning_of_month() |> Date.shift(month: 1)

    {months, _numbers} =
      Enum.map_reduce([date, next_month, Date.shift(next_month, month: 1)], numbers, fn date, numbers ->
        first = next_number(numbers, format, date)
        second = next_number([first | numbers], format, date)
        {{date, [first, second]}, [second, first | numbers]}
      end)

    months
  end

  @doc """
  Returns the next number of every format worth offering for a new invoice on `date`: of the one it
  gets by default (`new_invoice_format/3`, with its arguments), of the latest formats in use, except
  the one chosen for Stripe, and of the standard monthly, monthly `/A`, yearly and, with `initials`,
  yearly `INITIALS/N/YYYY`.
  """
  @spec suggestions([SalesInvoice.t()], Date.t(), settings(), String.t() | nil, keyword()) :: [
          String.t()
        ]
  def suggestions(documents, date, settings, initials, options \\ []) do
    numbers = Enum.map(documents, & &1.invoice_number)
    used = numbers |> formats() |> Enum.reject(&stripe_format?(&1, settings)) |> latest_formats()

    standard = [
      NumberFormat.standard(:monthly),
      NumberFormat.standard(:monthly, "A"),
      NumberFormat.standard(:yearly)
    ]

    initials_formats = if initials, do: [NumberFormat.standard(:yearly, initials)], else: []
    default = new_invoice_format(documents, settings, options)

    next_numbers(numbers, date, [default] ++ used ++ standard ++ initials_formats)
  end

  @doc """
  Suggests the next pro forma number on `date`, given the numbers of the organization's pro formas,
  the newest first: the next one in the format of the latest, or `PF/1/2026` for the first.
  """
  @spec next_pro_forma_number([String.t()], Date.t()) :: String.t()
  def next_pro_forma_number(numbers, date) do
    format =
      with nil <- format_of(List.first(numbers)), do: NumberFormat.standard(:yearly, "PF")

    next_number(numbers, NumberFormat.with_padding_of(format, formats(numbers)), date)
  end

  @doc """
  Suggests the next number of every pro forma format worth offering on `date`, given the numbers
  of the organization's pro formas, the newest first, and its initials: the latest formats in use,
  `PF/N/YYYY`, `PROFORMA/N/YYYY`, the monthly `NN/MM/YYYY/PF` and `PF/INITIALS/N/YYYY`. Each new
  one names the pro forma, so its number is never mistaken for an invoice's in a transfer's title.
  """
  @spec next_pro_forma_numbers([String.t()], Date.t(), String.t() | nil) :: [String.t()]
  def next_pro_forma_numbers(numbers, date, initials) do
    initials_formats =
      if initials, do: [NumberFormat.standard(:yearly, "PF/#{initials}")], else: []

    standard = [
      NumberFormat.standard(:yearly, "PF"),
      NumberFormat.standard(:yearly, "PROFORMA"),
      NumberFormat.standard(:monthly, "PF")
    ]

    next_numbers(numbers, date, latest_formats(formats(numbers)) ++ standard ++ initials_formats)
  end

  @doc """
  Lists the warnings about `number` issued on `date`, given the organization's
  other `numbers` and the `suggestions` offered instead: an unsupported format
  and a number already in use carry the suggestions, a number above its
  sequence's next free number carries that number.
  """
  @spec warnings(String.t(), Date.t(), [String.t()], [String.t()]) :: [
          {:invalid_format | :duplicate, [String.t()]} | {:gap, String.t()}
        ]
  def warnings(number, date, numbers, suggestions) do
    parsed = NumberFormat.parse(number)

    Enum.reject(
      [
        if(parsed == :error, do: {:invalid_format, suggestions}),
        if(number in numbers, do: {:duplicate, suggestions}),
        gap_warning(parsed, numbers, date)
      ],
      &is_nil/1
    )
  end

  defp gap_warning({:ok, %{counter: counter, format: format}}, numbers, date) do
    expected = next_number(numbers, NumberFormat.with_padding_of(format, formats(numbers)), date)
    {:ok, %{counter: expected_counter}} = NumberFormat.parse(expected)

    if counter > expected_counter, do: {:gap, expected}
  end

  defp gap_warning(:error, _numbers, _date), do: nil

  defp latest_formats(formats) do
    formats
    |> Enum.uniq_by(&NumberFormat.sequence/1)
    |> Enum.take(@used_formats)
    |> Enum.map(&NumberFormat.with_padding_of(&1, formats))
  end

  defp formats(numbers) do
    for number <- numbers, {:ok, %{format: format}} <- [NumberFormat.parse(number)], do: format
  end

  defp current_counters(numbers, date) do
    for number <- numbers,
        {:ok, parsed} <- [NumberFormat.parse(number)],
        NumberFormat.in_period?(parsed, date),
        reduce: %{} do
      counters ->
        Map.update(
          counters,
          NumberFormat.sequence(parsed.format),
          parsed.counter,
          &Kernel.max(&1, parsed.counter)
        )
    end
  end
end
