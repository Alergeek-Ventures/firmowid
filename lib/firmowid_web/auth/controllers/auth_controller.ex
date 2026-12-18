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
  alias Firmowid.Core.Member
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.User.Changes.RejectBlockedGoogleAccount.AccessBlocked
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Auth.Utilities.Navigation
  alias FirmowidWeb.Auth.Views.SignInCode
  alias FirmowidWeb.Infrastructure.Plugs.Locale
  alias FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Onboarding.Navigation, as: OnboardingNavigation
  alias FirmowidWeb.Onboarding.Utilities.LoginIntent
  alias FirmowidWeb.Onboarding.Utilities.SignInLink
  alias FirmowidWeb.Onboarding.Utilities.TeamInvite
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation

  require Logger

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

  # A login that belongs to the sign-up flow also founds the company of that visitor's draft, or
  # ties the draft to the account (see `onboarding_outcome/3`). Any other login is as it always was.
  def success(conn, activity, user, token) do
    outcome = onboarding_outcome(conn, activity, user)

    case outcome do
      {:founded, organization} ->
        conn
        |> put_session(:return_to, ~p"/rejestracja/gotowe?#{[firma: organization.id]}")
        |> complete_sign_in(activity, Core.load_member(user, organization.id), token)

      # The company is the flow's last step; this account's other steps wait for the rest of them.
      # The person joined the team of their invitation; the app opens in that company.
      {:joined, organization_id} ->
        complete_sign_in(conn, activity, Core.load_member(user, organization_id), token)

      {:attached, return_to} ->
        conn |> put_session(:return_to, return_to) |> complete_sign_in(activity, user, token)

      # The flow could not do what the login was for: the person is signed in, and lands where
      # the flow can go on, told why.
      {:back_to_flow, return_to, message, _reason} ->
        conn
        |> put_session(:return_to, return_to)
        |> LiveToast.put_toast(:error, message)
        |> complete_sign_in(activity, user, token)

      :none ->
        complete_sign_in(conn, activity, user, token)
    end
  end

  # A blocked account founds and joins nothing: it is turned away as ever (see `sign_in_or_deny/5`). Only a
  # login of the sign-up flow asks, so any other login makes no query of its own.
  defp unless_blocked(nil, _user), do: nil
  defp unless_blocked(source, user), do: if(blocked?(user), do: nil, else: source)

  defp blocked?(user) do
    user
    |> Core.load_member(selected_organization_id(user))
    |> Ash.load!(:access_block, actor: user)
    |> Map.fetch!(:access_block)
    |> is_nil()
    |> Kernel.not()
  end

  defp complete_sign_in(conn, activity, user, token) do
    visitor = PosthogVisitor.from_conn(conn)

    user =
      user
      |> Core.load_member(selected_organization_id(user))
      |> Ash.load!(:access_block, actor: user)

    capture_registration(activity, user, visitor, conn)
    sign_in_or_deny(conn, activity, user, token, visitor)
  end

  # What the sign-up flow makes of a login: the company founded, the draft tied to the account
  # (a login in the middle of the steps, which returns there), the team joined, back to the flow
  # with the reason when that could not be done, or nothing when the login is not the flow's or
  # its draft is gone (founded in another window). The flow's own are the sign-in code that came by its link, whose signed token
  # names the draft, and a Google or password login begun in the flow, marked in the session (see
  # `LoginIntent`) by the visitor's own cookie. A visitor who is signed in already is in the
  # settings, not in the flow.
  defp onboarding_outcome(conn, activity, user) do
    case conn |> onboarding_source(activity, user) |> unless_blocked(user) do
      nil ->
        :none

      source ->
        outcome = flow_outcome(source, user)

        Analytics.capture_registration_login_outcome(
          user,
          login_method(activity),
          outcome_properties(outcome),
          PosthogVisitor.from_conn(conn)
        )

        outcome
    end
  end

  defp flow_outcome(%{join: code}, user) when is_binary(code), do: join_team(code, user)
  defp flow_outcome(%{draft_id: draft_id, from: nil}, user), do: found_company(draft_id, user)

  defp flow_outcome(%{draft_id: draft_id, from: from}, user), do: attach_draft(draft_id, from, user)

  # The flow's logins: a sign-in code, Google, or a password (signing in or setting one).
  defp login_method({:otp, _phase}), do: :email_code
  defp login_method({provider, _phase}), do: provider

  defp outcome_properties({:back_to_flow, _return_to, _message, reason}), do: %{outcome: :back_to_flow, reason: reason}

  defp outcome_properties({outcome, _detail}), do: %{outcome: outcome, reason: nil}
  defp outcome_properties(:none), do: %{outcome: :none, reason: nil}

  defp onboarding_source(conn, {:otp, :sign_in}, user) do
    with link when is_binary(link) <- conn.params["onboarding_link"],
         {:ok, %{"email" => email} = payload} <- SignInLink.binding(link),
         true <- String.downcase(email) == String.downcase(to_string(user.email)),
         true <- sent_to_draft_address?(payload) do
      %{draft_id: payload["draft_id"], from: payload["from"], join: payload["join_code"]}
    else
      _not_from_the_flow -> nil
    end
  end

  defp onboarding_source(conn, {provider, phase}, _user)
       when {provider, phase} in [{:google, :callback}, {:password, :sign_in}, {:password, :register}] do
    if is_nil(conn.assigns[:current_user]), do: LoginIntent.fetch(conn)
  end

  defp onboarding_source(_conn, _activity, _user), do: nil

  # A link is bound to the address it was sent to: a draft whose address changed since belongs to
  # whoever holds the new one, not to the old link.
  defp sent_to_draft_address?(%{"draft_id" => draft_id, "email" => email}) when is_binary(draft_id) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_link}, tenant: nil}

    case Core.get_onboarding_draft_by_id(draft_id, scope: scope) do
      {:ok, %{email: draft_email}} -> SignInLink.same_address?(email, draft_email)
      _gone -> false
    end
  end

  defp sent_to_draft_address?(_team_link), do: true

  # The code is used up only now, with the account that logged in. A code used or withdrawn
  # meanwhile sends the person back to the team screen, which says so.
  defp join_team(code, user) do
    case TeamInvite.join(code, user) do
      {:ok, organization_id} ->
        {:joined, organization_id}

      {:error, message} ->
        {:back_to_flow, OnboardingNavigation.team_path(), message, :join_failed}
    end
  end

  defp found_company(draft_id, user) do
    case Core.finalize_onboarding_draft(draft_id, user, actor: user) do
      {:ok, %{organization: organization, ksef_state: ksef_state, bank_state: bank_state}} ->
        Analytics.capture_onboarding_founded(user, organization, ksef_state, bank_state)
        {:founded, organization}

      {:ok, %{error: :not_yours}} ->
        not_yours()

      # A draft that has not got through the steps goes on at the step it reached.
      {:ok, %{error: :incomplete}} ->
        case Core.get_onboarding_draft_by_id(draft_id, scope: link_scope()) do
          {:ok, %OnboardingDraft{} = draft} ->
            not_founded(OnboardingNavigation.resume_path(draft), :incomplete)

          {:ok, nil} ->
            :none
        end

      # The transaction was rolled back: the answers wait in the draft, and the code is used up.
      {:error, _error} ->
        not_founded(OnboardingNavigation.path(:plan), :rolled_back)
    end
  end

  defp not_founded(return_to, reason),
    do:
      {:back_to_flow, return_to, pgettext("registration", "We couldn't set up the company. Check the earlier steps."),
       reason}

  # The draft is tied to another account (that one logged in in the middle of the steps).
  defp not_yours,
    do:
      {:back_to_flow, OnboardingNavigation.start_path(),
       pgettext(
         "registration",
         "This company is being set up on another account. Log in with that account to finish it."
       ), :not_yours}

  defp attach_draft(draft_id, from, user) do
    with step when not is_nil(step) <- OnboardingNavigation.from_step(from),
         {:ok, %OnboardingDraft{user_id: owner} = draft} <-
           Core.get_onboarding_draft_by_id(draft_id, scope: link_scope()) do
      attach_draft(draft, owner, step, user)
    else
      _no_step_or_draft -> :none
    end
  end

  defp attach_draft(draft, owner, step, user) when owner in [nil, user.id] do
    Core.assign_onboarding_draft_user!(draft, user.id, scope: link_scope())
    {:attached, OnboardingNavigation.path(step)}
  end

  defp attach_draft(_draft, _owner, _step, _user), do: not_yours()

  defp link_scope, do: %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_link}, tenant: nil}

  defp sign_in_or_deny(conn, activity, user, token, visitor) do
    case user.access_block do
      nil -> sign_in(conn, activity, user, token, visitor)
      block -> deny_sign_in(conn, user, block)
    end
  end

  # A rejected cookie banner suppresses only the anonymous events (see Firmowid.Analytics);
  # the account-linked account_created is still sent with its consent.
  defp capture_registration({:password, :register}, user, visitor, _conn) do
    Analytics.capture_registration_submitted(%{outcome: :success}, visitor)
    Analytics.capture_account_created(user, :password, visitor)
  end

  # A Google callback of an already signed-in visitor is the settings flow: it connects or
  # re-authorizes Google for that account instead of being a sign-up attempt, so only the
  # account_created event below is relevant to it (and that is skipped for existing accounts).
  # A blocked account is reported as blocked; account_created is sent either way.
  defp capture_registration({:google, :callback}, user, visitor, conn) do
    skipped? = Ash.Resource.get_metadata(user, :upsert_skipped)

    if is_nil(conn.assigns[:current_user]) do
      result =
        cond do
          user.access_block -> :access_blocked
          skipped? -> :signed_in
          true -> :account_created
        end

      Analytics.capture_google_auth_completed(%{result: result}, visitor)
    end

    if !skipped?, do: Analytics.capture_account_created(user, :google, visitor)
  end

  # A sign-in code creates the account unless one exists, which the upsert then skips.
  defp capture_registration({:otp, :sign_in}, user, visitor, _conn) do
    if !Ash.Resource.get_metadata(user, :upsert_skipped),
      do: Analytics.capture_account_created(user, :email_code, visitor)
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

  # Only an existing account signs in here. A password registration and a Google or code
  # login that created the account (its upsert was not skipped, see capture_registration/4)
  # report account_created instead, and a password reset is not a sign-in.
  defp maybe_capture_user_signed_in({:password, :sign_in}, user, visitor),
    do: Analytics.capture_user_signed_in(user, :password, visitor)

  defp maybe_capture_user_signed_in({:google, :callback}, user, visitor) do
    if Ash.Resource.get_metadata(user, :upsert_skipped),
      do: Analytics.capture_user_signed_in(user, :google, visitor)
  end

  defp maybe_capture_user_signed_in({:otp, :sign_in}, user, visitor) do
    if Ash.Resource.get_metadata(user, :upsert_skipped),
      do: Analytics.capture_user_signed_in(user, :email_code, visitor)
  end

  defp maybe_capture_user_signed_in(_activity, _user, _visitor), do: :ok

  defp maybe_put_sign_in_toast(conn, {:password, :reset}),
    do: LiveToast.put_toast(conn, :success, gettext("Password changed successfully"))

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

  defp own_draft?(conn, draft_id) do
    case get_session(conn, "onboarding_draft_token") do
      token when is_binary(token) ->
        match?({:ok, %{id: ^draft_id}}, Core.get_onboarding_draft(token))

      _no_cookie ->
        false
    end
  end

  # A binding that does not verify is not the flow's: its code is not counted (see `Analytics`).
  defp code_flow({_state, %{"join_code" => join_code}}) when is_binary(join_code), do: :team
  defp code_flow({_state, _payload}), do: :company
  defp code_flow(:invalid), do: nil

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

  # A blocked account whose Google identity is linked is stopped before the strategy resolves
  # it (see `Firmowid.Core.User.Changes.RejectBlockedGoogleAccount`). A signed-in account
  # connecting that identity in the settings gets the generic failure below instead.
  def failure(conn, {:google, :callback}, %AuthenticationFailed{
        caused_by: %Forbidden{errors: [%AccessBlocked{user: user, block: block}]}
      })
      when not is_map_key(conn.assigns, :current_user) or is_nil(conn.assigns.current_user) do
    Analytics.capture_google_auth_completed(
      %{result: :access_blocked},
      PosthogVisitor.from_conn(conn)
    )

    deny_sign_in(conn, user, block)
  end

  # A code of the sign-up flow that does not work (wrong, used, expired) leads back to the screen of the
  # code, which says so and offers a new one. The binding says where the visitor came from.
  def failure(conn, {:otp, :sign_in}, reason) when is_map_key(conn.params, "onboarding_link") do
    error = if rate_limited?(reason), do: :limit, else: :wrong

    binding = to_string(conn.params["onboarding_link"])
    verified = SignInLink.verify(binding)

    path =
      case verified do
        {_state, %{"join_code" => join_code}} when is_binary(join_code) ->
          OnboardingNavigation.team_sent_path(join_code, error, binding)

        # The screen of the code needs the draft of the browser; a browser without it (the button
        # of the mail opened elsewhere) is told on the screen that offers a new code, which needs none.
        {_state, %{"draft_id" => draft_id} = payload} ->
          if own_draft?(conn, draft_id),
            do:
              OnboardingNavigation.sent_path(
                OnboardingNavigation.from_step(payload["from"]),
                error
              ),
            else: ~p"/rejestracja/link-wygasl/#{binding}"

        :invalid ->
          ~p"/zaloguj"
      end

    # The address is the one the binding was signed for, not the one the form says.
    email = with {_state, %{"email" => email}} <- verified, do: email

    if error == :wrong,
      do:
        Analytics.capture_registration_code_rejected(
          %{flow: code_flow(verified)},
          PosthogVisitor.from_conn(conn)
        )

    # The wrong code stays in the cells, as designed; it is a guess that failed, so it is no secret.
    conn
    |> put_flash(:code_attempt, to_string(get_in(conn.params, ["user", "otp"])))
    |> put_flash(:code_email, to_string(email))
    |> redirect(to: path)
  end

  def failure(conn, activity, reason) do
    capture_registration_failure(activity, reason, PosthogVisitor.from_conn(conn), conn)

    {message, path} =
      activity |> failure_message_and_path(reason) |> back_to_flow(conn, activity, reason)

    log_auth_failure(conn, activity, reason)

    conn
    |> put_failure_flash(activity, reason, message)
    |> keep_email(activity)
    |> redirect(to: path)
  end

  # A login the sign-up flow began returns to the flow: a Google login to the screen it left from,
  # a password for an address that has an account to the screen that says so.
  defp back_to_flow({message, path}, conn, {:google, _phase}, _reason) do
    case LoginIntent.fetch(conn) do
      %{join: code} when is_binary(code) ->
        {message, OnboardingNavigation.team_login_path(code)}

      %{from: nil} ->
        {message, OnboardingNavigation.path(:login)}

      %{from: from} ->
        {message, OnboardingNavigation.in_steps_path(OnboardingNavigation.from_step(from))}

      nil ->
        {message, path}
    end
  end

  defp back_to_flow({message, path}, conn, {:password, :register}, reason) do
    cond do
      is_nil(LoginIntent.fetch(conn)) -> {message, path}
      duplicate_email?(reason) -> {message, OnboardingNavigation.existing_account_path()}
      true -> {message, OnboardingNavigation.password_path()}
    end
  end

  defp back_to_flow(result, _conn, _activity, _reason), do: result

  defp capture_registration_failure({:password, :register}, reason, visitor, _conn) do
    outcome = if duplicate_email?(reason), do: :email_taken, else: :other
    Analytics.capture_registration_submitted(%{outcome: outcome}, visitor)
  end

  defp capture_registration_failure({:google, _phase}, reason, visitor, conn) do
    if is_nil(conn.assigns[:current_user]) do
      result = if unconfirmed_user_error?(reason), do: :password_account_exists, else: :error
      Analytics.capture_google_auth_completed(%{result: result}, visitor)
    end
  end

  defp capture_registration_failure(_activity, _reason, _visitor, _conn), do: :ok

  # The sign-up page shows a taken email under its field instead of in a toast.
  defp put_failure_flash(conn, {:password, :register}, reason, message) do
    if duplicate_email?(reason),
      do: put_flash(conn, :email_error, message),
      else: put_flash(conn, :error, message)
  end

  defp put_failure_flash(conn, _activity, _reason, message), do: put_flash(conn, :error, message)

  # The login and sign-up views prefill the email field from this flash.
  defp keep_email(conn, {:password, phase}) when phase in [:sign_in, :register],
    do: put_flash(conn, :email, submitted_email(conn))

  defp keep_email(conn, {:otp, :request}), do: put_flash(conn, :email, submitted_email(conn))

  # The code page reads the address from the session, also after a link opened in another browser.
  defp keep_email(conn, {:otp, :sign_in}), do: put_session(conn, SignInCode.session_key(), submitted_email(conn))

  defp keep_email(conn, _activity), do: conn

  # A crafted form can send anything in place of the address.
  defp submitted_email(%Plug.Conn{params: %{"user" => %{"email" => email}}}) when is_binary(email), do: email

  defp submitted_email(_conn), do: nil

  defp duplicate_email?(%Invalid{errors: errors}) when is_list(errors),
    do: Enum.any?(errors, &match?(%Ash.Error.Changes.InvalidAttribute{field: :email}, &1))

  defp duplicate_email?(_reason), do: false

  defp failure_message_and_path({:password, :register}, reason) do
    if duplicate_email?(reason),
      do: {gettext("This email is already taken."), ~p"/zarejestruj"},
      else: {account_creation_failed_message(), ~p"/zarejestruj"}
  end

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

  defp failure_message_and_path({:google, _phase}, reason) do
    if unconfirmed_user_error?(reason) do
      {gettext(
         "This email address already has an account with a password. To log in with Google, reset the password first."
       ), ~p"/resetuj-haslo"}
    else
      {gettext("Google sign-in failed. Try again."), ~p"/zaloguj"}
    end
  end

  defp failure_message_and_path(_activity, _reason), do: {invalid_credentials_message(), ~p"/zaloguj"}

  defp invalid_credentials_message, do: gettext("Incorrect email or password.")

  defp account_creation_failed_message do
    gettext("Could not create the account. Check the form and try again.")
  end

  defp log_auth_failure(conn, {:google, phase}, reason) do
    Logger.warning(
      "Google authentication failed phase=#{phase} path=#{conn.request_path} reason=#{auth_failure_reason(reason)}"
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
      " oauth_endpoint=#{google_oauth_endpoint(assent_request_url(response))}" <>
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
  defp google_oauth_endpoint("https://accounts.google.com/.well-known/openid-configuration"), do: :discovery

  defp google_oauth_endpoint("https://oauth2.googleapis.com/token"), do: :token
  defp google_oauth_endpoint("https://openidconnect.googleapis.com/v1/userinfo"), do: :userinfo
  defp google_oauth_endpoint("https://www.googleapis.com/oauth2/v3/certs"), do: :jwks
  defp google_oauth_endpoint(_url), do: :unknown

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
    |> LiveToast.put_toast(:notice, gettext("Signed out."))
    |> redirect(to: ~p"/")
  end

  @doc """
  Counts a Google sign-up or sign-in attempt, then starts the OAuth flow.

  The Google buttons on the sign-up and sign-in pages submit a form here rather than link to
  the OAuth start: crawlers follow links but do not submit forms, and every crawler visit
  used to count as an attempt. A direct visit or another Google flow goes straight to the
  OAuth start and is not counted. Nothing is stored on the visitor's device: the callback
  is told apart by whether the visitor is already signed in (see `success/4`).
  """
  def start_google(conn, %{"strona" => page}) do
    Analytics.capture_google_auth_started(
      %{page: Navigation.google_auth_page(page)},
      PosthogVisitor.from_conn(conn)
    )

    conn |> LoginIntent.delete() |> redirect(to: ~p"/auth/user/google")
  end

  @doc """
  Signs out and sends to the sign-in page, which returns to the account settings,
  so the account can be closed right after signing in (see
  `Firmowid.Checks.RecentSignIn`). The remember-me cookie goes too: it would sign
  the browser in again without a credential.
  """
  def sign_in_again(conn, _params) do
    conn
    |> revoke_impersonated_session()
    |> clear_session(:firmowid)
    |> put_session(:return_to, SettingsNavigation.canonical_path(:account))
    |> put_flash(:info, gettext("Log in again to close your account."))
    |> redirect(to: ~p"/zaloguj")
  end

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
