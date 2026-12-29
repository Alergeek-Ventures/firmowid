defmodule FirmowidWeb.Admin.Components.AdminTabs do
  @moduledoc """
  Tabs between the superuser lists: customer organizations and customer accounts.
  """

  use FirmowidWeb, :html

  import FirmowidWeb.DesignSystem.Components.Tabs

  alias FirmowidWeb.Admin.Utilities.Navigation

  @doc "Renders the tabs of the superuser lists with the given one active."
  attr :active, :atom, required: true, values: [:organizations, :accounts]

  def admin_tabs(assigns) do
    ~H"""
    <.tabs label={gettext("Superadmin panel")}>
      <:tab navigate={Navigation.settlements_path()} active={@active == :organizations}>
        {pgettext("superadmin tabs", "Organizations")}
      </:tab>
      <:tab navigate={Navigation.accounts_path()} active={@active == :accounts}>
        {pgettext("superadmin tabs", "Accounts")}
      </:tab>
    </.tabs>
    """
  end
end
