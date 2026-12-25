# Prints the results of one or more runs as Markdown tables, in Polish, ready for an article.
#
#   mix run --no-start bench/firmo_exam/report.exs a.jsonl b.jsonl

defmodule FirmoExam.Report do
  @moduledoc false

  @resamples 10_000

  def print(files) do
    records =
      for file <- files, line <- File.stream!(file), do: Jason.decode!(line)

    models = records |> Enum.map(& &1["model"]) |> Enum.uniq()
    tasks = records |> Enum.map(& &1["task"]) |> Enum.uniq()
    by = Enum.group_by(records, &{&1["model"], &1["task"]})
    complete!(records, models, by)

    IO.puts(
      "| Model | Dobrze | Przedział 95% | Niedokończone | Źle | Zadania dobrze za każdym razem | Wywołania modelu | Koszt |"
    )

    IO.puts("|---|---|---|---|---|---|---|---|")

    for model <- models do
      scores = for task <- tasks, runs = by[{model, task}], do: share(runs)
      runs = Enum.filter(records, &(&1["model"] == model))
      {low, high} = interval(scores)

      IO.puts(
        "| #{model} | #{Enum.count(runs, & &1["passed"])}/#{length(runs)} (#{percent(share(runs))}) " <>
          "| #{range(low, high)} | #{Enum.count(runs, &unfinished?/1)} " <>
          "| #{Enum.count(runs, &(not &1["passed"] and not unfinished?(&1)))} " <>
          "| #{every_time(scores, runs)} | #{sum(runs, & &1["model_calls"])} " <>
          "| #{:erlang.float_to_binary(sum(runs, & &1["usage"]["usd"]) / 1, decimals: 2)} USD |"
      )
    end

    origins = records |> Enum.map(&"#{&1["commit"]} #{&1["date"]}") |> Enum.uniq()
    IO.puts("\nCommit i data prób: #{Enum.join(origins, ", ")}")

    IO.puts("\n| Zadanie | #{Enum.join(models, " | ")} |")
    IO.puts("|---|#{String.duplicate("---|", length(models))}")

    for task <- tasks do
      cells =
        for model <- models do
          runs = Map.get(by, {model, task}, [])
          "#{Enum.count(runs, & &1["passed"])}/#{length(runs)}"
        end

      IO.puts("| #{task} | #{Enum.join(cells, " | ")} |")
    end
  end

  # A model that passes everything leaves nothing to vary, which is no proof of certainty.
  defp range(same, same), do: "nie do ustalenia"
  defp range(low, high), do: "#{percent(low)}–#{percent(high)}"

  # A missing or doubled attempt would move the score without a trace.
  defp complete!(records, models, by) do
    if Enum.uniq_by(records, &{&1["model"], &1["task"], &1["attempt"]}) != records,
      do: raise("An attempt appears twice: the files hold more than one run of a model.")

    for model <- models do
      counts = for {{^model, _task}, runs} <- by, do: length(runs)

      if length(counts) != 20 or length(Enum.uniq(counts)) != 1,
        do: raise("#{model} lacks some attempts: #{inspect(counts)}")
    end
  end

  # One attempt at a task says nothing about how repeatable the result is.
  defp every_time(scores, runs) when length(runs) == length(scores), do: "jedna próba"
  defp every_time(scores, _runs), do: "#{Enum.count(scores, &(&1 == 1))}/#{length(scores)}"

  # Nothing was changed and no figure was given: the model asked back, refused or ran out of calls.
  # The rest of the failures are a wrong figure or a wrong record, which can do harm.
  defp unfinished?(run), do: not run["passed"] and run["changes"] == [] and is_nil(run["answer"])

  defp share(runs), do: Enum.count(runs, & &1["passed"]) / length(runs)

  # The tasks are the sample, so the interval comes from drawing tasks again, with repetition.
  # Attempts at one task are not independent evidence and stay together.
  defp interval(scores) do
    :rand.seed(:exsss, {1, 2, 3})
    size = length(scores)
    tuple = List.to_tuple(scores)

    means =
      Enum.sort(
        for _ <- 1..@resamples do
          Enum.sum(for _ <- 1..size, do: elem(tuple, :rand.uniform(size) - 1)) / size
        end
      )

    {Enum.at(means, div(@resamples * 25, 1000)), Enum.at(means, div(@resamples * 975, 1000))}
  end

  defp sum(runs, value), do: runs |> Enum.map(&(value.(&1) || 0)) |> Enum.sum()
  defp percent(share), do: "#{round(share * 100)}%"
end

FirmoExam.Report.print(System.argv())
