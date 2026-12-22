defmodule Firmowid.Core.OnboardingDraft.Account do
  @moduledoc """
  The actions by which an account reaches its own draft of `Firmowid.Core.OnboardingDraft` without
  its token: `:own` finds the draft the account left unfinished and `:rekey` gives it a new token
  for the account's browser (see the resource's documentation).
  """
  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Core.OnboardingDraft.Token

  actions do
    read :own do
      description "Finds the actor's newest unexpired draft, the one their account left unfinished."
      get? true

      filter expr(
               user_id == ^actor(:id) and is_nil(founded_organization_id) and
                 last_activity_at > ago(30, :day)
             )

      prepare build(sort: [last_activity_at: :desc], limit: 1)
    end

    update :claim do
      description "Ties a draft nobody owns to the actor's account: whoever began it has signed in with its token."
      accept []
      require_atomic? false
      change set_attribute(:user_id, actor(:id))
      change set_attribute(:last_activity_at, &DateTime.utc_now/0)
    end

    update :rekey do
      description "Gives the draft a new token, which a browser of its account then holds instead of the old one."
      require_atomic? false
      accept []

      argument :token, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 32, max_length: 128]

      change fn changeset, _context ->
        Ash.Changeset.force_change_attribute(
          changeset,
          :token_hash,
          Token.hash(Ash.Changeset.get_argument(changeset, :token))
        )
      end
    end
  end

  policies do
    # Only a draft without an owner, held by its token, becomes someone's. Its new owner may claim it
    # again: two requests of theirs can both have read it before either claimed it.
    policy action(:claim) do
      forbid_unless actor_present()
      authorize_if expr(is_nil(user_id) or user_id == ^actor(:id))
    end

    # The account is the credential of its own draft.
    policy action([:own, :rekey]) do
      authorize_if expr(user_id == ^actor(:id))
    end
  end
end
