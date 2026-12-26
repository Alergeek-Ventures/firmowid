defmodule Mix.Tasks.Matching.Train do
  @shortdoc "Trains the invoice matching model on a local database"

  @moduledoc """
  Trains the model that matches invoices to bank transactions on the decisions of some organizations,
  checks it on those of others, and compares it with the model in use
  (`Firmowid.Invoicing.Matching.Training`).

      mix matching.train --learn-from <id>
      mix matching.train --learn-from <id> --check-on <id> --database-url <url>
      mix matching.train --learn-from <id> --check-on <id> --database-url <url> --write

  Both options name an organization and can repeat. Those in `--check-on` move no weight: they tell
  how the model does in a company it has not seen, and can only raise the automatic threshold. A database may hold companies
  whose data nobody allowed to use, so none is taken by default.

  Without `--database-url` it reads the development database of this worktree. An environment
  variable would not do: `.env.worktree` overrides `DATABASE_URL`.

  Without `--write` it only reports. With it, it writes `lib/firmowid/invoicing/matching/model.json`,
  which the application compiles in.

  The database is only read, in read-only transactions, and the application is not started, so none
  of the jobs waiting in a copy of production runs. The report holds counts and record ids, and those
  of a copy of production never go to this public repository (the matching-training skill).
  """

  use Mix.Task

  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.Matching.Training

  @requirements ["app.config"]

  @model_path "lib/firmowid/invoicing/matching/model.json"

  @impl Mix.Task
  def run(args) do
    {options, []} =
      OptionParser.parse!(args,
        strict: [learn_from: :keep, check_on: :keep, write: :boolean, database_url: :string]
      )

    learn_from = organization_ids(options, :learn_from)
    check_on = organization_ids(options, :check_on)

    if learn_from == [],
      do: Mix.raise("Name each organization the model may learn from: --learn-from <id>")

    if check_on -- learn_from != check_on,
      do: Mix.raise("An organization the model learns from cannot check it")

    # Queries of a copy of production stay out of the output.
    Logger.configure(level: :warning)

    {:ok, _started} = Application.ensure_all_started([:ash_postgres, :cachex, :ex_money])
    {:ok, _pid} = Firmowid.Repo.start_link(repo_options(options[:database_url]))
    {:ok, _pid} = Cachex.start_link(:currencies)

    training = Training.run(learn_from, check_on)
    Mix.shell().info(report(training))

    if options[:write] do
      File.write!(@model_path, Training.encode(training.model, training.threshold))
      Mix.shell().info("\nWrote #{@model_path}")
    end
  end

  defp organization_ids(options, name),
    do: options |> Keyword.get_values(name) |> Enum.map(&Ecto.UUID.cast!/1) |> Enum.uniq()

  defp repo_options(nil), do: [parameters: [default_transaction_read_only: "on"]]
  defp repo_options(url), do: [{:url, url} | repo_options(nil)]

  defp report(training) do
    """
    Learned from: #{count(training.learned)}
    Checked on: #{count(training.checked)}

    Held-out decisions, right/wrong. "Proposed" reaches the inbox, "linked" asks nobody.
    "Unsafe" counts the wrong pairs above the automatic threshold: linked when the right one is not there
    yet. A trained model has none, as its threshold is set above them.
    "Worst wrong" is the highest score of a wrong pair, to compare with the threshold.

    #{Enum.map_join(training.evaluations, "\n", &evaluation/1)}#{in_use_note(training.evaluations)}#{unseen_note(training.evaluations)}

    Weights of the trained model, on all decisions it learned from:

    #{weights(training.model)}

    Automatic threshold: #{training.threshold}, in use #{RegressionPredictor.auto_match_threshold()}#{lower_note(training.threshold)}

    Unsafe pairs of the model in use:

    #{Enum.map_join(training.unsafe, "\n", &worst(&1, training.checked))}

    Wrong pairs with the highest held-out scores (check that a person would call them wrong too):

    #{Enum.map_join(training.worst, "\n", &worst(&1, training.checked))}\
    """
  end

  defp in_use_note(evaluations) do
    if Enum.any?(evaluations, &(&1.model == :in_use)),
      do: "",
      else: "\n\nThe model in use weighs a feature that is gone, so compare with a report made before the change."
  end

  defp lower_note(threshold) do
    if threshold < RegressionPredictor.auto_match_threshold(),
      do: "\nLower than the one in use: show the owner what both models link, right and wrong, before it ships.",
      else: ""
  end

  defp unseen_note(evaluations) do
    if Enum.any?(
         evaluations,
         &(&1.model == :trained and &1.judged_by in [:organization, :checked])
       ),
       do: "",
       else: "\n\nHow the model does in a company it has not seen is not measured."
  end

  defp count(decisions) do
    pairs =
      decisions
      |> Enum.flat_map(&(&1.pairs ++ &1.wrong_pairs))
      |> Enum.uniq_by(&{&1.invoice_id, &1.transaction_id})
      |> length()

    organizations = decisions |> Enum.uniq_by(& &1.organization_id) |> length()

    "#{organizations} organizations, #{length(decisions)} invoices, #{pairs} pairs"
  end

  defp evaluation(%{result: result} = evaluation) do
    model =
      case evaluation do
        %{model: :in_use, judged_by: :learned} -> "in use"
        %{model: :in_use, judged_by: by} -> "in use, #{by}"
        %{judged_by: by} when by in [:invoice, :organization] -> "trained, by #{by}"
        %{judged_by: by} -> "trained, #{by}"
      end

    {proposed, wrongly_proposed} = result.proposed
    {linked, wrongly_linked} = result.linked

    String.pad_trailing(model, 26) <>
      String.pad_trailing(to_string(evaluation.kind), 7) <>
      String.pad_trailing("best first #{result.best_first}/#{result.paid}", 24) <>
      String.pad_trailing("proposed #{proposed}/#{wrongly_proposed}", 20) <>
      String.pad_trailing("linked #{linked}/#{wrongly_linked}", 18) <>
      String.pad_trailing("unsafe #{result.unsafe}", 12) <>
      if(result.worst, do: "worst wrong #{Float.round(result.worst, 6)}", else: "")
  end

  defp weights(model) do
    model.features
    |> Enum.zip(model.weights)
    |> Kernel.++(bias: model.bias)
    |> Enum.map_join("\n", fn {name, weight} ->
      String.pad_trailing(to_string(name), 68) <> to_string(Float.round(weight, 3))
    end)
  end

  defp worst({score, decision, pair}, checked) do
    "#{score |> Float.round(6) |> to_string() |> String.pad_trailing(9)} #{pair.kind} " <>
      "invoice #{pair.invoice_id} transaction #{pair.transaction_id}" <>
      if(decision in checked, do: " (checked)", else: "")
  end
end
