defmodule FirmowidMcp.Guest do
  @moduledoc """
  The MCP server for people without a Firmowid account, at `/mcp-bez-konta`.

  It answers only when the `:guest_tools_enabled` setting is on, which it is not in production until
  the server is published. Every tool here runs without an actor and without a company, so only a
  tool of public facts, whose policy allows everyone, belongs on the list. Nothing the caller
  states is saved, and the calls are not reported to analytics (`FirmowidMcp.Telemetry`).
  """

  # No tool here may check a bank account: people without an account are to be told that only NIPs go
  # to the VAT register.
  @tools [:get_ksef_outage_status, :prepare_transfers]

  @doc "Returns the options of `AshAi.Mcp.Router` that serve only these tools."
  @spec server_options() :: keyword()
  def server_options do
    [
      otp_app: :firmowid,
      tools: @tools,
      mcp_resources: [],
      mcp_name: "Firmowid (bez konta)",
      instructions: """
      Firmowid is a Polish invoicing app. These tools need no account, read no company's data and save nothing.
      Answer in the user's language, briefly, from what the tool returned and not from memory.
      """
    ]
  end
end
