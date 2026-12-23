defmodule FirmowidWeb do
  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use FirmowidWeb, :controller
      use FirmowidWeb, :html

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  def static_paths,
    do:
      ~w(assets fonts images landing sounds templates favicon.ico favicon.png robots.txt indexnow.txt c0b004ddd2754550aa792a231cf9e6f6.txt)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      import Phoenix.Controller
      import Phoenix.LiveView.Router

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
    end
  end

  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  def controller do
    quote do
      use Phoenix.Controller,
        formats: [:html, :json],
        layouts: [html: FirmowidWeb.Infrastructure.Layouts]

      use Gettext, backend: Firmowid.Gettext

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  @doc "Defines a LiveView with the browser application's layout and helpers."
  @spec live_view() :: Macro.t()
  def live_view do
    quote do
      use Phoenix.LiveView,
        layout: {FirmowidWeb.Infrastructure.Layouts, :app},
        container: {:div, class: "min-h-full flex flex-col"}

      on_mount FirmowidWeb.Infrastructure.Hooks.SentryContext
      on_mount FirmowidWeb.Infrastructure.Hooks.Locale

      unquote(html_helpers())
    end
  end

  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      use Gettext, backend: Firmowid.Gettext

      import FirmowidUI.Components.Inputs
      import FirmowidWeb.DesignSystem.Components.Alert
      import FirmowidWeb.DesignSystem.Components.Badge
      import FirmowidWeb.DesignSystem.Components.Card
      import FirmowidWeb.DesignSystem.Components.CoreComponents
      import FirmowidWeb.DesignSystem.Components.EmptyState
      import FirmowidWeb.DesignSystem.Components.Fields
      import FirmowidWeb.DesignSystem.Components.FigmaIcon
      import FirmowidWeb.DesignSystem.Components.Filters
      import FirmowidWeb.DesignSystem.Components.IconButton
      import FirmowidWeb.DesignSystem.Components.Menu
      import FirmowidWeb.DesignSystem.Components.PageActions
      import FirmowidWeb.DesignSystem.Components.SegmentBar
      import FirmowidWeb.DesignSystem.Components.Tabs
      import FirmowidWeb.DesignSystem.Components.Tooltip
      # HTML escaping functionality
      import Phoenix.HTML

      # Core UI components and translation

      # Shortcut for generating JS commands
      alias Phoenix.LiveView.JS

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: FirmowidWeb.Core.Endpoint,
        router: FirmowidWeb.Core.Router,
        statics: FirmowidWeb.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
