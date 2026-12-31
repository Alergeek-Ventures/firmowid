defmodule Firmowid.Ksef do
  @moduledoc """
  KSeF (Krajowy System e-Faktur) Ash domain.

  Handles Poland's national e-invoicing integration:
  - Authentication (token-based, per-organization)
  - Invoice fetching (encrypted export → XML parsing → CostInvoice or SalesInvoice creation)
  - Sales invoice submission (XML rendering → encryption → send → poll for confirmation)
  - Session management (access token caching via Cachex, refresh token rotation)
  """

  use Ash.Domain, extensions: [AshAi]
  use Gettext, backend: Firmowid.Gettext

  import Ecto.Query, warn: false

  alias Firmowid.Core
  alias Firmowid.Core.User
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef.Actions.ConnectionStatus
  alias Firmowid.Ksef.CollectiveIdentifier
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.CredentialMetadata
  alias Firmowid.Ksef.OfflineCertificate
  alias Firmowid.Ksef.Outage
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.Ksef.Workers.SessionWorker
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.LocalDate
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  tools do
    tool :get_ksef_connection_status, Credential, :connection_status do
      annotations title: "Get KSeF connection status",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Check KSeF connection status before invoice work. KSeF is connected only by an organization admin in the Firmowid web app, never through this tool or the conversation; if disconnected or expired, send the user to the KSeF settings there. Stored invoices remain readable while disconnected. A connected status does not guarantee current invoice data: data_freshness is unknown."
    end

    tool :get_ksef_outage_status, Outage, :status do
      annotations title: "Check for a KSeF outage",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: true

      description "Check what the Polish Ministry of Finance has announced about KSeF failures and maintenance, and the last day to send an invoice that is not in KSeF yet. " <>
                    "Use it when sending to KSeF fails, or when the user asks whether KSeF is down or how much time is left. Pass the invoice's issue_date to get the deadline; never count it yourself. " <>
                    "Answer in one or two sentences: what is announced and the last day to send, and say how sure it is as caution states. Never say that KSeF works, and mention a coming outage from announcements. " <>
                    "When other_case is set, an outage began or ended on the issue date: give both days and what decides, as applies_if says. It does not read the user's invoices or connection."
    end

    tool :get_ksef_offline_certificate, OfflineCertificate, :get do
      annotations title: "Get the KSeF offline certificate state",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Get the organization's KSeF offline (offline24) certificate state: enabled says whether invoices may be issued offline, and expires_on is the day the stored certificate stops being valid. " <>
                    "requested_at is set while a certificate is being issued or renewed in the background, and an empty result means no offline certificate was ever requested. " <>
                    "The certificate material itself is never returned. Requires an organization admin, like the KSeF connection screen that shows this state."

      select [
        :id,
        :expires_on,
        :requested_at,
        :enabled,
        :inserted_at,
        :updated_at
      ]
    end
  end

  resources do
    resource Credential do
      define :connection_status
      define :get_credential, action: :get, get?: true, not_found_error?: false
    end

    resource OfflineCertificate

    resource Outage do
      define :outage_status, action: :status, args: [{:optional, :issue_date}]
    end

    resource CollectiveIdentifier do
      define :list_collective_identifiers, action: :read
      define :store_collective_identifier, action: :store
    end
  end

  @ksef_broadcast_topic "ksef_status"

  # PubSub for KSeF status updates

  @doc """
  Subscribes to KSeF status updates for an organization.

  Messages received will be in the format:
  `{:ksef_invoice_status, %{invoice_id: id, status: :submitted | :failed}}`
  """
  @spec subscribe_ksef_status(String.t()) :: :ok | {:error, term()}
  def subscribe_ksef_status(organization_id) do
    Phoenix.PubSub.subscribe(Firmowid.PubSub, "#{@ksef_broadcast_topic}:#{organization_id}")
  end

  @doc "Stops KSeF status updates for an organization."
  @spec unsubscribe_ksef_status(String.t()) :: :ok
  def unsubscribe_ksef_status(organization_id) do
    Phoenix.PubSub.unsubscribe(Firmowid.PubSub, "#{@ksef_broadcast_topic}:#{organization_id}")
  end

  @doc """
  Broadcasts a KSeF status change for an invoice.

  Status can be `:submitted` (successfully received KSeF number) or `:failed` (submission failed).
  """
  @spec broadcast_ksef_status(Ash.UUID.t(), Ash.UUID.t(), :submitted | :failed) ::
          :ok | {:error, term()}
  def broadcast_ksef_status(organization_id, invoice_id, status) do
    Phoenix.PubSub.broadcast(
      Firmowid.PubSub,
      "#{@ksef_broadcast_topic}:#{organization_id}",
      {:ksef_invoice_status, %{invoice_id: invoice_id, status: status}}
    )
  end

  # Authentication

  @doc "Creates an unsigned AuthTokenRequest for the current organization."
  @spec prepare_external_auth_token_request(Scope.t()) ::
          {:ok, %{xml: String.t(), challenge: String.t()}}
          | {:error, :already_connected | term()}
  def prepare_external_auth_token_request(scope) do
    organization = Core.get_organization!(scope.tenant, scope: scope)

    with {:ok, %{challenge: challenge}} <- ApiClient.get_auth_challenge() do
      {:ok,
       %{
         xml: ApiClient.prepare_auth_token_request(organization.nip, challenge),
         challenge: challenge
       }}
    end
  end

  @doc """
  Returns whether the scope's organization has an active KSeF connection,
  using the metadata-only action available to invoice readers.
  """
  @spec connected?(Scope.t()) :: boolean()
  def connected?(scope), do: connection_status!(scope: scope).status == :connected

  @doc """
  Returns the projected KSeF connection status of every given organization that has a
  stored credential, keyed by organization id; organizations without one are absent.

  The statuses project like `Firmowid.Ksef.Actions.ConnectionStatus.connection_status/1`
  (connected, connecting or expired) and the cross_tenant_reader actor reads only
  connection metadata, never credential secrets.
  """
  @spec connection_statuses([Ash.UUID.t()]) :: %{
          Ash.UUID.t() => :connected | :connecting | :expired
        }
  def connection_statuses(organization_ids) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :cross_tenant_reader}, tenant: nil}

    organization_ids
    |> Credential.connection_statuses!(scope: scope)
    |> Map.new(&{&1.organization_id, ConnectionStatus.connection_status(&1)})
  end

  @doc """
  Disconnects the given organization from KSeF.

  Invalidates the cached access token, cancels the pending session, certificate and fetch
  jobs, and deletes the stored credential. Submissions stay queued: an invoice KSeF is still
  processing is confirmed once the organization reconnects, and one not sent yet is withdrawn.
  """
  @spec unauthenticate(Scope.t()) :: {:ok, term()} | {:error, :not_connected | term()}
  def unauthenticate(scope) do
    case get_credential!(scope: scope) do
      nil ->
        {:error, :not_connected}

      credential ->
        with :ok <- revoke_remote(revocation_request(session_credential(credential))),
             :ok <- forget_session(credential.organization_id),
             :ok <- Credential.destroy(credential, scope: scope),
             do: {:ok, :disconnected}
    end
  end

  @typedoc "What revoking a credential at KSeF needs, captured while the credential still exists."
  @type revocation_request :: %{
          organization_id: String.t(),
          certificate_serial_number: String.t() | nil,
          access_token: String.t()
        }

  @doc """
  Captures what `revoke_remote/1` needs from a credential read with its material:
  the certificate serial number of a generated certificate and a valid access token.

  Obtaining the token may renew the session but revokes nothing, so a caller about to
  delete the credential can capture first and revoke once the deletion has committed.
  """
  @spec revocation_request(Credential.t()) :: revocation_request()
  def revocation_request(%Credential{} = credential) do
    %{
      organization_id: credential.organization_id,
      certificate_serial_number: generated_certificate_serial_number(credential),
      access_token: SessionWorker.get_access_token!(credential.organization_id)
    }
  end

  @doc """
  Revokes the captured credential at KSeF: its generated certificate and its refresh token.
  Does not touch the stored credential, which may be gone already.
  """
  @spec revoke_remote(revocation_request()) :: :ok | {:error, term()}
  def revoke_remote(request) do
    with :ok <- maybe_revoke_certificate(request) do
      ApiClient.revoke_refresh_token(request.access_token)
    end
  end

  @doc """
  Invalidates the organization's cached access token and cancels its pending session,
  certificate and fetch jobs. Needs no KSeF call, so it also runs when revoking failed.
  """
  @spec forget_session(String.t()) :: :ok | {:error, term()}
  def forget_session(org_id) do
    with {:ok, _} <- SessionWorker.invalidate_access_token(org_id) do
      # Oban.Job is not an Ash resource — raw Ecto query is required here.
      {:ok, _count} =
        Firmowid.Oban.cancel_all_jobs(
          from(j in Oban.Job,
            where:
              j.worker in [
                "Firmowid.Ksef.Workers.SessionWorker",
                "Firmowid.Ksef.Workers.CertificateEnrollmentWorker",
                "Firmowid.Ksef.Workers.FetchWorker"
              ],
            where: fragment("?->>'organization_id' = ?", j.args, ^org_id),
            where: j.state in ["available", "scheduled", "executing", "retryable"]
          )
        )

      :ok
    end
  end

  # The admin's read in `unauthenticate/1` authorizes the disconnect; the credential material
  # is read as the KSeF session, the only actor that sees it. The match on the id keeps the
  # revocation on the credential the admin read.
  defp session_credential(%Credential{id: credential_id, organization_id: organization_id}) do
    session_scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }

    %Credential{id: ^credential_id} = get_credential!(scope: session_scope)
  end

  defp generated_certificate_serial_number(%Credential{auth_type: :generated_certificate} = credential),
    do: CredentialMetadata.certificate_serial_number(credential)

  defp generated_certificate_serial_number(%Credential{}), do: nil

  defp maybe_revoke_certificate(%{certificate_serial_number: nil}), do: :ok

  defp maybe_revoke_certificate(%{certificate_serial_number: serial_number, access_token: access_token}),
    do: ApiClient.revoke_certificate(access_token, serial_number, :unspecified)

  @doc """
  Enqueues Oban jobs fetching the organization's cost and sales invoices stored in KSeF
  since `date_from`.
  """
  @spec fetch_invoices(DateTime.t(), Scope.t()) :: :ok | {:error, term()}
  def fetch_invoices(date_from, scope), do: enqueue_fetches(fn _resource -> date_from end, scope)

  # KSeF has been mandatory for VAT payers since 2026-02-01, so no invoice an organization
  # received or issued predates it: importing the whole KSeF history starts there.
  @history_start ~U[2026-02-01 00:00:00Z]

  @doc "Returns the moment KSeF became mandatory, where every organization's history starts."
  @spec history_start() :: DateTime.t()
  def history_start, do: @history_start

  @doc """
  Enqueues fetches of cost and sales invoices stored in KSeF since the latest imported
  one of each kind, or from #{@history_start} when none was imported yet. A fetch starts at the
  oldest invoice a previous one skipped when that is earlier, so an invoice whose cause was
  fixed is imported by the next fetch; it walks forward from there in windows, since KSeF
  refuses an export spanning more than 100 days.
  """
  @spec fetch_new_invoices(Scope.t()) :: :ok | {:error, term()}
  def fetch_new_invoices(scope) do
    enqueue_fetches(
      fn resource ->
        last = Invoicing.last_ksef_permanent_storage_date(resource, scope.tenant)
        skipped = Invoicing.oldest_skipped_ksef_permanent_storage_date(resource, scope.tenant)

        case fetch_start(resource, last, skipped) do
          nil -> @history_start
          date -> DateTime.from_naive!(date, "Etc/UTC")
        end
      end,
      scope
    )
  end

  # Until a cost invoice is saved, a skipped one does not prove that the earlier pages were read:
  # the worker used to queue the next page before it recorded the invoices of a page.
  defp fetch_start(CostInvoice, nil, _skipped), do: nil
  defp fetch_start(_resource, nil, skipped), do: skipped
  defp fetch_start(_resource, last, nil), do: last
  defp fetch_start(_resource, last, skipped), do: Enum.min([last, skipped], NaiveDateTime)

  defp enqueue_fetches(date_from, scope) do
    Enum.reduce_while([CostInvoice, SalesInvoice], :ok, fn resource, :ok ->
      case fetch(resource, date_from.(resource), scope) do
        {:ok, _job} -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  # One export at a time per organization and invoice kind: a new one is not started while
  # any job of a running one (its export, polls or continuations) is queued or running, so
  # pages are imported in order and the next fetch starts after everything saved.
  defp fetch(resource, date_from, scope) do
    %{
      "action" => "initiate_export",
      "organization_id" => scope.tenant,
      "subject_type" => subject_type(resource),
      "date_from" => DateTime.to_iso8601(date_from)
    }
    |> FetchWorker.new(unique: [keys: [:organization_id, :subject_type], period: :infinity, states: :incomplete])
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  # KSeF lists the invoices where the organization is the buyer (Subject2) or the seller (Subject1).
  defp subject_type(CostInvoice), do: "Subject2"
  defp subject_type(SalesInvoice), do: "Subject1"

  @doc """
  Returns whether an invoice fetch from KSeF is queued or running for the organization.
  """
  @spec fetching_invoices?(Scope.t()) :: boolean()
  def fetching_invoices?(scope) do
    # Oban.Job is not an Ash resource — raw Ecto query is required here.
    Oban.Job
    |> where(
      [j],
      j.worker == "Firmowid.Ksef.Workers.FetchWorker" and
        fragment("?->>'organization_id'", j.args) == ^scope.tenant and
        j.state in ["available", "scheduled", "executing", "retryable"]
    )
    |> Repo.exists?(oban_jobs: true)
  end

  @doc """
  Returns when a fetch of the organization's cost invoices last reached the newest ones, or `nil`
  when none has since `since`.

  Read from the jobs, which Oban keeps for 30 days. A job has `is_truncated` in its meta once it
  went through the package, also when it then fails because it could not save some of the invoices.
  It does not count when the newest one is among them (`newest_failed`). A truncated package and a
  window with an end date leave later invoices to the next job, so neither counts.
  """
  @spec last_cost_fetch_at(Scope.t(), DateTime.t()) :: DateTime.t() | nil
  def last_cost_fetch_at(scope, since) do
    # Containment is what Oban's index on the arguments serves; most jobs in the table are finished.
    args = %{
      "action" => "poll_export",
      "organization_id" => scope.tenant,
      "subject_type" => "Subject2"
    }

    # Oban.Job is not an Ash resource — raw Ecto query is required here.
    Oban.Job
    |> where(
      [j],
      j.worker == "Firmowid.Ksef.Workers.FetchWorker" and
        fragment("? @> ?", j.args, ^args) and
        is_nil(fragment("?->>'date_to'", j.args)) and
        fragment("?->>'is_truncated'", j.meta) == "false" and
        fragment("coalesce(?->>'newest_failed', 'false')", j.meta) == "false" and
        j.attempted_at >= ^since
    )
    |> Repo.aggregate(:max, :attempted_at, oban_jobs: true)
  end

  @doc """
  Fetches FA XML invoice by KSeF number for a person who waits for it, so a failed request is not
  repeated: after a refusal for the rate limit (64 req/h) KSeF can ask to wait up to an hour.
  """
  @spec get_invoice_xml_by_ksef_number(String.t(), String.t()) ::
          {:ok, binary()} | {:error, :not_connected | term()}
  def get_invoice_xml_by_ksef_number(ksef_number, organization_id) when is_binary(ksef_number) do
    with {:ok, access_token} <- connected_access_token(organization_id) do
      ApiClient.get_invoice_xml(access_token, ksef_number, retry: false)
    end
  end

  @doc """
  Fetches the UPO of an invoice KSeF accepted in the given session. A failed request is not
  repeated, as in `get_invoice_xml_by_ksef_number/2`.
  """
  @spec get_invoice_upo(String.t(), String.t(), String.t()) ::
          {:ok, binary()} | {:error, :not_connected | term()}
  def get_invoice_upo(session_reference, ksef_number, organization_id) do
    with {:ok, access_token} <- connected_access_token(organization_id) do
      ApiClient.get_invoice_upo(access_token, session_reference, ksef_number, retry: false)
    end
  end

  # Asking for a token without a connection would queue a sign-in that can only fail.
  defp connected_access_token(organization_id) do
    case connection_statuses([organization_id]) do
      %{^organization_id => :connected} -> SessionWorker.get_access_token(organization_id)
      %{} -> {:error, :not_connected}
    end
  end

  @doc """
  Asks KSeF which invoices a collective identifier covers and stores the answer, unless it is
  already stored.
  """
  @spec fetch_collective_identifier(String.t(), Scope.t()) ::
          :ok | {:error, :not_connected | :no_invoices | term()}
  def fetch_collective_identifier(number, scope) when is_binary(number) do
    if collective_identifier_invoices([number], scope) == %{},
      do: request_collective_identifier(number, scope),
      else: :ok
  end

  defp request_collective_identifier(number, %Scope{tenant: organization_id} = scope) do
    with {:ok, access_token} <- connected_access_token(organization_id),
         {:ok, [_ | _] = invoices} <-
           ApiClient.get_collective_identifier_invoices(access_token, number),
         {:ok, _stored} <-
           store_collective_identifier(%{number: number, invoices: invoices}, scope: scope) do
      :ok
    else
      {:ok, []} -> {:error, :no_invoices}
      {:error, _reason} = error -> error
    end
  end

  @doc "The stored invoices of the given collective identifiers, keyed by identifier. KSeF is not asked."
  @spec collective_identifier_invoices([String.t()], Scope.t()) :: %{String.t() => [map()]}
  def collective_identifier_invoices(numbers, scope) do
    [query: [filter: [number: [in: numbers]]], scope: scope]
    |> list_collective_identifiers!()
    |> Map.new(&{&1.number, &1.invoices})
  end

  @doc """
  Submits a sales invoice to KSeF.

  The invoice must be fully confirmed and not already locked.
  This function enqueues a submission job that will:
  1. Open an online session with KSeF
  2. Generate FA(3) XML from the invoice
  3. Encrypt and submit the invoice
  4. Close the session
  5. Poll for the KSeF number

  Returns `{:ok, job}` on success, or `{:error, reason}` if the submission cannot be started.

  Possible errors:
  - `:not_authenticated` - Organization is not connected to KSeF
  - `:invoice_not_found` - Invoice with given ID doesn't exist
  - `:invoice_is_draft` - Invoice is a draft (has no invoice number)
  - `:invoice_already_locked` - Invoice has already been submitted or manually locked
  - `{:invalid_for_ksef, errors}` - Invoice is missing required fields for KSeF submission
  """
  @spec submit_sales_invoice(Ash.UUID.t(), Scope.t()) ::
          {:ok, Oban.Job.t()}
          | {:error,
             :not_authenticated
             | :invoice_not_found
             | :invoice_is_draft
             | :invoice_already_locked
             | Ash.Error.t()
             | {:invalid_for_ksef, list()}}
  def submit_sales_invoice(sales_invoice_id, scope) do
    with :ok <- validate_ksef_authenticated(scope),
         {:ok, invoice} <- validate_invoice_for_submission(sales_invoice_id, scope) do
      invoice
      |> SubmissionWorker.new_submission(%{
        "organization_id" => scope.tenant,
        "issued_by" => person_id(scope.actor)
      })
      |> Firmowid.Oban.insert(skip_organization_id: true)
    end
  end

  # An automatic action or a company API key issues invoices for no one in particular.
  defp person_id(%User{id: id}), do: id
  defp person_id(_actor), do: nil

  defp validate_ksef_authenticated(scope) do
    case connection_status(scope: scope) do
      {:ok, %{status: :connected}} -> :ok
      {:ok, _status} -> {:error, :not_authenticated}
      {:error, _error} = error -> error
    end
  end

  defp validate_invoice_for_submission(sales_invoice_id, scope) do
    opts = [scope: scope]

    case SalesInvoice.by_id(sales_invoice_id, opts) do
      {:ok, nil} ->
        {:error, :invoice_not_found}

      {:ok, invoice} ->
        with :ok <- authorize_invoice_submission(invoice, scope) do
          validate_invoice_state(invoice)
        end

      {:error, _error} = error ->
        error
    end
  end

  defp authorize_invoice_submission(invoice, scope) do
    case Ash.can({invoice, :start_ksef_submission}, scope,
           maybe_is: false,
           return_forbidden_error?: true
         ) do
      {:ok, true} -> :ok
      {:ok, false, error} -> {:error, Ash.Error.to_error_class(error)}
      {:error, error} -> {:error, error}
    end
  end

  defp validate_invoice_state(invoice) do
    cond do
      is_nil(invoice.invoice_number) ->
        {:error, :invoice_is_draft}

      not is_nil(invoice.ksef_number) or not is_nil(invoice.locked_at) ->
        {:error, :invoice_already_locked}

      true ->
        validate_ksef_required_fields(invoice)
    end
  end

  @ksef_required_fields [
    :seller_nip,
    :seller_display_name,
    :seller_address,
    :issue_date,
    :invoice_number
  ]

  defp validate_ksef_required_fields(invoice) do
    missing = Enum.filter(@ksef_required_fields, &is_nil(Map.get(invoice, &1)))

    if missing == [] do
      {:ok, invoice}
    else
      {:error, {:invalid_for_ksef, Enum.map(missing, &{&1, {"is required for KSeF submission", []}})}}
    end
  end

  @doc """
  Returns whether the organization issues its invoices in offline24 mode: it turned the mode on
  and holds a valid KSeF Offline certificate, whose key signs the issuer code on them.
  """
  @spec offline_mode?(String.t()) :: boolean()
  def offline_mode?(organization_id) do
    case OfflineCertificate.get!(
           scope: offline_certificate_scope(organization_id),
           query: [select: [:id, :enabled, :expires_on]]
         ) do
      %OfflineCertificate{enabled: true, expires_on: %Date{} = expires_on} ->
        Date.compare(expires_on, LocalDate.today()) != :lt

      _off_or_without_certificate ->
        false
    end
  end

  @doc """
  Returns the last day KSeF must receive an invoice issued on `issue_date` in offline24 mode:
  the next business day.
  """
  @spec offline_deadline(Date.t()) :: Date.t()
  def offline_deadline(issue_date), do: issue_date |> Date.add(1) |> LocalDate.working_day()

  @doc """
  Returns the two codes printed on an invoice issued in offline24 mode before KSeF numbered it:
  the invoice link (KOD I, labelled OFFLINE) with the hash of its frozen document, and the
  issuer link (KOD II, labelled CERTYFIKAT) signed with the organization's Offline certificate.
  The issuer link is nil when the organization no longer holds a valid certificate.
  """
  @spec offline_codes(SalesInvoice.t()) :: %{invoice: String.t(), certificate: String.t() | nil}
  def offline_codes(%SalesInvoice{} = invoice) do
    %{
      invoice: offline_invoice_url(invoice),
      certificate: certificate_url(invoice.organization_id, invoice.seller_nip, offline_hash(invoice))
    }
  end

  @doc "Returns the invoice link of `offline_codes/1` (KOD I), which needs no certificate."
  @spec offline_invoice_url(SalesInvoice.t()) :: String.t()
  def offline_invoice_url(%SalesInvoice{} = invoice),
    do: invoice_url(invoice.seller_nip, invoice.issue_date, offline_hash(invoice))

  # After a technical correction the codes stay those of the rejected document the buyer holds:
  # KSeF leads them to the corrected one.
  defp offline_hash(%SalesInvoice{ksef_offline_xml: xml, ksef_rejected_offline_hash: nil}) when is_binary(xml),
    do: compute_fa3_checksum(xml)

  defp offline_hash(%SalesInvoice{ksef_offline_xml: xml, ksef_rejected_offline_hash: rejected}) when is_binary(xml),
    do: rejected |> Base.decode64!() |> Base.url_encode64(padding: false)

  # KOD II: the link without its scheme, signed with ECDSA P-256 over SHA-256 in the IEEE P1363
  # form (r and s, 32 bytes each), as KSeF verifies it.
  defp certificate_url(organization_id, nip, hash) do
    case OfflineCertificate.get!(scope: offline_certificate_scope(organization_id)) do
      %OfflineCertificate{certificate: json, expires_on: %Date{} = expires_on}
      when is_binary(json) ->
        if Date.compare(expires_on, LocalDate.today()) != :lt,
          do: sign_certificate_url(json, nip, hash)

      _without_certificate ->
        nil
    end
  end

  defp sign_certificate_url(json, nip, hash) do
    %{"certificate" => certificate, "private_key" => private_key} = Jason.decode!(json)

    %URI{scheme: scheme, host: host} =
      URI.parse(Application.get_env(:firmowid, :ksef)[:qr_code_base_url])

    serial = CredentialMetadata.serial_number(certificate)
    path = "#{host}/certificate/Nip/#{nip}/#{nip}/#{serial}/#{hash}"

    {:"ECDSA-Sig-Value", r, s} =
      :public_key.der_decode(
        :"ECDSA-Sig-Value",
        :public_key.sign(path, :sha256, X509.PrivateKey.from_pem!(private_key))
      )

    signature = Base.url_encode64(<<r::unsigned-big-256, s::unsigned-big-256>>, padding: false)
    "#{scheme}://#{path}/#{signature}"
  end

  defp offline_certificate_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }
  end

  @doc """
  Generates the KSeF verification URL for an invoice (sales or cost).

  Sales invoices use the checksum stored when KSeF confirmed the submission, and
  never fetch it here; a view omits the KSeF link when the invoice has none.
  Raises on a sales invoice without a stored checksum or a cost invoice without
  a KSeF number.
  """
  @spec invoice_url!(map()) :: String.t()
  def invoice_url!(invoice), do: invoice_url!(invoice, [])

  @spec invoice_url!(map(), keyword()) :: String.t()
  def invoice_url!(%CostInvoice{ksef_number: nil}, _opts) do
    raise ArgumentError, "Cannot generate KSeF URL for non-KSeF-imported cost invoice"
  end

  def invoice_url!(%CostInvoice{seller_nip: seller_nip, issue_date: issue_date} = invoice, opts) do
    invoice = Ash.load!(invoice, [:blob], opts)

    checksum =
      invoice.blob.blob_checksum
      |> Base.decode16!(case: :lower)
      |> Base.url_encode64(padding: false)

    invoice_url(seller_nip, issue_date, checksum)
  end

  def invoice_url!(%{seller_nip: seller_nip, issue_date: issue_date, ksef_number: ksef_number} = invoice, _opts)
      when not is_nil(ksef_number) do
    case invoice.ksef_invoice_checksum do
      nil ->
        raise ArgumentError,
              "Cannot generate KSeF URL for a sales invoice without a stored KSeF checksum"

      checksum ->
        invoice_url(seller_nip, issue_date, checksum)
    end
  end

  defp invoice_url(seller_nip, issue_date, checksum) do
    base_url = Application.get_env(:firmowid, :ksef)[:qr_code_base_url]
    issue_date = Calendar.strftime(issue_date, "%d-%m-%Y")

    # KSeF reports an invoice's hash in standard Base64, while its link takes Base64URL without padding.
    checksum =
      checksum
      |> String.replace("+", "-")
      |> String.replace("/", "_")
      |> String.trim_trailing("=")

    path = "/invoice/#{seller_nip}/#{issue_date}/#{checksum}"

    base_url
    |> URI.new!()
    |> URI.append_path(path)
    |> to_string()
  end

  @doc "Computes SHA-256 checksum of FA(3) XML content, URL-safe base64 encoded."
  @spec compute_fa3_checksum(binary()) :: String.t()
  def compute_fa3_checksum(xml_content) when is_binary(xml_content) do
    :sha256
    |> :crypto.hash(xml_content)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Returns a shorter message for cases when the correction was deleted by the worker.
  """
  @spec failed_correction_deleted_message() :: String.t()
  def failed_correction_deleted_message do
    gettext("Could not send the correction to KSeF. The correction was deleted — fix the data and try again.")
  end
end
