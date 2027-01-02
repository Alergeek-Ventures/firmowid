defmodule Firmowid.Sentry do
  @moduledoc """
  Owns Firmowid's Sentry integration, including privacy filtering and LiveView
  telemetry exception reporting.
  """

  # This module is the application's boundary to the Sentry SDK.
  # credo:disable-for-next-line Checks.RejectDirectSentrySdk
  alias Elixir.Sentry, as: SentrySDK
  alias Firmowid.ErrorKind

  require Logger

  @handler_id "#{inspect(__MODULE__)}"
  @events [
    [:phoenix, :live_view, :mount, :exception],
    [:phoenix, :live_view, :handle_params, :exception],
    [:phoenix, :live_view, :handle_event, :exception],
    [:phoenix, :live_view, :render, :exception],
    [:phoenix, :live_component, :handle_event, :exception],
    [:phoenix, :live_component, :update, :exception]
  ]

  @safe_headers ["user-agent"]
  @tag_keys [
    :source,
    :callback,
    :view,
    :live_action,
    :resource,
    :action,
    :stage,
    :error_kind,
    :error_fields,
    :invoice_id,
    :oban_worker,
    :oban_queue,
    :oban_state,
    :organization_id,
    :subject_type,
    :oban_job_id,
    :oban_attempt,
    :oban_max_attempts,
    :service,
    :institution_id
  ]
  @extra_keys [
    :resource,
    :action,
    :callback,
    :view,
    :error_count,
    :error_kinds,
    :user_id,
    :organization_id,
    :bank_account_id,
    :requisition_id,
    :session_id,
    :error_kind,
    :status,
    :operation,
    :agreement_id,
    :certificate_serial_number,
    :step,
    :failed_count,
    :service,
    :transaction_record_ids,
    :details,
    :lookup_error_kind,
    :passphrase_entered,
    :certificate_file_bytes,
    :key_file_bytes,
    :key_format,
    :key_encryption,
    :key_kdf_iterations,
    :key_kdf_prf
  ]
  @list_extra_keys [:error_kinds, :transaction_record_ids]
  @log_keys [
    :view,
    :live_action,
    :callback,
    :message_kind,
    :message_tag,
    :message_arity,
    :resource,
    :action,
    :action_type,
    :processing_target,
    :subject_type,
    :oban_job_id,
    :oban_worker,
    :oban_queue,
    :oban_state,
    :oban_attempt,
    :oban_max_attempts,
    :duration_ms,
    :total_in_package,
    :created,
    :skipped_known,
    :skipped_unsupported,
    :skipped_duplicate,
    :failed,
    :is_truncated,
    :agreement_id,
    :certificate_serial_number,
    :request_id,
    :user_id,
    :organization_id,
    :bank_account_id,
    :blob_id,
    :account_id,
    :requisition_id,
    :requisition_status,
    :institution_id,
    :leave_request_id,
    :digest_id,
    :invoice_id,
    :error_kind,
    :details_kind,
    :summary,
    :details,
    :service,
    :operation,
    :stage,
    :status,
    :bytes,
    :kind,
    :key_count,
    :health_check,
    :csp_directive,
    :csp_blocked,
    :csp_document,
    :csp_source,
    :csp_line,
    :passphrase_entered,
    :certificate_file_bytes,
    :key_file_bytes,
    :key_format,
    :key_encryption,
    :key_kdf_iterations,
    :key_kdf_prf,
    :mfa
  ]
  @context_fields %{
    os: [:name, :version],
    runtime: [:name, :version],
    trace: [:trace_id, :span_id, :parent_span_id, :op, :status, :origin, :sampled]
  }
  @default_fingerprint "{{ default }}"
  @password_login_fields [
    :session_cookie_present,
    :csrf_header_present,
    :csrf_form_present,
    :origin_matches_app,
    :referrer_matches_app
  ]

  @doc "Clears password-login diagnostics before a new request can fail during parsing."
  @spec clear_password_login_context() :: :ok
  def clear_password_login_context, do: SentrySDK.Context.set_extra_context(%{sign_in_presence: nil})

  @doc "Sets request-owned password-login presence flags without retaining input values."
  @spec put_password_login_context(Plug.Conn.t(), String.t(), String.t()) :: Plug.Conn.t()
  def put_password_login_context(conn, app_url, session_cookie_key) do
    diagnostics =
      if conn.method == "POST" and conn.request_path == "/auth/user/password/sign_in" do
        cookies = Plug.Conn.fetch_cookies(conn).req_cookies
        app_uri = URI.new!(app_url)

        %{
          session_cookie_present: Map.has_key?(cookies, session_cookie_key),
          csrf_header_present: Plug.Conn.get_req_header(conn, "x-csrf-token") != [],
          csrf_form_present: Map.has_key?(conn.body_params, "_csrf_token"),
          origin_matches_app: header_matches_app?(conn, "origin", app_uri),
          referrer_matches_app: header_matches_app?(conn, "referer", app_uri)
        }
      end

    # Context setters merge: replace the whole namespace even on a later request.
    SentrySDK.Context.set_extra_context(%{sign_in_presence: diagnostics})
    conn
  end

  defp header_matches_app?(conn, name, app_uri) do
    case Plug.Conn.get_req_header(conn, name) do
      [value] ->
        case URI.new(value) do
          {:ok, uri} ->
            is_nil(uri.userinfo) and uri.scheme == app_uri.scheme and
              uri.host == app_uri.host and uri.port == app_uri.port

          {:error, _} ->
            false
        end

      _ ->
        false
    end
  end

  @doc "Attaches the LiveView telemetry exception handler once at application startup."
  @spec setup() :: :ok | {:error, :already_exists}
  def setup, do: :telemetry.attach_many(@handler_id, @events, &__MODULE__.handle_event/4, :no_config)

  @doc "Captures an exception emitted by a LiveView telemetry span."
  @spec handle_event([atom()], map(), map(), :no_config) :: :ok
  def handle_event(event, _measurements, metadata, :no_config) do
    %{kind: kind, reason: reason, stacktrace: stacktrace} = metadata
    exception = Exception.normalize(kind, reason, stacktrace)
    callback = event |> Enum.slice(1, 2) |> Enum.map_join(".", &Atom.to_string/1)

    case capture_exception(exception,
           stacktrace: stacktrace,
           event_source: :live_view,
           tags: %{source: "live_view_telemetry", callback: callback},
           extra: build_extra(metadata, callback)
         ) do
      {:ok, _} ->
        Logger.metadata(sentry_live_view_captured: true)
        SentrySDK.Context.set_extra_context(%{sentry_live_view_captured: true})

      _ ->
        :ok
    end

    :ok
  rescue
    _ ->
      Logger.warning("Firmowid.Sentry failed to capture exception")
      :ok
  catch
    :exit, _reason ->
      Logger.warning("Firmowid.Sentry failed to capture exception")
      :ok
  end

  @doc "Captures an exception through the application's privacy-aware Sentry boundary."
  @spec capture_exception(Exception.t(), keyword()) :: SentrySDK.send_result()
  def capture_exception(exception, options \\ []), do: SentrySDK.capture_exception(exception, options)

  @doc "Removes private or personally identifying data from an event payload."
  @spec before_send(SentrySDK.Event.t() | SentrySDK.Transaction.t()) ::
          SentrySDK.Event.t() | SentrySDK.Transaction.t() | nil
  def before_send(%SentrySDK.Event{} = event) do
    cond do
      live_view_captured?(event) -> nil
      # A request for a missing page or record is answered with the 404 page; there is nothing to
      # fix. The same exception in a background job is still a bug, so only requests are skipped.
      event.source in [:plug, :live_view] and not_found?(event.original_exception) -> nil
      true -> scrub_event(event)
    end
  rescue
    error -> scrub_failure_event(event, error)
  end

  def before_send(%SentrySDK.Transaction{} = transaction) do
    scrub_transaction(transaction)
  rescue
    error ->
      Logger.warning("Firmowid.Sentry failed to scrub transaction",
        error_kind: ErrorKind.classify(error)
      )

      nil
  end

  def before_send(_), do: nil

  # The original payload may still contain private data, but dropping the event
  # would hide the error completely. Report only exception types, so the failure
  # stays visible in Sentry without leaking anything.
  defp scrub_failure_event(event, error) do
    error_kind = ErrorKind.classify(error)
    Logger.warning("Firmowid.Sentry failed to scrub event", error_kind: error_kind)

    exception_types =
      case exception_types(event.exception) do
        [] -> ["Firmowid.Sentry.ScrubFailure"]
        types -> types
      end

    %SentrySDK.Event{
      event_id: event.event_id,
      timestamp: event.timestamp,
      environment: event.environment,
      release: event.release,
      level: event.level,
      sdk: event.sdk,
      exception:
        Enum.map(exception_types, fn type ->
          %SentrySDK.Interfaces.Exception{
            type: type,
            value: "Sentry event scrubbing failed (#{error_kind})"
          }
        end),
      tags: %{error_kind: error_kind, source: "sentry_scrub_failure"},
      fingerprint: ["sentry_scrub_failure" | exception_types]
    }
  rescue
    _ -> nil
  end

  defp exception_types(exceptions) when is_list(exceptions) do
    for %{type: type} <- exceptions, is_binary(type), do: type
  end

  defp exception_types(_exceptions), do: []

  defp scrub_event(event) do
    %{
      event
      | user: scrub_user(event.user),
        request: scrub_request(event.request),
        transaction: scrub_url_string(event.transaction),
        extra: scrub_extra(event.extra),
        tags:
          event.extra
          |> logger_tags()
          |> Map.merge(event.tags || %{})
          |> put_exception_kind(event.original_exception)
          |> scrub_tags(),
        contexts: scrub_contexts(event.contexts),
        fingerprint: scrub_fingerprint(event.fingerprint),
        breadcrumbs: scrub_breadcrumbs(event.breadcrumbs),
        exception: scrub_exceptions(event.exception),
        threads: scrub_threads(event.threads),
        message: scrub_event_message(event),
        attachments: []
    }
  end

  @doc "Sanitizes a Sentry log event and drops health-check logs."
  @spec before_send_log(SentrySDK.LogEvent.t()) :: SentrySDK.LogEvent.t() | nil
  def before_send_log(%SentrySDK.LogEvent{attributes: attributes} = event) when is_map(attributes) do
    if attributes[:health_check] in [true, "true"] or not application_log_mfa?(attributes) do
      nil
    else
      %{
        event
        | parameters: nil,
          attributes: scrub_log_attributes(attributes)
      }
    end
  rescue
    _ -> nil
  end

  def before_send_log(_), do: nil

  @doc "Discards request body and retains no request body data in Plug context."
  @spec scrub_body(Plug.Conn.t()) :: map()
  def scrub_body(_conn), do: %{}

  @doc "Retains only non-sensitive request headers."
  @spec scrub_headers(Plug.Conn.t()) :: map()
  def scrub_headers(conn), do: safe_headers(conn.req_headers)

  @doc "Discards all request cookies."
  @spec scrub_cookies(Plug.Conn.t()) :: map()
  def scrub_cookies(_conn), do: %{}

  @doc "Builds a URL retaining scheme, host, and path while removing query and fragment."
  @spec scrub_url(Plug.Conn.t()) :: String.t()
  def scrub_url(conn), do: conn |> Plug.Conn.request_url() |> scrub_url_string()

  defp build_extra(metadata, callback) do
    assigns = get_in(metadata, [:socket, Access.key(:assigns)]) || %{}
    socket = metadata[:socket]

    %{}
    |> put_if_present(:callback, callback)
    |> put_if_present(:view, safe_value(socket && socket.view))
    |> put_if_present(:user_id, safe_value(assigns[:current_user] && assigns[:current_user].id))
    |> put_if_present(
      :organization_id,
      safe_value(assigns[:current_org] && assigns[:current_org].id)
    )
  end

  defp put_if_present(map, _key, nil), do: map
  defp put_if_present(map, key, value), do: Map.put(map, key, value)
  defp safe_value(value) when is_binary(value) or is_number(value) or is_atom(value), do: value
  defp safe_value(_value), do: nil

  defp scrub_user(user) when is_map(user), do: scalar_map(user, [:id])
  defp scrub_user(_user), do: nil

  defp scrub_request(%SentrySDK.Interfaces.Request{} = request) do
    %{
      request
      | url: scrub_url_string(request.url),
        query_string: nil,
        data: nil,
        cookies: nil,
        headers: safe_headers(request.headers),
        env: scrub_env(request.env)
    }
  end

  defp scrub_request(nil), do: nil
  defp scrub_request(_request), do: nil

  defp scrub_url_string(url) when is_binary(url) do
    url
    |> URI.parse()
    |> Map.update!(:path, &scrub_sensitive_route/1)
    |> Map.put(:userinfo, nil)
    |> Map.put(:query, nil)
    |> Map.put(:fragment, nil)
    |> URI.to_string()
  end

  defp scrub_url_string(nil), do: nil
  defp scrub_url_string(_url), do: nil

  @doc "Replaces the token a password reset, e-mail confirmation, sign-in code, news opt-out or shared invoice path carries."
  @spec scrub_sensitive_route(String.t() | nil) :: String.t() | nil
  def scrub_sensitive_route(nil), do: nil

  def scrub_sensitive_route(path),
    do:
      Regex.replace(
        ~r{(/(?:resetuj-haslo|potwierdz-email|zaloguj-kodem|rezygnacja-z-nowosci|faktura)/)[^/?#]+},
        path,
        "\\1[REDACTED_TOKEN]"
      )

  defp safe_headers(headers) when is_map(headers) do
    Enum.reduce(@safe_headers, %{}, fn key, acc ->
      case Map.fetch(headers, key) do
        {:ok, value} when is_binary(value) -> Map.put(acc, key, value)
        _ -> acc
      end
    end)
  end

  defp safe_headers(headers) when is_list(headers), do: headers |> Map.new() |> safe_headers()
  defp safe_headers(_headers), do: %{}

  # Without REMOTE_ADDR and REMOTE_PORT, which name the visitor.
  defp scrub_env(env) when is_map(env), do: Map.take(env, ~w(SERVER_NAME SERVER_PORT REQUEST_ID))

  defp scrub_env(_env), do: %{}

  defp scalar_map(map, keys) when is_map(map) do
    Enum.reduce(keys, %{}, fn key, acc ->
      case Map.fetch(map, key) do
        {:ok, value}
        when is_atom(value) or is_binary(value) or is_number(value) or is_boolean(value) ->
          Map.put(acc, key, value)

        _ ->
          acc
      end
    end)
  end

  defp logger_tags(%{logger_metadata: metadata}) when is_map(metadata),
    do: scalar_map(metadata, [:organization_id, :view, :live_action, :callback])

  defp logger_tags(_extra), do: %{}

  # Exception values are dropped, so keep their non-sensitive category instead,
  # for example the SQLSTATE of a Postgrex error.
  defp put_exception_kind(tags, nil), do: tags

  defp put_exception_kind(tags, exception),
    do: tags |> Map.put_new(:error_kind, ErrorKind.classify(exception)) |> cut_error_kind()

  # Sentry discards a tag over 200 characters, and a kind that names several fields can be longer.
  defp cut_error_kind(%{error_kind: kind} = tags) when is_binary(kind),
    do: %{tags | error_kind: String.slice(kind, 0, 200)}

  defp cut_error_kind(tags), do: tags

  defp scrub_tags(nil), do: nil
  defp scrub_tags(tags) when is_map(tags), do: tags |> scalar_map(@tag_keys) |> cut_error_kind()
  defp scrub_tags(_tags), do: %{}

  defp scrub_extra(extra) when is_map(extra) do
    scrubbed = scalar_map_or_lists(extra, @extra_keys)
    scrubbed = scrub_password_login(scrubbed, extra[:sign_in_presence])

    case extra[:logger_metadata] do
      metadata when is_map(metadata) ->
        Map.put(scrubbed, :logger_metadata, scalar_map(metadata, @log_keys -- [:mfa]))

      _ ->
        scrubbed
    end
  end

  defp scrub_extra(_extra), do: %{}

  defp scrub_password_login(extra, diagnostics) when is_map(diagnostics) do
    fields =
      for key <- @password_login_fields,
          is_boolean(diagnostics[key]),
          into: %{},
          do: {key, diagnostics[key]}

    # A namespace containing "password" is removed by Sentry's server-side PII rule.
    Map.put(extra, :sign_in_presence, fields)
  end

  defp scrub_password_login(extra, _diagnostics), do: extra

  defp scalar_map_or_lists(map, keys) do
    Enum.reduce(keys, %{}, fn key, acc ->
      case allowed_extra_value(map, key) do
        {:ok, value} -> Map.put(acc, key, value)
        :error -> acc
      end
    end)
  end

  defp allowed_extra_value(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} ->
        if scalar?(value) or (key in @list_extra_keys and flat_scalar_list?(value)),
          do: {:ok, value},
          else: :error

      :error ->
        :error
    end
  end

  defp scalar?(value) when is_atom(value) or is_binary(value) or is_number(value) or is_boolean(value), do: true

  defp scalar?(_value), do: false

  defp flat_scalar_list?(value) when is_list(value), do: Enum.all?(value, &scalar?/1)
  defp flat_scalar_list?(_value), do: false

  defp scrub_contexts(contexts) when is_map(contexts) do
    Enum.reduce(@context_fields, %{}, fn {name, fields}, acc ->
      case Map.fetch(contexts, name) do
        {:ok, value} when is_map(value) -> Map.put(acc, name, scalar_map(value, fields))
        _ -> acc
      end
    end)
  end

  defp scrub_contexts(_contexts), do: %{}

  defp scrub_fingerprint(fingerprint) when is_list(fingerprint),
    do: Enum.filter(fingerprint, &(&1 === @default_fingerprint))

  defp scrub_fingerprint(_fingerprint), do: []

  defp scrub_breadcrumbs(breadcrumbs) when is_list(breadcrumbs) do
    breadcrumbs
    |> Enum.map(fn
      %SentrySDK.Interfaces.Breadcrumb{} = breadcrumb -> %{breadcrumb | data: nil}
      _ -> nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp scrub_breadcrumbs(_breadcrumbs), do: []

  defp scrub_exceptions(exceptions) when is_list(exceptions), do: Enum.flat_map(exceptions, &scrub_exception_item/1)

  defp scrub_exceptions(_exceptions), do: []

  defp scrub_exception_item(%SentrySDK.Interfaces.Exception{} = exception),
    do: [
      %{
        exception
        | value: nil,
          mechanism: scrub_mechanism(exception.mechanism),
          stacktrace: scrub_stacktrace(exception.stacktrace)
      }
    ]

  defp scrub_exception_item(_exception), do: []

  defp scrub_mechanism(%SentrySDK.Interfaces.Exception.Mechanism{} = mechanism),
    do: %{mechanism | data: nil, meta: nil, help_link: nil}

  defp scrub_mechanism(_mechanism), do: nil

  defp scrub_stacktrace(%SentrySDK.Interfaces.Stacktrace{} = stacktrace),
    do: %{stacktrace | frames: scrub_frames(stacktrace.frames)}

  defp scrub_stacktrace(_stacktrace), do: nil

  defp scrub_frames(frames) when is_list(frames),
    do:
      Enum.flat_map(frames, fn
        %SentrySDK.Interfaces.Stacktrace.Frame{} = frame -> [%{frame | vars: nil}]
        _ -> []
      end)

  defp scrub_frames(_frames), do: []

  defp scrub_threads(nil), do: nil

  defp scrub_threads(threads) when is_list(threads),
    do:
      Enum.flat_map(threads, fn
        %SentrySDK.Interfaces.Thread{} = thread ->
          [%{thread | name: nil, state: nil, held_locks: nil, stacktrace: scrub_stacktrace(thread.stacktrace)}]

        _ ->
          []
      end)

  defp scrub_threads(_threads), do: []

  defp scrub_event_message(%SentrySDK.Event{exception: exception}) when is_list(exception) and exception != [], do: nil

  defp scrub_event_message(%SentrySDK.Event{message: %SentrySDK.Interfaces.Message{} = message}),
    do: %{message | params: nil}

  defp scrub_event_message(_event), do: nil

  defp scrub_transaction(transaction) do
    %{
      transaction
      | transaction: scrub_url_string(transaction.transaction),
        tags: scrub_tags(transaction.tags),
        data: %{},
        contexts: scrub_contexts(transaction.contexts),
        spans: scrub_spans(transaction.spans)
    }
  end

  defp scrub_spans(spans) when is_list(spans),
    do:
      Enum.flat_map(spans, fn
        %SentrySDK.Interfaces.Span{} = span ->
          [%{span | description: nil, tags: scrub_tags(span.tags), data: %{}, links: []}]

        _ ->
          []
      end)

  defp scrub_spans(_spans), do: []

  defp live_view_captured?(%SentrySDK.Event{source: source, extra: extra})
       when source in [:logger, :plug, :live_view] and is_map(extra) do
    extra[:sentry_live_view_captured] == true or
      match?(%{sentry_live_view_captured: true}, extra[:logger_metadata])
  end

  defp live_view_captured?(_event), do: false

  defp not_found?(%{__exception__: true} = exception), do: Plug.Exception.status(exception) == 404
  defp not_found?(_exception), do: false

  # `mfa` is a tuple; before_send_log has already checked it names an application function.
  defp scrub_log_attributes(attributes),
    do: attributes |> scalar_map(@log_keys) |> Map.merge(Map.take(attributes, [:mfa]))

  defp application_log_mfa?(%{mfa: {module, function, arity}})
       when is_atom(module) and is_atom(function) and is_integer(arity) and arity >= 0, do: application_module?(module)

  defp application_log_mfa?(_attributes), do: false

  defp application_module?(module) do
    name = Atom.to_string(module)

    name == "Elixir.Firmowid" or String.starts_with?(name, "Elixir.Firmowid.") or
      name == "Elixir.FirmowidWeb" or String.starts_with?(name, "Elixir.FirmowidWeb.") or
      name == "Elixir.FirmowidMcp" or String.starts_with?(name, "Elixir.FirmowidMcp.")
  end
end
