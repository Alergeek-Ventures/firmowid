defmodule Firmowid.OnboardingFixtures do
  @moduledoc """
  Test helpers for drafts of the sign-up flow in a given state. The draft's actions let a state
  come only from the one before it (see `Firmowid.Core.OnboardingDraft`), so a test that starts
  in the middle of the flow writes the draft as it would stand there.
  """

  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Token

  @doc """
  Writes a draft with `attrs`, which may hold any attribute (`last_step`, `ksef_state`,
  `bank_state`, ...) and the `token` that opens it; a token is made when none is given. The
  draft carries its token in the `:token` metadata, as `Core.start_onboarding_draft!/1` does.
  """
  @spec onboarding_draft!(map()) :: OnboardingDraft.t()
  def onboarding_draft!(attrs \\ %{}) do
    {token, attrs} = Map.pop_lazy(Map.new(attrs), :token, &Token.generate/0)

    OnboardingDraft
    |> Ash.Seed.seed!(Map.put(attrs, :token_hash, Token.hash(token)))
    |> Ash.Resource.put_metadata(:token, token)
  end

  @doc "Moves a draft to `attrs` as if the flow had got it there, with no action's checks."
  @spec put_onboarding_draft!(OnboardingDraft.t(), map()) :: OnboardingDraft.t()
  def put_onboarding_draft!(draft, attrs), do: Ash.Seed.update!(draft, attrs)
end
