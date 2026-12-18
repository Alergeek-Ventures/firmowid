defmodule Firmowid.Core.OnboardingDraft.Changes.AsRead do
  @moduledoc """
  Lets a visitor's change of a draft through only while the draft still is what the page read:
  the same company (NIP), not yet founded. A page left open in another window while the draft
  got another NIP, or was handed to its founded company to finish KSeF (`:hand_over`), changes
  nothing: the update is refused (`StaleRecord`), and the page reads the draft again.
  """
  use Ash.Resource.Change

  require Ash.Expr

  @impl true
  def change(changeset, _opts, _context) do
    nip = changeset.data.nip

    condition =
      if is_nil(nip),
        do: Ash.Expr.expr(is_nil(founded_organization_id) and is_nil(nip)),
        else: Ash.Expr.expr(is_nil(founded_organization_id) and nip == ^nip)

    Ash.Changeset.filter(changeset, condition)
  end
end
