defmodule FirmowidWeb.Infrastructure.Controllers.BankLogo do
  @moduledoc """
  Serves the logo of a bank that GoCardless lists, looked up by the bank's id.

  The bank picker shows these logos: the server asks GoCardless's logo hosts, not
  the browser, so those hosts learn a bank, never which visitor is choosing one, and
  the page needs no new image source in its content security policy.

  The address comes from the institution list GoCardless returned for a country
  (see `Firmowid.Finances.Institution.ForCountry.logo_url/1`), never from the
  request, and only the two hosts that list serves are fetched. An unknown bank, a
  failed fetch or anything but a PNG answers 404.
  """

  use FirmowidWeb, :controller

  alias Firmowid.Finances.Institution.ForCountry

  # The largest logo GoCardless serves today is about 300 kB.
  @max_bytes 1_000_000

  # The picker shows every listed bank at once, so a logo is downloaded once and then
  # kept: tens of logos, typically a few to tens of kB each.
  @logo_expire to_timeout(day: 1)

  # A bank may add or fix a logo, so a failure is remembered only briefly.
  @missing_expire to_timeout(minute: 10)

  @doc "Sends the PNG logo of the bank `id`, or 404."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => institution_id}) do
    with {:ok, logo_url} <- logo_url(institution_id),
         {:ok, png} <- logo(institution_id, logo_url) do
      send_logo(conn, png)
    else
      _missing -> not_found(conn)
    end
  end

  defp logo_url(institution_id) do
    with logo_url when is_binary(logo_url) <- ForCountry.logo_url(institution_id),
         %URI{scheme: "https", port: 443, userinfo: nil, query: nil} = uri <- URI.parse(logo_url),
         true <- logo_path?(uri) do
      {:ok, logo_url}
    else
      _unknown -> :error
    end
  end

  # Only the two hosts the institution list points at, with a path we can fetch as it
  # stands. The address comes from GoCardless, but nothing else is worth asking for.
  defp logo_path?(%URI{host: "cdn-logos.gocardless.com", path: path}), do: safe_path?(path)

  defp logo_path?(%URI{host: "storage.googleapis.com", path: "/gc-prd-institution_icons-production/" <> _ = path}),
    do: safe_path?(path)

  defp logo_path?(_uri), do: false

  defp safe_path?(path) when is_binary(path) do
    not String.contains?(path, "..") and not String.contains?(path, "%")
  end

  defp safe_path?(_path), do: false

  # The courier behind `fetch/3` runs one download for the requests that ask while it
  # is in flight, and a cached logo answers a reload and a restarted node.
  defp logo(institution_id, logo_url) do
    case Cachex.fetch(:institutions, {:logo, institution_id}, fn _key ->
           download_logo(logo_url)
         end) do
      {:ok, :missing} -> :error
      {:commit, :missing} -> :error
      {:ok, png} -> {:ok, png}
      {:commit, png} -> {:ok, png}
      {:error, _reason} -> :error
    end
  end

  defp download_logo(logo_url) do
    case fetch_logo(logo_url) do
      {:ok, png} -> {:commit, png, expire: @logo_expire}
      :error -> {:commit, :missing, expire: @missing_expire}
    end
  end

  # A redirect could leave GoCardless's hosts, so it counts as a failed fetch.
  defp fetch_logo(logo_url) do
    logo_url
    |> Req.get(
      redirect: false,
      retry: false,
      receive_timeout: 5_000,
      connect_options: [timeout: 5_000]
    )
    |> png_logo()
  end

  defp png_logo({:ok, %{status: 200, body: body} = response}) do
    with <<0x89, "PNG\r\n", 0x1A, "\n", _::binary>> <- body,
         true <- byte_size(body) <= @max_bytes,
         "image/" <> _type <- response |> Req.Response.get_header("content-type") |> List.first() do
      {:ok, body}
    else
      _not_a_png -> :error
    end
  end

  defp png_logo(_response), do: :error

  # sobelow_skip ["XSS.SendResp"]
  # PNG bytes checked by their signature and content type, sent as image/png with
  # nosniff. A bank changes its logo rarely, so browsers keep it for a week.
  defp send_logo(conn, png) do
    conn
    |> put_resp_content_type("image/png", nil)
    |> put_resp_header("cache-control", "private, max-age=604800, no-transform")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(200, png)
  end

  # Asked again soon, since a bank the list has yet to reach is not a permanent answer.
  defp not_found(conn) do
    conn
    |> put_resp_header("cache-control", "private, max-age=60")
    |> send_resp(404, "")
  end
end
