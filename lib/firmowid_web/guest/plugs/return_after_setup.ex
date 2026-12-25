defmodule FirmowidWeb.Guest.Plugs.ReturnAfterSetup do
  @moduledoc """
  Leads a new account back to the pro forma it came to save. Signing in returns there by itself, but
  an account without a company founds one first, so the address waits like an AI client's request does.
  """
  @behaviour Plug

  alias Firmowid.Core
  alias Firmowid.Core.User
  alias FirmowidWeb.Guest.Utilities.KeptProForma

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%{assigns: %{current_user: %User{} = user}} = conn, _opts) do
    if is_nil(Core.load_member(user).member),
      do: KeptProForma.return_after_setup(conn),
      else: conn
  end

  def call(conn, _opts), do: conn
end
