defmodule FirmowidUI.Ksef.Connection do
  @moduledoc "Shared LiveView state and interactions for the three KSeF connection methods."

  use Gettext, backend: Firmowid.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias Ash.Error.Invalid
  alias Ash.Notifier.Notification
  alias Firmowid.Analytics
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.OfflineCertificate
  alias Firmowid.Scope
  alias FirmowidUI.Components.Inputs
  alias FirmowidUI.Utilities.ForbiddenError
  alias Phoenix.LiveView.Socket
  alias Phoenix.Socket.Broadcast

  @statuses ~w(authenticating authenticating_epuap preparing_enrollment wait_for_certificate refreshing working failed)

  @doc "Initializes connection assigns, uploads and credential subscriptions for an administrator."
  @spec init(Socket.t(), Scope.t()) :: Socket.t()
  def init(socket, scope) do
    authorize_admin!(scope)

    if connected?(socket) do
      for status <- @statuses do
        Phoenix.PubSub.subscribe(Firmowid.PubSub, "credential:#{status}:#{scope.tenant}")
      end

      Phoenix.PubSub.subscribe(Firmowid.PubSub, "offline_certificate:#{scope.tenant}")
    end

    internal_credential =
      Credential.get_internal!(scope: scope, authorize?: true, query: [select: [:status]])

    socket
    |> assign(:ksef_connection_tenant, scope.tenant)
    |> assign(:ksef_credential, active_credential(scope))
    |> assign(:ksef_auth_challenge, nil)
    |> assign(:ksef_auth_method, :trusted_profile)
    |> assign(:ksef_auth_status, connection_status(internal_credential))
    |> assign(:ksef_failure, nil)
    |> assign(:ksef_fetching?, Ksef.fetching_invoices?(scope))
    |> assign(:ksef_offline_certificate, OfflineCertificate.get!(scope: scope))
    |> allow_upload(:ksef_credentials, accept: ~w(.crt .key), max_entries: 2)
    |> allow_upload(:signed_auth_token_request, accept: ~w(.xml), max_entries: 1)
  end

  @doc """
  Clears connection state, pending uploads and subscriptions of a socket set up by `init/2` when
  interface authorization expires.
  """
  @spec clear(Socket.t()) :: Socket.t()
  def clear(socket) do
    %{ksef_connection_tenant: tenant, uploads: uploads} = socket.assigns

    for status <- @statuses do
      Phoenix.PubSub.unsubscribe(Firmowid.PubSub, "credential:#{status}:#{tenant}")
    end

    Phoenix.PubSub.unsubscribe(Firmowid.PubSub, "offline_certificate:#{tenant}")

    socket =
      for name <- [:ksef_credentials, :signed_auth_token_request],
          entry <- uploads[name].entries,
          reduce: socket,
          do: (socket -> cancel_upload(socket, name, entry.ref))

    socket
    |> assign(:ksef_connection_tenant, nil)
    |> assign(:ksef_credential, nil)
    |> assign(:ksef_auth_challenge, nil)
    |> assign(:ksef_auth_method, :trusted_profile)
    |> assign(:ksef_auth_status, :idle)
    |> assign(:ksef_failure, nil)
    |> assign(:ksef_fetching?, false)
    |> assign(:ksef_offline_certificate, nil)
  end

  @doc """
  Whether the connected credential's access has ended. The organization still holds the
  credential, so it has to disconnect it before connecting again.
  """
  @spec expired?(%{expires_on: Date.t() | nil} | nil) :: boolean()
  def expired?(%{expires_on: %Date{} = expires_on}), do: Date.before?(expires_on, Date.utc_today())

  def expired?(_credential), do: false

  @doc "Handles an existing KSeF setup event with an explicit, authorized scope."
  @spec handle_event(String.t(), map(), Socket.t(), Scope.t()) :: {:noreply, Socket.t()}
  def handle_event(event, params, socket, scope) do
    authorize_admin!(scope)
    do_handle_event(event, params, socket, scope)
  end

  defp do_handle_event("save_ksef_token", %{"ksef_token" => token}, socket, scope) do
    case Credential.authenticate_with_token(token, scope: scope, authorize?: true) do
      {:ok, credential} ->
        authentication_started(socket, credential, scope)

      {:error, %Invalid{errors: [%{message: message} = error | _]}} ->
        LiveToast.send_toast(:error, Inputs.translate_error({message, Map.get(error, :vars, [])}))
        {:noreply, socket}

      {:error, _reason} ->
        LiveToast.send_toast(:error, gettext("Could not connect to KSeF. Please try again."))
        {:noreply, socket}
    end
  end

  defp do_handle_event("select_ksef_auth_method", %{"method" => method}, socket, _scope)
       when method in ~w(token trusted_profile certificate) do
    {:noreply,
     socket
     |> assign(:ksef_auth_method, String.to_existing_atom(method))
     |> assign(:ksef_failure, nil)}
  end

  defp do_handle_event(event, _params, socket, _scope)
       when event in ["validate_ksef_certificate", "validate_signed_auth_token_request"] do
    {:noreply, socket}
  end

  defp do_handle_event("download_ksef_auth_token_request", _params, socket, scope) do
    case Ksef.prepare_external_auth_token_request(scope) do
      {:ok, request} ->
        {:noreply,
         socket
         |> assign(:ksef_auth_challenge, request.challenge)
         |> push_event("download-ksef-auth-token-request", %{
           content: request.xml,
           filename: "wniosek.xml"
         })}

      {:error, _reason} ->
        LiveToast.send_toast(:error, gettext("Could not download the document from KSeF."))
        {:noreply, socket}
    end
  end

  # LiveView supplies managed temporary paths, never paths derived from client filenames.
  # sobelow_skip ["Traversal.FileModule"]
  defp do_handle_event("upload_signed_auth_token_request", _params, socket, scope) do
    uploaded_xml =
      consume_uploaded_entries(socket, :signed_auth_token_request, fn %{path: path}, _entry ->
        File.read(path)
      end)

    with [signed_xml] <- uploaded_xml,
         {:ok, _credential} <-
           Credential.enroll_ksef_certificate(signed_xml, socket.assigns.ksef_auth_challenge,
             scope: scope,
             authorize?: true
           ) do
      LiveToast.send_toast(:info, gettext("KSeF certificate generation has started."))

      {:noreply,
       socket
       |> assign(:ksef_auth_challenge, nil)
       |> assign(:ksef_auth_status, :authenticating_epuap)
       |> assign(:ksef_failure, nil)}
    else
      _error ->
        LiveToast.send_toast(
          :error,
          gettext("The signed document does not match the downloaded request.")
        )

        {:noreply, socket}
    end
  end

  # LiveView supplies managed temporary paths, never paths derived from client filenames.
  # sobelow_skip ["Traversal.FileModule"]
  defp do_handle_event("save_ksef_certificate", %{"private_key_password" => password}, socket, scope) do
    files =
      consume_uploaded_entries(socket, :ksef_credentials, fn %{path: path}, entry ->
        with {:ok, contents} <- File.read(path) do
          # The upload accepts the extensions in any case, as LiveView compares them lowercased.
          {:ok, {String.downcase(Path.extname(entry.client_name), :ascii), contents}}
        end
      end)

    with {".crt", certificate} <- List.keyfind(files, ".crt", 0),
         {".key", private_key} <- List.keyfind(files, ".key", 0) do
      case Credential.authenticate_with_uploaded_certificate(certificate, private_key, password,
             scope: scope,
             authorize?: true
           ) do
        {:ok, credential} ->
          authentication_started(socket, credential, scope)

        {:error, _reason} ->
          LiveToast.send_toast(
            :error,
            gettext("Could not sign in to KSeF. Check the files and the key password.")
          )

          {:noreply, socket}
      end
    else
      _ ->
        LiveToast.send_toast(:error, gettext("Choose a certificate and a private key."))
        {:noreply, socket}
    end
  end

  defp do_handle_event("fetch_ksef_invoices", _params, socket, scope) do
    fetching? = Ksef.fetching_invoices?(scope)

    Analytics.capture_business_event(:ksef_fetch_requested, scope.actor, scope.tenant, %{
      already_fetching: fetching?
    })

    if fetching? do
      {:noreply, assign(socket, :ksef_fetching?, true)}
    else
      :ok = Ksef.fetch_new_invoices(scope)
      LiveToast.send_toast(:info, gettext("Fetching invoices from KSeF has started."))
      {:noreply, assign(socket, :ksef_fetching?, true)}
    end
  end

  defp do_handle_event("turn_on_ksef_offline", _params, socket, scope) do
    case_result =
      case socket.assigns.ksef_offline_certificate do
        nil ->
          OfflineCertificate.request(scope: scope)

        offline_certificate ->
          OfflineCertificate.set_enabled(offline_certificate, true, scope: scope)
      end

    offline_mode_changed(case_result, socket)
  end

  defp do_handle_event("turn_off_ksef_offline", _params, socket, scope) do
    socket.assigns.ksef_offline_certificate
    |> OfflineCertificate.set_enabled(false, scope: scope)
    |> offline_mode_changed(socket)
  end

  defp do_handle_event("disconnect_ksef", _params, socket, scope) do
    case Ksef.unauthenticate(scope) do
      {:ok, _} ->
        LiveToast.send_toast(:info, gettext("Disconnected from KSeF."))

        {:noreply,
         socket
         |> assign(:ksef_credential, nil)
         |> assign(:ksef_offline_certificate, nil)
         |> assign(:ksef_auth_challenge, nil)
         |> assign(:ksef_auth_status, :idle)
         |> assign(:ksef_failure, nil)}

      {:error, _} ->
        LiveToast.send_toast(:error, gettext("An error occurred while disconnecting from KSeF."))
        {:noreply, socket}
    end
  end

  defp offline_mode_changed({:ok, offline_certificate}, socket),
    do: {:noreply, assign(socket, :ksef_offline_certificate, offline_certificate)}

  defp offline_mode_changed({:error, %Invalid{errors: [%{message: message} = error | _]}}, socket) do
    LiveToast.send_toast(:error, Inputs.translate_error({message, Map.get(error, :vars, [])}))
    {:noreply, socket}
  end

  @doc "Refreshes connection state from a tenant-matched credential PubSub notification."
  @spec handle_info(Broadcast.t(), Socket.t(), Scope.t()) :: {:noreply, Socket.t()}
  def handle_info(
        %Broadcast{topic: "credential:" <> topic, payload: %Notification{resource: Credential} = notification},
        socket,
        scope
      ) do
    authorize_admin!(scope)

    case String.split(topic, ":", parts: 2) do
      [status, tenant]
      when tenant == scope.tenant and tenant == socket.assigns.ksef_connection_tenant and
             status in @statuses ->
        update_status(socket, String.to_existing_atom(status), notification, scope)

      _ ->
        {:noreply, socket}
    end
  end

  def handle_info(%Broadcast{topic: "offline_certificate:" <> tenant}, socket, scope) do
    authorize_admin!(scope)

    if tenant == scope.tenant and tenant == socket.assigns.ksef_connection_tenant do
      {:noreply, assign(socket, :ksef_offline_certificate, OfflineCertificate.get!(scope: scope))}
    else
      {:noreply, socket}
    end
  end

  defp update_status(socket, status, notification, scope) do
    socket = assign(socket, :ksef_auth_status, status)

    case status do
      :working ->
        if notification.action != :recover_certificate_refresh do
          LiveToast.send_toast(:success, gettext("Connected to KSeF."))
        end

        {:noreply,
         socket
         |> assign(:ksef_failure, nil)
         |> assign(:ksef_credential, active_credential(scope))}

      :failed ->
        reason = Ash.Changeset.get_argument(notification.changeset, :reason)

        {:noreply,
         socket
         |> assign(:ksef_failure, %{reason: reason})
         |> assign(:ksef_credential, active_credential(scope))}

      :refreshing ->
        {:noreply, assign(socket, :ksef_credential, active_credential(scope))}

      _ ->
        {:noreply, socket}
    end
  end

  defp authentication_started(socket, credential, scope) do
    LiveToast.send_toast(:info, gettext("KSeF authentication has started."))

    {:noreply,
     socket
     |> assign(:ksef_credential, active_credential(scope))
     |> assign(:ksef_auth_status, credential.status)
     |> assign(:ksef_failure, nil)}
  end

  defp connection_status(nil), do: :idle
  defp connection_status(%Credential{status: status}), do: status

  defp active_credential(scope) do
    case Ksef.get_credential!(
           scope: scope,
           authorize?: true,
           query: [select: [:auth_type, :expires_on, :inserted_at]]
         ) do
      nil ->
        nil

      credential ->
        credential
        |> Map.take([:auth_type, :expires_on])
        |> Map.put(:cost_fetch, cost_fetch(credential, scope))
    end
  end

  # Disconnecting destroys the credential, so fetches of an earlier connection do not count.
  defp cost_fetch(%Credential{inserted_at: connected_at}, scope) do
    at = Ksef.last_cost_fetch_at(scope, connected_at)
    %{at: at, overdue?: DateTime.diff(DateTime.utc_now(), at || connected_at, :hour) >= 24}
  end

  defp authorize_admin!(%Scope{actor: %{member: %{role: :admin, organization_id: tenant}}, tenant: tenant})
       when is_binary(tenant), do: :ok

  defp authorize_admin!(_scope) do
    raise ForbiddenError, gettext("Only an administrator can manage KSeF.")
  end
end
