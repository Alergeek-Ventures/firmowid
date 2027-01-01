defmodule Firmowid.Ksef.Workers.SessionWorker do
  @moduledoc """
  Maintains active KSeF sessions with automatic renewal.

  This worker handles:
  - Initial authentication with KSeF credentials
  - Session token management
  - Automatic session renewal before expiry

  Sessions are per organization: the access token is cached under the organization ID and
  the encrypted refresh token rides in the organization's scheduled reauthentication job.

  A working connection that fails to sign in is picked up again by the next fetch
  (`Firmowid.Ksef.Workers.FetchDispatcher`). Nothing else retries a first connection, and its
  credential blocks another one, so this worker keeps trying for about a day and then deletes it.
  """

  use Oban.Worker,
    queue: :ksef_sessions,
    max_attempts: 3

  import Ecto.Query

  alias Firmowid.Core
  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.LocalDate
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  # Errors of stored certificate material that stay the same on every attempt.
  @unusable_credential_errors [
    :invalid_certificate_credentials,
    :invalid_private_key,
    :private_key_password_required,
    :certificate_key_mismatch,
    :rsa_key_too_short,
    :unsupported_ec_curve,
    :unsupported_key_algorithm
  ]

  # The day KSeF starts telling how long a token is valid (GET /tokens/rev2/{referenceNumber}).
  @token_validity_available_from ~D[2027-01-01]

  @certificate_refresh_snooze_seconds 300
  @certificate_refresh_snoozes 24

  # About a day of retries (288 x 5 min) for a first connection made while KSeF is down.
  @first_connection_snooze_seconds 300
  @first_connection_snoozes 288

  @doc "Enqueues a KSeF session authentication worker for the given organization."
  @spec enqueue(Ash.UUID.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(organization_id) do
    # Every request that finds the refresh token expired asks for an authentication, so one
    # waiting job per organization is enough. A job already running may have read a credential
    # replaced since, so it does not count; the scheduled renewal carries other args.
    %{"organization_id" => organization_id}
    |> new(unique: [period: :infinity, states: [:available]])
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"organization_id" => organization_id}} = job) do
    actor = %SystemActor{org_id: organization_id, role: :ksef_session}
    scope = %Scope{actor: actor, tenant: organization_id}

    Logger.info("Starting KSeF authentication for organization #{organization_id}")

    with {:ok, %Credential{} = credential} <- get_credential(scope),
         {:ok, tokens} <- perform_authentication(credential, scope) do
      establish_session(tokens, credential, scope)
    else
      # A certificate rollover polls KSeF for up to an hour; the session is renewed with the new
      # certificate once it ends. A rollover still running after two hours is stuck and reported.
      {:error, :certificate_refreshing} = error ->
        if Map.get(job.meta, "snoozed", 0) < @certificate_refresh_snoozes,
          do: {:snooze, @certificate_refresh_snooze_seconds},
          else: error

      # The stored certificate or key cannot sign: retrying cannot help, and the user
      # learns about it from the deleted credential, so fail at once instead of reporting it.
      {:error, reason} when reason in @unusable_credential_errors ->
        delete_failed_credential(scope, :invalid_credentials)
        {:cancel, reason}

      # Includes a missing credential or one in another state: the organization's session is not
      # renewed then, so the Oban integration must report it like any other failure.
      {:error, reason} ->
        handle_failure(scope, reason, job)
    end
  end

  defp get_credential(scope) do
    case Credential.get_internal!(scope: scope) do
      %Credential{status: status} = credential when status in [:authenticating, :working] ->
        {:ok, credential}

      %Credential{status: :refreshing} ->
        {:error, :certificate_refreshing}

      %Credential{status: status} ->
        {:error, {:invalid_credential_status, status}}

      nil ->
        {:error, :no_credential}
    end
  end

  defp perform_authentication(%Credential{organization_id: org_id, auth_type: :token, credentials: token}, scope) do
    organization = Core.get_organization!(org_id, scope: scope)

    ApiClient.auth_with_token(organization.nip, token)
  end

  defp perform_authentication(%Credential{organization_id: org_id, auth_type: auth_type, credentials: credentials}, scope)
       when auth_type in [:certificate, :generated_certificate] do
    organization = Core.get_organization!(org_id, scope: scope)

    case Jason.decode(credentials) do
      {:ok,
       %{
         "certificate" => certificate,
         "private_key" => private_key,
         "private_key_password" => private_key_password
       }} ->
        ApiClient.auth_with_ksef_certificate(
          organization.nip,
          certificate,
          private_key,
          private_key_password
        )

      _error ->
        {:error, :invalid_certificate_credentials}
    end
  end

  @spec establish_session(
          %{access_token: String.t(), refresh_token: String.t()},
          Credential.t(),
          Scope.t()
        ) :: :ok | {:error, term()}
  defp establish_session(
         %{access_token: access_token, refresh_token: refresh_token},
         %Credential{organization_id: organization_id, status: status} = credential,
         scope
       ) do
    with {:ok, _cached?} <- put_access_token(organization_id, access_token),
         {:ok, _job} <- schedule_reauthentication(refresh_token, organization_id),
         token_valid_until = token_valid_until(credential, access_token),
         {:ok, _credential} <-
           Credential.mark_working(credential, %{token_valid_until: token_valid_until}, scope: scope) do
      if status == :authenticating do
        fetch_first_invoices(scope)
      end

      :ok
    end
  end

  # The session works without this date, so a failed question is reported and the stored day stays.
  defp token_valid_until(%Credential{auth_type: :token} = credential, access_token) do
    if Date.before?(LocalDate.today(), @token_validity_available_from) do
      nil
    else
      case ApiClient.fetch_token_valid_until(access_token, credential.credentials) do
        {:ok, valid_until} ->
          valid_until

        {:error, reason} ->
          FailureReporter.report(reason, :ksef_token_validity, credential.organization_id)
          credential.expires_on
      end
    end
  end

  defp token_valid_until(%Credential{}, _access_token), do: nil

  # Connecting imports the organization's whole KSeF history, in the windows the fetch worker walks.
  defp fetch_first_invoices(scope) do
    case Ksef.fetch_invoices(Ksef.history_start(), scope) do
      :ok -> :ok
      {:error, reason} -> FailureReporter.report(reason, :ksef_fetch, scope.tenant)
    end
  end

  defp schedule_reauthentication(refresh_token, organization_id) do
    schedule_at =
      refresh_token
      |> ApiClient.token_expire_time()
      |> DateTime.shift(minute: -15)

    refresh_token = refresh_token |> Firmowid.Vault.encrypt!() |> Base.encode64()
    cancel_scheduled_reauthentication_jobs(organization_id)

    %{
      "organization_id" => organization_id,
      "refresh_token" => refresh_token
    }
    |> new(scheduled_at: schedule_at)
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  defp cancel_scheduled_reauthentication_jobs(organization_id) do
    Firmowid.Oban.cancel_all_jobs(
      from(j in Oban.Job,
        where:
          j.worker == "Firmowid.Ksef.Workers.SessionWorker" and
            j.state in ["available", "scheduled"] and
            fragment("?->>'organization_id' = ?::text", j.args, ^organization_id) and
            not is_nil(fragment("?->>'refresh_token'", j.args))
      )
    )
  end

  # Oban.Job is not an Ash resource — raw Ecto query is required here.
  defp get_refresh_token(organization_id) do
    refresh_token =
      Repo.one(
        from(j in Oban.Job,
          where:
            j.worker == "Firmowid.Ksef.Workers.SessionWorker" and
              j.state in ["scheduled", "available"] and
              fragment("?->>'organization_id' = ?::text", j.args, ^organization_id) and
              not is_nil(fragment("?->>'refresh_token'", j.args)),
          order_by: [desc: j.scheduled_at],
          limit: 1,
          select: fragment("?->>'refresh_token'", j.args)
        ),
        oban_jobs: true
      )

    case refresh_token do
      nil ->
        nil

      refresh_token ->
        refresh_token
        |> Base.decode64!()
        |> Firmowid.Vault.decrypt!()
    end
  end

  @doc "Returns a valid KSeF access token, raising on renewal errors and scheduling reauthentication after expiry."
  @spec get_access_token!(String.t()) :: String.t()
  def get_access_token!(organization_id) do
    case get_access_token(organization_id) do
      {:ok, access_token} ->
        access_token

      {:error, :refresh_token_expired} ->
        raise "Refresh token expired, re-authentication scheduled"

      {:error, reason} ->
        raise "KSeF session renewal failed (error_kind=#{ErrorKind.classify(reason)})"
    end
  end

  @doc "Returns a valid token or an expected renewal error. Cache and unexpected failures still raise."
  @spec get_access_token(String.t()) :: {:ok, String.t()} | {:error, term()}
  def get_access_token(organization_id) do
    result =
      Cachex.fetch!(:ksef, {:access_token, organization_id}, fn _key ->
        refresh_token = get_refresh_token(organization_id)

        case ApiClient.refresh_session(refresh_token) do
          {:ok, access_token} ->
            {:commit, access_token, expire: access_token_ttl(access_token)}

          {:error, _reason} = error ->
            {:ignore, error}
        end
      end)

    case result do
      {:error, :refresh_token_expired} = error ->
        Logger.info("Refresh token expired, re-authenticating")
        {:ok, _job} = enqueue(organization_id)
        error

      {:error, _reason} = error ->
        error

      access_token when is_binary(access_token) ->
        {:ok, access_token}
    end
  end

  defp put_access_token(organization_id, access_token) do
    expire = access_token_ttl(access_token)
    Cachex.put(:ksef, {:access_token, organization_id}, access_token, expire: expire)
  end

  @doc "Invalidates the cached KSeF access token for the given organization."
  @spec invalidate_access_token(String.t()) :: {:ok, true} | {:ok, false}
  def invalidate_access_token(organization_id) do
    Cachex.del(:ksef, {:access_token, organization_id})
  end

  defp access_token_ttl(access_token) do
    access_token
    |> ApiClient.token_expire_time()
    |> DateTime.diff(DateTime.utc_now(), :millisecond)
  end

  defp final_attempt?(%Oban.Job{attempt: attempt, max_attempts: max_attempts}) do
    attempt >= max_attempts
  end

  defp handle_failure(scope, reason, job) do
    credential = Credential.get_internal!(scope: scope)
    first_connection? = match?(%Credential{status: :authenticating}, credential)
    refusal = refusal(reason, first_connection?)

    cond do
      first_connection? and is_nil(refusal) and snooze_first_connection?(job) ->
        Logger.warning(
          "First KSeF connection keeps retrying: error_kind=#{ErrorKind.classify(reason)}",
          organization_id: scope.tenant
        )

        {:snooze, @first_connection_snooze_seconds}

      final_attempt?(job) and (first_connection? or refusal != nil) ->
        delete_failed_credential(scope, refusal || :connection_failed)
        {:error, reason}

      true ->
        {:error, reason}
    end
  end

  # Snoozing gives the attempt back. It starts at the second failure, not the last one, so that a
  # run a deploy cuts off still has an attempt left and Oban's Lifeline returns the job.
  defp snooze_first_connection?(job), do: job.attempt > 1 and Map.get(job.meta, "snoozed", 0) < @first_connection_snoozes

  defp delete_failed_credential(scope, reason) do
    if credential = Credential.get_internal!(scope: scope) do
      Credential.delete_failed!(credential, reason, scope: scope)
    end
  end

  # The reason a credential is deleted with when KSeF refused it, nil when a retry can help.
  defp refusal(:refresh_token_expired, _first_connection?), do: :authentication_failed
  defp refusal(:unauthorized, _first_connection?), do: :authentication_failed
  defp refusal(:forbidden, _first_connection?), do: :authentication_failed
  defp refusal({:authentication_failed, _message}, _first_connection?), do: :authentication_failed

  # A working credential has signed in before, so these do not delete it.
  defp refusal(:certificate_expired, true), do: :invalid_credentials
  defp refusal(:invalid_context_nip, true), do: :authentication_failed

  defp refusal({:unexpected_response, status, _body}, true) when status in 400..499 and status != 408,
    do: :authentication_failed

  defp refusal(_reason, _first_connection?), do: nil
end
