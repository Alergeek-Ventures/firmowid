defmodule Firmowid.ErrorKindTest do
  @moduledoc false

  use ExUnit.Case, async: true

  test "classifies values without exposing their contents" do
    assert Firmowid.ErrorKind.classify(%RuntimeError{}) == "Elixir.RuntimeError"
    assert Firmowid.ErrorKind.classify({:error, :timeout}) == "error:timeout"
    assert Firmowid.ErrorKind.classify("private") == "binary"

    assert Firmowid.ErrorKind.classify({:vies_user_error, "MS_UNAVAILABLE"}) ==
             "vies_user_error:MS_UNAVAILABLE"

    assert Firmowid.ErrorKind.classify({:vies_user_error, "PL1234567890"}) ==
             "vies_user_error:binary"

    assert Firmowid.ErrorKind.classify({:unexpected_status, 503, "private"}) ==
             "unexpected_status:503"

    assert Firmowid.ErrorKind.classify({:no_rates_found, "EUR", ~D[2026-12-01]}) ==
             "no_rates_found"

    # Oban's own errors, so an Oban upgrade that rewords either fails here.
    assert {:error, unknown_worker} = Oban.Worker.from_string("Firmowid.MissingWorker")
    assert Firmowid.ErrorKind.classify(unknown_worker) == "oban_unknown_worker"

    assert {:error, not_a_worker} = Oban.Worker.from_string("Firmowid.ErrorKind")
    assert Firmowid.ErrorKind.classify(not_a_worker) == "oban_unknown_worker"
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

  defp classify_unknown(error), do: error |> Ash.Error.to_error_class() |> Firmowid.ErrorKind.classify()
end
