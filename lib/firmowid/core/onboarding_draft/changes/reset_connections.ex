defmodule Firmowid.Core.OnboardingDraft.Changes.ResetConnections do
  @moduledoc """
  Drops the connection of an onboarding draft that its visitor has left behind.

  A KSeF connection belongs to the NIP it was made for, so a changed NIP voids it; skipping or
  clearing a step voids the connection of that step. The bank connection does not depend on the NIP.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    changeset |> reset_ksef() |> reset_bank()
  end

  defp reset_ksef(changeset) do
    cond do
      Ash.Changeset.changing_attribute?(changeset, :ksef_state) ->
        forget_ksef(changeset)

      Ash.Changeset.changing_attribute?(changeset, :nip) and
          changeset.data.ksef_state in [:connecting, :connected, :failed] ->
        changeset |> forget_ksef() |> Ash.Changeset.force_change_attribute(:ksef_state, :none)

      true ->
        changeset
    end
  end

  defp forget_ksef(changeset) do
    Enum.reduce(
      [:ksef_failure, :ksef_auth_type, :ksef_credentials, :ksef_challenge, :ksef_attempt],
      changeset,
      &Ash.Changeset.force_change_attribute(&2, &1, nil)
    )
  end

  defp reset_bank(changeset) do
    if Ash.Changeset.changing_attribute?(changeset, :bank_state),
      do: Ash.Changeset.force_change_attribute(changeset, :bank_requisition_id, nil),
      else: changeset
  end
end
