defmodule FirmowidWeb.Auth.Plugs.ProviderPost do
  @moduledoc """
  Lets Apple's answer through the CSRF protection, and renders the page that takes it further.

  Apple returns a sign-in as a form posted from its own site (`response_mode=form_post`), which
  carries no CSRF token of ours. The answer is protected by the `state` and `nonce` the strategy
  keeps in the session and checks. The browser leaves the `SameSite=Lax` session out of that post,
  so the strategy answers with a page that posts the same fields again from our own site.

  Any site can post here, so an answer that came without a session never writes one: the new cookie
  would replace the visitor's own and sign them out.
  """
  @behaviour Plug

  import Phoenix.Component, only: [sigil_H: 2]
  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "POST", path_info: ["auth", "user", "apple", "callback"]} = conn, _opts) do
    conn = put_private(conn, :plug_skip_csrf_protection, true)

    if get_session(conn) == %{}, do: configure_session(conn, ignore: true), else: conn
  end

  def call(conn, _opts), do: conn

  @doc """
  The page that posts the provider's answer again (`:oauth2_interstitial_renderer` of
  `ash_authentication`), whose script carries the nonce of our Content Security Policy.
  """
  @spec render_repost(map()) :: String.t()
  def render_repost(%{conn: conn} = assigns) do
    assigns = %{
      __changed__: nil,
      action: assigns.action,
      fields: Enum.filter(assigns.params, fn {_name, value} -> is_binary(value) end),
      reflected_param: assigns.reflected_param,
      nonce: conn.assigns[:csp_nonce]
    }

    page = ~H"""
    <!DOCTYPE html>
    <html>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="robots" content="noindex, nofollow" />
        <title>Firmowid</title>
      </head>
      <body>
        <form id="repost" method="post" action={@action}>
          <input :for={{name, value} <- @fields} type="hidden" name={name} value={value} />
          <input type="hidden" name={@reflected_param} value="1" />
          <noscript><input type="submit" value="Firmowid" /></noscript>
        </form>
        <script nonce={@nonce}>
          document.getElementById("repost").submit();
        </script>
      </body>
    </html>
    """

    page |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()
  end
end
