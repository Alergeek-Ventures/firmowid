defmodule Firmowid.Invoicing.Changes.SendKsefInvoiceDigest do
  @moduledoc """
  Delivers a persisted KSeF invoice digest to all active organization admins, or to those
  in `admin_user_ids`.

  The digest is marked as delivered once any of them got the email, and a new job, committed
  with that mark, tries only the ones it could not reach. When nobody got it the action fails.

  Resend sends one email per digest and admin within 24 hours, so a retry after it accepted
  an email whose answer was lost does not send it again.
  """
  use Ash.Resource.Change

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Core
  alias Firmowid.ErrorKind
  alias Firmowid.Finances
  alias Firmowid.Invoicing.Digests.Email
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.Workers.SendKsefInvoiceDigestWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      digest = changeset.data
      actor = %SystemActor{org_id: digest.organization_id, role: :ksef_digest}

      digest =
        Ash.load!(
          digest,
          [
            organization: [:ksef_invoice_emails?],
            cost_invoices: [:effective_amount, :transactions]
          ],
          tenant: digest.organization_id,
          actor: actor
        )

      selected_admin_user_ids = Ash.Changeset.get_argument(changeset, :admin_user_ids)

      admins =
        %{status: :active, role: :admin}
        |> Core.list_users!(
          load: [:member],
          tenant: digest.organization_id,
          actor: actor
        )
        |> maybe_filter_admins(selected_admin_user_ids)

      log_digest_delivery_attempt(digest, admins, selected_admin_user_ids)

      cond do
        admins == [] ->
          Ash.Changeset.add_error(
            changeset,
            InvalidAttribute.exception(
              field: :delivered_at,
              message: "cannot send KSeF digest without recipients"
            )
          )

        digest.cost_invoices == [] ->
          Ash.Changeset.add_error(
            changeset,
            InvalidAttribute.exception(
              field: :delivered_at,
              message: "cannot send KSeF digest without persisted invoices"
            )
          )

        true ->
          invoice_summaries =
            build_invoice_summaries(digest.cost_invoices, hd(admins), digest.organization_id)

          failures = deliver_to_admins(admins, digest, invoice_summaries)

          if length(failures) == length(admins) do
            Ash.Changeset.add_error(
              changeset,
              InvalidAttribute.exception(
                field: :delivered_at,
                message: Enum.map_join(failures, "; ", &format_failure/1)
              )
            )
          else
            changeset
            |> Ash.Changeset.force_change_attribute(
              :delivered_at,
              digest.delivered_at || DateTime.utc_now()
            )
            |> retry_failures(failures)
          end
      end
    end)
  end

  defp maybe_filter_admins(admins, nil), do: admins

  defp maybe_filter_admins(admins, admin_user_ids) do
    Enum.filter(admins, &(&1.id in admin_user_ids))
  end

  defp log_digest_delivery_attempt(digest, admins, selected_admin_user_ids) do
    Logger.info(
      "Sending KSeF digest for organization_id=#{digest.organization_id} " <>
        "invoice_count=#{length(digest.cost_invoices)}"
    )

    Logger.info("Digest contains #{length(digest.cost_invoices)} invoice(s) in the selected window")

    Logger.info("Digest recipients admin_count=#{length(admins)} admin_ids=#{inspect(Enum.map(admins, & &1.id))}")

    if selected_admin_user_ids do
      Logger.info("Digest recipient filter admin_user_ids=#{inspect(selected_admin_user_ids)}")
    end
  end

  defp deliver_to_admins(admins, digest, invoice_summaries) do
    admins
    |> Enum.map(fn admin ->
      case Email.deliver_ksef_invoice_digest(admin, digest.cost_invoices,
             invoice_summaries: invoice_summaries,
             # A digest sent without the emails is the last one after the welcome period.
             welcome_period_ended?: not digest.organization.ksef_invoice_emails?,
             locale: admin.locale,
             idempotency_key: "ksef-invoice-digest-#{digest.id}-#{admin.id}"
           ) do
        {:ok, _email} -> nil
        # Resend keeps a key only for an email it accepted: this admin got the digest, and
        # what it says about transfers has changed since.
        {:error, {409, %{"name" => "invalid_idempotent_request"}}} -> nil
        {:error, reason} -> {admin.id, ErrorKind.classify(reason)}
      end
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp retry_failures(changeset, []), do: changeset

  defp retry_failures(changeset, failures) do
    Ash.Changeset.after_action(changeset, fn _changeset, digest ->
      Logger.warning("KSeF digest #{digest.id} did not reach #{Enum.map_join(failures, "; ", &format_failure/1)}")

      %{
        "digest_id" => digest.id,
        "organization_id" => digest.organization_id,
        "admin_user_ids" => Enum.map(failures, fn {admin_id, _reason_kind} -> admin_id end)
      }
      |> SendKsefInvoiceDigestWorker.new()
      |> Firmowid.Oban.insert!(skip_organization_id: true)

      {:ok, digest}
    end)
  end

  defp build_invoice_summaries(invoices, admin, organization_id) do
    pending_transactions =
      pending_transactions(invoices, %Scope{actor: admin, tenant: organization_id})

    Map.new(invoices, fn invoice ->
      # "Possible transfer" in the email is one automatic matching may link. The invoice's page also lists
      # less likely ones and those months late, for a person who sees their amounts and titles. The email
      # tells of a refund or a correction itself, not of transfers for it.
      suggestions =
        if Money.positive?(invoice.effective_amount),
          do: [],
          else:
            invoice
            |> InvoiceMatching.score_and_sort_transactions(pending_transactions)
            |> Enum.reject(fn {transaction, _score} ->
              Windowing.booked_late?(invoice, transaction)
            end)

      {invoice.id,
       %{
         top_suggestions: top_suggestions(suggestions),
         matched?: matched_invoice?(invoice)
       }}
    end)
  end

  # Read once for the whole digest: from the first to the last day a payment of any of its invoices may have.
  defp pending_transactions(invoices, scope) do
    windows = for invoice <- invoices, window = Windowing.date_window(invoice), do: window

    case Enum.unzip(windows) do
      {[], []} ->
        []

      {first_days, last_days} ->
        %{
          date_from: Enum.min(first_days, Date),
          date_to: Enum.max(last_days, Date),
          reconciliation: :pending
        }
        # Equally scored transactions keep this order.
        |> Finances.list_transactions!(query: [sort: [id: :asc]], scope: scope)
        |> Windowing.index()
    end
  end

  defp top_suggestions(suggestions) do
    suggestions
    |> Enum.take(3)
    |> Enum.map(fn {transaction, score} ->
      %{
        score: score,
        booking_date_label: booking_date_label(transaction.booking_date)
      }
    end)
  end

  defp booking_date_label(nil), do: "bez daty"

  defp booking_date_label(%Date{} = booking_date) do
    case Date.diff(Date.utc_today(), booking_date) do
      0 -> "dzisiaj"
      1 -> "wczoraj"
      days when days > 1 -> "#{days} dni temu"
      _ -> Date.to_iso8601(booking_date)
    end
  end

  defp matched_invoice?(invoice) do
    invoice
    |> Map.get(:transactions, [])
    |> Enum.any?()
  end

  defp format_failure({admin_id, reason_kind}), do: "admin_id=#{admin_id}: error_kind=#{reason_kind}"
end
