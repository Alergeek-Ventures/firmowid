defmodule Firmowid.Delegations.DelegationExpenseExtractor do
  @moduledoc """
  Extracts document number and amount from delegation expense uploads.
  """

  alias Firmowid.Delegations.DelegationExpense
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
    with {:ok, metadata} <-
           read_document(file_path, content_type, expense_type, start_date, end_date),
         {:ok, details} <- extracted_details(metadata, expense_type) do
      {:ok, details}
    else
      {:error, reason} -> extraction_error(reason)
    end
  end

  @doc """
  Reads a supporting document, such as a ticket attached to an invoice, and returns the update
  params for the expense fields that are still empty. Fields the employee filled in stay as they are.
  """
  @spec missing_details(DelegationExpense.t(), Path.t(), String.t(), Date.t(), Date.t()) ::
          {:ok, map()} | {:error, term()}
  def missing_details(expense, file_path, content_type, start_date, end_date) do
    with {:ok, metadata} <-
           read_document(file_path, content_type, expense.kind, start_date, end_date),
         {:ok, found} <- found_details(metadata, expense.kind) do
      {:ok, missing_params(expense, found)}
    else
      {:error, reason} -> extraction_error(reason)
    end
  end

  defp read_document(file_path, content_type, expense_type, start_date, end_date) do
    schema = put_in(@schema, [:properties, :details], details_schema(expense_type))

    with {:ok, data} <- read_upload(file_path) do
      OpenAIDocumentExtraction.extract(
        %{data: data, content_type: content_type},
        schema,
        system_prompt(expense_type, start_date, end_date)
      )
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

  # A supporting document may carry only part of the data, e.g. a route without a number.
  defp found_details(
         %{"document_number" => document_number, "expense_amount" => amount, "details" => details},
         expense_type
       )
       when is_map(details) do
    with {:ok, details} <- normalize_details(drop_nil_values(details), expense_type) do
      {:ok,
       %{
         document_number: if(present?(document_number), do: document_number),
         expense_amount:
           case decimal(amount) do
             {:ok, amount} -> Money.new(:PLN, amount)
             :error -> nil
           end,
         details: details
       }}
    end
  end

  defp found_details(_metadata, _expense_type), do: {:error, :invalid_response}

  defp missing_params(expense, found) do
    %Ash.Union{type: kind, value: value} = expense.details
    current = details_params(kind, value)
    details = fill_details(kind, current, found.details)

    %{}
    |> fill(:document_number, blank?(expense.document_number), found.document_number)
    |> fill(:expense_amount, Money.zero?(expense.expense_amount), found.expense_amount)
    |> fill(:details, details != current, details)
  end

  defp details_params(:transport, details) do
    %{
      "type" => "transport",
      "transport_type" => details.transport_type,
      "trips" => Enum.map(details.trips, &trip_params/1)
    }
  end

  defp details_params(:accommodation, details) do
    %{
      "type" => "accommodation",
      "locality" => details.locality,
      "arrival_date" => details.arrival_date,
      "departure_date" => details.departure_date,
      "description" => details.description
    }
  end

  defp details_params(:other, details), do: %{"type" => "other", "description" => details.description}

  defp trip_params(trip) do
    trip
    |> Map.take(
      ~w(id departure_city departure_local_datetime departure_datetime arrival_city arrival_local_datetime arrival_datetime description)a
    )
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
  end

  defp fill_details(:transport, current, found) do
    found_type = found["transport_type"]

    current
    |> fill(
      "transport_type",
      current["transport_type"] == :other,
      if(found_type != "other", do: found_type)
    )
    |> Map.put("trips", fill_trips(current["trips"], Map.get(found, "trips", [])))
  end

  defp fill_details(_kind, current, found) do
    Enum.reduce(~w(locality arrival_date departure_date description), current, fn key, details ->
      if Map.has_key?(details, key),
        do: fill(details, key, blank?(details[key]), found[key]),
        else: details
    end)
  end

  # A ticket fills a route only where its cities and times are still empty. A document without
  # any route yet takes all the routes the ticket shows.
  defp fill_trips(trips, []), do: trips

  defp fill_trips(trips, found_trips) do
    if Enum.all?(trips, &blank_trip?/1) do
      found_trips
    else
      trips
      |> Enum.with_index()
      |> Enum.map(fn {trip, index} -> fill_trip(trip, Enum.at(found_trips, index)) end)
    end
  end

  defp fill_trip(trip, nil), do: trip

  defp fill_trip(trip, found) do
    trip
    |> fill("departure_city", blank?(trip["departure_city"]), found["departure_city"])
    |> fill("arrival_city", blank?(trip["arrival_city"]), found["arrival_city"])
    |> fill_time(found, "departure_local_datetime", "departure_datetime")
    |> fill_time(found, "arrival_local_datetime", "arrival_datetime")
  end

  # The wall clock and its UTC time come from one reading, so they are taken together.
  defp fill_time(trip, found, local, utc) do
    if is_nil(trip[local]) and is_nil(trip[utc]) and not is_nil(found[local]),
      do: Map.merge(trip, Map.take(found, [local, utc])),
      else: trip
  end

  defp blank_trip?(trip) do
    blank?(trip["departure_city"]) and blank?(trip["arrival_city"]) and
      Enum.all?(
        ~w(departure_local_datetime departure_datetime arrival_local_datetime arrival_datetime),
        &is_nil(trip[&1])
      )
  end

  defp fill(params, key, true, value) when not is_nil(value) and value != "", do: Map.put(params, key, value)

  defp fill(params, _key, _empty?, _value), do: params

  defp present?(value), do: is_binary(value) and value != ""
  defp blank?(value), do: value in [nil, ""]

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
