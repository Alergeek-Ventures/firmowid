defmodule Firmowid.Core.Changes.ExpungeExpiredTokens do
  @moduledoc """
  Keeps the token expunger to expired rows and to those the statement locks at once
  (see `Firmowid.Core.Expunge`), so it never waits for a row a connection ending
  holds.
  """

  use Ash.Resource.Change

  import Ash.Expr

  alias Ash.Resource.Change.Context
  alias Firmowid.Core.Expunge

  require Expunge

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.filter(expr(expires_at < now()))
    |> Ash.Changeset.filter(Expunge.only_unlocked("tokens", :jti))
  end

  @doc false
  @impl true
  @spec atomic(Ash.Changeset.t(), keyword(), Context.t()) ::
          {:ok, Ash.Changeset.t()}
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
