defmodule Firmowid.Assistant.Changes.EnforceQuestionLimit do
  @moduledoc """
  Refuses a question once the organization's plan has no questions to the assistant left this
  month (`Firmowid.Billing.PlanCatalog`, `monthly_assistant_questions`).

  Runs before the message is stored, so a refused question leaves nothing behind and no
  answer is queued. Parallel questions may overshoot the limit slightly: nothing locks the
  count.
  """
  use Ash.Resource.Change

  alias Firmowid.Assistant
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, &check(&1, Ash.Context.to_opts(context)))
  end

  defp check(changeset, opts) do
    plan = changeset.tenant |> Core.get_organization!(opts) |> Map.fetch!(:billing_plan)

    case PlanCatalog.plan!(plan).monthly_assistant_questions do
      :unlimited ->
        changeset

      limit ->
        if Assistant.count_questions_this_month(opts) >= limit,
          do:
            Ash.Changeset.add_error(changeset,
              field: :text,
              message: Assistant.question_limit_message()
            ),
          else: changeset
    end
  end
end
