defmodule Firmowid.Invoicing.Changes.GenerateShareToken do
  @moduledoc """
  Ash change that generates a share token for a sales invoice: a 32-byte cryptographically secure
  random one, unless the invoice has one already.

  The database decides whether it has: of two requests that both read the invoice without a token,
  the second gets the token the first one saved.
  """
  use Ash.Resource.Change

  import Ash.Expr, only: [expr: 1]

  @token_bytes 32

  @impl true
  def change(changeset, _opts, _context) do
    token =
      @token_bytes
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    Ash.Changeset.atomic_update(changeset, :share_token, expr(share_token || ^token))
  end
end
