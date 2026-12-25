defmodule FirmowidMcp.Invoicing.IssueProForma do
  @moduledoc "Read-only pro forma preparation with issuance available only after widget confirmation."

  @doc "Returns the pro forma preview tool that opens the confirmation widget."
  @spec tool_name() :: String.t()
  def tool_name, do: "preview_pro_forma"

  @doc "Returns the resource identifier, which a published ChatGPT app keeps from its review."
  @spec resource_uri() :: String.t()
  def resource_uri, do: "ui://firmowid/invoicing/issue-pro-forma.html"

  @doc "Explains the pro forma confirmation workflow to the host."
  @spec widget_description() :: String.t()
  def widget_description do
    "Pro forma preview and number selection. Only the user's confirmation in this widget issues the " <>
      "pro forma. A pro forma is not an invoice: it does not go to KSeF and does not count as a sale. " <>
      "Opening the widget saves nothing. Do not claim issuance before the widget reports it."
  end

  @doc "Returns the shared feature-owned confirmation LiveView."
  @spec live_view() :: module()
  def live_view, do: FirmowidMcp.Invoicing.Views.Issue
end
