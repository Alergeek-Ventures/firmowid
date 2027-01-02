defmodule Firmowid.Core.OnboardingDraft.Changes.ResetForNewCompany do
  @moduledoc """
  Drops what a draft knows of the company it was made for when its NIP changes: the industry (a new
  one follows from the new company's PKD) and the bank, which are that company's. The VAT status is not
  dropped: the NIP step saves it together with the NIP. The KSeF
  connection goes with the NIP too (see `Firmowid.Core.OnboardingDraft.Changes.ResetConnections`). The
  visitor's address stays. The draft goes back to the first step, so the steps are taken again.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    if is_binary(changeset.data.nip) and Ash.Changeset.changing_attribute?(changeset, :nip) do
      changeset
      |> forget([
        :industry,
        :bank_requisition_id,
        :bank_institution_id
      ])
      |> Ash.Changeset.atomic_update(:bank_state, :none)
      |> Ash.Changeset.atomic_update(:last_step, :company)
    else
      changeset
    end
  end

  # Written into the update whatever the page read, as `ResetConnections` does: a page left open
  # while another window went on still takes the draft back.
  defp forget(changeset, attributes), do: Enum.reduce(attributes, changeset, &Ash.Changeset.atomic_update(&2, &1, nil))
end
