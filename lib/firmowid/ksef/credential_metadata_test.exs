defmodule Firmowid.Ksef.CredentialMetadataTest do
  use ExUnit.Case, async: true

  alias Firmowid.Ksef.Actions.ConnectionStatus
  alias Firmowid.Ksef.CredentialMetadata

  test "a token made before 2027 connects through 30 November 2027" do
    for made_on <- ["20260405", "20261108", "20261231"] do
      assert status(made_on, ~D[2027-01-01]) == :connected
      assert status(made_on, ~D[2027-01-02]) == :connected
      assert status(made_on, ~D[2027-11-30]) == :connected
      assert status(made_on, ~D[2027-12-01]) == :expired
    end
  end

  test "a token made from 2027 on connects for 90 days" do
    assert status("20270101", ~D[2027-04-01]) == :connected
    assert status("20270101", ~D[2027-04-02]) == :expired
    # The last such tokens, of 30 September, end with the law's own limit of 29 December 2027.
    assert expires_on("20270930") == ~D[2027-12-29]
  end

  defp status(made_on, today) do
    ConnectionStatus.connection_status(
      %{status: :working, expires_on: expires_on(made_on)},
      today
    )
  end

  defp expires_on(made_on) do
    CredentialMetadata.expires_on(%{
      auth_type: :token,
      credentials: "#{made_on}-EC-0000000000-0000000000-00|nip-1234567890|0000"
    })
  end
end
