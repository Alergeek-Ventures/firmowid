defmodule Firmowid.Core.OnboardingDraftTest do
  use Firmowid.DataCase, async: true

  import Ecto.Query
  import Firmowid.AccountsFixtures

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Token

  @token String.duplicate("a", 43)

  test "a draft is opened only by its token" do
    Core.start_onboarding_draft!(%{token: @token, nip: "9991792098"})

    assert {:ok, %{nip: "9991792098"}} = Core.get_onboarding_draft(@token)
    assert {:ok, nil} = Core.get_onboarding_draft(String.duplicate("b", 43))
  end

  test "a draft nobody changed for 30 days is gone" do
    draft = Core.start_onboarding_draft!(%{token: @token, nip: "9991792098"})

    Firmowid.Repo.update_all(
      from(d in OnboardingDraft, where: d.token_hash == ^Token.hash(@token)),
      set: [last_activity_at: DateTime.shift(DateTime.utc_now(), day: -31)]
    )

    assert {:ok, nil} = Core.get_onboarding_draft(@token)
    assert [%{id: id}] = Core.list_expired_onboarding_drafts!(authorize?: false)
    assert id == draft.id

    # The visitor's cookie still holds the token: their first answer starts a draft again.
    fresh = Core.start_onboarding_draft!(%{token: @token, nip: "5261040828"})
    assert fresh.id != draft.id
    assert {:ok, %{nip: "5261040828"}} = Core.get_onboarding_draft(@token)
  end

  test "the kind of VAT exemption and its legal basis chosen in the steps reach the company the draft founds" do
    user = user_fixture()

    draft =
      Core.start_onboarding_draft!(%{
        token: @token,
        nip: "9991792098",
        name: "Acme Sp. z o.o.",
        address: "ul. Przykładowa 1, Warszawa",
        legal_form: :limited_company,
        email: "biuro@example.com",
        industry: :services,
        bills_hourly: false,
        is_vat_payer: false,
        vat_exemption_type: :other,
        vat_exemption_basis: "Art. 43 ust. 1 pkt 19 ustawy o VAT",
        last_step: :plan
      })

    assert {:ok, %{organization: organization}} =
             Core.finalize_onboarding_draft(draft.id, user, actor: user)

    assert %{
             is_vat_payer: false,
             vat_exemption_type: :other,
             vat_exemption_basis: "Art. 43 ust. 1 pkt 19 ustawy o VAT"
           } =
             Core.get_organization!(organization.id, authorize?: false)
  end
end
