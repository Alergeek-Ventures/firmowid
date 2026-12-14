defmodule Firmowid.Core.Services.SignInCodeRateLimiter do
  @moduledoc """
  Counts sign-in code requests and attempts per email address (the User `rate_limit`
  section). The count lives in memory: a restart starts it from zero. The app runs on a
  single node (no `dns_cluster_query` is configured), so one table holds every count.
  """
  use Hammer, backend: :ets

  @doc "The bucket of one address for one sign-in code action."
  @spec key(Ash.ActionInput.t() | Ash.Changeset.t(), map()) :: String.t()
  def key(%{action: %{name: action}, arguments: arguments}, _context) do
    email = arguments |> Map.get(:email) |> to_string() |> String.downcase()
    "#{action}:#{email}"
  end
end
