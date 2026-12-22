defmodule Firmowid.Core.User.Changes.SetPendingPassword do
  @moduledoc """
  Gives an account the sign-in code creates the password its visitor chose before asking for it.

  The hash comes in the private context of the action (`:pending_password`, with the address it was
  chosen for), which only the server sets and an inspected changeset leaves out. It is part of the insert: the upsert of
  `:sign_in_with_otp` writes nothing to an account that exists, so this never replaces a password,
  and no update follows that would end the session just issued.
  """
  use Ash.Resource.Change

  @doc false
  @impl true
  def change(
        %{context: %{private: %{pending_password: %{email: email, hashed_password: hash}}}} = changeset,
        _opts,
        _context
      ) do
    address = changeset |> Ash.Changeset.get_argument(:email) |> to_string() |> String.downcase()

    if address == email,
      do: Ash.Changeset.force_change_attribute(changeset, :hashed_password, hash),
      else: changeset
  end

  def change(changeset, _opts, _context), do: changeset
end
