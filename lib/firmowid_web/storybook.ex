# phoenix_storybook is a development-only dependency: the backend exists only where it is loaded.
if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Storybook do
    @moduledoc """
    The design system's storybook at `/development/storybook` (development only).

    One story per component in `storybook/components/`, rendered with the app's own stylesheet
    (`assets/css/storybook.css` imports `app.css`), and the tokens page. The component stories
    are also what Doop's static components are generated from (`FirmowidWeb.Development.Doop`).
    """
    use PhoenixStorybook,
      otp_app: :firmowid,
      content_path: Path.expand("../../storybook", __DIR__),
      css_path: "/assets/storybook.css",
      js_path: "/assets/storybook.js",
      sandbox_class: "fw-sandbox"
  end
end
