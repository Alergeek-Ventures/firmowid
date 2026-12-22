defmodule Firmowid.Repo.Migrations.MoveOnboardingDraftsOffTheIndustryStep do
  @moduledoc """
  The sign-up flow no longer has an industry step (the VAT status is asked on the NIP step, and the
  industry follows from the PKD), so `Firmowid.Core.OnboardingDraft.Steps` does not know `:industry`
  any more. A draft that stopped there is taken back to the NIP step, the last one it has been
  through before; what it holds (the company, the VAT answers) stays, and the visitor goes on to KSeF
  from there.

  A draft without an answer about VAT, begun before the NIP step asked it, goes back to that step
  whatever it had reached, so that the question is not skipped; its answers stay and fill the step.
  An industry the old step saved stays, and the company the draft founds gets it instead of the
  one the PKD suggests.

  Ash generates only the changes of the schema, so this is written by hand, as the data migrations
  before it.
  """

  use Ecto.Migration

  def up do
    execute("UPDATE onboarding_drafts SET last_step = 'company' WHERE last_step = 'industry'")

    execute(
      "UPDATE onboarding_drafts SET last_step = NULL WHERE is_vat_payer IS NULL AND founded_organization_id IS NULL"
    )
  end

  def down, do: :ok
end
