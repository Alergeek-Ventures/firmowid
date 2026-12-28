defmodule Firmowid.Invoicing.Matching.StartDate do
  @moduledoc """
  The day a new automatic rule starts: transfers booked before it wait for a person, as they did.

  `mix reconciliation.evaluate` replays the past, which is all before that day, so it sets
  `config :firmowid, :ignore_matching_start_dates` to measure the rules on it. Nothing else does.
  """

  alias Firmowid.Finances.Transaction

  @doc "Whether the transfer was booked on or after the day, or a replay of history runs."
  @spec reached?(Transaction.t(), Date.t()) :: boolean()
  def reached?(transaction, day) do
    not Date.before?(transaction.booking_date, day) or
      Application.get_env(:firmowid, :ignore_matching_start_dates, false)
  end
end
