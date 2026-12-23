defmodule Firmowid.Ksef.Workers.OnboardingConnectionWorker do
  @moduledoc """
  Connects KSeF for a visitor of the sign-up flow whose company does not exist yet, and records
  the outcome in the visitor's `Firmowid.Core.OnboardingDraft`.

  A KSeF connection needs only the NIP, so everything up to the credential happens here, against
  the draft: the certificate the visitor uploaded is used to sign in once, and the document the
  visitor signed with Profil Zaufany is taken through the same stages as in
  `Firmowid.Ksef.Workers.CertificateEnrollmentWorker`, up to the certificate KSeF issues. The
  draft keeps the certificate encrypted until its company is founded, and
  `Firmowid.Core.OnboardingDraft.Connections` then saves it as the company's credential, whose
  session worker signs in as for any organization. A connection that finishes after the company
  was founded (the draft is then marked with its organization) is handed over right here.

  A job works only on the attempt the draft is still waiting for: when the visitor has skipped
  KSeF, given the attempt up, started another one or changed the NIP in the meantime, the job is
  cancelled. Every attempt has its own `ksef_attempt`, which its jobs carry, so the jobs of a
  given-up attempt are not taken for those of the next one made with the same NIP.

  `authenticate` -> `poll_authentication` -> `submit_certificate_enrollment` ->
  `poll_certificate_enrollment` is the Profil Zaufany path; `verify_certificate` is the other.
  Tokens and the signed document travel encrypted in the job arguments.
  """

  use Oban.Worker,
    queue: :ksef_sessions,
    max_attempts: 3

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Connections
  alias Firmowid.ErrorKind
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Ksef.Workers.CertificateEnrollmentWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  @poll_interval_seconds 5

  # What KSeF or the signer refuses for good: retrying the same material cannot help.
  @unusable_credential_errors [
    :invalid_context_nip,
    :invalid_certificate_credentials,
    :invalid_private_key,
    :private_key_password_required,
    :certificate_key_mismatch,
    :rsa_key_too_short,
    :unsupported_ec_curve,
    :unsupported_key_algorithm
  ]

  @doc "Enqueues signing in with the certificate the draft holds, to see that KSeF accepts it."
  @spec enqueue_verification(OnboardingDraft.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue_verification(%OnboardingDraft{} = draft), do: enqueue("verify_certificate", draft, %{})

  @doc "Enqueues the Profil Zaufany path with the signed document, which is encrypted."
  @spec enqueue_enrollment(OnboardingDraft.t(), String.t()) ::
          {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue_enrollment(%OnboardingDraft{} = draft, signed_xml),
    do: enqueue("authenticate", draft, %{"signed_xml" => encrypt!(signed_xml)})

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"action" => action, "draft_id" => draft_id, "nip" => nip} = args} = job) do
    case Core.get_onboarding_draft_for_connection(draft_id, scope: scope()) do
      {:ok, %OnboardingDraft{ksef_state: :connecting, nip: ^nip} = draft} ->
        # A job queued before attempts were marked has none, and neither has its draft.
        if draft.ksef_attempt == args["attempt"],
          do: perform_action(action, draft, args, job),
          else: {:cancel, :draft_changed}

      {:ok, _gone_or_changed} ->
        {:cancel, :draft_changed}
    end
  end

  defp perform_action("verify_certificate", draft, _args, job) do
    %{
      "certificate" => certificate,
      "private_key" => private_key,
      "private_key_password" => password
    } =
      Jason.decode!(draft.ksef_credentials)

    case ApiClient.auth_with_ksef_certificate(draft.nip, certificate, private_key, password) do
      {:ok, _tokens} -> connected(draft, %{})
      {:error, reason} -> failed(draft, reason, job)
    end
  end

  defp perform_action("authenticate", draft, args, job) do
    case ApiClient.submit_xades_auth_request(decrypt!(args["signed_xml"])) do
      {:ok, operation} ->
        enqueue_stage("poll_authentication", draft, %{
          "reference_number" => operation.reference_number,
          "authentication_token" => encrypt!(operation.authentication_token)
        })

      # The document was signed too late. Only here: signing in with a certificate takes a fresh
      # challenge each time, so there a retry can help.
      {:error, :invalid_auth_challenge = reason} ->
        finish_failure(record_failure(draft, :request_expired), {:cancel, reason})

      {:error, reason} ->
        failed(draft, reason, job)
    end
  end

  defp perform_action("poll_authentication", draft, args, job) do
    authentication_token = decrypt!(args["authentication_token"])

    case args["reference_number"]
         |> ApiClient.fetch_auth_status(authentication_token)
         |> CertificateEnrollmentWorker.within_poll_limit(job) do
      :pending ->
        {:snooze, @poll_interval_seconds}

      :success ->
        case ApiClient.redeem_authentication_token(authentication_token) do
          {:ok, tokens} ->
            enqueue_stage("submit_certificate_enrollment", draft, %{
              "access_token" => encrypt!(tokens.access_token)
            })

          {:error, reason} ->
            failed(draft, reason, job)
        end

      {:error, reason} ->
        failed(draft, reason, job)
    end
  end

  defp perform_action("submit_certificate_enrollment", draft, args, job) do
    case CertificateEnrollmentWorker.request_certificate(
           decrypt!(args["access_token"]),
           :authentication
         ) do
      {:ok, %{reference_number: reference_number, private_key: private_key}} ->
        enqueue_stage("poll_certificate_enrollment", draft, %{
          "reference_number" => reference_number,
          "access_token" => args["access_token"],
          "private_key" => encrypt!(private_key)
        })

      {:error, reason} ->
        failed(draft, reason, job)
    end
  end

  defp perform_action("poll_certificate_enrollment", draft, args, job) do
    case args["access_token"]
         |> decrypt!()
         |> CertificateEnrollmentWorker.retrieve_certificate(args["reference_number"])
         |> CertificateEnrollmentWorker.within_poll_limit(job) do
      :pending ->
        {:snooze, @poll_interval_seconds}

      {:ok, certificate} ->
        connected(draft, %{
          ksef_auth_type: :generated_certificate,
          ksef_credentials:
            CertificateEnrollmentWorker.certificate_credentials(
              certificate,
              decrypt!(args["private_key"])
            )
        })

      {:error, reason} ->
        failed(draft, reason, job)
    end
  end

  defp connected(draft, attrs) do
    case record_ksef_if_current(
           draft,
           Map.merge(attrs, %{ksef_state: :connected, ksef_failure: nil})
         ) do
      {:ok, %OnboardingDraft{} = draft} -> hand_over(draft)
      {:ok, nil} -> :ok
      :stale -> :ok
      {:error, _error} = error -> error
    end
  end

  # A company founded while this connection was running holds no connection yet: it gets it now.
  # The connection was made during sign-up, so it counts as the onboarding's KSeF step even
  # though the founding already completed the onboarding (see
  # Firmowid.Analytics.capture_onboarding_step_after_founding/2).
  defp hand_over(%OnboardingDraft{founded_organization_id: nil}), do: :ok

  defp hand_over(%OnboardingDraft{founded_organization_id: organization_id} = draft) do
    transaction =
      Ash.transact(
        OnboardingDraft,
        fn ->
          with :ok <- Connections.attach_ksef(draft, organization_id),
               :ok <- Core.destroy_onboarding_draft(draft, scope: scope()),
               do: :handed_over
        end,
        tenant: organization_id
      )

    with {:ok, :handed_over} <- transaction do
      Analytics.capture_onboarding_step_after_founding(:ksef, organization_id)
    end
  end

  # Exhausted retries and refusals both end the attempt; only a refusal is the visitor's to fix,
  # so only an exhausted retry is returned as an error for the Oban integration to report.
  defp failed(draft, reason, job) do
    case refusal(reason) do
      nil when job.attempt < job.max_attempts ->
        {:error, reason}

      nil ->
        Logger.error("KSeF connection of an onboarding draft failed: error_kind=#{ErrorKind.classify(reason)}")

        finish_failure(record_failure(draft, :connection_failed), {:error, reason})

      failure ->
        finish_failure(record_failure(draft, failure), {:cancel, reason})
    end
  end

  defp finish_failure(:ok, recorded_result), do: recorded_result
  defp finish_failure(:stale, _recorded_result), do: :ok
  defp finish_failure({:error, _error} = error, _recorded_result), do: error

  defp record_failure(draft, failure) do
    case record_ksef_if_current(draft, %{
           ksef_state: :failed,
           ksef_failure: failure,
           ksef_auth_type: nil,
           ksef_credentials: nil,
           ksef_challenge: nil
         }) do
      {:ok, %OnboardingDraft{} = draft} -> forget_founded(draft)
      {:ok, nil} -> :ok
      :stale -> :stale
      {:error, _error} = error -> error
    end
  end

  # A skip or another NIP landing while KSeF was answering keeps the draft as the visitor left it
  # (a skipped draft has no credentials): the late result is dropped. A recorded one is read again,
  # since the company may have been founded while KSeF answered (the founding then holds the
  # draft for `hand_over/1`) or after the result was recorded (the founding took it, and the
  # draft is gone). The attempt the draft waits for is the one the job carries (see `perform/1`).
  defp record_ksef_if_current(draft, attrs) do
    case Core.record_onboarding_draft_ksef_result(draft, draft.ksef_attempt, attrs, scope: scope()) do
      {:ok, _recorded} -> Core.get_onboarding_draft_for_connection(draft.id, scope: scope())
      {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} -> :stale
      {:error, _error} = error -> error
    end
  end

  # A company founded while this connection was running keeps no draft for a connection that failed.
  defp forget_founded(%OnboardingDraft{founded_organization_id: nil}), do: :ok

  defp forget_founded(draft), do: Core.destroy_onboarding_draft(draft, scope: scope())

  defp refusal(reason) when reason in @unusable_credential_errors, do: :invalid_credentials
  defp refusal(reason) when reason in [:unauthorized, :forbidden], do: :authentication_failed
  defp refusal({:authentication_failed, _status}), do: :authentication_failed
  defp refusal(:certificate_limit_exhausted), do: :certificate_limit_exhausted
  defp refusal(_transient), do: nil

  defp enqueue(action, draft, args) do
    args
    |> Map.merge(%{
      "action" => action,
      "draft_id" => draft.id,
      "nip" => draft.nip,
      "attempt" => draft.ksef_attempt
    })
    |> new()
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  defp enqueue_stage(action, draft, args), do: with({:ok, _job} <- enqueue(action, draft, args), do: :ok)

  defp scope, do: %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}

  defp encrypt!(value), do: value |> Firmowid.Vault.encrypt!() |> Base.encode64()

  defp decrypt!(value), do: value |> Base.decode64!() |> Firmowid.Vault.decrypt!()
end
