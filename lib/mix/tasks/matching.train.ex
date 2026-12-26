defmodule Mix.Tasks.Matching.Train do
  @shortdoc "Trains the invoice matching model on a local database"

  @moduledoc """
  Trains the model that matches invoices to bank transactions on the decisions a database holds, and
  compares it with the model in use (`Firmowid.Invoicing.Matching.Training`).

      mix matching.train
      mix matching.train --database-url <url>
      mix matching.train --database-url <url> --write

  Without `--database-url` it reads the development database of this worktree. An environment
  variable would not do: `.env.worktree` overrides `DATABASE_URL`.

  Without `--write` it only reports. With it, it writes `lib/firmowid/invoicing/matching/model.json`,
  which the application compiles in.

  The database is only read, in read-only transactions, and the application is not started, so none
  of the jobs waiting in a copy of production runs. The report holds counts and record ids, and those
  of a copy of production never go to this public repository (the matching-training skill).
  """

  use Mix.Task

  alias Firmowid.Invoicing.Matching.Training

  @requirements ["app.config"]

  @model_path "lib/firmowid/invoicing/matching/model.json"

  @impl Mix.Task
  def run(args) do
    {options, []} = OptionParser.parse!(args, strict: [write: :boolean, database_url: :string])

    # Queries of a copy of production stay out of the output.
    Logger.configure(level: :warning)

    {:ok, _started} = Application.ensure_all_started([:ash_postgres, :cachex, :ex_money])
    {:ok, _pid} = Firmowid.Repo.start_link(repo_options(options[:database_url]))
    {:ok, _pid} = Cachex.start_link(:currencies)

    training = Training.run()
    Mix.shell().info(report(training))

    if options[:write] do
      File.write!(@model_path, Training.encode(training.model, training.threshold))
      Mix.shell().info("\nWrote #{@model_path}")
    end
  end

  defp repo_options(nil), do: [parameters: [default_transaction_read_only: "on"]]
  defp repo_options(url), do: [{:url, url} | repo_options(nil)]

  defp report(training) do
    pairs = training.decisions |> Enum.map(&length(&1.pairs)) |> Enum.sum()
    organizations = training.decisions |> Enum.uniq_by(& &1.organization_id) |> length()

    """
    Decisions: #{length(training.decisions)} invoices, #{pairs} pairs, #{organizations} organizations

    Held-out decisions, right/wrong. "Proposed" reaches the inbox, "linked" asks nobody.

    #{Enum.map_join(training.evaluations, "\n", &evaluation/1)}#{in_use_note(training.evaluations)}

    Weights of the trained model, on all decisions:

    #{weights(training.model)}

    Automatic threshold: #{training.threshold}

    Wrong pairs with the highest held-out scores (check that a person would call them wrong too):

    #{Enum.map_join(training.worst, "\n", &worst/1)}\
    """
  end

  defp in_use_note(evaluations) do
    if Enum.any?(evaluations, &(&1.model == :in_use)),
      do: "",
      else: "\n\nThe model in use weighs a feature that is gone, so compare with a report made before the change."
  end

  defp evaluation(%{result: result} = evaluation) do
    model =
      case evaluation do
        %{model: :in_use} -> "in use"
        %{folds: folds} -> "trained, by #{folds}"
      end

    {proposed, wrongly_proposed} = result.proposed
    {linked, wrongly_linked} = result.linked

    String.pad_trailing(model, 26) <>
      String.pad_trailing(to_string(evaluation.kind), 7) <>
      String.pad_trailing("best first #{result.best_first}/#{result.paid}", 24) <>
      String.pad_trailing("proposed #{proposed}/#{wrongly_proposed}", 20) <>
      "linked #{linked}/#{wrongly_linked}"
  end

  defp weights(model) do
    model.features
    |> Enum.zip(model.weights)
    |> Kernel.++(bias: model.bias)
    |> Enum.map_join("\n", fn {name, weight} ->
      String.pad_trailing(to_string(name), 68) <> to_string(Float.round(weight, 3))
    end)
  end

  defp worst({score, decision, pair}) do
    "#{score |> Float.round(4) |> to_string() |> String.pad_trailing(7)} #{decision.kind} " <>
      "invoice #{decision.invoice_id} transaction #{pair.transaction_id}"
  end
end
