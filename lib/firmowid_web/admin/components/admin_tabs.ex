defmodule FirmowidWeb.Admin.Components.AdminTabs do
  @moduledoc """
  Tabs between the superuser lists: customer organizations and the accounts that
  belong to no organization.
  """

  use FirmowidWeb, :html

  import FirmowidWeb.DesignSystem.Components.Tabs

  alias FirmowidWeb.Admin.Utilities.Navigation

  @doc "Renders the tabs of the superuser lists with the given one active."
  attr :active, :atom, required: true, values: [:organizations, :accounts_without_organization]

  def admin_tabs(assigns) do
    ~H"""
    <.tabs label={gettext("Superadmin panel")}>
      <:tab navigate={Navigation.settlements_path()} active={@active == :organizations}>
        {pgettext("superadmin tabs", "Organizations")}
      </:tab>
      <:tab
        navigate={Navigation.accounts_without_organization_path()}
        active={@active == :accounts_without_organization}
      >
        {gettext("Accounts without a company")}
      </:tab>
    </.tabs>
    """
  end
end
