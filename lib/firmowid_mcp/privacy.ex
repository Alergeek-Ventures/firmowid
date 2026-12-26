defmodule FirmowidMcp.Privacy do
  @moduledoc """
  Keeps PESEL out of everything the MCP server returns, without changing what is stored.

  The PESEL fields leave the schemas and the results, with a private individual's foreign personal
  number, which they keep in the tax ID field. A PESEL can also stand in any text, such as the title of
  a bank transfer, a note or a seller's tax number read from a file, so every text of every result is
  searched for one. The in-app assistant is outside of this: the Privacy Policy covers its providers. So is
  the preview of a document in a widget, which the person who issues it reads, not the model.
  """

  alias Firmowid.Core.Pesel
  alias Firmowid.LocalDate

  @fields ["pesel", "buyer_pesel", "effective_buyer_pesel"]
  @seller_tax_id_fields ["seller_nip", "effective_seller_nip", "counterparty_nip"]
  # Numbers of documents and accounts, which a model passes back as they are. A tax ID and a customer's
  # number are typed by people, so they are searched like any text.
  @verbatim_suffixes ~w(invoice_number ksef_number invoice_identifier account_number iban _account)
  @cursors ["start_keyset", "end_keyset"]
  @hidden "[personal number hidden]"

  @doc "Returns the instructions about hidden numbers advertised by the MCP server."
  @spec instructions() :: String.t()
  def instructions do
    """
    "#{@hidden}" in a result stands for a number that looks like a private person's and is not sent here, for
    example in an invoice or a transfer title. The record itself is complete: do not guess the digits or call the
    data missing. The user sees the number in the Firmowid web app.
    """
  end

  @doc "Rejects PESEL arguments before AshAi executes an action."
  @spec validate_arguments(%AshAi.Tool{}, map(), map()) :: {:ok, map()} | {:error, String.t()}
  def validate_arguments(_tool, arguments, _context) do
    cond do
      contains_pesel?(arguments) ->
        {:error, "Unsupported MCP field: buyer_pesel"}

      # Copied from a result, it would replace the number in the stored text.
      contains_hidden?(arguments) ->
        {:error,
         "Nothing was done. An argument contains #{@hidden}, which stands for a number not shown here. Saving it " <>
           "would erase that number, so ask the user to change such a text in the Firmowid web app. A page " <>
           "cursor contains it when the list is sorted by a text: sort by another field."}

      true ->
        {:ok, arguments}
    end
  end

  @doc "Removes PESEL from schemas and optionally restricts buyer input to companies."
  @spec schema(term(), boolean()) :: term()
  def schema(value, business_only?) when is_map(value) do
    value
    |> Map.drop(@fields)
    |> Map.new(fn
      {"required", fields} ->
        {"required", fields -- @fields}

      {"buyer_type", definition} when business_only? ->
        {"buyer_type",
         definition
         |> Map.delete("anyOf")
         |> Map.merge(%{"type" => "string", "enum" => ["company"]})}

      {key, value} ->
        {key, schema(value, business_only?)}
    end)
  end

  def schema(value, business_only?) when is_list(value), do: Enum.map(value, &schema(&1, business_only?))

  def schema(value, _business_only?), do: value

  @doc "Removes PESEL from structured results and their text, which is JSON or, for an error, a sentence."
  @spec result(map()) :: map()
  def result(result) do
    Map.new(result, fn
      {"structuredContent", value} -> {"structuredContent", redact(value)}
      {"content", blocks} -> {"content", Enum.map(blocks, &redact_content/1)}
      pair -> pair
    end)
  end

  # AshAi coerces lists into sort strings; enforce the declared selector type.
  defp contains_pesel?(value) when is_map(value) do
    Enum.any?(value, fn
      {"field", field} when is_binary(field) -> pesel_selector?(field)
      {"field", _field} -> true
      {key, value} -> key in @fields or contains_pesel?(value)
    end)
  end

  defp contains_pesel?(value) when is_list(value), do: Enum.any?(value, &contains_pesel?/1)
  defp contains_pesel?(_value), do: false

  defp contains_hidden?(%_struct{}), do: false
  defp contains_hidden?(value) when is_map(value), do: value |> Map.values() |> contains_hidden?()
  defp contains_hidden?(value) when is_list(value), do: Enum.any?(value, &contains_hidden?/1)
  defp contains_hidden?(value) when is_binary(value), do: String.contains?(value, @hidden)
  defp contains_hidden?(_value), do: false

  defp pesel_selector?(field) do
    field
    |> String.split(",")
    |> Enum.any?(fn component ->
      component
      |> String.trim_leading("+")
      |> String.trim_leading("-")
      |> String.split(".", trim: true)
      |> List.last()
      |> Kernel.in(@fields)
    end)
  end

  defp redact(value) when is_map(value) do
    value
    |> Map.drop(@fields ++ personal_id_fields(value))
    |> Map.new(fn {key, text} ->
      {key, if(foreign_company_tax_id?(key, value), do: text, else: redact(key, text))}
    end)
  end

  defp redact(value) when is_list(value), do: Enum.map(value, &redact/1)
  defp redact(value) when is_binary(value), do: hide_pesel(value)
  defp redact(value), do: value

  defp redact(key, value) when key in @seller_tax_id_fields and is_binary(value), do: hide_personal_tax_id(value)

  defp redact(key, value) when key in @cursors and is_binary(value), do: hide_cursor(value)

  defp redact(key, value) when is_binary(value),
    do: if(key == "number" or String.ends_with?(key, @verbatim_suffixes), do: value, else: hide_pesel(value))

  defp redact(_key, value), do: redact(value)

  # An Italian or Croatian company's number has 11 digits, and an invoice for it needs all of them.
  defp foreign_company_tax_id?(key, record) when key in ["tax_id", "buyer_id"] do
    country = record["country"] || record["buyer_country"]
    is_binary(country) and country != "PL"
  end

  defp foreign_company_tax_id?(_key, _record), do: false

  # A NIP has 10 digits. A bare 11-digit number is a PESEL, perhaps misread, or a foreign personal one.
  defp hide_personal_tax_id(tax_id) do
    if tax_id |> String.replace(~r/[\s-]/u, "") |> String.match?(~r/\A[0-9]{11}\z/),
      do: @hidden,
      else: hide_pesel(tax_id)
  end

  # A cursor holds the values the list is sorted by, readable to anyone who decodes it.
  defp hide_cursor(cursor) do
    with {:ok, json} <- Base.decode64(cursor),
         {:ok, values} <- Jason.decode(json),
         false <- redact(values) == values do
      @hidden
    else
      _nothing_to_hide -> cursor
    end
  end

  # Other 11-digit numbers, such as a phone or an order, stay. A decimal, a record ID and a KSeF number are
  # matched first, whole, so that their digits are never taken for a PESEL.
  defp hide_pesel(text) do
    Regex.replace(
      ~r/\A-?[0-9]+\.[0-9]+\z|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9]{10}-[0-9]{8}-[0-9a-f]{6}-?[0-9a-f]{6}-[0-9a-f]{2}|(?<![0-9])[0-9]{6}[\s-]?[0-9]{5}(?![0-9])/iu,
      text,
      &if(pesel?(&1), do: @hidden, else: &1)
    )
  end

  defp pesel?(match) do
    number = String.replace(match, ~r/[\s-]/u, "")
    String.match?(number, ~r/\A[0-9]{11}\z/) and living?(number) and Pesel.valid?(number)
  end

  # The month also says the century: 1-12 for the 1900s, and the same plus 20, 40, 60 or 80 for others.
  # A number of an invoice or an order often starts with today's date, which reads as a birth 100 years ago.
  defp living?(<<year::binary-size(2), month::binary-size(2), day::binary-size(2), _rest::binary>>) do
    [year, month, day] = Enum.map([year, month, day], &String.to_integer/1)
    today = LocalDate.today()

    case Date.new(
           Enum.at([1900, 2000, 2100, 2200, 1800], div(month, 20)) + year,
           rem(month, 20),
           day
         ) do
      {:ok, born} ->
        Date.after?(born, Date.shift(today, year: -100)) and not Date.after?(born, today)

      {:error, _not_a_date} ->
        false
    end
  end

  defp personal_id_fields(%{"buyer_type" => "individual"}), do: ["buyer_id"]
  defp personal_id_fields(%{"type" => "individual"}), do: ["tax_id"]
  defp personal_id_fields(_value), do: []

  defp redact_content(%{"type" => "text", "text" => text} = block) do
    case Jason.decode(text) do
      {:ok, value} -> Map.put(block, "text", value |> redact() |> Jason.encode!())
      {:error, _not_json} -> Map.put(block, "text", hide_pesel(text))
    end
  end

  defp redact_content(block), do: block
end
