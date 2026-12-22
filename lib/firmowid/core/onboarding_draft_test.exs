defmodule Firmowid.Core.OnboardingDraftTest do
  use Firmowid.DataCase, async: true

  import Ecto.Query
  import Firmowid.AccountsFixtures

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Token
  alias Firmowid.OnboardingFixtures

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
      OnboardingFixtures.onboarding_draft!(%{
        token: @token,
        nip: "9991792098",
        name: "Acme Sp. z o.o.",
        address: "ul. Przykładowa 1, Warszawa",
        legal_form: :limited_company,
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

  test "the industry of the company the draft founds follows from the PKD" do
    for {activity, industry} <- [
          {"62.01.Z Programowanie", :services},
          {"56.10.A Restauracje", :gastronomy},
          {"47.11.Z Sprzedaż detaliczna", :retail},
          {nil, :services}
        ] do
      user = user_fixture()

      draft =
        OnboardingFixtures.onboarding_draft!(%{
          nip: "9991792098",
          name: "Acme Sp. z o.o.",
          address: "ul. Przykładowa 1, Warszawa",
          registry_snapshot: activity && %{"activity" => activity},
          last_step: :plan
        })

      assert {:ok, %{organization: organization}} =
               Core.finalize_onboarding_draft(draft.id, user, actor: user)

      assert organization.industry == industry
    end
  end

  test "a page left open on a later step does not record it for a draft taken back to its first step" do
    draft =
      OnboardingFixtures.onboarding_draft!(%{
        token: @token,
        nip: "9991792098",
        last_step: :bank
      })

    # Another window changes the NIP: the draft goes back to its first step.
    Core.update_onboarding_draft!(draft, %{nip: "5261040828", step: :company})

    # The window left on the bank step goes on to the plan with what it read before.
    assert {:error, _stale} = Core.update_onboarding_draft(draft, %{step: :plan})
    assert %{last_step: :company} = Core.get_onboarding_draft!(@token)
  end

  test "a page left open on the NIP step takes the draft back from where another window got it" do
    draft = Core.start_onboarding_draft!(%{token: @token, nip: "9991792098"})

    # Another window goes on, answers and skips KSeF.
    draft
    |> Core.update_onboarding_draft!(%{display_name: "Acme"})
    |> Core.skip_onboarding_ksef!()

    # The NIP step left open since the first answer saves another company.
    Core.update_onboarding_draft!(draft, %{nip: "5261040828", step: :company})

    assert %{last_step: :company, ksef_state: :skipped} =
             Core.get_onboarding_draft!(@token)
  end

  test "a page left open on a step does not skip it for a draft another window took back" do
    draft =
      OnboardingFixtures.onboarding_draft!(%{
        token: @token,
        nip: "9991792098",
        last_step: :bank
      })

    Core.update_onboarding_draft!(draft, %{nip: "5261040828", step: :company})

    assert {:error, _stale} = Core.skip_onboarding_bank(draft)
    assert %{last_step: :company, bank_state: :none} = Core.get_onboarding_draft!(@token)
  end

  test "a second window that saves the same new NIP keeps the answers the first one gave since" do
    draft = Core.start_onboarding_draft!(%{token: @token, nip: "9991792098"})

    draft
    |> Core.update_onboarding_draft!(%{nip: "5261040828", step: :company})
    |> Core.skip_onboarding_ksef!()

    assert {:error, _stale} =
             Core.update_onboarding_draft(draft, %{nip: "5261040828", step: :company})

    assert %{last_step: :ksef, ksef_state: :skipped} = Core.get_onboarding_draft!(@token)
  end

  test "a page left open on another company does not correct the company the draft has now" do
    draft =
      Core.start_onboarding_draft!(%{token: @token, nip: "9991792098", name: "Acme Sp. z o.o."})

    Core.update_onboarding_draft!(draft, %{
      nip: "5261040828",
      name: "Beta Sp. z o.o.",
      step: :company
    })

    assert {:error, _stale} =
             Core.update_onboarding_draft(draft, %{
               nip: draft.nip,
               name: "Acme S.A.",
               step: :company
             })

    assert %{nip: "5261040828", name: "Beta Sp. z o.o."} = Core.get_onboarding_draft!(@token)
  end
end
