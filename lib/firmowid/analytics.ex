defmodule Firmowid.Analytics do
  @moduledoc """
  Captures allowlisted server-side events and synchronizes user identity in PostHog.

  Uses stable user/organization IDs and approved properties. Identity sync explicitly
  permits the current account email for person profiles and flag management. Anonymous
  events use one fresh random ID each and create no person profile.

  Server events also read the visitor's cookie-banner answer, the team-browser marker and,
  when geolocation is on, the visitor's address. The first two come from first-party cookies
  (see FirmowidWeb.Infrastructure.Utilities.PosthogVisitor). Browser telemetry keeps its own
  consent gates.

  Business events carry only allowlisted properties.

  A step of a company's setup is reported from a background job, which has no session: such an
  event cannot tell that a superuser is behind the change (see `capture_onboarding_step/2`).
  """

  alias Firmowid.Core
  alias Firmowid.Core.Organization
  alias Firmowid.Core.ServiceAccount
  alias Firmowid.Core.User
  alias Firmowid.SystemActor

  @doc """
  Whether PostHog may geolocate events and record sessions.

  Off in production until the new privacy policy and cookie texts take effect (see
  config/config.exs); on in development and tests.
  """
  @spec location_and_recordings?() :: boolean()
  def location_and_recordings? do
    Application.get_env(:firmowid, :analytics_location_and_recordings, false)
  end

  @doc """
  Stamps an event without a visitor IP with `"$geoip_disable" => true`, so PostHog does not
  attribute it to our server's location. An event carrying the visitor's `$ip` keeps its
  location; with geolocation off the hook also drops any `$ip` the event carries.

  Configured once as PostHog's `:before_send`, which runs for every event the SDK
  queues, including SDK-generated `$feature_flag_called` events, whose property
  allowlist drops global properties.
  """
  @spec geoip(map()) :: map()
  def geoip(%{properties: properties} = event) do
    if location_and_recordings?() and Map.has_key?(properties, "$ip") do
      event
    else
      properties = properties |> Map.delete("$ip") |> Map.put("$geoip_disable", true)
      %{event | properties: properties}
    end
  end

  @event_names %{
    invoice_created: "invoice_created",
    sales_invoice_creator_opened: "sales_invoice_creator_opened",
    sales_invoice_edit_opened: "sales_invoice_edit_opened",
    sales_invoice_correction_opened: "sales_invoice_correction_opened",
    ksef_fetch_requested: "ksef_fetch_requested",
    bank_connection_completed: "bank_connection_completed",
    time_entry_created: "time_entry_created",
    payroll_rates_updated: "payroll_rates_updated",
    counterparty_created: "counterparty_created",
    counterparty_updated: "counterparty_updated",
    onboarding_started: "onboarding_started",
    onboarding_step_completed: "onboarding_step_completed",
    onboarding_step_viewed: "onboarding_step_viewed",
    onboarding_completed: "onboarding_completed",
    heard_from_answered: "heard_from_answered",
    leave_request_created: "leave_request_created",
    delegation_created: "delegation_created",
    guidance_email_sent: "guidance_email_sent"
  }

  # The steps of the setup a company reports as completed. A step the owner skipped completes
  # nothing; the funnel shows it as the step that was not finished.
  @onboarding_steps [:ksef, :bank]

  # The steps of the setup a company can be shown, in the order it walks them. The last one a
  # company reached shows where it stopped, even when the skipped steps left no other trace.
  @onboarding_viewed_steps [:ksef, :bank, :plan, :gotowe]

  # Where the owner who signed up heard about Firmowid.
  @heard_from_sources [
    :search,
    :ai_assistant,
    :recommendation,
    :accountant,
    :social_media,
    :other
  ]

  # Where an issued invoice came from: the way its issuer used the app, or the process that issued it.
  @invoice_sources [:wizard, :draft, :assistant, :api, :stripe, :mcp]
  # Where a counterparty came from: a form the user filled in, or a suggestion they accepted.
  @counterparty_sources [:form, :invoice_creator, :suggestion]
  # Where a time entry came from: the time tracking form, the inbox timer, the assistant, an MCP
  # client, or one of the APIs.
  @time_entry_sources [:form, :timer, :assistant, :mcp, :api]

  @typedoc """
  The visitor's cookie-banner answer, as the server could read it.

  "undecided" covers both a visitor who has not answered and a value we do not know.
  """
  @type consent :: :accepted | :rejected | :undecided

  @typedoc """
  What a server event may say about the visitor behind it: their consent, whether the
  browser belongs to the team and, when the request carried one, their address (see
  FirmowidWeb.Infrastructure.Utilities.PosthogVisitor).
  """
  @type visitor :: %{
          required(:consent) => consent(),
          required(:internal?) => boolean(),
          required(:ip) => String.t() | nil,
          optional(:ad_click) => ad_click() | nil
        }

  @typedoc "The Google Ads click a visitor arrived from: its parameter, ID and Unix time."
  @type ad_click :: %{type: String.t(), id: String.t(), clicked_at: integer()}

  @ad_click_cookie ~r/\A(gclid|gbraid|wbraid):([\w-]{1,200}):(\d{10})\z/

  @consent_values %{accepted: "accepted", rejected: "rejected", undecided: "undecided"}
  @registration_outcomes [:success, :email_taken, :password_too_short, :other]
  @google_auth_pages [:registration, :login, :onboarding, :onboarding_team]
  @google_auth_results [
    :account_created,
    :signed_in,
    :password_account_exists,
    :access_blocked,
    :error
  ]

  # The screens of the sign-up flow (FirmowidWeb.Onboarding), named as its routes' actions are.
  @registration_steps [
    :start,
    :company,
    :industry,
    :ksef,
    :bank,
    :plan,
    :team,
    :login,
    :login_in_steps,
    :team_login
  ]
  @nip_check_results [:found, :not_found, :invalid, :degraded]
  # Whose sign-in code it is: a visitor founding a company, or a person joining a team.
  @registration_flows [:company, :team]
  @login_outcomes [:founded, :joined, :attached, :back_to_flow, :none]
  @login_outcome_reasons [:incomplete, :rolled_back, :not_yours, :join_failed, nil]

  @doc """
  Synchronizes the current account email to its PostHog person profile, independently of browser consent.

  A superuser's session as the account (see `Firmowid.Core.impersonator_id/1`) is not synchronized.
  """
  @spec identify_user(map() | nil, visitor()) :: :ok
  def identify_user(%{id: user_id, email: email} = user, visitor) when not is_nil(user_id) and not is_nil(email) do
    if Application.get_env(:posthog, :enable, false) and enabled?() and not impersonated?(user) do
      # This SDK has no identify helper; its capture API supports PostHog's
      # $identify/$set protocol without changing the business-event allowlist.
      PostHog.bare_capture(
        "$identify",
        to_string(user_id),
        put_ip(%{"$set" => %{"email" => to_string(email)}}, visitor)
      )
    end

    :ok
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  def identify_user(_user, _visitor), do: :ok

  @doc """
  Captures an allowlisted organization-scoped event of the acting user, ignoring invalid inputs
  or telemetry failures.

  An automatic process or a company API key has no person behind it, so its issued invoice carries
  the organization as the distinct ID and creates no person profile for it.

  Nothing is captured in a superuser's session as the user (see `Firmowid.Core.impersonator_id/1`).
  """
  @spec capture_business_event(atom(), term(), term(), map()) :: :ok
  def capture_business_event(event, actor, organization_id, properties \\ %{})

  def capture_business_event(event, %User{id: user_id} = actor, organization_id, properties)
      when is_atom(event) and not is_nil(organization_id) and is_map(properties) do
    if impersonated?(actor) do
      :ok
    else
      capture_user_event(event, user_id, organization_id, properties)
    end
  rescue
    _ -> :ok
  end

  def capture_business_event(:invoice_created, %SystemActor{org_id: organization_id}, organization_id, properties)
      when not is_nil(organization_id) and is_map(properties) do
    capture_organization_event(:invoice_created, organization_id, properties)
  end

  def capture_business_event(:invoice_created, %ServiceAccount{}, organization_id, properties)
      when not is_nil(organization_id) and is_map(properties) do
    capture_organization_event(:invoice_created, organization_id, properties)
  end

  def capture_business_event(_event, _actor, _organization_id, _properties), do: :ok

  @doc """
  Captures that a guidance email (`Firmowid.Guidance`) went out to a member: which email, by
  its key, and which variant of it.
  """
  @spec capture_guidance_email_sent(Ash.UUID.t(), Ash.UUID.t(), atom(), atom()) :: :ok
  def capture_guidance_email_sent(user_id, organization_id, email, variant) do
    capture_user_event(:guidance_email_sent, user_id, organization_id, %{
      email: email,
      variant: variant
    })
  end

  @doc """
  Captures one completed step of a company's setup, attributed to the company's owner.

  Only a company whose onboarding is still pending counts; one that already finished reports
  nothing, so connecting another bank account later is not a step of the setup.

  The step happens in a background job that runs as a system actor and knows no session, so,
  unlike `capture_business_event/4`, a superuser's impersonation cannot be detected here.
  """
  @spec capture_onboarding_step(atom(), term()) :: :ok
  def capture_onboarding_step(step, organization_id) when step in @onboarding_steps do
    capture_owner_onboarding_step(step, organization_id, true)
  end

  def capture_onboarding_step(_step, _organization_id), do: :ok

  @doc """
  Captures a completed step whose connection finished after the company's onboarding was
  already completed — only the KSeF connection a sign-up-flow draft hands over when KSeF
  answers (see Firmowid.Ksef.Workers.OnboardingConnectionWorker). The visitor made the
  connection during sign-up, before the company existed, so it still counts as a step of
  the setup; a connection made later in the settings never comes through here.
  """
  @spec capture_onboarding_step_after_founding(atom(), term()) :: :ok
  def capture_onboarding_step_after_founding(step, organization_id) when step in @onboarding_steps do
    capture_owner_onboarding_step(step, organization_id, false)
  end

  def capture_onboarding_step_after_founding(_step, _organization_id), do: :ok

  @doc """
  Captures the founding of a company through the sign-up flow: each connection the draft
  had already verified (:connected) as a completed step, then the completed onboarding.

  Call only after the founding transaction has committed. The onboarding_started
  notifier is delivered at commit, so capturing inside the transaction would put
  onboarding_completed ahead of it in PostHog; the same commit is also why the steps
  are captured here rather than through capture_onboarding_step/2, whose pending-only
  gate the just-founded company no longer passes. A connection still :connecting at
  founding counts only when it actually completes (see
  capture_onboarding_step_after_founding/2 for KSeF).
  """
  @spec capture_onboarding_founded(User.t(), Organization.t(), atom(), atom()) :: :ok
  def capture_onboarding_founded(user, organization, ksef_state, bank_state) do
    for {step, state} <- [ksef: ksef_state, bank: bank_state], state == :connected do
      capture_business_event(:onboarding_step_completed, user, organization.id, %{step: step})
    end

    capture_business_event(:onboarding_completed, user, organization.id)
  end

  @doc """
  Reads the cookie-banner answer from the cookie_consent cookie value (written by
  assets/js/telemetry/consent.js), or from the connect parameter carrying it.
  """
  @spec consent_status(term()) :: consent()
  def consent_status("accepted"), do: :accepted
  def consent_status("rejected"), do: :rejected
  def consent_status(_value), do: :undecided

  @doc """
  Reads the Google Ads click from the fw_ad_click cookie value (written by
  assets/js/telemetry/ad_click.js), or nil when there is none or it is malformed.
  """
  @spec ad_click(term()) :: ad_click() | nil
  def ad_click(value) when is_binary(value) do
    case Regex.run(@ad_click_cookie, value, capture: :all_but_first) do
      [type, id, clicked_at] -> %{type: type, id: id, clicked_at: String.to_integer(clicked_at)}
      nil -> nil
    end
  end

  def ad_click(_value), do: nil

  @doc """
  Captures a successful password, Google or sign-in code account registration, without requiring an organization.

  The event stays account-linked, so it is sent even after the visitor rejected analytics and
  carries "consent" => "rejected" instead. With geolocation on, that choice does not remove the
  visitor's address from the event: account events keep their `$ip`.

  A visitor who accepted the cookie banner and arrived from a Google Ads click also gets the
  click (`ad_click_type`, `ad_click_id`, `ad_click_at`), which is uploaded to Google Ads as an
  offline conversion.
  """
  @spec capture_account_created(map(), :password | :google | :email_code, visitor()) :: :ok
  def capture_account_created(%{id: user_id}, method, visitor)
      when not is_nil(user_id) and method in [:password, :google, :email_code] and is_map(visitor) do
    properties = visitor |> visitor_properties() |> put_ad_click(visitor)
    capture_account_event("account_created", user_id, method, properties)
  end

  def capture_account_created(_user, _method, _visitor), do: :ok

  @doc """
  Captures a view of the sign-up page, anonymously and only for the first connected mount.

  A visitor who rejected the cookie banner is not captured at all.
  """
  @spec capture_registration_page_viewed(map(), visitor()) :: :ok
  def capture_registration_page_viewed(properties, visitor) do
    case validate_registration_page_viewed(properties) do
      {:ok, safe_properties} ->
        capture_anonymous_event("registration_page_viewed", safe_properties, visitor)

      :error ->
        :ok
    end
  end

  @doc """
  Captures a screen of the sign-up flow the visitor opened, anonymously.

  A visitor who rejected the cookie banner is not captured at all.
  """
  @spec capture_registration_step_viewed(map(), visitor()) :: :ok
  def capture_registration_step_viewed(%{step: step}, visitor) when step in @registration_steps do
    capture_anonymous_event(
      "registration_step_viewed",
      %{"step" => Atom.to_string(step)},
      visitor
    )
  end

  def capture_registration_step_viewed(_properties, _visitor), do: :ok

  @doc """
  Captures what the NIP step learned about a typed NIP: a wrong check digit, or the registers'
  answer, `:degraded` when they did not give one. Anonymous; a visitor who rejected the cookie
  banner is not captured at all.
  """
  @spec capture_registration_nip_checked(map(), visitor()) :: :ok
  def capture_registration_nip_checked(%{result: result}, visitor) when result in @nip_check_results do
    capture_anonymous_event(
      "registration_nip_checked",
      %{"result" => Atom.to_string(result)},
      visitor
    )
  end

  def capture_registration_nip_checked(_properties, _visitor), do: :ok

  @doc """
  Captures a sign-in code the sign-up flow sent, anonymously.

  A visitor who rejected the cookie banner is not captured at all.
  """
  @spec capture_registration_code_sent(map(), visitor()) :: :ok
  def capture_registration_code_sent(%{flow: flow}, visitor) when flow in @registration_flows do
    capture_anonymous_event("registration_code_sent", %{"flow" => Atom.to_string(flow)}, visitor)
  end

  def capture_registration_code_sent(_properties, _visitor), do: :ok

  @doc """
  Captures a sign-in code of the sign-up flow that was wrong or no longer valid, anonymously.

  A visitor who rejected the cookie banner is not captured at all.
  """
  @spec capture_registration_code_rejected(map(), visitor()) :: :ok
  def capture_registration_code_rejected(%{flow: flow}, visitor) when flow in @registration_flows do
    capture_anonymous_event(
      "registration_code_rejected",
      %{"flow" => Atom.to_string(flow)},
      visitor
    )
  end

  def capture_registration_code_rejected(_properties, _visitor), do: :ok

  @doc """
  Captures a visitor shown that the link of the sign-up flow's email stopped working, anonymously.

  A visitor who rejected the cookie banner is not captured at all.
  """
  @spec capture_registration_link_expired(map(), visitor()) :: :ok
  def capture_registration_link_expired(%{flow: flow}, visitor) when flow in @registration_flows do
    capture_anonymous_event(
      "registration_link_expired",
      %{"flow" => Atom.to_string(flow)},
      visitor
    )
  end

  def capture_registration_link_expired(_properties, _visitor), do: :ok

  @doc """
  Captures what a login begun in the sign-up flow came to (see
  FirmowidWeb.Auth.Controllers.AuthController): the company founded, the team joined, the draft
  tied to the account, back to the flow with the reason, or nothing. Account-linked, as
  `capture_user_signed_in/3` is.
  """
  @spec capture_registration_login_outcome(
          map(),
          :password | :google | :email_code,
          map(),
          visitor()
        ) :: :ok
  def capture_registration_login_outcome(%{id: user_id}, method, %{outcome: outcome, reason: reason}, visitor)
      when not is_nil(user_id) and method in [:password, :google, :email_code] and outcome in @login_outcomes and
             reason in @login_outcome_reasons do
    properties = %{
      "outcome" => Atom.to_string(outcome),
      "reason" => reason && Atom.to_string(reason)
    }

    capture_account_event(
      "registration_login_outcome",
      user_id,
      method,
      put_ip(properties, visitor)
    )
  end

  def capture_registration_login_outcome(_user, _method, _properties, _visitor), do: :ok

  @doc """
  Captures a sign-up attempt that the form itself rejected, with the reason it did.

  A valid form is submitted to the controller, which captures the attempt there with its real
  outcome (see FirmowidWeb.Auth.Controllers.AuthController). A visitor who rejected the cookie
  banner is not captured at all.
  """
  @spec capture_registration_submitted(map(), visitor()) :: :ok
  def capture_registration_submitted(%{outcome: outcome}, visitor) when outcome in @registration_outcomes do
    capture_anonymous_event(
      "registration_submitted",
      %{"outcome" => Atom.to_string(outcome)},
      visitor
    )
  end

  def capture_registration_submitted(_properties, _visitor), do: :ok

  @doc """
  Captures a visitor starting Google from the sign-up or sign-in page, or from the sign-up flow
  (`:onboarding` for a company, `:onboarding_team` for a person joining a team), anonymously.

  A visitor who rejected the cookie banner is not captured at all.
  """
  @spec capture_google_auth_started(map(), visitor()) :: :ok
  def capture_google_auth_started(%{page: page}, visitor) when page in @google_auth_pages do
    capture_anonymous_event("google_auth_started", %{"page" => Atom.to_string(page)}, visitor)
  end

  def capture_google_auth_started(_properties, _visitor), do: :ok

  @doc """
  Captures how a Google sign-up or sign-in attempt ended, anonymously.

  A visitor who rejected the cookie banner is not captured at all.
  """
  @spec capture_google_auth_completed(map(), visitor()) :: :ok
  def capture_google_auth_completed(%{result: result}, visitor) when result in @google_auth_results do
    capture_anonymous_event(
      "google_auth_completed",
      %{"result" => Atom.to_string(result)},
      visitor
    )
  end

  def capture_google_auth_completed(_properties, _visitor), do: :ok

  @doc "Captures a successful sign-in after account access has been granted."
  @spec capture_user_signed_in(map(), :password | :google | :email_code, visitor()) :: :ok
  def capture_user_signed_in(%{id: user_id} = user, method, visitor)
      when not is_nil(user_id) and method in [:password, :google, :email_code] do
    groups =
      case user do
        %{member: %{organization_id: organization_id}} ->
          %{"$groups" => %{"organization" => to_string(organization_id)}}

        _user ->
          %{}
      end

    capture_account_event("user_signed_in", user_id, method, put_ip(groups, visitor))
  end

  def capture_user_signed_in(_user, _method, _visitor), do: :ok

  # Attributes a setup step to the company's owner. With only_while_pending? a company
  # that already finished reports nothing, so connecting another bank account later is not
  # a step of the setup.
  defp capture_owner_onboarding_step(step, organization_id, only_while_pending?) do
    actor = %SystemActor{org_id: organization_id, role: :onboarding_tracker}

    case Core.get_organization(organization_id, actor: actor) do
      {:ok, %Organization{owner_id: owner_id, onboarding_completed_at: completed_at}}
      when not only_while_pending? or is_nil(completed_at) ->
        capture_user_event(:onboarding_step_completed, owner_id, organization_id, %{step: step})

      _ ->
        :ok
    end
  rescue
    # The step is reported from the action's own job (a KSeF session, a bank status check),
    # which must not fail and retry because of telemetry.
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  # One fresh random ID per event keeps anonymous events unlinkable, and no person profile is
  # created for them. A rejected cookie banner suppresses them entirely.
  defp capture_anonymous_event(event, properties, visitor) do
    if visitor.consent != :rejected do
      properties =
        properties
        |> Map.merge(visitor_properties(visitor))
        |> Map.put("$process_person_profile", false)
        |> Map.put("surface", "app")
        |> Map.put("auth_state", "anonymous")

      if enabled?(), do: PostHog.bare_capture(event, Ash.UUID.generate(), properties)
    end

    :ok
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  defp visitor_properties(visitor) when is_map(visitor) do
    %{"consent" => Map.get(@consent_values, visitor[:consent], "undecided")}
    |> put_internal(visitor)
    |> put_ip(visitor)
  end

  defp put_ad_click(properties, %{consent: :accepted, ad_click: %{type: type, id: id, clicked_at: clicked_at}}) do
    Map.merge(properties, %{
      "ad_click_type" => type,
      "ad_click_id" => id,
      "ad_click_at" => clicked_at |> DateTime.from_unix!() |> DateTime.to_iso8601()
    })
  end

  defp put_ad_click(properties, _visitor), do: properties

  defp put_internal(properties, %{internal?: true}), do: Map.put(properties, "is_internal", true)
  defp put_internal(properties, _visitor), do: properties

  # The visitor's address goes out only when geolocation is on. PostHog's GeoIP transformation
  # reads it before the project discards the IP, so it never becomes a stored property.
  defp put_ip(properties, %{ip: ip}) when is_binary(ip) do
    if location_and_recordings?(), do: Map.put(properties, "$ip", ip), else: properties
  end

  defp put_ip(properties, _visitor), do: properties

  defp validate_registration_page_viewed(%{returned_after_error: returned?, referrer_path: referrer_path})
       when is_boolean(returned?) and (is_binary(referrer_path) or is_nil(referrer_path)) do
    {:ok, %{"returned_after_error" => returned?, "referrer_path" => referrer_path}}
  end

  defp validate_registration_page_viewed(_properties), do: :error

  defp capture_account_event(event, user_id, method, properties) do
    if enabled?() do
      properties =
        Map.merge(properties, %{
          "method" => Atom.to_string(method),
          "surface" => "app",
          "auth_state" => "identified"
        })

      PostHog.bare_capture(event, to_string(user_id), properties)
    end

    :ok
  rescue
    _ -> :ok
  end

  # An automatic process or a company API key has no person, so PostHog gets the organization as
  # the distinct ID and keeps the event out of person profiles while still attributing it to the
  # organization group.
  defp capture_organization_event(event, organization_id, properties) do
    with {:ok, event_name} <- Map.fetch(@event_names, event),
         {:ok, safe_properties} <- validate_properties(event, properties),
         true <- enabled?() do
      properties =
        safe_properties
        |> Map.put("$process_person_profile", false)
        |> Map.put("$groups", %{"organization" => to_string(organization_id)})
        |> Map.put("surface", "app")
        |> Map.put("auth_state", "system")

      PostHog.bare_capture(event_name, "organization:" <> to_string(organization_id), properties)
    end

    :ok
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  defp capture_user_event(event, user_id, organization_id, properties) do
    with {:ok, event_name} <- Map.fetch(@event_names, event),
         {:ok, safe_properties} <- validate_properties(event, properties),
         true <- enabled?() do
      properties =
        safe_properties
        |> Map.merge(%{"surface" => "app", "auth_state" => "identified"})
        |> Map.put("$groups", %{"organization" => to_string(organization_id)})

      PostHog.bare_capture(event_name, to_string(user_id), properties)
    end

    :ok
  rescue
    _ -> :ok
  end

  defp impersonated?(%User{} = user), do: not is_nil(Core.impersonator_id(user))
  defp impersonated?(_user), do: false

  defp enabled? do
    match?(%{enabled: true}, PostHog.config())
  rescue
    _ -> false
  end

  defp validate_properties(event, properties)
       when event in [
              :sales_invoice_creator_opened,
              :sales_invoice_edit_opened,
              :sales_invoice_correction_opened,
              :bank_connection_completed,
              :counterparty_updated,
              :leave_request_created,
              :delegation_created
            ] do
    if properties == %{}, do: {:ok, %{}}, else: :error
  end

  defp validate_properties(:invoice_created, %{source: source}) when source in @invoice_sources,
    do: {:ok, %{"source" => Atom.to_string(source)}}

  defp validate_properties(:invoice_created, _properties), do: :error

  defp validate_properties(:guidance_email_sent, %{email: email, variant: variant})
       when is_atom(email) and is_atom(variant),
       do: {:ok, %{"email" => Atom.to_string(email), "variant" => Atom.to_string(variant)}}

  defp validate_properties(:counterparty_created, %{source: source}) when source in @counterparty_sources,
    do: {:ok, %{"source" => Atom.to_string(source)}}

  defp validate_properties(:time_entry_created, %{source: source}) when source in @time_entry_sources,
    do: {:ok, %{"source" => Atom.to_string(source)}}

  defp validate_properties(:onboarding_started, properties) when properties == %{}, do: {:ok, %{}}

  defp validate_properties(:onboarding_step_completed, %{step: step}) when step in @onboarding_steps,
    do: {:ok, %{"step" => Atom.to_string(step)}}

  defp validate_properties(:onboarding_step_viewed, %{step: step}) when step in @onboarding_viewed_steps,
    do: {:ok, %{"step" => Atom.to_string(step)}}

  defp validate_properties(:onboarding_completed, %{heard_from: source}) when source in @heard_from_sources,
    do: {:ok, %{"heard_from" => Atom.to_string(source)}}

  defp validate_properties(:onboarding_completed, properties) when properties == %{}, do: {:ok, %{}}

  defp validate_properties(:heard_from_answered, %{heard_from: source}) when source in @heard_from_sources,
    do: {:ok, %{"heard_from" => Atom.to_string(source)}}

  defp validate_properties(:payroll_rates_updated, %{changed_employee_count: count})
       when is_integer(count) and count >= 0, do: {:ok, %{"changed_employee_count" => count}}

  defp validate_properties(:ksef_fetch_requested, %{already_fetching: fetching?}) when is_boolean(fetching?),
    do: {:ok, %{"already_fetching" => fetching?}}

  defp validate_properties(_event, _properties), do: :error
end
