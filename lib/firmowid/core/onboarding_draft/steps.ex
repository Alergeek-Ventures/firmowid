defmodule Firmowid.Core.OnboardingDraft.Steps do
  @moduledoc """
  The steps of `Firmowid.Core.OnboardingDraft`, in order, and how far a draft has got through them.

  `last_step` names the furthest step the visitor has been through. `:create` sets `:company`;
  the `step` of `:update` and the skips of KSeF and the bank move it on one step at a time and
  never back (`Firmowid.Core.OnboardingDraft.Changes.ReachStep`). Only another NIP takes it back to
  `:company` (`Firmowid.Core.OnboardingDraft.Changes.ResetForNewCompany`).
  """

  @steps [:company, :ksef, :bank, :plan]

  @type step :: :company | :ksef | :bank | :plan

  @doc "The steps a draft goes through, in order."
  @spec all() :: [step()]
  def all, do: @steps

  @doc """
  Whether the visitor of `draft` has been through `step`; `nil` (no step) is always behind.
  """
  @spec reached?(%{last_step: step() | nil} | nil, step() | nil) :: boolean()
  def reached?(_draft, nil), do: true
  def reached?(nil, _step), do: false
  def reached?(%{last_step: nil}, _step), do: false
  def reached?(%{last_step: last_step}, step), do: index(last_step) >= index(step)

  @doc "The first step the visitor of `draft` has not been through; the last one once all are behind."
  @spec current(%{last_step: step() | nil} | nil) :: step()
  def current(draft), do: Enum.find(@steps, :plan, &(not reached?(draft, &1)))

  @doc "`step` and the steps after it: the `last_step` of a draft that has been through `step`."
  @spec from(step()) :: [step()]
  def from(step), do: Enum.drop(@steps, index(step))

  @doc "The step before `step`, `nil` for the first."
  @spec before(step()) :: step() | nil
  def before(step), do: if(index(step) > 0, do: Enum.at(@steps, index(step) - 1))

  defp index(step), do: Enum.find_index(@steps, &(&1 == step)) || raise(ArgumentError, "no step #{inspect(step)}")
end
