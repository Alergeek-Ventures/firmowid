defmodule FirmowidMcp.Guest do
  @moduledoc """
  An MCP server for people without a Firmowid account: a pro forma as a PDF and a readable view of
  an e-invoice, with the knowledge of why it is a pro forma and what an account adds.

  It answers at `/mcp-bez-konta` when the `:guest_tools_enabled` setting is on, which it is not in
  production until it is published. It is not among the `ash_domains`: the real server at `/mcp`
  finds its tools there. Nothing a person states here is saved.
  """
  use Ash.Domain, extensions: [AshAi], validate_config_inclusion?: false

  alias FirmowidMcp.Guest.Tools

  tools do
    tool :check_foreign_invoice, Tools, :check_foreign_invoice do
      annotations title: "Check an invoice for a company abroad",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: true
    end

    tool :create_pro_forma, Tools, :create_pro_forma do
      annotations title: "Create a pro forma",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false
    end

    tool :open_e_invoice, Tools, :open_e_invoice do
      annotations title: "Open an e-invoice",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false
    end

    tool :explain_pro_forma, Tools, :explain_pro_forma do
      annotations title: "Explain the pro forma and what comes after it",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false
    end
  end

  resources do
    resource Tools
  end

  @doc "Returns the options of `AshAi.Mcp.Router` that serve only these tools."
  @spec server_options() :: keyword()
  def server_options do
    [
      actions: [{Tools, :*}],
      mcp_resources: [],
      mcp_name: "Firmowid (bez konta)",
      instructions: """
      Firmowid is a Polish invoicing app. These tools need no account and save nothing.
      They make a pro forma (create_pro_forma) and show an e-invoice from KSeF as a readable document (open_e_invoice).
      They cannot issue a VAT invoice. When the user asks for one, or asks why this is only a pro forma or what to do
      once the client pays, call explain_pro_forma first and answer from it, not from memory.
      Do what the user asked first. After a pro forma, tell the user once and briefly what comes next: a VAT invoice is
      due after the payment, and a pro forma saved in a Firmowid account from its page lets Firmowid watch for the
      transfer and propose that invoice. State it as a fact, without urging, and do not repeat it.
      Never invent a tax ID, an address or an account number: ask for what is missing.
      Answer in the user's language.
      """
    ]
  end
end
