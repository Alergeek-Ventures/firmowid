defmodule Firmowid.Core.User.Changes.RevokeAuthenticationOnPasswordChangeTest do
  use ExUnit.Case, async: true

  alias Ash.Resource.Change.Context
  alias Firmowid.Core.User
  alias Firmowid.Core.User.Changes.RevokeAuthenticationOnPasswordChange

  require Ash.Expr

  test "an atomic update that sets a password runs non-atomically" do
    changeset =
      %User{id: Ash.UUIDv7.generate()}
      |> Ash.Changeset.new()
      |> Ash.Changeset.atomic_update(:hashed_password, Ash.Expr.expr("hash"))

    assert {:not_atomic, _reason} =
             RevokeAuthenticationOnPasswordChange.atomic(changeset, [], %Context{})
  end

  test "an atomic update that sets no password stays atomic" do
    changeset = Ash.Changeset.new(%User{id: Ash.UUIDv7.generate()})

    assert {:ok, ^changeset} =
             RevokeAuthenticationOnPasswordChange.atomic(changeset, [], %Context{})
  end
end
