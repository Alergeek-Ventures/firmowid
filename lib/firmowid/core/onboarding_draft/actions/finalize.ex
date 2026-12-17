defmodule Firmowid.Core.OnboardingDraft.Actions.Finalize do
  @moduledoc """
  Founds the company a visitor described in their onboarding draft, with the signed-in
  `user` as its owner, and deletes the draft. It runs in one transaction, so a failure leaves
  the draft as it was.

  The draft is read and deleted as the `:onboarding_link` system actor, because the visitor
  who opens a link in another browser has no cookie to find it by. An organization is founded
  as the user, with their own policies. A company may be founded more than once, by anyone, so its
  NIP is not checked against the existing ones.

  The company gets the KSeF and bank connections of the draft in the same transaction (see
  `Firmowid.Core.OnboardingDraft.Connections`); both only save what the draft holds and leave the
  requests to the jobs that run once the transaction commits. A KSeF connection that has not
  finished yet cannot be handed over: the draft stays, marked with the company, and the
  connection job hands it over when KSeF answers.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Connections
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Organization.Components.CompanyCard

  @impl true
  def run(input, _opts, %{actor: %{id: actor_id} = actor}) do
    %{draft_id: draft_id, user: user} = input.arguments
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_link}, tenant: nil}

    # The company's owner is the signed-in actor: a `user` that is another account owns nothing.
    # The draft row stays locked until the transaction ends, so a KSeF connection finishing now
    # waits for it and then sees whether the company was founded (see `OnboardingConnectionWorker`).
    with true <- user.id == actor_id,
         {:ok, %OnboardingDraft{} = draft} <-
           Core.get_onboarding_draft_by_id(draft_id,
             scope: scope,
             query: Ash.Query.lock(OnboardingDraft, :for_update)
           ) do
      found(draft, actor, scope)
    else
      false -> {:ok, %{error: :not_yours}}
      {:ok, nil} -> {:ok, %{error: :incomplete}}
    end
  end

  defp found(%OnboardingDraft{user_id: owner} = draft, user, scope) when owner in [nil, user.id] do
    if complete?(draft),
      do: found_organization(draft, user, scope),
      else: {:ok, %{error: :incomplete}}
  end

  defp found(_draft, _user, _scope), do: {:ok, %{error: :not_yours}}

  defp complete?(draft), do: draft.last_step == :plan and not is_nil(draft.industry) and not is_nil(draft.nip)

  defp found_organization(draft, user, scope) do
    with {:ok, organization} <- Core.create_organization(attrs(draft, user), actor: user),
         :ok <- Connections.attach_ksef(draft, organization.id),
         :ok <- Connections.attach_bank(draft, organization.id),
         :ok <- finish(draft, organization, scope) do
      complete_onboarding(user, organization)

      {:ok, %{organization: organization, ksef_state: draft.ksef_state, bank_state: draft.bank_state}}
    end
  end

  # The sign-up flow has taken the details, the industry and the connections the first steps ask for, so the
  # onboarding is over once the company exists: the owner goes straight into the app, and what they skipped
  # they connect in the company settings. The welcome email, queued by `start_onboarding`, then leads there.
  # No analytics here: the caller captures the founding after this transaction commits, so the
  # onboarding_started notifier (delivered at commit) reaches PostHog first
  # (see Firmowid.Analytics.capture_onboarding_founded/4).
  defp complete_onboarding(user, organization) do
    scope = Scope.new!(Core.load_member(user, organization.id), organization.id)
    Core.complete_organization_onboarding!(organization, scope: scope)
  end

  defp finish(%OnboardingDraft{ksef_state: :connecting} = draft, organization, scope) do
    with {:ok, _draft} <- Core.hand_over_onboarding_draft(draft, organization.id, scope: scope),
         do: :ok
  end

  defp finish(draft, _organization, scope), do: Core.destroy_onboarding_draft(draft, scope: scope)

  # A plan is not chosen: a new company starts on the Free plan. Like a company made in the app,
  # it gets the welcome email and the first steps, which show what the sign-up already connected.
  defp attrs(draft, user) do
    Map.reject(
      %{
        name: draft.name,
        # The name the app shows: what the visitor left in the field (blank: the company's full name stands,
        # as in the old sign-up), or, for a draft that has none, the name without its legal form.
        display_name: display_name(draft),
        nip: draft.nip,
        address: draft.address,
        legal_form: draft.legal_form,
        industry: draft.industry,
        bills_hourly: draft.bills_hourly,
        is_vat_payer: draft.is_vat_payer,
        vat_exemption_type: vat_exemption_type(draft),
        vat_exemption_basis: draft.vat_exemption_basis,
        invoice_email: contact_email(draft, user),
        owner_name: owner_name(user),
        start_onboarding: true
      },
      fn {_key, value} -> is_nil(value) end
    )
  end

  defp display_name(%{display_name: nil, name: name}), do: CompanyCard.suggested_display_name(name)

  defp display_name(%{display_name: ""}), do: nil
  defp display_name(%{display_name: display_name}), do: display_name

  # A company that is not a VAT payer is exempt, as the first steps of the app assume: without a
  # chosen basis it is the small-business exemption of art. 113, the one they default to.
  defp vat_exemption_type(%{is_vat_payer: false, vat_exemption_type: nil}), do: :art_113
  defp vat_exemption_type(draft), do: draft.vat_exemption_type

  # The account may carry another address than the visitor gave in the steps (Google's): the one
  # from the steps stays with the company as the address its clients write to.
  defp contact_email(%{email: nil}, _user), do: nil

  defp contact_email(draft, user) do
    email = to_string(draft.email)
    if String.downcase(email) == String.downcase(to_string(user.email)), do: nil, else: email
  end

  # The visitor was never asked their name; the member carries the address's local part until
  # they set one in their profile.
  defp owner_name(user), do: user.email |> to_string() |> String.split("@") |> hd()
end
