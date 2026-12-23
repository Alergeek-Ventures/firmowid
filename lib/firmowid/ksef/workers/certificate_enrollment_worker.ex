defmodule Firmowid.Ksef.Workers.CertificateEnrollmentWorker do
  @moduledoc """
  Authenticates an organization with external XAdES and enrolls a KSeF certificate.

  Each asynchronous boundary is represented by a separate Oban job. Sensitive
  XML, authentication tokens and private keys are encrypted in job arguments.

  Enrollment flow:
      -> authenticate
      -> poll_authentication
      -> submit_certificate_enrollment
      -> poll_certificate_enrollment

  Certificate refresh flow:
      -> refresh_certificate
      -> poll_certificate_refresh

  Offline certificate flow, for a first request or a renewal (`Firmowid.Ksef.OfflineCertificate`):
      -> request_offline_certificate
      -> poll_offline_certificate
  """

  use Oban.Worker,
    queue: :ksef_sessions,
    max_attempts: 5

  alias Firmowid.Degradation
  alias Firmowid.ErrorKind
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.OfflineCertificate
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Ksef.Workers.SessionWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  @poll_interval_seconds 5
  # An hour of polling (720 x 5 s), like the KSeF export and submission polls.
  @max_poll_snoozes 720

  @doc "Enqueues the first stage with an encrypted signed XML document."
  @spec enqueue(String.t(), Ash.UUID.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(signed_xml, organization_id) do
    %{
      "action" => "authenticate",
      "organization_id" => organization_id,
      "signed_xml" => encrypt!(signed_xml)
    }
    |> new()
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  @doc "Enqueues certificate rollover bound to the credential's current refresh."
  @spec enqueue_refresh(Credential.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue_refresh(%Credential{organization_id: organization_id} = credential) do
    enqueue_stage("refresh_certificate", organization_id, refresh_generation(credential))
  end

  @doc "Enqueues issuing of an Offline certificate bound to the row's current request."
  @spec enqueue_offline(OfflineCertificate.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue_offline(%OfflineCertificate{organization_id: organization_id} = offline_certificate) do
    enqueue_stage(
      "request_offline_certificate",
      organization_id,
      offline_request(offline_certificate)
    )
  end

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"action" => action, "organization_id" => organization_id} = args} = job) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }

    perform_action(action, args, scope, job)
  end

  defp perform_action("authenticate", args, scope, job) do
    case Credential.get_internal!(scope: scope) do
      %Credential{status: :authenticating_epuap} = credential ->
        signed_xml = decrypt!(args["signed_xml"])

        case ApiClient.submit_xades_auth_request(signed_xml) do
          {:ok, operation} ->
            enqueue_stage("poll_authentication", scope.tenant, %{
              "reference_number" => operation.reference_number,
              "authentication_token" => encrypt!(operation.authentication_token)
            })

          {:error, reason} ->
            handle_enrollment_failure(credential, scope, reason, job)
        end

      nil ->
        {:cancel, :no_credentials}

      %Credential{} ->
        {:cancel, :already_connected}
    end
  end

  defp perform_action("poll_authentication", args, scope, job) do
    credential = Credential.get_internal!(scope: scope)
    authentication_token = decrypt!(args["authentication_token"])

    case args["reference_number"]
         |> ApiClient.fetch_auth_status(authentication_token)
         |> within_poll_limit(job) do
      :pending ->
        {:snooze, @poll_interval_seconds}

      :success ->
        case ApiClient.redeem_authentication_token(authentication_token) do
          {:ok, tokens} ->
            Credential.prepare_enrollment!(credential, scope: scope)

            enqueue_stage("submit_certificate_enrollment", scope.tenant, %{
              "access_token" => encrypt!(tokens.access_token)
            })

          {:error, reason} ->
            handle_enrollment_failure(credential, scope, reason, job)
        end

      {:error, reason} ->
        handle_enrollment_failure(credential, scope, reason, job)
    end
  end

  defp perform_action("submit_certificate_enrollment", args, scope, job) do
    credential = Credential.get_internal!(scope: scope)
    access_token = decrypt!(args["access_token"])

    case request_certificate(access_token, :authentication) do
      {:ok, %{reference_number: reference_number, private_key: private_key}} ->
        Credential.wait_for_certificate!(credential, scope: scope)

        enqueue_stage("poll_certificate_enrollment", scope.tenant, %{
          "reference_number" => reference_number,
          "access_token" => args["access_token"],
          "private_key" => encrypt!(private_key)
        })

      {:error, :certificate_limit_exhausted} ->
        Credential.delete_failed!(credential, :certificate_limit_exhausted, scope: scope)
        {:cancel, :certificate_limit_exhausted}

      {:error, reason} ->
        handle_enrollment_failure(credential, scope, reason, job)
    end
  end

  defp perform_action("refresh_certificate", args, scope, job) do
    case refreshing_credential(scope, args) do
      {:ok, credential} ->
        access_token = SessionWorker.get_access_token!(scope.tenant)

        with {:ok, %{reference_number: reference_number, private_key: private_key}} <-
               request_certificate(access_token, :authentication),
             {:ok, _job} <-
               enqueue_stage(
                 "poll_certificate_refresh",
                 scope.tenant,
                 Map.merge(refresh_generation(credential), %{
                   "reference_number" => reference_number,
                   "private_key" => encrypt!(private_key)
                 })
               ) do
          :ok
        else
          {:error, reason} -> handle_refresh_failure(credential, scope, reason, job)
        end

      {:error, reason} ->
        {:cancel, reason}
    end
  end

  defp perform_action("poll_certificate_enrollment", args, scope, job) do
    credential = Credential.get_internal!(scope: scope)
    access_token = decrypt!(args["access_token"])
    reference_number = args["reference_number"]
    private_key = decrypt!(args["private_key"])

    case access_token |> retrieve_certificate(reference_number) |> within_poll_limit(job) do
      :pending ->
        {:snooze, @poll_interval_seconds}

      {:ok, certificate} ->
        credentials = certificate_credentials(certificate, private_key)

        with {:ok, _credential} <-
               Credential.complete_certificate_enrollment(credential, credentials, scope: scope),
             :ok <- ApiClient.revoke_refresh_token(access_token) do
          :ok
        else
          {:error, reason} -> handle_enrollment_failure(credential, scope, reason, job)
        end

      {:error, reason} ->
        handle_enrollment_failure(credential, scope, reason, job)
    end
  end

  defp perform_action("poll_certificate_refresh", args, scope, _job)
       when not is_map_key(args, "credential_id") or not is_map_key(args, "refresh_started_at") do
    # A poll without a refresh generation cannot prove its certificate is current,
    # so restart the refresh with bound jobs. Remove once no such jobs remain
    # (generations were introduced on 2026-10-23).
    case refreshing_credential(scope, args) do
      {:ok, credential} ->
        with {:ok, _job} <- enqueue_refresh(credential) do
          {:cancel, :unbound_certificate_refresh_restarted}
        end

      {:error, reason} ->
        {:cancel, reason}
    end
  end

  defp perform_action("poll_certificate_refresh", args, scope, job) do
    case refreshing_credential(scope, args) do
      {:ok, credential} ->
        access_token = SessionWorker.get_access_token!(scope.tenant)
        reference_number = args["reference_number"]
        private_key = decrypt!(args["private_key"])

        case access_token |> retrieve_certificate(reference_number) |> within_poll_limit(job) do
          :pending ->
            {:snooze, @poll_interval_seconds}

          {:ok, certificate} ->
            credentials = certificate_credentials(certificate, private_key)

            case Credential.supersede_certificate(credential, credentials, scope: scope) do
              {:ok, _credential} -> :ok
              {:error, reason} -> handle_refresh_failure(credential, scope, reason, job)
            end

          {:error, reason} ->
            handle_refresh_failure(credential, scope, reason, job)
        end

      {:error, reason} ->
        {:cancel, reason}
    end
  end

  defp perform_action("request_offline_certificate", args, scope, job) do
    case requested_offline_certificate(scope, args) do
      {:ok, offline_certificate} ->
        with {:ok, access_token} <- SessionWorker.get_access_token(scope.tenant),
             {:ok, %{reference_number: reference_number, private_key: private_key}} <-
               request_certificate(access_token, :offline),
             {:ok, _job} <-
               enqueue_stage(
                 "poll_offline_certificate",
                 scope.tenant,
                 Map.merge(offline_request(offline_certificate), %{
                   "reference_number" => reference_number,
                   "private_key" => encrypt!(private_key)
                 })
               ) do
          :ok
        else
          {:error, reason} -> handle_offline_failure(offline_certificate, scope, reason, job)
        end

      {:error, reason} ->
        {:cancel, reason}
    end
  end

  defp perform_action("poll_offline_certificate", args, scope, job) do
    case requested_offline_certificate(scope, args) do
      {:ok, offline_certificate} ->
        result =
          with {:ok, access_token} <- SessionWorker.get_access_token(scope.tenant),
               {:ok, certificate} <-
                 access_token
                 |> retrieve_certificate(args["reference_number"])
                 |> within_poll_limit(job),
               credentials = certificate_credentials(certificate, decrypt!(args["private_key"])),
               {:ok, _offline_certificate} <-
                 OfflineCertificate.store(offline_certificate, credentials, scope: scope) do
            :ok
          end

        case result do
          :ok ->
            :ok

          :pending ->
            {:snooze, @poll_interval_seconds}

          {:error, reason} ->
            handle_offline_poll_failure(offline_certificate, scope, args, reason, job)
        end

      {:error, reason} ->
        {:cancel, reason}
    end
  end

  defp enqueue_stage(action, organization_id, stage_args) do
    stage_args
    |> Map.merge(%{
      "action" => action,
      "organization_id" => organization_id
    })
    |> new()
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  @doc """
  Asks KSeF for a certificate of `type` with a fresh key and returns the enrollment's reference
  number and the PEM key; the certificate itself is issued later (see `retrieve_certificate/2`).
  """
  @spec request_certificate(String.t(), :authentication | :offline) ::
          {:ok, %{reference_number: String.t(), private_key: String.t()}} | {:error, term()}
  def request_certificate(access_token, type) do
    with {:ok, limits} <- ApiClient.get_certificate_limits(access_token),
         :ok <- validate_limits(limits),
         {:ok, enrollment_data} <- ApiClient.get_certificate_enrollment_data(access_token),
         {:ok, %{csr: csr, private_key: private_key}} <-
           generate_certificate_enrollment(enrollment_data),
         {:ok, reference_number} <-
           ApiClient.submit_certificate_enrollment(
             access_token,
             certificate_name(type),
             csr,
             type
           ) do
      {:ok, %{reference_number: reference_number, private_key: private_key}}
    end
  end

  @doc "Returns the certificate of an enrollment, `:pending` while KSeF has not issued it."
  @spec retrieve_certificate(String.t(), String.t()) ::
          {:ok, String.t()} | :pending | {:error, term()}
  def retrieve_certificate(access_token, reference_number) do
    case ApiClient.get_certificate_enrollment_status(access_token, reference_number) do
      :pending -> :pending
      {:ok, serial_number} -> ApiClient.retrieve_certificate(access_token, serial_number)
      {:error, reason} -> {:error, reason}
    end
  end

  # A snooze does not use up an attempt; Oban counts snoozes in the job's meta. Past the
  # limit a pending operation fails like any other error of its stage.
  @doc "Turns a `:pending` poll into a timeout error once the job has been snoozed for an hour."
  @spec within_poll_limit(term(), Oban.Job.t()) :: term()
  def within_poll_limit(:pending, %Oban.Job{meta: meta}) do
    if Map.get(meta, "snoozed", 0) < @max_poll_snoozes,
      do: :pending,
      else: {:error, :poll_timeout}
  end

  def within_poll_limit(result, _job), do: result

  @doc "Returns the credentials JSON a `Credential` stores for a certificate Firmowid generated."
  @spec certificate_credentials(String.t(), String.t()) :: String.t()
  def certificate_credentials(certificate, private_key) do
    Jason.encode!(%{
      "certificate" => certificate,
      "private_key" => private_key,
      "private_key_password" => nil
    })
  end

  defp validate_limits(%{
         "canRequest" => true,
         "certificate" => %{"remaining" => certificate_remaining},
         "enrollment" => %{"remaining" => enrollment_remaining}
       })
       when certificate_remaining > 0 and enrollment_remaining > 0, do: :ok

  defp validate_limits(_limits), do: {:error, :certificate_limit_exhausted}

  defp generate_certificate_enrollment(enrollment_data) when is_map(enrollment_data) do
    subject =
      certificate_subject_attributes()
      |> Enum.flat_map(&certificate_subject_attributes(enrollment_data, &1))
      |> X509.RDNSequence.new()

    private_key = X509.PrivateKey.new_ec(:secp256r1)
    csr = X509.CSR.new(private_key, subject, hash: :sha256)

    {:ok,
     %{
       csr: csr |> X509.CSR.to_der() |> Base.encode64(),
       private_key: X509.PrivateKey.to_pem(private_key, wrap: true)
     }}
  rescue
    error -> {:error, {:csr_generation_failed, error}}
  end

  defp certificate_subject_attributes do
    [
      {"commonName", :commonName},
      {"surname", :surname},
      {"serialNumber", :serialNumber},
      {"countryName", :countryName},
      {"organizationName", :organizationName},
      {"givenName", :givenName},
      {"uniqueIdentifier", {2, 5, 4, 45}},
      {"organizationIdentifier", {2, 5, 4, 97}}
    ]
  end

  defp certificate_subject_attributes(data, {key, attribute}) do
    data[key]
    |> List.wrap()
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.map(fn value ->
      case attribute do
        oid when is_tuple(oid) -> {oid, {:asn1_OPENTYPE, der_utf8_string(value)}}
        name -> {name, value}
      end
    end)
  end

  defp der_utf8_string(value) when byte_size(value) < 128, do: <<0x0C, byte_size(value), value::binary>>

  defp der_utf8_string(value) when byte_size(value) < 256, do: <<0x0C, 0x81, byte_size(value), value::binary>>

  defp der_utf8_string(value), do: <<0x0C, 0x82, byte_size(value)::16, value::binary>>

  # The name tells the certificates apart in the taxpayer's KSeF certificate list.
  defp certificate_name(:authentication), do: "Firmowid-#{Date.to_iso8601(Date.utc_today())}"
  defp certificate_name(:offline), do: "Firmowid-Offline-#{Date.to_iso8601(Date.utc_today())}"

  defp encrypt!(value), do: value |> Firmowid.Vault.encrypt!() |> Base.encode64()

  defp decrypt!(value), do: value |> Base.decode64!() |> Firmowid.Vault.decrypt!()

  defp retrying?(%Oban.Job{attempt: attempt, max_attempts: max_attempts}), do: attempt < max_attempts

  defp refresh_generation(credential) do
    %{
      "credential_id" => credential.id,
      "refresh_started_at" => DateTime.to_iso8601(credential.updated_at)
    }
  end

  defp refreshing_credential(scope, args) do
    case Credential.get_internal!(scope: scope) do
      %Credential{status: :refreshing, auth_type: auth_type} = credential
      when auth_type in [:certificate, :generated_certificate] ->
        if current_refresh?(credential, args) do
          {:ok, credential}
        else
          {:error, :stale_certificate_refresh}
        end

      %Credential{status: :refreshing} = credential ->
        Credential.recover_certificate_refresh!(credential, scope: scope)
        {:error, :not_certificate_credential}

      %Credential{} ->
        {:error, :refresh_not_in_progress}

      nil ->
        {:error, :no_credentials}
    end
  end

  defp current_refresh?(credential, %{"credential_id" => id, "refresh_started_at" => started_at}) do
    credential.id == id and DateTime.to_iso8601(credential.updated_at) == started_at
  end

  # An unbound initial stage only starts a fresh request for the current credential.
  defp current_refresh?(_credential, _args), do: true

  # Every failed attempt, including the final one, returns the error so the Oban
  # integration reports it; the final attempt first restores the working credential.
  defp handle_refresh_failure(credential, scope, reason, job) do
    if not retrying?(job) do
      Logger.error(
        "KSeF certificate refresh failed for organization #{scope.tenant}: " <>
          "operation=refresh stage=certificate error_kind=#{ErrorKind.classify(reason)}"
      )

      Credential.recover_certificate_refresh!(credential, scope: scope)
    end

    {:error, reason}
  end

  defp offline_request(%OfflineCertificate{requested_at: requested_at}),
    do: %{"requested_at" => DateTime.to_iso8601(requested_at)}

  # A job continues only the request it was enqueued for: a disconnect deletes the row,
  # and a later request or renewal replaces `requested_at`.
  defp requested_offline_certificate(scope, %{"requested_at" => requested_at}) do
    case OfflineCertificate.get!(scope: scope) do
      %OfflineCertificate{requested_at: %DateTime{} = current} = offline_certificate ->
        if DateTime.to_iso8601(current) == requested_at,
          do: {:ok, offline_certificate},
          else: {:error, :stale_offline_certificate_request}

      _no_pending_request ->
        {:error, :stale_offline_certificate_request}
    end
  end

  # A first request that fails leaves no row, so offline mode stays off and can be requested
  # again. A failed renewal keeps the current certificate; the trigger retries the next day.
  # The final error is returned so the Oban integration reports it.
  defp handle_offline_failure(offline_certificate, scope, reason, job) do
    if retrying?(job) and reason != :certificate_limit_exhausted do
      {:error, reason}
    else
      Logger.error(
        "KSeF Offline certificate request failed for organization #{scope.tenant}: " <>
          "operation=offline_certificate error_kind=#{ErrorKind.classify(reason)}"
      )

      case offline_certificate.certificate do
        nil -> OfflineCertificate.abandon_request!(offline_certificate, scope: scope)
        _current -> OfflineCertificate.abandon_renewal!(offline_certificate, scope: scope)
      end

      # A retry left after an exhausted limit finds the request gone and cancels.
      {:error, reason}
    end
  end

  # KSeF accepted the enrollment, so a final failure of the poll may have missed a certificate it
  # issued. One more status call tells: store the certificate when possible (the key is in the
  # job), otherwise revoke it, as an unused certificate counts toward the KSeF limits. Revoking
  # is safe here: the certificate was never stored, so no invoice carries a KOD II signed by it.
  defp handle_offline_poll_failure(offline_certificate, scope, args, reason, job) do
    if not retrying?(job) and
         store_issued_offline_certificate(offline_certificate, scope, args) == :ok do
      :ok
    else
      handle_offline_failure(offline_certificate, scope, reason, job)
    end
  end

  defp store_issued_offline_certificate(offline_certificate, scope, args) do
    with {:ok, access_token} <- SessionWorker.get_access_token(scope.tenant),
         {:ok, serial_number} <-
           ApiClient.get_certificate_enrollment_status(access_token, args["reference_number"]) do
      with {:ok, certificate} <- ApiClient.retrieve_certificate(access_token, serial_number),
           credentials = certificate_credentials(certificate, decrypt!(args["private_key"])),
           {:ok, _offline_certificate} <-
             OfflineCertificate.store(offline_certificate, credentials, scope: scope) do
        :ok
      else
        error ->
          revoke_unused_offline_certificate(access_token, serial_number)
          error
      end
    end
  end

  defp revoke_unused_offline_certificate(access_token, serial_number) do
    with {:error, reason} <-
           ApiClient.revoke_certificate(access_token, serial_number, :unspecified) do
      Degradation.report(reason, :ksef_offline_certificate_revocation)
    end
  end

  # The document was signed too late: only a newly downloaded request can be accepted, so the
  # attempt ends at once, and it is the person's to repeat, not an error to report.
  defp handle_enrollment_failure(credential, scope, :invalid_auth_challenge = reason, _job) do
    Credential.delete_failed!(credential, :request_expired, scope: scope)
    {:cancel, reason}
  end

  defp handle_enrollment_failure(credential, scope, reason, job) do
    if retrying?(job) do
      {:error, reason}
    else
      Logger.error(
        "KSeF certificate enrollment failed for organization #{scope.tenant}: " <>
          "operation=enrollment stage=certificate error_kind=#{ErrorKind.classify(reason)}"
      )

      Credential.delete_failed!(credential, enrollment_failure_reason(reason), scope: scope)

      # Returned, not cancelled, so the Oban integration reports the final failure too.
      {:error, reason}
    end
  end

  defp enrollment_failure_reason(:certificate_limit_exhausted), do: :certificate_limit_exhausted
  defp enrollment_failure_reason(_reason), do: :enrollment_failed
end
