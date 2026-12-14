defmodule Firmowid.Invoicing.Services.NipApiClientTest do
  use Firmowid.DataCase

  alias Firmowid.Invoicing.Services.NipApiClient

  @legal_entity Application.compile_env!(:firmowid, :legal_entity)

  @moduletag capture_log: true
  @nip "5261040828"

  describe "nip api client" do
    test "fetches the org data by nip" do
      Req.Test.stub(:nip_api, fn conn ->
        assert conn.request_path == "/api/search/nip/#{@nip}"

        Req.Test.json(conn, %{
          "result" => %{
            "subject" => %{
              "name" => String.upcase(@legal_entity.official_name),
              "nip" => @nip,
              "statusVat" => "Czynny",
              "workingAddress" => String.upcase(@legal_entity.address)
            }
          }
        })
      end)

      {:ok, org} =
        NipApiClient.fetch_org_data_by_nip("526-104-08-28",
          plug: {Req.Test, :nip_api}
        )

      assert org.name == String.upcase(@legal_entity.official_name)

      assert org.nip == @nip

      assert org.address == String.upcase(@legal_entity.address)
    end

    test "returns the GUS error when the VAT white list does not know the nip" do
      nip = "5261040828"

      Req.Test.stub(:nip_api_not_found, fn conn ->
        Req.Test.json(conn, %{"result" => %{"subject" => nil}})
      end)

      # Tests have no GUS key, which the lookup must not present as an unknown NIP.
      assert {:error, :not_configured} =
               NipApiClient.fetch_org_data_by_nip(nip, plug: {Req.Test, :nip_api_not_found})
    end

    test "returns error when the nip is invalid" do
      {:error, :invalid_nip} = NipApiClient.fetch_org_data_by_nip("123")
    end
  end
end
