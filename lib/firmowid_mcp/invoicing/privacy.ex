defmodule FirmowidMcp.Invoicing.Privacy do
  @moduledoc """
  Excludes buyer PESEL from MCP contracts and payloads without changing stored invoices, and
  likewise a private individual's foreign personal number, which they keep in the tax ID field.

  A cost invoice has no PESEL field, but one read from a file may carry the number of a seller without
  a company in place of the NIP, and any invoice may have a PESEL written in its text, as may the title
  of a business trip.
  """

  alias Firmowid.Core.Pesel

  @fields ["pesel", "buyer_pesel", "effective_buyer_pesel"]
  @seller_tax_id_fields ["seller_nip", "effective_seller_nip", "counterparty_nip"]
  @text_fields ~w(description internal_note name title seller seller_display_name seller_address effective_seller
                  effective_seller_display_name effective_seller_address counterparty)
  @hidden "[personal number hidden]"

  @doc "Rejects PESEL arguments before AshAi executes an action."
  @spec validate_arguments(%AshAi.Tool{}, map(), map()) :: {:ok, map()} | {:error, String.t()}
  def validate_arguments(_tool, arguments, _context) do
    cond do
      contains_pesel?(arguments) ->
        {:error, "Unsupported MCP field: buyer_pesel"}

      # Copied from a result, it would replace the number in the stored text.
      contains_hidden?(arguments) ->
        {:error,
         "Nothing was saved. The text contains #{@hidden}, which stands for a number not shown here, and saving " <>
           "it would erase that number. Ask the user to change this text in the Firmowid web app."}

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

  @doc "Removes PESEL from structured results and their JSON text representation, including corrections."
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
    |> Map.new(fn
      {key, value} when key in @seller_tax_id_fields and is_binary(value) ->
        {key, hide_personal_tax_id(value)}

      {key, value} when key in @text_fields and is_binary(value) ->
        {key, hide_pesel(value)}

      {key, value} ->
        {key, redact(value)}
    end)
  end

  defp redact(value) when is_list(value), do: Enum.map(value, &redact/1)
  defp redact(value), do: value

  # A NIP has 10 digits. A bare 11-digit number is a PESEL, perhaps misread, or a foreign personal one.
  defp hide_personal_tax_id(tax_id) do
    if tax_id |> String.replace(~r/[\s-]/u, "") |> String.match?(~r/\A[0-9]{11}\z/),
      do: @hidden,
      else: hide_pesel(tax_id)
  end

  # In a text other 11-digit numbers, such as a phone or an order, stay.
  defp hide_pesel(text), do: Regex.replace(~r/(?<![0-9])[0-9]{11}(?![0-9])/, text, &if(pesel?(&1), do: @hidden, else: &1))

  # The month also says the century: 1-12, and the same plus 20, 40, 60 or 80.
  defp pesel?(<<_year::binary-size(2), month::binary-size(2), day::binary-size(2), _rest::binary>> = number) do
    rem(String.to_integer(month), 20) in 1..12 and String.to_integer(day) in 1..31 and
      Pesel.valid?(number)
  end

  defp personal_id_fields(%{"buyer_type" => "individual"}), do: ["buyer_id"]
  defp personal_id_fields(%{"type" => "individual"}), do: ["tax_id"]
  defp personal_id_fields(_value), do: []

  defp redact_content(%{"type" => "text", "text" => text} = block) do
    case Jason.decode(text) do
      {:ok, value} -> Map.put(block, "text", value |> redact() |> Jason.encode!())
      {:error, _not_json} -> block
    end
  end

  defp redact_content(block), do: block
end
