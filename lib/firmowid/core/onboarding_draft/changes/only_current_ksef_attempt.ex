defmodule Firmowid.Core.OnboardingDraft.Changes.OnlyCurrentKsefAttempt do
  @moduledoc """
  Lets an update of a draft go through only while the KSeF attempt named by the `attempt` argument is the one under way.

  The condition is part of the update itself, so an attempt the visitor gave up in the meantime cannot write
  its outcome over the draft, and neither can it over a new attempt. A draft and a job from before attempts were
  marked have none (`nil`), and still match each other.
  """
  use Ash.Resource.Change

  require Ash.Expr

  @impl true
  def change(changeset, _opts, _context) do
    attempt = Ash.Changeset.get_argument(changeset, :attempt)

    condition =
      if is_nil(attempt),
        do: Ash.Expr.expr(ksef_state == :connecting and is_nil(ksef_attempt)),
        else: Ash.Expr.expr(ksef_state == :connecting and ksef_attempt == ^attempt)

    Ash.Changeset.filter(changeset, condition)
  end
end
