defmodule Firmowid.Core.User.Changes.UseAccountEmail do
  @moduledoc """
  Signs in with a code under the address as the account stores it.

  The strategy derives a code's identity from the address: when the code is requested, from
  the stored one of an existing account, and at sign-in from the address sent with the code.
  An address typed in another case, such as with the capital a phone's keyboard adds,
  would never match. So the sign-in looks the account up the way the request does and
  takes its stored address; without an account both sides use the typed one.
  """
  use Ash.Resource.Change

  alias Firmowid.Core.User

  @doc false
  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_argument(changeset, :email) do
      nil -> changeset
      email -> use_stored(changeset, email)
    end
  end

  defp use_stored(changeset, email) do
    %{email: email}
    |> User.query_to_get_by_email(context: %{private: %{ash_authentication?: true}})
    |> Ash.read_one()
    |> case do
      {:ok, %User{email: stored}} -> Ash.Changeset.set_argument(changeset, :email, stored)
      {:ok, nil} -> changeset
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end
end
