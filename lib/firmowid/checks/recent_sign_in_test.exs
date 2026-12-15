defmodule Firmowid.Checks.RecentSignInTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Checks.RecentSignIn
  alias Firmowid.Core.User

  # The check reads only the actor's token_claims metadata, so a bare %User{}
  # with metadata put on it is the actor the app builds from a session token.
  defp actor_with_claims(claims) do
    Ash.Resource.put_metadata(%User{}, :token_claims, claims)
  end

  test "the matrix of session claims" do
    now = System.system_time(:second)

    cases = [
      {"no token claims metadata", %User{}, false},
      {"token claims without iat", actor_with_claims(%{"exp" => now + 3600}), false},
      {"signed in just now", actor_with_claims(%{"iat" => now}), true},
      # Not exactly 600: a second may tick between now and the check.
      {"signed in 590 seconds ago", actor_with_claims(%{"iat" => now - 590}), true},
      {"signed in 601 seconds ago", actor_with_claims(%{"iat" => now - 601}), false},
      {"remembered session, fresh iat", actor_with_claims(%{"iat" => now, "remembered" => true}), false},
      {"impersonated session, fresh iat", actor_with_claims(%{"iat" => now, "impersonator_id" => Ash.UUID.generate()}),
       false},
      {"no actor", nil, false}
    ]

    for {name, actor, expected} <- cases do
      assert RecentSignIn.match?(actor, %{}, []) == expected,
             "#{name}: expected #{inspect(expected)}"
    end
  end
end
