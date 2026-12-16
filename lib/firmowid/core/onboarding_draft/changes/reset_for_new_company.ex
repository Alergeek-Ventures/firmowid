defmodule Firmowid.Core.OnboardingDraft.Changes.ResetForNewCompany do
  @moduledoc """
  Drops what a draft knows of the company it was made for when its NIP changes: the answers of the later
  steps (industry, hourly billing, VAT exemption) and the bank, which are that company's. The KSeF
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
        :bills_hourly,
        :vat_exemption_type,
        :vat_exemption_basis,
        :bank_requisition_id
      ])
      |> Ash.Changeset.force_change_attribute(:bank_state, :none)
      |> Ash.Changeset.force_change_attribute(:last_step, :company)
    else
      changeset
    end
  end

  defp forget(changeset, attributes),
    do: Enum.reduce(attributes, changeset, &Ash.Changeset.force_change_attribute(&2, &1, nil))
end
