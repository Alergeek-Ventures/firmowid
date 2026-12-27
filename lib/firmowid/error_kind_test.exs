defmodule Firmowid.ErrorKindTest do
  @moduledoc false

  use ExUnit.Case, async: true

  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Changes.InvalidChanges
  alias Ash.Error.Changes.Required
  alias Firmowid.ErrorKind

  test "classifies values without exposing their contents" do
    assert ErrorKind.classify(%RuntimeError{}) == "Elixir.RuntimeError"
    assert ErrorKind.classify({:error, :timeout}) == "error:timeout"
    assert ErrorKind.classify("private") == "binary"

    assert ErrorKind.classify({:vies_user_error, "MS_UNAVAILABLE"}) ==
             "vies_user_error:MS_UNAVAILABLE"

    assert ErrorKind.classify({:vies_user_error, "PL1234567890"}) ==
             "vies_user_error:binary"

    assert ErrorKind.classify({:white_list_status, "X"}) == "white_list_status:X"

    assert ErrorKind.classify({:unexpected_status, 503, "private"}) ==
             "unexpected_status:503"

    assert ErrorKind.classify({:no_rates_found, "EUR", ~D[2026-12-01]}) ==
             "no_rates_found"

    # Oban's own errors, so an Oban upgrade that rewords either fails here.
    assert {:error, unknown_worker} = Oban.Worker.from_string("Firmowid.MissingWorker")
    assert ErrorKind.classify(unknown_worker) == "oban_unknown_worker"

    assert {:error, not_a_worker} = Oban.Worker.from_string("Firmowid.ErrorKind")
    assert ErrorKind.classify(not_a_worker) == "oban_unknown_worker"
  end

  test "names the refused field of an invalid change, never its value or message" do
    error =
      Ash.Error.to_error_class([
        InvalidAttribute.exception(
          field: :amount,
          message: "private",
          value: "private",
          vars: [nip: "private"]
        ),
        InvalidChanges.exception(fields: [:seller, :issue_date], message: "private"),
        Required.exception(field: :due_date, type: :attribute)
      ])

    assert ErrorKind.classify(error) ==
             "Elixir.Ash.Error.Invalid:" <>
               "Elixir.Ash.Error.Changes.InvalidAttribute:field=amount," <>
               "Elixir.Ash.Error.Changes.InvalidChanges:field=seller+issue_date," <>
               "Elixir.Ash.Error.Changes.Required:field=due_date"

    assert ErrorKind.classify(InvalidAttribute.exception(field: "private")) ==
             "Elixir.Ash.Error.Changes.InvalidAttribute"
  end

  test "names what a background job returned, not only Oban's exception around it" do
    returned = &ErrorKind.classify(Oban.PerformError.exception({"Firmowid.Worker", {:error, &1}}))

    assert returned.(:rate_limited) == "rate_limited"
    assert returned.({:export_failed, 420, %{"description" => "private"}}) == "export_failed:420"
    # A name in capitals looks like an API's code.
    assert returned.({:not_found, "ACME"}) == "not_found:binary"
    assert returned.("private") == "binary"
  end

  test "names the exception or error term behind an unknown Ash error" do
    exception = %Postgrex.Error{
      postgres: %{
        severity: "ERROR",
        code: :character_not_in_repertoire,
        pg_code: "22021",
        message: "private"
      }
    }

    assert classify_unknown(exception) ==
             "Elixir.Ash.Error.Unknown:Elixir.Ash.Error.Unknown.UnknownError:Elixir.Postgrex.Error:sqlstate=22021"

    assert classify_unknown(%ArgumentError{message: "private"}) ==
             "Elixir.Ash.Error.Unknown:Elixir.Ash.Error.Unknown.UnknownError:Elixir.ArgumentError"

    assert classify_unknown(locked: "private") ==
             "Elixir.Ash.Error.Unknown:Elixir.Ash.Error.Unknown.UnknownError:locked"

    assert classify_unknown(:locked) ==
             "Elixir.Ash.Error.Unknown:Elixir.Ash.Error.Unknown.UnknownError:locked"

    assert classify_unknown(1_234_567_890) ==
             "Elixir.Ash.Error.Unknown:Elixir.Ash.Error.Unknown.UnknownError"

    assert classify_unknown("private") ==
             "Elixir.Ash.Error.Unknown:Elixir.Ash.Error.Unknown.UnknownError"
  end

  defp classify_unknown(error), do: error |> Ash.Error.to_error_class() |> ErrorKind.classify()
end
