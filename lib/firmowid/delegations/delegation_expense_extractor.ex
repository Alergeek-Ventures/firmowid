defmodule Firmowid.Delegations.DelegationExpenseExtractor do
  @moduledoc """
  Extracts document number and amount from delegation expense uploads.
  """

  alias Firmowid.Invoicing.Services.OpenAIDocumentExtraction

  require Logger

  @system_prompt """
  Extract the document number and gross total amount from this delegation expense document.

  Guidelines:
  - Return the document number exactly as printed. For receipts without a document number, use the receipt number.
  - Return the gross total amount, including VAT/tax.
  - Amount must be a positive number, without a currency symbol.
  """

  @transport_details_schema %{
    type: "object",
    properties: %{
      type: %{type: "string", enum: ["transport"]},
      transport_type: %{type: "string", enum: ["railway", "airplane", "bus", "other"]},
      trips: %{
        type: "array",
        items: %{
          type: "object",
          properties: %{
            departure_city: %{type: ["string", "null"]},
            departure_datetime: %{
              type: ["string", "null"],
              description: "Ticket local date and time; include an offset only if explicitly printed."
            },
            arrival_city: %{type: ["string", "null"]},
            arrival_datetime: %{
              type: ["string", "null"],
              description: "Ticket local date and time; include an offset only if explicitly printed."
            }
          },
          required: ~w(departure_city departure_datetime arrival_city arrival_datetime),
          additionalProperties: false
        }
      }
    },
    required: ~w(type transport_type trips),
    additionalProperties: false
  }

  @accommodation_details_schema %{
    type: "object",
    properties: %{
      type: %{type: "string", enum: ["accommodation"]},
      locality: %{type: ["string", "null"]},
      arrival_date: %{type: ["string", "null"], format: "date"},
      departure_date: %{type: ["string", "null"], format: "date"},
      description: %{type: ["string", "null"]}
    },
    required: ~w(type locality arrival_date departure_date description),
    additionalProperties: false
  }

  @other_details_schema %{
    type: "object",
    properties: %{
      type: %{type: "string", enum: ["other"]},
      description: %{type: ["string", "null"]}
    },
    required: ~w(type description),
    additionalProperties: false
  }

  @schema %{
    type: "object",
    properties: %{
      document_number: %{type: ["string", "null"]},
      expense_amount: %{type: ["number", "null"], exclusiveMinimum: 0}
    },
    required: ["document_number", "expense_amount", "details"],
    additionalProperties: false
  }

  @doc """
  Returns extracted details or the reason extraction failed.
  """
  @spec extract(Path.t(), String.t(), :transport | :accommodation | :other, Date.t(), Date.t()) ::
          {:ok, map()} | {:error, term()}
  def extract(file_path, content_type, expense_type, start_date, end_date) do
    schema = put_in(@schema, [:properties, :details], details_schema(expense_type))

    with {:ok, data} <- read_upload(file_path),
         {:ok, metadata} <-
           OpenAIDocumentExtraction.extract(
             %{data: data, content_type: content_type},
             schema,
             system_prompt(expense_type, start_date, end_date)
           ),
         {:ok, details} <- extracted_details(metadata, expense_type) do
      {:ok, details}
    else
      {:error, reason} -> extraction_error(reason)
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  # file_path is the LiveView upload's temporary file, not a path from user input.
  defp read_upload(file_path), do: File.read(file_path)

  defp details_schema(:transport), do: @transport_details_schema
  defp details_schema(:accommodation), do: @accommodation_details_schema
  defp details_schema(:other), do: @other_details_schema

  defp extraction_error(reason) do
    Logger.error("Delegation expense extraction failed: #{inspect(reason)}")
    {:error, reason}
  end

  defp extracted_details(
         %{"document_number" => document_number, "expense_amount" => amount, "details" => details},
         expense_type
       )
       when is_binary(document_number) and document_number != "" and is_map(details) do
    with {:ok, amount} <- decimal(amount),
         {:ok, details} <- normalize_details(drop_nil_values(details), expense_type) do
      {:ok,
       %{
         document_number: document_number,
         expense_amount: Money.new(:PLN, amount),
         details:
           details
           |> Map.put("type", Atom.to_string(expense_type))
           |> Map.put("_union_type", Atom.to_string(expense_type))
       }}
    else
      :error -> {:error, :invalid_response}
      {:error, reason} -> {:error, reason}
    end
  end

  defp extracted_details(_metadata, _expense_type), do: {:error, :invalid_response}

  defp normalize_details(%{"trips" => trips} = details, :transport) when is_list(trips) do
    trips
    |> Enum.reduce_while({:ok, []}, fn trip, {:ok, normalized} ->
      trip = drop_nil_values(trip)

      with {:ok, trip} <-
             normalize_datetime(trip, "departure_datetime", "departure_local_datetime"),
           {:ok, trip} <- normalize_datetime(trip, "arrival_datetime", "arrival_local_datetime") do
        {:cont, {:ok, [trip | normalized]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, trips} -> {:ok, Map.put(details, "trips", Enum.reverse(trips))}
      {:error, reason} -> {:error, reason}
    end
  end

  defp normalize_details(details, _expense_type), do: {:ok, details}

  # OpenAI returns null for fields it could not read. Omitting them keeps the attribute
  # defaults, so a partly read document is still added for the employee to complete.
  defp drop_nil_values(map), do: Map.reject(map, fn {_key, value} -> is_nil(value) end)

  defp normalize_datetime(trip, field, local_field) do
    case Map.get(trip, field) do
      nil ->
        {:ok, trip}

      value ->
        case parse_ticket_datetime(value) do
          {:ok, local, utc} -> {:ok, trip |> Map.put(local_field, local) |> Map.put(field, utc)}
          {:error, reason} -> {:error, {:invalid_trip_datetime, field, value, reason}}
        end
    end
  end

  defp parse_ticket_datetime(value) when is_binary(value) do
    case Regex.run(
           ~r/\A(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?)(Z|[+-]\d{2}:\d{2})?\z/,
           value
         ) do
      [_, local] ->
        with {:ok, local} <- NaiveDateTime.from_iso8601(local), do: {:ok, local, nil}

      [_, local, _offset] ->
        with {:ok, local} <- NaiveDateTime.from_iso8601(local),
             {:ok, utc, _offset} <- DateTime.from_iso8601(value) do
          {:ok, local, utc}
        end

      nil ->
        {:error, :invalid_format}
    end
  end

  defp parse_ticket_datetime(_value), do: {:error, :invalid_format}

  defp system_prompt(:transport, start_date, end_date) do
    @system_prompt <>
      """

       Expense category: transport.
       Include details with type "transport", transport_type, and trips. Each trip must include departure_city, departure_datetime, arrival_city, and arrival_datetime.
       The delegation's reported period is #{start_date} to #{end_date}. It is context only.
       Copy each ticket's local date and clock components as an ISO 8601 string (YYYY-MM-DDTHH:MM:SS).
       Include Z or a numeric UTC offset only when explicitly printed on the ticket. Never infer an offset or timezone from a city, country, date, or delegation period.
       Do not convert local times to UTC or adjust dates to fit the delegation period.
      """
  end

  defp system_prompt(:accommodation, start_date, end_date) do
    @system_prompt <>
      """

       Expense category: accommodation.
       Include details with type "accommodation", locality, arrival_date, departure_date, and an optional description.
       The delegation's reported period is #{start_date} to #{end_date}. It is context only.
       Return every date as YYYY-MM-DD with the day, month and year printed in the document. Do not adjust dates to fit the delegation period.
      """
  end

  defp system_prompt(:other, _start_date, _end_date) do
    @system_prompt <>
      """

      Expense category: other.
      Include details with type "other" and description.
      """
  end

  defp decimal(amount) when is_integer(amount) and amount > 0, do: {:ok, Decimal.new(amount)}
  defp decimal(amount) when is_float(amount) and amount > 0, do: {:ok, Decimal.from_float(amount)}

  defp decimal(amount) when is_binary(amount) do
    case Decimal.parse(amount) do
      {decimal, ""} -> positive_decimal(decimal)
      _ -> :error
    end
  end

  defp decimal(_amount), do: :error

  defp positive_decimal(decimal) do
    if Decimal.compare(decimal, Decimal.new(0)) == :gt, do: {:ok, decimal}, else: :error
  end
end
