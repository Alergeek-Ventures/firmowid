defmodule Firmowid.Invoicing.Workers.SendKsefInvoiceDigestWorker do
  @moduledoc """
  Sends a persisted KSeF invoice digest after it has been committed, to every active admin
  or, when `admin_user_ids` is given, to those an earlier job could not reach.

  An organization without `ksef_invoice_emails?` gets one more email after its welcome
  period, the last one; a digest that would be another is not sent. Nothing is sent to an
  organization that turned these emails off. Its digests are still created, so the emails
  do not catch up on old invoices once it turns them on again.
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 3

  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing.KsefInvoiceDigest
  alias Firmowid.SystemActor

  require Ash.Query
  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"digest_id" => digest_id, "organization_id" => organization_id} = args}) do
    admin_user_ids = args["admin_user_ids"]
    actor = %SystemActor{org_id: organization_id, role: :ksef_digest}

    digest =
      %{}
      |> KsefInvoiceDigest.query_to_read_for_delivery(tenant: organization_id, actor: actor)
      |> Ash.Query.filter(id == ^digest_id)
      |> Ash.read_one(tenant: organization_id, actor: actor)

    case digest do
      {:ok, nil} ->
        Logger.warning("KSeF digest #{digest_id} not found for organization #{organization_id}")
        {:cancel, :digest_not_found}

      {:ok, %KsefInvoiceDigest{delivered_at: delivered_at}}
      when not is_nil(delivered_at) and is_nil(admin_user_ids) ->
        Logger.info("KSeF digest #{digest_id} already delivered for organization #{organization_id}")

        :ok

      {:ok, %KsefInvoiceDigest{organization: %{ksef_invoice_emails_enabled: false}}} ->
        Logger.info("KSeF digest #{digest_id} not sent: organization #{organization_id} turned these emails off")

        :ok

      {:ok, %KsefInvoiceDigest{} = digest} ->
        if is_nil(admin_user_ids) and last_email_sent?(digest.organization, actor) do
          Logger.info("KSeF digest #{digest_id} not sent: organization #{organization_id} already got its last email")

          :ok
        else
          send_digest(digest, admin_user_ids, actor)
        end

      {:error, error} ->
        {:error, ErrorKind.classify(error)}
    end
  end

  defp last_email_sent?(%{ksef_invoice_emails?: true}, _actor), do: false

  defp last_email_sent?(organization, actor) do
    KsefInvoiceDigest
    |> Ash.Query.filter(delivered_at >= ^organization.welcome_period_ends_at)
    |> Ash.exists?(tenant: organization.id, actor: actor)
  end

  defp send_digest(digest, admin_user_ids, actor) do
    case KsefInvoiceDigest.send_digest(digest, %{admin_user_ids: admin_user_ids},
           tenant: actor.org_id,
           actor: actor
         ) do
      {:ok, _digest} ->
        :ok

      {:error, error} ->
        {:error, ErrorKind.classify(error)}
    end
  end
end
