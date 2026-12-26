defmodule Firmowid.Invoicing.Actions.AddCostInvoiceFromFile do
  @moduledoc """
  Adds a cost invoice from a file an AI client hands over by a temporary
  download address, as ChatGPT does for files shared in a conversation
  (`openai/fileParams`). `Firmowid.Invoicing.Services.CostInvoiceFile` takes it from there.
  """

  use Ash.Resource.Actions.Implementation

  alias AshAuthentication.Oauth2Server.CIMD.ReqFetcher
  alias Firmowid.Invoicing.Services.CostInvoiceFile
  alias Firmowid.Scope

  # LiveView's default, which the web upload keeps.
  @max_bytes 8_000_000

  @impl true
  def run(input, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)
    %{file: file} = input.arguments

    with {:ok, content_type} <- CostInvoiceFile.content_type(file[:mime_type], file[:file_name]),
         {:ok, data} <- download(file.download_url),
         {:ok, outcome} <-
           CostInvoiceFile.add(data, content_type, file[:file_name],
             scope: scope,
             transaction_id: input.arguments[:transaction_id],
             replaces: input.arguments[:replaces_file_id]
           ) do
      case outcome do
        {:reading, _blob_id} ->
          {:ok, %{status: :reading, cost_invoice_id: nil}}

        {:already_added, cost_invoice_id} ->
          {:ok, %{status: :already_added, cost_invoice_id: cost_invoice_id}}
      end
    end
  end

  # The address comes from the client, so the request must not reach a service inside our
  # network: only HTTPS to a host whose every address is public, with a verified
  # certificate and no redirects. A failure says nothing of what answered, so the tool
  # cannot probe hosts and ports.
  defp download(url) do
    with %URI{scheme: "https", host: host} when is_binary(host) and host != "" <- URI.parse(url),
         true <- public_host?(host),
         {:ok, %Req.Response{status: 200, body: body}} when byte_size(body) <= @max_bytes <-
           Req.get(url, request_options()) do
      {:ok, body}
    else
      {:ok, %Req.Response{status: 200}} ->
        CostInvoiceFile.invalid("The file is larger than 8 MB.")

      {:ok, %Req.Response{}} ->
        CostInvoiceFile.invalid("Could not download the file. Its address may have expired; share the file again.")

      {:error, _transport_error} ->
        CostInvoiceFile.invalid("Could not download the file. Its address may have expired; share the file again.")

      _not_public_https ->
        CostInvoiceFile.invalid("The file address must be a public HTTPS address.")
    end
  end

  defp public_host?(host) do
    host = String.to_charlist(host)

    addresses =
      case :inet.parse_address(host) do
        {:ok, address} -> [address]
        {:error, _name} -> resolve(host, :inet) ++ resolve(host, :inet6)
      end

    addresses != [] and Enum.all?(addresses, &ReqFetcher.public_ip?/1)
  end

  defp resolve(host, family) do
    case :inet.getaddrs(host, family) do
      {:ok, addresses} -> addresses
      {:error, _reason} -> []
    end
  end

  defp request_options do
    Keyword.merge(
      [
        redirect: false,
        retry: false,
        decode_body: false,
        request_timeout: 60_000,
        into: &collect_limited/2
      ],
      Application.get_env(:firmowid, :cost_invoice_file_request_options, [])
    )
  end

  # Keeps only a successful answer, and stops one chunk past the limit, so a huge or
  # failed one is not held in memory.
  defp collect_limited({:data, data}, {request, response}) do
    response = %{response | body: response.body <> data}

    if response.status != 200 or byte_size(response.body) > @max_bytes do
      {:halt, {request, response}}
    else
      {:cont, {request, response}}
    end
  end
end
