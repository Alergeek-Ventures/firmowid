defmodule Firmowid.Invoicing.Matching.Licence do
  @moduledoc """
  Proof of concept: how much the automatic payment matching may do alone in one
  company, computed from its own record. A run of links nobody undid raises the
  level, and one undone link starts the run again.

  Only the development page `/development/licencja-automatu` reads it. Matching
  does not. Nobody confirms good links, so the record says "not undone", not "right".
  """

  alias Firmowid.Invoicing.Matching.RegressionPredictor

  @asks_from 10
  @acts_from 30

  @type level :: :suggests | :asks | :acts
  @type assessment :: %{
          level: level(),
          streak: non_neg_integer(),
          undone: non_neg_integer(),
          to_next: pos_integer() | nil
        }

  @doc """
  Assesses the matching from maps shaped like `Firmowid.Events.Event`, in any order.

  `streak` counts the links kept since the latest standing undo, `undone` the links
  that stand undone, and `to_next` the links missing to the next level.
  """
  @spec assess([map()]) :: assessment()
  def assess(events) do
    verdicts =
      events
      |> Enum.sort_by(& &1.occurred_at, DateTime)
      |> Enum.flat_map(fn event ->
        for id <- transaction_ids(event), do: {{event.record_id, id}, event}
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.flat_map(fn {_pair, pair_events} -> verdict(pair_events) end)

    undone = for {:undone, at} <- verdicts, do: at
    last_undo = Enum.max(undone, DateTime, fn -> nil end)

    streak =
      Enum.count(verdicts, fn {verdict, at} ->
        verdict == :kept and (is_nil(last_undo) or DateTime.after?(at, last_undo))
      end)

    {level, next_from} = level(streak)

    %{
      level: level,
      streak: streak,
      undone: length(undone),
      to_next: next_from && next_from - streak
    }
  end

  defp level(streak) when streak < @asks_from, do: {:suggests, @asks_from}
  defp level(streak) when streak < @acts_from, do: {:asks, @acts_from}
  defp level(_streak), do: {:acts, nil}

  # A pair's fate since its first confident automatic link, from its events oldest first.
  # Matching does not check earlier undos and may link the pair again, so only a person's
  # link takes an undo back.
  defp verdict(events) do
    case Enum.drop_while(events, &(not confident_auto_link?(&1))) do
      [] ->
        []

      [link | later] ->
        case later |> Enum.filter(&decision?/1) |> List.last() do
          %{action: action, occurred_at: at} when action != :connect_transactions ->
            [{:undone, at}]

          _relinked_or_untouched ->
            [{:kept, link.occurred_at}]
        end
    end
  end

  # A document uploaded on a transaction's page is linked from a lower score, also as `auto_match`.
  defp confident_auto_link?(%{
         action: :connect_transactions,
         metadata: %{"source" => "auto_match", "confidence_score" => score}
       })
       when is_number(score), do: RegressionPredictor.confident_match?(score)

  defp confident_auto_link?(_event), do: false

  defp decision?(%{action: :connect_transactions, metadata: metadata}), do: metadata["source"] == "manual"

  defp decision?(%{action: action}), do: action in [:disconnect_transactions, :disconnect_all_transactions]

  defp transaction_ids(%{action: :disconnect_all_transactions, metadata: metadata}),
    do: List.wrap(metadata["transaction_ids"])

  defp transaction_ids(%{data: data}), do: List.wrap(data["transaction_ids"])
end
