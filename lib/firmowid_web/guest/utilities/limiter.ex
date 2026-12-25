defmodule FirmowidWeb.Guest.Utilities.Limiter do
  @moduledoc """
  Limits what people without an account may use, since the same server and Gotenberg serve the
  customers. The counts live in memory: a restart starts them from zero. The app runs on a single
  node, so one table holds every count.
  """
  use Hammer, backend: :ets

  alias FirmowidWeb.Infrastructure.Utilities.ClientIp

  @pdfs_per_address_an_hour 30
  @pdfs_a_minute 20
  @pdfs_an_hour 300

  # An assistant's calls come from its maker's servers, so one address stands for many people.
  @calls_per_address_a_minute 600

  @doc "Counts one PDF for the visitor and says whether it may be made."
  @spec allow_pdf?(Plug.Conn.t()) :: boolean()
  def allow_pdf?(conn) do
    allowed?("pdf:" <> address(conn), to_timeout(hour: 1), @pdfs_per_address_an_hour) and
      allowed?("pdfs a minute", to_timeout(minute: 1), @pdfs_a_minute) and
      allowed?("pdfs an hour", to_timeout(hour: 1), @pdfs_an_hour)
  end

  @doc "Counts one request to the MCP server and says whether it may be answered."
  @spec allow_call?(Plug.Conn.t()) :: boolean()
  def allow_call?(conn), do: allowed?("call:" <> address(conn), to_timeout(minute: 1), @calls_per_address_a_minute)

  defp allowed?(key, period, limit), do: match?({:allow, _count}, hit(key, period, limit))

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
