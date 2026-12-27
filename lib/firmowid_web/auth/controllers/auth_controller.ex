defmodule FirmowidWeb.Auth.Controllers.AuthController do
  @moduledoc """
  Ash Authentication controller.

  Handles authentication success/failure callbacks, logout, and remember-me
  cookie management. Replaces the legacy Session controller.
  """
  use FirmowidWeb, :controller
  use AshAuthentication.Phoenix.Controller

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias AshAuthentication.Errors.AuthenticationFailed
  alias AshAuthentication.Errors.UnconfirmedUser
  alias AshAuthentication.Strategy.RememberMe.Plug.Helpers
  alias Assent.HTTPAdapter.HTTPRequest
  alias Assent.HTTPAdapter.HTTPResponse
  alias Assent.HTTPAdapter.InvalidResponseError
  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.IdentityProvider
  alias Firmowid.Core.Member
  alias Firmowid.Core.User
  alias Firmowid.Core.User.Changes.ConnectToSignedInAccount.OtherAccount
  alias Firmowid.Core.User.Changes.ConnectToSignedInAccount.SignInAgain
  alias Firmowid.Core.User.Changes.RejectBlockedProviderAccount.AccessBlocked
  alias Firmowid.Core.User.Changes.SignInWithProvider.EmailNotProven
  alias FirmowidWeb.Auth.Plugs.PendingIdentity
  alias FirmowidWeb.Auth.Plugs.PendingPassword
  alias FirmowidWeb.Auth.Plugs.ProviderConnection
  alias FirmowidWeb.Auth.Utilities.Navigation
  alias FirmowidWeb.Auth.Views.SignInCode
  alias FirmowidWeb.Infrastructure.Plugs.Locale
  alias FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Onboarding.Navigation, as: OnboardingNavigation
  alias FirmowidWeb.Onboarding.Utilities.CodeRequest
  alias FirmowidWeb.Onboarding.Utilities.LoginIntent
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation

  require Logger

  @identity_providers IdentityProvider.all()

  @doc """
  Success callback after authentication (password sign-in, Google OAuth, etc.)

  A blocked account (see the User `:access_block` calculation) gets no session; it is
  sent to the page explaining the block instead.
  """
  def success(conn, {:password, :reset_request}, _user, _token) do
    conn
    |> delete_session(:return_to)
    |> put_flash(
      :info,
      gettext("If the account exists, we have sent password reset instructions.")
    )
    |> redirect(to: ~p"/zaloguj")
  end

  # The code is on its way, whether or not the address has an account; the next page asks
  # for it.
  def success(conn, {:otp, :request}, _user, _token) do
    conn
    |> put_session(SignInCode.session_key(), submitted_email(conn))
    |> redirect(to: ~p"/zaloguj-kodem")
  end

  def success(conn, activity, user, token), do: complete_sign_in(conn, activity, user, token)

  defp complete_sign_in(conn, activity, user, token) do
    visitor = PosthogVisitor.from_conn(conn)

    user =
      user
      |> Core.load_member(selected_organization_id(user))
      |> Ash.load!(:access_block, actor: user)

    capture_registration(activity, user, visitor, conn)
    sign_in_or_deny(conn, activity, user, token, visitor)
  end

  defp sign_in_or_deny(conn, activity, user, token, visitor) do
    case user.access_block do
      nil -> sign_in(conn, activity, user, token, visitor)
      block -> deny_sign_in(conn, user, block)
    end
  end

  # A rejected cookie banner suppresses only the anonymous events (see Firmowid.Analytics);
  # the account-linked account_created is still sent with its consent.
  # A Google callback of an already signed-in visitor is the settings flow: it connects or
  # re-authorizes Google for that account instead of being a sign-up attempt, so only the
  # account_created event below is relevant to it (and that is skipped for existing accounts).
  # A blocked account is reported as blocked; account_created is sent either way.
  defp capture_registration({provider, :callback}, user, visitor, conn) when provider in @identity_providers do
    skipped? = Ash.Resource.get_metadata(user, :upsert_skipped)

    if is_nil(conn.assigns[:current_user]) do
      result =
        cond do
          user.access_block -> :access_blocked
          skipped? -> :signed_in
          true -> :account_created
        end

      Analytics.capture_provider_auth_completed(provider, %{result: result}, visitor)
    end

    if !skipped?, do: Analytics.capture_account_created(user, provider, visitor)
  end

  # A sign-in code creates the account unless one exists, which the upsert then skips. One created
  # with a password is the sign-up flow's password registration, which the code only confirmed.
  defp capture_registration({:otp, :sign_in}, user, visitor, _conn) do
    cond do
      Ash.Resource.get_metadata(user, :upsert_skipped) ->
        :ok

      user.hashed_password ->
        Analytics.capture_registration_submitted(%{outcome: :success}, visitor)
        Analytics.capture_account_created(user, :password, visitor)

      true ->
        Analytics.capture_account_created(user, :email_code, visitor)
    end
  end

  defp capture_registration(_activity, _user, _visitor, _conn), do: :ok

  # Keeps the member the sign-in action selected: Google sign-in imports the avatar
  # into the other members too, which makes the most recently updated one (the
  # default) a different organization.
  defp selected_organization_id(%{member: %Member{organization_id: organization_id}}), do: organization_id

  defp selected_organization_id(_user), do: nil

  defp sign_in(conn, activity, user, token, visitor) do
    return_to =
      get_session(conn, :return_to) ||
        UserAuth.signed_in_path_for_user(user, selected_organization_id(user))

    conn =
      conn
      |> renew_session()
      |> delete_session(:return_to)
      |> UserAuth.put_organization(user)
      |> store_in_session(user)
      |> set_live_socket_id(token)
      |> assign(:current_user, user)
      |> maybe_put_sign_in_toast(activity)
      |> redirect(to: return_to)

    Analytics.identify_user(user, visitor)
    maybe_capture_user_signed_in(activity, user, visitor)

    conn
  end

  # Only an existing account signs in here. A Google or code login that created the account (its
  # upsert was not skipped, see capture_registration/4) reports account_created instead, and a
  # password reset is not a sign-in.
  defp maybe_capture_user_signed_in({:password, :sign_in}, user, visitor),
    do: Analytics.capture_user_signed_in(user, :password, visitor)

  defp maybe_capture_user_signed_in({provider, :callback}, user, visitor) when provider in @identity_providers do
    if Ash.Resource.get_metadata(user, :upsert_skipped),
      do: Analytics.capture_user_signed_in(user, provider, visitor)
  end

  defp maybe_capture_user_signed_in({:otp, :sign_in}, user, visitor) do
    if Ash.Resource.get_metadata(user, :upsert_skipped),
      do: Analytics.capture_user_signed_in(user, :email_code, visitor)
  end

  defp maybe_capture_user_signed_in(_activity, _user, _visitor), do: :ok

  defp maybe_put_sign_in_toast(conn, {:password, :reset}),
    do: LiveToast.put_toast(conn, :success, gettext("The password has been changed."))

  defp maybe_put_sign_in_toast(conn, {:confirm, :confirm}),
    do: LiveToast.put_toast(conn, :success, gettext("Email address has been confirmed."))

  defp maybe_put_sign_in_toast(conn, _activity), do: conn

  # The strategy's dispatcher has already set the remember-me cookie.
  defp deny_sign_in(conn, user, block) do
    conn
    |> Helpers.delete_all_remember_me_cookies(:firmowid)
    |> redirect_blocked(user, block)
  end

  defp redirect_blocked(conn, _user, :account_disabled) do
    conn
    |> renew_session()
    |> redirect(to: ~p"/konto-wylaczone")
  end

  defp redirect_blocked(conn, user, :subscription_expired) do
    %{organization: organization} =
      user
      |> Core.list_active_members()
      |> Enum.find(&(&1.organization.owner_id == user.id and &1.organization.billing_plan == :no_plan))

    conn
    |> renew_session()
    |> redirect(to: ~p"/abonament-wygasl?#{[organizacja: organization.display_name]}")
  end

  @doc """
  Failure callback when authentication fails
  """
  def failure(conn, {:confirm, :confirm}, %Forbidden{errors: [%UnconfirmedUser{}]}) do
    # Only the account's holder, signed in, confirms it or a change of its address
    # (see the User `:confirm` action); signing in returns to the confirmation link.
    # The strategy reads the token from either place, so this does too.
    token = conn.params["confirm"] || conn.params["user"]["confirm"]

    conn
    |> put_session(:return_to, ~p"/potwierdz-email/#{token}")
    |> put_flash(:error, gettext("Log in to confirm your email address."))
    |> redirect(to: ~p"/zaloguj")
  end

  # A provider account that is not connected yet and whose address the provider does not vouch for:
  # a code to that address proves it, and connects the provider account (see `PendingIdentity`).
  def failure(conn, {provider, :callback}, %AuthenticationFailed{
        caused_by: %Forbidden{errors: [%EmailNotProven{uid: uid, email: email}]}
      })
      when provider in @identity_providers do
    Analytics.capture_provider_auth_completed(
      provider,
      %{result: :email_not_proven},
      PosthogVisitor.from_conn(conn)
    )

    if is_binary(email),
      do: prove_email(conn, provider, uid, email),
      else:
        provider_failed(
          conn,
          gettext(
            "%{provider} did not give us your email address. Log in with your email instead.",
            provider: IdentityProvider.name(provider)
          )
        )
  end

  # Only a session that just signed in connects a provider account with any address.
  def failure(%{assigns: %{current_user: %User{}}} = conn, {provider, :callback}, %AuthenticationFailed{
        caused_by: %Forbidden{errors: [%SignInAgain{}]}
      })
      when provider in @identity_providers do
    conn
    |> LiveToast.put_toast(:error, gettext("Log in again to connect another account."))
    |> redirect(to: SettingsNavigation.canonical_path(:account))
  end

  # A blocked account whose provider identity is linked is stopped before the strategy resolves
  # it (see `Firmowid.Core.User.Changes.RejectBlockedProviderAccount`).
  def failure(conn, {provider, :callback}, %AuthenticationFailed{
        caused_by: %Forbidden{errors: [%AccessBlocked{user: user, block: block}]}
      })
      when provider in @identity_providers do
    Analytics.capture_provider_auth_completed(
      provider,
      %{result: :access_blocked},
      PosthogVisitor.from_conn(conn)
    )

    deny_sign_in(conn, user, block)
  end

  # A signed-in account connecting a Google account that is not its own stays signed in.
  def failure(%{assigns: %{current_user: %User{} = user}} = conn, {provider, :callback}, %AuthenticationFailed{
        caused_by: %Forbidden{errors: [%OtherAccount{}]}
      })
      when provider in @identity_providers do
    conn
    |> LiveToast.put_toast(:error, other_account_message(provider, user))
    |> redirect(to: SettingsNavigation.canonical_path(:account))
  end

  # A code of the sign-up flow's account screen that does not work (wrong, used, expired) leads back to
  # the screen of the code, which says so and offers a new one.
  def failure(%Plug.Conn{params: %{"strona" => "rejestracja"}} = conn, {:otp, :sign_in}, reason) do
    error = if rate_limited?(reason), do: :limit, else: :wrong

    if error == :wrong,
      do:
        Analytics.capture_registration_code_rejected(
          %{flow: :account},
          PosthogVisitor.from_conn(conn)
        )

    # The wrong code stays in the cells, as designed; it is a guess that failed, so it is no secret.
    conn
    |> put_flash(:code_attempt, to_string(get_in(conn.params, ["user", "otp"])))
    |> put_session(SignInCode.session_key(), to_string(submitted_email(conn)))
    |> redirect(to: OnboardingNavigation.code_path(error))
  end

  def failure(conn, activity, reason) do
    capture_registration_failure(activity, reason, PosthogVisitor.from_conn(conn), conn)

    {message, path} =
      activity |> failure_message_and_path(reason) |> stay_on_login(conn, activity, reason)

    log_auth_failure(conn, activity, reason)

    if account_screen?(conn, activity),
      do: account_screen_failure(conn, activity, reason, message),
      else:
        conn
        |> put_flash(:error, message)
        |> keep_email(activity)
        |> redirect(to: path)
  end

  defp prove_email(conn, provider, uid, email) do
    sign_up? = LoginIntent.begun?(conn)

    case CodeRequest.send_code(email, if(sign_up?, do: :sign_up, else: :log_in)) do
      :ok ->
        conn =
          conn
          |> PendingPassword.forget()
          |> PendingIdentity.put(provider, uid, email)
          |> put_session(SignInCode.session_key(), email)

        if sign_up?,
          do:
            conn
            |> put_flash(:code_sent, "first")
            |> redirect(to: OnboardingNavigation.code_path()),
          else: redirect(conn, to: ~p"/zaloguj-kodem")

      {:error, :limit} ->
        provider_failed(conn, CodeRequest.too_many_codes())
    end
  end

  # Back on the screen the login began on, which says what went wrong.
  defp provider_failed(conn, message) do
    if LoginIntent.begun?(conn),
      do: account_screen_failure(conn, {:google, :callback}, nil, message),
      else: conn |> put_flash(:error, message) |> redirect(to: ~p"/zaloguj")
  end

  defp other_account_message(:google, user) do
    gettext("Could not connect this Google account. Choose one with the address %{email}.",
      email: user.email
    )
  end

  defp other_account_message(provider, _user) do
    gettext("This %{provider} account is already connected to another Firmowid account.",
      provider: IdentityProvider.name(provider)
    )
  end

  # A visitor whom a provider refused on the login page reads why there. A signed-in one, connecting one
  # in the settings, goes to the password reset the message asks for.
  defp stay_on_login({message, path}, conn, {provider, _phase}, reason) when provider in @identity_providers do
    if is_nil(conn.assigns[:current_user]) and unconfirmed_user_error?(reason),
      do: {message, ~p"/zaloguj"},
      else: {message, path}
  end

  defp stay_on_login(result, _conn, _activity, _reason), do: result

  # A login the sign-up flow's account screen began: a provider's, marked in the session (see `LoginIntent`), or
  # the password form, which says so in its params.
  defp account_screen?(conn, {provider, _phase}) when provider in @identity_providers, do: LoginIntent.begun?(conn)

  defp account_screen?(%Plug.Conn{params: %{"strona" => "rejestracja"}}, {:password, :sign_in}), do: true

  defp account_screen?(_conn, _activity), do: false

  # It returns to the screen it began on, which says what went wrong in its own place: a provider's
  # failure and the form's in a message above the form, an address that has an account and another
  # password under the address.
  defp account_screen_failure(conn, {provider, _phase}, _reason, message) when provider in @identity_providers do
    conn
    |> put_flash(:account_error, message)
    |> redirect(to: OnboardingNavigation.account_path())
  end

  defp account_screen_failure(conn, {:password, :sign_in}, reason, message) do
    conn = put_flash(conn, :email, submitted_email(conn))

    conn =
      if unconfirmed_user_error?(reason),
        do: put_flash(conn, :account_error, message),
        else: put_flash(conn, :email_taken, true)

    redirect(conn, to: OnboardingNavigation.password_path())
  end

  defp capture_registration_failure({provider, _phase}, reason, visitor, conn) when provider in @identity_providers do
    if is_nil(conn.assigns[:current_user]) do
      result = if unconfirmed_user_error?(reason), do: :password_account_exists, else: :error
      Analytics.capture_provider_auth_completed(provider, %{result: result}, visitor)
    end
  end

  defp capture_registration_failure(_activity, _reason, _visitor, _conn), do: :ok

  # The login views prefill the email field from this flash.
  defp keep_email(conn, {:password, :sign_in}), do: put_flash(conn, :email, submitted_email(conn))

  defp keep_email(conn, {:otp, :request}), do: put_flash(conn, :email, submitted_email(conn))

  # The code page reads the address from the session, also after a link opened in another browser.
  defp keep_email(conn, {:otp, :sign_in}), do: put_session(conn, SignInCode.session_key(), submitted_email(conn))

  defp keep_email(conn, _activity), do: conn

  # A crafted form can send anything in place of the address.
  defp submitted_email(%Plug.Conn{params: %{"user" => %{"email" => email}}}) when is_binary(email), do: email

  defp submitted_email(_conn), do: nil

  defp failure_message_and_path({:password, :sign_in}, reason) do
    if unconfirmed_user_error?(reason) do
      {gettext("Your account has not been confirmed yet. Check your inbox."), ~p"/zaloguj-haslem"}
    else
      {invalid_credentials_message(), ~p"/zaloguj-haslem"}
    end
  end

  defp failure_message_and_path({:password, :reset}, _reason) do
    {gettext("Could not reset the password. The link is invalid or has expired."), ~p"/resetuj-haslo"}
  end

  defp failure_message_and_path({:password, :reset_request}, _reason) do
    {gettext("Could not send the password reset instructions. Try again."), ~p"/resetuj-haslo"}
  end

  defp failure_message_and_path({:otp, :request}, reason) do
    if rate_limited?(reason),
      do: {gettext("Too many codes were requested for this address. Try again in a few minutes."), ~p"/zaloguj"},
      else: {gettext("Could not send the code. Check the email address and try again."), ~p"/zaloguj"}
  end

  defp failure_message_and_path({:otp, :sign_in}, reason) do
    if rate_limited?(reason),
      do: {gettext("Too many attempts. Request a new code in a few minutes."), ~p"/zaloguj-kodem"},
      else: {gettext("The code is incorrect or has expired."), ~p"/zaloguj-kodem"}
  end

  defp failure_message_and_path({provider, _phase}, reason) when provider in @identity_providers do
    name = IdentityProvider.name(provider)

    if unconfirmed_user_error?(reason) do
      {gettext(
         "This email address already has an account with a password. To log in with %{provider}, reset the password first.",
         provider: name
       ), ~p"/resetuj-haslo"}
    else
      {gettext("Could not log in with %{provider}. Try again.", provider: name), ~p"/zaloguj"}
    end
  end

  defp failure_message_and_path(_activity, _reason), do: {invalid_credentials_message(), ~p"/zaloguj"}

  defp invalid_credentials_message, do: gettext("Incorrect email or password.")

  defp log_auth_failure(conn, {provider, phase}, reason) when provider in @identity_providers do
    Logger.warning(
      "#{IdentityProvider.name(provider)} authentication failed phase=#{phase} path=#{conn.request_path} reason=#{auth_failure_reason(reason)}"
    )
  end

  defp log_auth_failure(_conn, _activity, _reason), do: :ok

  defp auth_failure_reason(nil), do: "nil"

  defp auth_failure_reason(%AuthenticationFailed{caused_by: caused_by}) do
    "#{inspect(AuthenticationFailed)}/#{auth_failure_reason(caused_by)}"
  end

  defp auth_failure_reason(%Invalid{errors: errors}) when is_list(errors) do
    "#{inspect(Invalid)}/#{auth_failure_errors(errors)}"
  end

  defp auth_failure_reason(%Forbidden{errors: errors}) when is_list(errors) do
    "#{inspect(Forbidden)}/#{auth_failure_errors(errors)}"
  end

  defp auth_failure_reason(%InvalidResponseError{response: %HTTPResponse{} = response}) do
    "#{inspect(InvalidResponseError)} http_status=#{response.status}" <>
      " oauth_endpoint=#{oauth_endpoint(assent_request_url(response))}" <>
      " response_kind=#{term_type(response.body)} oauth_error=#{oauth_error_code(response.body)}"
  end

  defp auth_failure_reason(%Postgrex.Error{postgres: %{code: code}}) do
    "#{inspect(Postgrex.Error)}/#{code}"
  end

  defp auth_failure_reason(%{__struct__: struct}), do: inspect(struct)
  defp auth_failure_reason(reason), do: reason |> term_type() |> to_string()

  defp auth_failure_errors(errors) do
    errors
    |> Enum.map(&auth_failure_reason/1)
    |> Enum.uniq()
    |> Enum.join(",")
  end

  defp assent_request_url(%HTTPResponse{request: %HTTPRequest{url: url}}), do: url
  defp assent_request_url(_response), do: nil

  # Only fixed endpoint labels and OAuth error codes may leave the response.
  # Assent can also fail decoding before it attaches the request URL.
  defp oauth_endpoint("https://accounts.google.com/.well-known/openid-configuration"), do: :discovery

  defp oauth_endpoint("https://oauth2.googleapis.com/token"), do: :token
  defp oauth_endpoint("https://openidconnect.googleapis.com/v1/userinfo"), do: :userinfo
  defp oauth_endpoint("https://www.googleapis.com/oauth2/v3/certs"), do: :jwks
  defp oauth_endpoint(_url), do: :unknown

  defp oauth_error_code(%{"error" => code})
       when code in ~w(invalid_request invalid_client invalid_grant unauthorized_client unsupported_grant_type invalid_scope access_denied server_error temporarily_unavailable),
       do: code

  defp oauth_error_code(%{"error" => _error}), do: :other
  defp oauth_error_code(_body), do: :none

  defp term_type(reason) when is_boolean(reason), do: :boolean
  defp term_type(reason) when is_atom(reason), do: :atom
  defp term_type(reason) when is_binary(reason), do: :binary
  defp term_type(reason) when is_integer(reason), do: :integer
  defp term_type(reason) when is_float(reason), do: :float
  defp term_type(reason) when is_list(reason), do: :list
  defp term_type(reason) when is_map(reason), do: :map
  defp term_type(reason) when is_tuple(reason), do: :tuple
  defp term_type(_reason), do: :term

  # Detects confirmation-related errors in both the password and OAuth failure shapes.
  #
  # Password sign-in: AuthenticationFailed wrapping UnconfirmedUser directly in caused_by.
  # OAuth (prevent_hijacking): AuthenticationFailed wrapping Forbidden whose errors list
  # contains CannotConfirmUnconfirmedUser.
  defp unconfirmed_user_error?(%AuthenticationFailed{caused_by: %UnconfirmedUser{}}), do: true

  defp unconfirmed_user_error?(%AuthenticationFailed{caused_by: %Forbidden{errors: errors}}) when is_list(errors) do
    Enum.any?(errors, &match?(%AshAuthentication.Errors.CannotConfirmUnconfirmedUser{}, &1))
  end

  defp unconfirmed_user_error?(_), do: false

  # The sign-in code actions' limits (see the User `rate_limit` section).
  defp rate_limited?(%AuthenticationFailed{caused_by: caused_by}), do: rate_limited?(caused_by)

  defp rate_limited?(%{errors: errors}) when is_list(errors), do: Enum.any?(errors, &rate_limited?/1)

  defp rate_limited?(%AshRateLimiter.LimitExceeded{}), do: true
  defp rate_limited?(_reason), do: false

  @doc """
  Sign out action — clears session and remember-me cookies.

  `clear_session/2` revokes the session token; the token resource notifier
  broadcasts the LiveView disconnect, including for revocations initiated by
  other flows.
  """
  def sign_out(conn, _params) do
    conn
    |> revoke_impersonated_session()
    |> clear_session(:firmowid)
    |> Helpers.delete_all_remember_me_cookies(:firmowid)
    |> OnboardingDraftSession.forget()
    |> LiveToast.put_toast(:success, gettext("Signed out."))
    |> redirect(to: ~p"/")
  end

  @doc """
  Counts a provider's sign-up or sign-in attempt, then starts the OAuth flow.

  The providers' buttons on the sign-up and sign-in pages submit a form here rather than link to
  the OAuth start: crawlers follow links but do not submit forms, and every crawler visit
  used to count as an attempt. A direct visit or another flow goes straight to the
  OAuth start and is not counted. Nothing is stored on the visitor's device: the callback
  is told apart by whether the visitor is already signed in (see `success/4`).

  The settings' buttons submit here too. They connect a provider to the signed-in account, so they
  are not counted, but marked (see `FirmowidWeb.Auth.Plugs.ProviderConnection`).
  """
  def start_provider(%{assigns: %{identity_provider: provider}} = conn, %{"strona" => "ustawienia"}) do
    conn
    |> LoginIntent.delete()
    |> ProviderConnection.put(provider)
    |> put_session(:return_to, SettingsNavigation.canonical_path(:account))
    |> redirect(to: Navigation.provider_start_path(provider))
  end

  def start_provider(%{assigns: %{identity_provider: provider}} = conn, %{"strona" => page}) do
    Analytics.capture_provider_auth_started(
      provider,
      %{page: Navigation.provider_auth_page(page)},
      PosthogVisitor.from_conn(conn)
    )

    conn |> LoginIntent.delete() |> redirect(to: Navigation.provider_start_path(provider))
  end

  @doc """
  Signs out and sends to the sign-in page, which returns to the account settings,
  so the account can be closed, or a provider account connected, right after signing in (see
  `Firmowid.Checks.RecentSignIn`). The remember-me cookie goes too: it would sign
  the browser in again without a credential.
  """
  def sign_in_again(conn, params) do
    conn
    |> revoke_impersonated_session()
    |> clear_session(:firmowid)
    |> put_session(:return_to, SettingsNavigation.canonical_path(:account))
    |> put_flash(:info, sign_in_again_reason(params))
    |> redirect(to: ~p"/zaloguj")
  end

  defp sign_in_again_reason(%{"cel" => "polaczenie"}), do: gettext("Log in again to connect another account.")

  defp sign_in_again_reason(_params), do: gettext("Log in again to close your account.")

  @secure_cookies Application.compile_env(:firmowid, :environment) == :prod

  @doc """
  Sets the remember-me cookie after every sign-in and on each day's first visit (see
  `FirmowidWeb.Auth.Plugs.KeepSignedIn`). Like the
  session cookie (see `FirmowidWeb.Core.Endpoint`), it is Secure only in production:
  development and tests reach Phoenix over plain http.
  """
  @spec put_remember_me_cookie(Plug.Conn.t(), String.t(), map()) :: Plug.Conn.t()
  def put_remember_me_cookie(conn, cookie_name, %{token: token, max_age: max_age}) do
    put_resp_cookie(conn, cookie_name, token,
      http_only: true,
      same_site: "Lax",
      secure: @secure_cookies,
      max_age: max_age
    )
  end

  defp revoke_impersonated_session(conn) do
    case get_session(conn, "impersonator_token") do
      nil ->
        conn

      token ->
        # Revoke the owner's token now and the superuser's parked one once it is
        # back in the session: a session that does not return to the superuser
        # (sign-out, a sign-in during the entry) must leave neither token usable.
        conn
        |> UserAuth.end_support_access()
        |> AshAuthentication.Plug.Helpers.revoke_session_tokens(:firmowid)
        |> put_session(:user_token, token)
        |> AshAuthentication.Plug.Helpers.revoke_session_tokens(:firmowid)
    end
  end

  # A sign-in replaces the whole session. In an impersonated session that would
  # drop the support access id and both tokens without recording the end, so end
  # the entry and revoke the tokens first, exactly as sign-out does. Outside an
  # impersonated session this is a no-op.
  defp renew_session(conn) do
    locale = get_session(conn, Locale.session_key())
    delete_csrf_token()

    conn
    |> revoke_impersonated_session()
    |> configure_session(renew: true)
    |> Plug.Conn.clear_session()
    |> put_session(Locale.session_key(), locale)
  end
end
