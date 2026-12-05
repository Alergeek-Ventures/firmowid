defmodule Firmowid.Delegations.DelegationExpenseExtractorTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers

  alias Firmowid.Delegations.DelegationExpense.Trip
  alias Firmowid.Delegations.DelegationExpenseExtractor

  setup do
    stub_openai_document_extraction(nil)
    :ok
  end

  test "sends strict category details schemas with the document" do
    test_pid = self()
    path = Briefly.create!()
    File.write!(path, "expense document")

    for {category, fields} <- [
          transport: ~w(type transport_type trips),
          accommodation: ~w(type locality arrival_date departure_date description),
          other: ~w(type description)
        ] do
      Application.put_env(:firmowid, :openai_document_result, fn request ->
        send(test_pid, {:openai_request, request})

        {:ok,
         %{
           "document_number" => "EXP/1",
           "expense_amount" => 10.5,
           "details" => %{"type" => nil, "description" => nil}
         }}
      end)

      assert {:ok, %{details: %{"_union_type" => union_type, "type" => details_type}}} =
               DelegationExpenseExtractor.extract(
                 path,
                 "application/pdf",
                 category,
                 ~D[2026-08-10],
                 ~D[2026-08-11]
               )

      assert union_type == Atom.to_string(category)
      assert details_type == Atom.to_string(category)

      assert_received {:openai_request, request}

      assert [
               %{
                 "content" => [
                   %{"type" => "input_file", "file_data" => "data:application/pdf;base64," <> _}
                 ]
               }
             ] =
               request["input"]

      assert request["text"]["format"]["strict"]
      schema = get_in(request, ["text", "format", "schema", "properties", "details"])
      assert Enum.sort(Map.keys(schema["properties"])) == Enum.sort(fields)
      assert Enum.sort(schema["required"]) == Enum.sort(fields)
      assert schema["properties"]["type"]["enum"] == [Atom.to_string(category)]

      if category == :transport do
        assert get_in(schema, ["properties", "transport_type", "enum"]) ==
                 ["railway", "airplane", "bus", "other"]

        assert schema["properties"]["trips"]["items"]["properties"]
               |> Map.keys()
               |> Enum.sort() ==
                 ~w(arrival_city arrival_datetime departure_city departure_datetime)
      end
    end
  end

  test "preserves ticket wall clocks through DST gaps, both overlap offsets and transatlantic flights" do
    for {departure, arrival, local_departure, local_arrival, utc_departure, utc_arrival} <- [
          {"2026-03-29T02:30:00", "2026-03-29T03:30:00", ~N[2026-03-29 02:30:00], ~N[2026-03-29 03:30:00], nil, nil},
          {"2026-10-25T02:30:00+02:00", "2026-10-25T02:30:00+01:00", ~N[2026-10-25 02:30:00], ~N[2026-10-25 02:30:00],
           ~U[2026-10-25 00:30:00Z], ~U[2026-10-25 01:30:00Z]},
          {"2026-09-10T12:00:00+02:00", "2026-09-10T11:00:00-04:00", ~N[2026-09-10 12:00:00], ~N[2026-09-10 11:00:00],
           ~U[2026-09-10 10:00:00Z], ~U[2026-09-10 15:00:00Z]},
          {"2026-09-12T00:30:00+02:00", "2026-09-12T01:30:00+02:00", ~N[2026-09-12 00:30:00], ~N[2026-09-12 01:30:00],
           ~U[2026-09-11 22:30:00Z], ~U[2026-09-11 23:30:00Z]},
          {"2026-09-10T12:00:00Z", "2026-09-10T13:00:00Z", ~N[2026-09-10 12:00:00], ~N[2026-09-10 13:00:00],
           ~U[2026-09-10 12:00:00Z], ~U[2026-09-10 13:00:00Z]}
        ] do
      stub_ticket(departure, arrival)
      assert {:ok, %{details: %{"trips" => [params]}}} = extract_ticket()
      assert params["departure_local_datetime"] == local_departure
      assert params["arrival_local_datetime"] == local_arrival
      assert params["departure_datetime"] == utc_departure
      assert params["arrival_datetime"] == utc_arrival
      assert {:ok, trip} = Ash.Type.cast_input(Trip, params)
      assert {:ok, embedded} = Ash.Type.dump_to_embedded(Trip, trip)
      assert {:ok, restored} = Ash.Type.cast_stored(Trip, embedded)
      assert restored.departure_datetime == utc_departure
      assert restored.arrival_datetime == utc_arrival
      assert Trip.local_datetime(restored, :departure) == local_departure
      assert Trip.local_datetime(restored, :arrival) == local_arrival
    end
  end

  test "reports invalid ticket timestamps without timezone guessing or silent fallback" do
    for value <- [
          "2026-02-30T02:30:00",
          "2026-10-25T02:30:00 Europe/Warsaw",
          "2026-10-25T02:30:00+99:00",
          "not a date",
          123
        ] do
      stub_ticket(value, "2026-10-25T03:30:00")

      capture_log(fn ->
        assert {:error, {:invalid_trip_datetime, "departure_datetime", ^value, _reason}} =
                 extract_ticket()
      end)
    end
  end

  defp stub_ticket(departure, arrival) do
    Application.put_env(
      :firmowid,
      :openai_document_result,
      {:ok,
       %{
         "document_number" => "TICKET/1",
         "expense_amount" => 100,
         "details" => %{
           "type" => "transport",
           "transport_type" => "airplane",
           "trips" => [
             %{
               "departure_city" => "Warszawa",
               "arrival_city" => "Nowy Jork",
               "departure_datetime" => departure,
               "arrival_datetime" => arrival
             }
           ]
         }
       }}
    )
  end

  defp extract_ticket do
    path = Briefly.create!()
    File.write!(path, "ticket")

    DelegationExpenseExtractor.extract(
      path,
      "application/pdf",
      :transport,
      ~D[2026-09-10],
      ~D[2026-09-11]
    )
  end

  test "returns the OpenAI error when extraction is unavailable" do
    stub_openai_document_extraction({:http_error, 500, %{"error" => %{"message" => "The server had an error."}}})

    path = Briefly.create!()
    File.write!(path, "expense document")

    capture_log(fn ->
      for expense_type <- [:transport, :accommodation, :other] do
        assert {:error, %OpenaiEx.Error{status_code: 500}} =
                 DelegationExpenseExtractor.extract(
                   path,
                   "application/pdf",
                   expense_type,
                   ~D[2026-08-10],
                   ~D[2026-08-11]
                 )
      end
    end)
  end
end
