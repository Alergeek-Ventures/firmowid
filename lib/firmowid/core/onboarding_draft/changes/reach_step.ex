defmodule Firmowid.Core.OnboardingDraft.Changes.ReachStep do
  @moduledoc """
  Records that the visitor has been through a step (see `Firmowid.Core.OnboardingDraft.Steps`).

  A step is reached only from the one before it. The update itself checks that the step before is
  still behind the draft as it stands in the database, not only as the page read it: a page left
  open on a later step of a draft that another window took back to its first step cannot record
  that later step (the update is refused, `StaleRecord`), so the draft never claims steps whose
  answers it does not hold, and the step's other changes (a skip) are refused with it. A window that
  is merely behind another one, further on, does not take the draft back. The step comes from the `step` option, or else from the action's `step`
  argument; without one the change does nothing.
  """
  use Ash.Resource.Change

  alias Firmowid.Core.OnboardingDraft.Steps

  require Ash.Expr

  @impl true
  def change(changeset, opts, _context) do
    reach(changeset, opts[:step] || Ash.Changeset.get_argument(changeset, :step))
  end

  defp reach(changeset, nil), do: changeset

  defp reach(changeset, step) do
    draft = changeset.data

    cond do
      Steps.reached?(draft, step) ->
        still_behind(changeset, Steps.before(step))

      Steps.reached?(draft, Steps.before(step)) ->
        reached = Steps.from(step)

        changeset
        |> Ash.Changeset.atomic_update(
          :last_step,
          Ash.Expr.expr(if last_step in ^reached, do: last_step, else: ^step)
        )
        |> still_behind(Steps.before(step))

      true ->
        Ash.Changeset.add_error(changeset,
          field: :last_step,
          message: "the step before %{step} is not done",
          vars: [step: step]
        )
    end
  end

  defp still_behind(changeset, nil), do: changeset

  defp still_behind(changeset, step) do
    reached = Steps.from(step)
    Ash.Changeset.filter(changeset, Ash.Expr.expr(last_step in ^reached))
  end
end
