defmodule FirmowidWeb.Development.StorybookRoutes do
  @moduledoc """
  The storybook's routes (`FirmowidWeb.Storybook`).

  `phoenix_storybook` is a development-only dependency, and the router cannot import its router
  module even inside `if Mix.env() == :dev`: both branches are expanded in every environment.
  This macro adds the routes only where the library is loaded.
  """

  @doc "Mounts the storybook at `path` and its assets, with the library's own pipeline."
  defmacro storybook_routes(path) do
    if Code.ensure_loaded?(PhoenixStorybook.Router) do
      quote do
        import PhoenixStorybook.Router, only: [live_storybook: 2, storybook_assets: 0]

        scope "/" do
          storybook_assets()

          # Its own :storybook_browser pipeline, without the app's CSP: the storybook UI runs inline scripts.
          live_storybook(unquote(path), backend_module: FirmowidWeb.Storybook)
        end
      end
    end
  end
end
