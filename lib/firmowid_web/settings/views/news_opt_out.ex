defmodule FirmowidWeb.Settings.Views.NewsOptOut do
  @moduledoc """
  Where the link in the news email leads (`Firmowid.Guidance.News.opt_out_url/1`): opening it turns
  the emails off for the account it was sent to, without signing in, and offers to turn them back
  on.

  The choice changes only once the page is connected, because programs that check the links in
  emails open them too, without a browser. Without JavaScript the form does the same.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Guidance.News
  alias Firmowid.Mailer.Letter

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    user =
      case News.opt_out_user(token) do
        {:ok, user} -> user
        :error -> nil
      end

    # The page speaks the language of the email that led here.
    if user do
      lang = Letter.recipient_lang(user.locale)
      Gettext.put_locale(Firmowid.Gettext, lang)
      {:ok, _locale} = Firmowid.Cldr.put_locale(lang)
    end

    {:ok,
     assign(socket,
       token: token,
       user: user,
       no_padding: true,
       page_title: pgettext("account settings", "News")
     )}
  end

  # The address says when the emails were turned back on here, so reloading the page or losing the
  # connection does not turn them off again.
  @impl true
  def handle_params(params, _uri, %{assigns: %{user: user}} = socket) do
    if user && params["maile"] != "wlaczone" && connected?(socket),
      do: {:noreply, assign(socket, :user, News.set_enabled!(user, false))},
      else: {:noreply, socket}
  end

  @impl true
  def handle_event("turn_on", _params, %{assigns: %{user: user, token: token}} = socket) do
    {:noreply,
     socket
     |> assign(:user, News.set_enabled!(user, true))
     |> push_patch(to: ~p"/rezygnacja-z-nowosci/#{token}?maile=wlaczone")}
  end

  def handle_event("turn_off", _params, %{assigns: %{token: token}} = socket),
    do: {:noreply, push_patch(socket, to: ~p"/rezygnacja-z-nowosci/#{token}")}

  @impl true
  def render(%{user: nil} = assigns) do
    ~H"""
    <.auth_page
      title={gettext("This link does not work")}
      lead={gettext("You can turn off news emails in your account settings.")}
      panel={:plain}
    >
      <.link
        kind="unstyled"
        navigate={~p"/ustawienia/konto"}
        class="text-sm font-medium text-black underline"
      >{gettext("Open account settings")}</.link>
    </.auth_page>
    """
  end

  def render(%{user: %{news_emails_enabled: false}} = assigns) do
    ~H"""
    <.auth_page
      title={gettext("News emails are off")}
      lead={gettext("We will not send news to %{email} any more.", email: to_string(@user.email))}
      panel={:plain}
    >
      <.button id="turn-news-on" type="button" variant="outline" phx-click="turn_on" class="w-full">
        {gettext("Turn them back on")}
      </.button>
    </.auth_page>
    """
  end

  def render(assigns) do
    ~H"""
    <.auth_page
      title={gettext("News emails are on")}
      lead={gettext("We send them once a month to %{email}.", email: to_string(@user.email))}
      panel={:plain}
    >
      <form
        id="turn-news-off"
        action={~p"/rezygnacja-z-nowosci/#{@token}"}
        method="post"
        phx-submit="turn_off"
      >
        <.button variant="outline" class="w-full">{gettext("Turn off news emails")}</.button>
      </form>
    </.auth_page>
    """
  end
end
