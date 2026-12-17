defmodule Firmowid.Assistant.Changes.EnforceQuestionLimit do
  @moduledoc """
  Refuses a question once the organization's plan has no questions to the assistant left this
  month (`Firmowid.Billing.PlanCatalog`: `welcome_monthly_assistant_questions` in the
  organization's welcome period, `monthly_assistant_questions` after it).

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
    organization =
      Core.get_organization!(changeset.tenant, Keyword.put(opts, :load, [:in_welcome_period?]))

    case limit(PlanCatalog.plan!(organization.billing_plan), organization.in_welcome_period?) do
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

  defp limit(rules, true = _welcome?), do: rules.welcome_monthly_assistant_questions
  defp limit(rules, false = _welcome?), do: rules.monthly_assistant_questions
end
