defmodule FirmowidMcp.Demo do
  @moduledoc """
  A made-up company behind an MCP server without signing in, to try in one's own AI assistant
  how Firmowid answers questions about money, such as "kto mi zalega?".

  It exists only in development, at `/development/mcp-demo`. It is not among the
  `ash_domains`: the real server at `/mcp` finds its tools there, and the names would collide.
  """
  use Ash.Domain, extensions: [AshAi], validate_config_inclusion?: false

  alias FirmowidMcp.Demo.Company

  tools do
    tool :list_sales_invoices, Company, :list_sales_invoices do
      annotations title: "List sales invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false
    end

    tool :list_transactions, Company, :list_transactions do
      annotations title: "List bank transactions",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false
    end
  end

  resources do
    resource Company
  end

  @doc "Returns the options of `AshAi.Mcp.Router` that serve only the made-up company."
  @spec server_options() :: keyword()
  def server_options do
    [
      actions: [{Company, :*}],
      mcp_resources: [],
      mcp_name: "Firmowid (firma przykładowa)",
      instructions:
        "This server shows a made-up company, so that people can try Firmowid before they have an account. " <>
          "Say in the answer that the data is made up, and never present the company as the user's own. " <>
          "A pending bank transfer is only a possible payment of an invoice, never a confirmed one."
    ]
  end
end
