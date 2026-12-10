defmodule Firmowid.Invoicing.Actions.AddCostInvoiceFromFile do
  @moduledoc """
  Adds a cost invoice from a file an AI client hands over by a temporary
  download address, as ChatGPT does for files shared in a conversation
  (`openai/fileParams`). The file then goes the way of one uploaded in the web
  app: `Firmowid.Blobs.create_or_retry_cost_invoice_blob/4` stores it and it is
  read in the background, and a named transaction takes the invoice when they
  match (`Firmowid.Invoicing.InvoiceMatching.match_cost_invoice_to_transaction/3`).
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Action.InvalidArgument
  alias AshAuthentication.Oauth2Server.CIMD.ReqFetcher
  alias Firmowid.Blobs
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Scope

  # The web upload accepts the same types (FirmowidWeb.Invoicing.Components.CostInvoiceUpload)
  # and, by LiveView's default, the same size.
  @content_types %{
    "application/pdf" => ".pdf",
    "image/png" => ".png",
    "image/jpeg" => ".jpg",
    "image/webp" => ".webp",
    "image/gif" => ".gif"
  }
  @max_bytes 8_000_000

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  # path comes from Plug.Upload.random_file!/1, a new file in the temporary directory;
  # nothing the client sends reaches it, the file name included.
  def run(input, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)
    %{file: file} = input.arguments
    transaction_id = input.arguments[:transaction_id]

    with {:ok, content_type} <- content_type(file),
         {:ok, data} <- download(file.download_url) do
      path = Plug.Upload.random_file!("cost_invoice")

      try do
        File.write!(path, data)

        path
        |> Blobs.create_or_retry_cost_invoice_blob(content_type, file_name(file, content_type),
          scope: scope,
          processing_metadata: if(transaction_id, do: %{"transaction_id" => transaction_id}, else: %{})
        )
        |> result(transaction_id)
      after
        File.rm(path)
      end
    end
  end

  defp result({:ok, {:existing_cost_invoice, cost_invoice}}, transaction_id) do
    if transaction_id do
      InvoiceMatching.match_cost_invoice_to_transaction(
        cost_invoice.id,
        transaction_id,
        InvoiceMatching.matcher_scope(cost_invoice.organization_id)
      )
    end

    {:ok, %{status: :already_added, cost_invoice_id: cost_invoice.id}}
  end

  # A new file, or one whose earlier read failed, is now read in the background.
  defp result({:ok, _blob_or_requeued}, _transaction_id), do: {:ok, %{status: :reading, cost_invoice_id: nil}}

  defp result({:error, :blob_already_exists}, _transaction_id),
    do: invalid("This file is already in Firmowid, though not as a cost invoice.")

  defp result({:error, error}, _transaction_id), do: {:error, error}

  # ChatGPT names the type; a client that does not is judged by the file name.
  defp content_type(file) do
    content_type =
      case file[:mime_type] do
        type when is_binary(type) and type != "" -> type
        _unnamed -> MIME.from_path(file[:file_name] || "")
      end

    if Map.has_key?(@content_types, content_type) do
      {:ok, content_type}
    else
      invalid("Send a PDF or an image (PNG, JPG, WEBP or GIF) of the invoice.")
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
        invalid("The file is larger than 8 MB.")

      {:ok, %Req.Response{}} ->
        invalid("Could not download the file. Its address may have expired; share the file again.")

      {:error, _transport_error} ->
        invalid("Could not download the file. Its address may have expired; share the file again.")

      _not_public_https ->
        invalid("The file address must be a public HTTPS address.")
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

  # The client sees the message and can fix the file it hands over.
  defp invalid(message), do: {:error, InvalidArgument.exception(field: :file, message: message)}

  defp file_name(file, content_type) do
    case file[:file_name] do
      name when is_binary(name) and name != "" -> name
      _unnamed -> "invoice" <> Map.fetch!(@content_types, content_type)
    end
  end
end
