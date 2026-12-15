defmodule Firmowid.Oauth2.CimdMetadataFetcherTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Oauth2.CimdMetadataFetcher

  describe "negotiate/1 fails closed" do
    test "without any declaration, and with a document that does not include none" do
      cases = [
        {%{}, :missing_auth_method},
        {%{"token_endpoint_auth_method" => "client_secret_basic"}, :unsupported_auth_method},
        {%{"token_endpoint_auth_methods_supported" => ["client_secret_post"]}, :unsupported_auth_method},
        {%{"token_endpoint_auth_methods_supported" => []}, :invalid_auth_methods},
        {%{"token_endpoint_auth_methods_supported" => ["none", "none"]}, :invalid_auth_methods},
        {%{"token_endpoint_auth_methods_supported" => "none"}, :invalid_metadata_document},
        {%{"token_endpoint_auth_methods_supported" => ["", "none"]}, :invalid_auth_methods},
        {"not a document", :invalid_metadata_document}
      ]

      for {document, expected} <- cases do
        assert {:error, ^expected} = CimdMetadataFetcher.negotiate(document),
               "#{inspect(document)}: expected #{inspect(expected)}"
      end
    end

    test "with none declared, singular or plural" do
      assert {:ok, %{"token_endpoint_auth_method" => "none"}} =
               CimdMetadataFetcher.negotiate(%{"token_endpoint_auth_method" => "none"})

      # The plural declaration wins over a legacy singular preference, and none
      # is projected into the singular field while the plural list is preserved.
      assert {:ok, document} =
               CimdMetadataFetcher.negotiate(%{
                 "token_endpoint_auth_method" => "client_secret_basic",
                 "token_endpoint_auth_methods_supported" => ["client_secret_post", "none"]
               })

      assert document["token_endpoint_auth_method"] == "none"
      assert document["token_endpoint_auth_methods_supported"] == ["client_secret_post", "none"]
    end
  end

  # The address is rejected before any connection is attempted, so these
  # URLs never reach the network.
  test "fetch/1 rejects a host resolving to a private IP" do
    # A loopback listener proves the guard, not a failed connection, refused it.
    {:ok, listener} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, port} = :inet.port(listener)

    assert {:error, :metadata_fetch_failed} =
             CimdMetadataFetcher.fetch("https://127.0.0.1:#{port}/metadata.json",
               allowed_ports: [port]
             )

    assert {:error, :timeout} = :gen_tcp.accept(listener, 0)

    for url <- [
          "https://127.0.0.1:443/metadata.json",
          "https://10.0.0.5:443/metadata.json",
          "https://192.168.1.10:443/metadata.json",
          "https://169.254.169.254:443/latest/meta-data.json",
          "https://[::1]:443/metadata.json"
        ] do
      assert {:error, :metadata_fetch_failed} = CimdMetadataFetcher.fetch(url),
             "#{url} should fail closed"
    end
  end
end
