defmodule FirmowidMcp.Inbox do
  @moduledoc "Model guidance for what is new in the company and what waits in its inbox."

  alias FirmowidWeb.Inbox.Utilities.Navigation

  @doc "Returns the instructions about the company's inbox advertised by the MCP server."
  @spec instructions() :: String.t()
  def instructions do
    """
    When an administrator or accountant asks what is new, what needs attention or for a regular review of the
    company, call get_company_brief once. The matters it lists wait in the Firmowid inbox, where the user settles them:
    #{FirmowidMcp.endpoint().url()}#{Navigation.inbox_path(:company)}.
    """
  end
end
