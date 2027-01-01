defmodule Firmowid.PublicHttps do
  @moduledoc """
  Fetches an HTTPS address that comes from outside, without letting it reach our network.

  The host is resolved once. Every address it has must be public, and the connection goes to
  one of those checked addresses, while the certificate, SNI and the `Host` header stay with
  the name from the URL. Redirects are not followed.

  It is a `Req` adapter on a single Mint connection. Pinning an address through Req's own
  `connect_options` would start a permanent Finch pool, named by a new atom, for every host.
  """

  alias AshAuthentication.Oauth2Server.CIMD.ReqFetcher

  @doc """
  Gets `uri` and returns the response with its body as sent.

  The body of a response other than 200 is dropped.

  Options:

    * `:max_body_bytes` (required) - a longer body is `{:error, :too_large}`
    * `:connect_timeout` and `:receive_timeout` (required) - in milliseconds; the second
      covers the whole response
    * `:request_options` - options for `Req`, such as `:headers`, or `:plug` in tests

  An address that is not HTTPS, does not resolve or is not public is `{:error, :not_public_https}`.
  """
  @spec get(URI.t(), keyword()) ::
          {:ok, Req.Response.t()} | {:error, :not_public_https | :too_large | Exception.t()}
  def get(%URI{scheme: "https", host: host} = uri, opts) when is_binary(host) and host != "" do
    max_body = Keyword.fetch!(opts, :max_body_bytes)

    with {:ok, address} <- checked_address(host),
         {:ok, response} <- request(uri, address, opts) do
      if byte_size(response.body) > max_body, do: {:error, :too_large}, else: {:ok, response}
    end
  end

  def get(%URI{}, _opts), do: {:error, :not_public_https}

  defp checked_address(host) do
    addresses = addresses(String.to_charlist(host))

    if addresses != [] and Enum.all?(addresses, &ReqFetcher.public_ip?/1) do
      {:ok, hd(addresses)}
    else
      {:error, :not_public_https}
    end
  end

  # IPv4 first, so that it is the one to connect to when the host has both.
  defp addresses(host) do
    case :inet.parse_address(host) do
      {:ok, address} -> [address]
      {:error, _name} -> resolve(host, :inet) ++ resolve(host, :inet6)
    end
  end

  defp resolve(host, family) do
    case :inet.getaddrs(host, family) do
      {:ok, addresses} -> addresses
      {:error, _reason} -> []
    end
  end

  defp request(uri, address, opts) do
    [url: uri, adapter: __MODULE__, redirect: false, retry: false, decode_body: false]
    |> Keyword.merge(Keyword.get(opts, :request_options, []))
    |> Req.new()
    |> Req.Request.put_private(:public_https, %{
      address: address,
      max_body: Keyword.fetch!(opts, :max_body_bytes),
      connect_timeout: Keyword.fetch!(opts, :connect_timeout),
      receive_timeout: Keyword.fetch!(opts, :receive_timeout)
    })
    |> Req.request()
  end

  @doc false
  # The `Req` adapter callback.
  def run(%Req.Request{method: :get, url: uri} = request) do
    %{address: address} = limits = Req.Request.get_private(request, :public_https)

    case Mint.HTTP.connect(:https, address, uri.port,
           hostname: uri.host,
           protocols: [:http1],
           mode: :passive,
           transport_opts: [timeout: limits.connect_timeout]
         ) do
      {:ok, conn} ->
        # HTTP/1 keeps one socket, so closing this state closes the connection.
        try do
          {request, exchange(conn, request, limits)}
        after
          Mint.HTTP.close(conn)
        end

      {:error, exception} ->
        {request, exception}
    end
  end

  defp exchange(conn, %Req.Request{url: uri} = request, limits) do
    path = (uri.path || "/") <> if(uri.query, do: "?" <> uri.query, else: "")
    headers = for {name, values} <- request.headers, value <- values, do: {name, value}
    deadline = System.monotonic_time(:millisecond) + limits.receive_timeout

    case Mint.HTTP.request(conn, "GET", path, headers, nil) do
      {:ok, conn, _ref} -> receive_response(conn, deadline, limits.max_body, Req.Response.new())
      {:error, _conn, exception} -> exception
    end
  end

  defp receive_response(conn, deadline, max_body, response) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 0)

    case Mint.HTTP.recv(conn, 0, remaining) do
      {:ok, conn, events} ->
        case Enum.reduce_while(events, {:cont, response}, &collect(&1, &2, max_body)) do
          {:cont, response} -> receive_response(conn, deadline, max_body, response)
          {:done, response} -> response
        end

      {:error, _conn, exception, _events} ->
        exception
    end
  end

  defp collect({:status, _ref, status}, {:cont, response}, _max_body) do
    {:cont, {:cont, %{response | status: status}}}
  end

  # Comes again after the body when a chunked response has trailers.
  defp collect({:headers, _ref, headers}, {:cont, response}, _max_body) do
    {:cont, {:cont, %{response | headers: Req.Response.new(headers: headers).headers}}}
  end

  defp collect({:data, _ref, _data}, {:cont, %{status: status} = response}, _max_body) when status != 200 do
    {:halt, {:done, response}}
  end

  # Stops one chunk past the limit, so that a huge body is not held in memory.
  defp collect({:data, _ref, data}, {:cont, response}, max_body) do
    response = %{response | body: response.body <> data}

    if byte_size(response.body) > max_body do
      {:halt, {:done, response}}
    else
      {:cont, {:cont, response}}
    end
  end

  defp collect({:done, _ref}, {:cont, response}, _max_body), do: {:halt, {:done, response}}
end
