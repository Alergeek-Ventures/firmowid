defmodule FirmowidWeb.Infrastructure.Utilities.ClientIp do
  @moduledoc """
  Reads the visitor's address from a request.

  The telemetry proxy forwards browser telemetry to PostHog with the visitor's address. It
  prefers `CF-Connecting-IP`; the first `X-Forwarded-For` entry and then the peer address are
  only fallbacks for requests that do not come through Cloudflare.
  Server events trust only `CF-Connecting-IP`, which our edge sets, so a request without it
  carries no `$ip`; every value is parsed strictly before it leaves the application.
  """

  alias Plug.Conn

  @doc """
  Returns the visitor's address from a valid `CF-Connecting-IP`, or `nil`.

  A server event uses only this header, so a request without it carries no `$ip`.
  """
  @spec from_conn(Conn.t()) :: String.t() | nil
  def from_conn(conn) do
    conn |> first_header("cf-connecting-ip") |> normalize()
  end

  @doc """
  Returns the address the telemetry proxy forwards to PostHog.

  It falls back to the first `X-Forwarded-For` entry and then to the peer address, so
  browser telemetry still has a visitor outside Cloudflare (local development included).
  """
  @spec forwarded(Conn.t()) :: String.t()
  def forwarded(conn) do
    cf_ip = from_conn(conn)
    forwarded_ip = conn |> first_header("x-forwarded-for") |> first_entry() |> normalize()

    cond do
      is_binary(cf_ip) -> cf_ip
      is_binary(forwarded_ip) -> forwarded_ip
      true -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp first_header(conn, name), do: conn |> Conn.get_req_header(name) |> List.first()

  defp first_entry(nil), do: nil

  defp first_entry(value) do
    value |> String.split(",", parts: 2) |> hd() |> String.trim()
  end

  defp normalize(nil), do: nil

  defp normalize(value) when is_binary(value) do
    case :inet.parse_strict_address(String.to_charlist(value)) do
      {:ok, address} -> address |> :inet.ntoa() |> to_string()
      {:error, _reason} -> nil
    end
  end
end
