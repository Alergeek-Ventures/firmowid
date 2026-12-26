defmodule FirmowidMcp.Guest.Limiter do
  @moduledoc """
  Counts the requests of people without an account per address, since the same server works for the
  customers. The counts live only in memory: a restart starts them from zero. The app runs on a
  single node, so one table holds every count.
  """
  use Hammer, backend: :ets

  alias FirmowidWeb.Infrastructure.Utilities.ClientIp

  # An assistant's calls come from its maker's servers, so one address stands for many people.
  @requests_a_minute 600

  @doc "Counts one request and says whether it may be answered."
  @spec allow?(Plug.Conn.t()) :: boolean()
  def allow?(conn), do: match?({:allow, _count}, hit(address(conn), to_timeout(minute: 1), @requests_a_minute))

  # A single IPv6 customer gets a whole /64 network, so its first half is what names them.
  defp address(conn) do
    address = ClientIp.forwarded(conn)

    case address |> String.to_charlist() |> :inet.parse_address() do
      # An IPv4 address as the server's IPv6 socket sees it.
      {:ok, {0, 0, 0, 0, 0, 0xFFFF, _g, _h}} ->
        address

      {:ok, {a, b, c, d, _e, _f, _g, _h}} ->
        Enum.map_join([a, b, c, d], ":", &Integer.to_string(&1, 16))

      {:ok, _ipv4} ->
        address
    end
  end
end
