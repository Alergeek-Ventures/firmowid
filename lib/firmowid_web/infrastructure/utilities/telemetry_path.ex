defmodule FirmowidWeb.Infrastructure.Utilities.TelemetryPath do
  @moduledoc """
  Sanitizes a browsing path for server-side telemetry, mirroring
  assets/js/telemetry/privacy.js.

  Only a pathname of this site may pass: no scheme, host, query, hash or credentials. Segments
  that are identifiers or look like an email address are replaced, the segment after a sensitive
  route is dropped, and a path longer than @max_length is cut, so a token or address never
  reaches PostHog.
  """

  @sensitive_routes ~w(resetuj-haslo potwierdz-email zaloguj-kodem rezygnacja-z-nowosci faktura)
  @max_length 200
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i
  @hex_id ~r/\A[0-9a-f]{32}\z/i

  @doc "Returns the sanitized pathname, or nil for anything that is not a path on this site."
  @spec sanitize(term()) :: String.t() | nil
  def sanitize(value) when is_binary(value) do
    if String.starts_with?(value, "/") and not String.starts_with?(value, "//") do
      value
      |> String.split(["?", "#"], parts: 2)
      |> hd()
      |> redact()
      |> String.slice(0, @max_length)
    end
  end

  def sanitize(_value), do: nil

  @doc """
  Returns the sanitized path a LiveView was reached from, read from its connect params. After a
  live navigation document.referrer still points at the first document, so the socket's
  _live_referer (the page it navigated from) wins when the browser sends one.
  """
  @spec referrer_path(map()) :: String.t() | nil
  def referrer_path(params) do
    live_referer_path(params["_live_referer"]) || sanitize(params["referrer_path"])
  end

  defp live_referer_path(url) when is_binary(url) do
    if String.starts_with?(url, "/") do
      sanitize(url)
    else
      case URI.parse(url) do
        %URI{scheme: scheme, host: host, path: path}
        when scheme in ["http", "https"] and is_binary(host) and is_binary(path) ->
          sanitize(path)

        _uri ->
          nil
      end
    end
  end

  defp live_referer_path(_url), do: nil

  defp redact(pathname) do
    {segments, _redacting?} =
      pathname
      |> String.split("/")
      |> Enum.map_reduce(false, &classify/2)

    Enum.join(segments, "/")
  end

  defp classify(segment, true) when segment != "", do: {":redacted", false}
  defp classify(_segment, true), do: {"", false}

  defp classify(segment, false) do
    decoded = decode(segment)

    cond do
      String.downcase(decoded) in @sensitive_routes -> {segment, true}
      email_like?(decoded) or email_like?(segment) -> {":redacted", false}
      Regex.match?(@uuid, decoded) or Regex.match?(@hex_id, decoded) -> {":id", false}
      true -> {segment, false}
    end
  end

  defp email_like?(segment) do
    decoded = String.downcase(segment)
    String.contains?(decoded, "@") or String.contains?(decoded, "%40")
  end

  defp decode(segment) do
    URI.decode(segment)
  rescue
    _ -> segment
  end
end
