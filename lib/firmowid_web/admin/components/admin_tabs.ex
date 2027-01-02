defmodule FirmowidWeb.Admin.Components.AdminTabs do
  @moduledoc """
  Tabs between the superuser lists: customer organizations, customer accounts and the issues of
  the news email.
  """

  use FirmowidWeb, :html

  import FirmowidWeb.DesignSystem.Components.Tabs

  alias FirmowidWeb.Admin.Utilities.Navigation

  @doc "Renders the tabs of the superuser lists with the given one active."
  attr :active, :atom, required: true, values: [:organizations, :accounts, :news]

  def admin_tabs(assigns) do
    ~H"""
    <.tabs label={gettext("Superadmin panel")}>
      <:tab navigate={Navigation.settlements_path()} active={@active == :organizations}>
        {pgettext("superadmin tabs", "Organizations")}
      </:tab>
      <:tab navigate={Navigation.accounts_path()} active={@active == :accounts}>
        {pgettext("superadmin tabs", "Accounts")}
      </:tab>
      <:tab navigate={Navigation.news_path()} active={@active == :news}>
        {pgettext("superadmin tabs", "News emails")}
      </:tab>
    </.tabs>
    """
  end
end
