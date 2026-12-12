defmodule Firmowid.Invoicing.Actions.CreateScheduledKsefInvoiceDigests do
  @moduledoc """
  Builds KSeF invoice digests for all currently eligible undigested invoices: those
  stored in KSeF within the last week. Older ones imported later are history and never
  announced.

  The email about a digest goes to organizations with `ksef_invoice_emails?`: the
  plans with `:ksef_invoice_emails` and every plan in its first 60 days. The first
  digest after those 60 days goes out once more, as the last one. Other
  organizations still get the digest, unsent, so buying a plan later does not
  email them every invoice received until then.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.KsefInvoiceDigest
  alias Firmowid.Invoicing.Workers.SendKsefInvoiceDigestWorker
  alias Firmowid.Ksef
  alias Firmowid.Oban
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Logger

  # A digest announces invoices that newly appeared in KSeF. One stored there earlier and imported
  # only now, when a company connects KSeF or an import reaches back into its history, is not news.
  # A week covers the longest gap between digests, Friday afternoon to Monday morning, with margin.
  @announced_days 7

  @doc false
  @impl true
  def run(input, _opts, _context) do
    run_started_at = DateTime.utc_now()
    organization_ids = input.arguments[:organization_ids]
    enqueue_send? = Map.get(input.arguments, :enqueue_send?, true)

    Logger.info(
      "Building KSeF digests up to #{DateTime.to_iso8601(run_started_at)} " <>
        "organization_ids=#{inspect(organization_ids || :all)} enqueue_send?=#{enqueue_send?}"
    )

    # cross_tenant_reader: enumerate all organizations for scheduled digest creation
    cross_tenant_actor = %SystemActor{org_id: nil, role: :cross_tenant_reader}

    created_count =
      [actor: cross_tenant_actor, load: [:ksef_invoice_emails?, :welcome_period_ends_at]]
      |> Firmowid.Core.list_organizations!()
      |> filter_organizations(organization_ids)
      |> Enum.reduce(0, fn organization, acc ->
        case create_digest_for_organization(
               organization,
               run_started_at,
               enqueue_send? and email_digest?(organization)
             ) do
          :created -> acc + 1
          :skipped -> acc
        end
      end)

    {:ok, created_count}
  end

  defp create_digest_for_organization(organization, run_started_at, enqueue_send?) do
    actor = %SystemActor{org_id: organization.id, role: :ksef_digest}

    if has_ksef_credential?(organization.id) do
      invoice_ids = invoice_ids_for_window(organization, run_started_at, actor)

      Logger.info(
        "KSeF digest candidate organization_id=#{organization.id} " <>
          "invoice_count=#{length(invoice_ids)}"
      )

      if invoice_ids == [] do
        Logger.info("Skipping KSeF digest for organization_id=#{organization.id}: no eligible invoices")

        :skipped
      else
        case create_digest_for_invoices(
               organization,
               invoice_ids,
               actor
             ) do
          {:ok, %KsefInvoiceDigest{} = digest} ->
            maybe_enqueue_send(digest, enqueue_send?, actor)
            :created

          {:ok, %KsefInvoiceDigest{} = digest, _notifications} ->
            maybe_enqueue_send(digest, enqueue_send?, actor)
            :created

          {:error, error} ->
            Logger.error("Failed to create KSeF digest",
              organization_id: organization.id,
              error_kind: ErrorKind.classify(error)
            )

            :skipped
        end
      end
    else
      Logger.info(
        "Skipping KSeF digest for organization_id=#{organization.id}: " <>
          "organization has no KSeF credentials"
      )

      :skipped
    end
  end

  defp email_digest?(%{ksef_invoice_emails?: true}), do: true

  # Without the emails, one digest after the welcome period still goes out to say it was the last.
  defp email_digest?(organization) do
    actor = %SystemActor{org_id: organization.id, role: :ksef_digest}

    not (KsefInvoiceDigest
         |> Ash.Query.filter(delivered_at >= ^organization.welcome_period_ends_at)
         |> Ash.exists?(tenant: organization.id, actor: actor))
  end

  defp maybe_enqueue_send(%KsefInvoiceDigest{} = digest, true, actor) do
    %{
      "digest_id" => digest.id,
      "organization_id" => actor.org_id
    }
    |> SendKsefInvoiceDigestWorker.new()
    |> Oban.insert!(skip_organization_id: true)
  end

  defp maybe_enqueue_send(_digest, false, _actor), do: :ok

  defp create_digest_for_invoices(organization, invoice_ids, actor) do
    KsefInvoiceDigest.create_digest(
      %{cost_invoice_ids: invoice_ids},
      tenant: organization.id,
      actor: actor
    )
  end

  defp has_ksef_credential?(organization_id) do
    scope = %Scope{
      tenant: organization_id,
      actor: %SystemActor{org_id: organization_id, role: :ksef_session}
    }

    case Ksef.get_credential!(scope: scope) do
      nil -> false
      _ -> true
    end
  end

  defp filter_organizations(organizations, nil), do: organizations

  defp filter_organizations(organizations, organization_ids) do
    Enum.filter(organizations, &(&1.id in organization_ids))
  end

  defp invoice_ids_for_window(organization, run_started_at, actor) do
    stored_from =
      run_started_at
      |> DateTime.shift(day: -@announced_days)
      |> DateTime.to_naive()

    %{
      inserted_to: run_started_at,
      source: :ksef,
      in_digest: :no
    }
    |> Invoicing.list_cost_invoices!(
      tenant: organization.id,
      actor: actor,
      query: Ash.Query.filter(CostInvoice, ksef_permanent_storage_date >= ^stored_from)
    )
    |> Enum.map(& &1.id)
  end
end
