defmodule Firmowid.Invoicing.SalesInvoice.Scanners.OverdueReminders do
  @moduledoc """
  Scans overdue sales invoices and dispatches reminder events for eligible invoices, when
  the company's plan includes the reminders and the company has not turned them off
  (`Firmowid.Invoicing.payment_reminders?/1`).
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Communication
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Logger

  @batch_size 100

  @doc false
  @impl true
  @spec run(Ash.ActionInput.t(), Keyword.t(), Ash.Resource.Actions.Implementation.Context.t()) ::
          {:ok, non_neg_integer()}
  def run(_input, _opts, context) do
    organization_id = context.tenant

    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }

    # The tenant list is read before the job runs, so the organization may be gone by now.
    case Core.get_organization!(organization_id, scope: scope, not_found_error?: false) do
      nil ->
        {:ok, 0}

      organization ->
        if Invoicing.payment_reminders?(organization) do
          scan(organization_id, scope)
        else
          Logger.info(
            "Overdue sales invoice reminder scan skipped, reminders off or not in the plan org=#{organization_id}"
          )

          {:ok, 0}
        end
    end
  end

  defp scan(organization_id, scope) do
    Logger.info("Overdue sales invoice reminder scan started org=#{organization_id}")

    result =
      process_batches(scope, Date.utc_today(), nil, %{
        events_created: 0,
        invoices_skipped: 0,
        invoices_failed: 0
      })

    Logger.info(
      "Overdue sales invoice reminder scan finished org=#{organization_id} events_created=#{result.events_created} " <>
        "invoices_skipped=#{result.invoices_skipped} invoices_failed=#{result.invoices_failed}"
    )

    {:ok, result.events_created}
  end

  defp process_batches(scope, today, cursor, totals) do
    invoices = overdue_candidates(scope, today, cursor)

    if invoices == [] do
      totals
    else
      latest_unpaid_invoice_ids = latest_unpaid_invoice_ids_for_batch(invoices, scope)
      batch_totals = process_batch(invoices, latest_unpaid_invoice_ids, scope)
      last_invoice = List.last(invoices)

      totals = %{
        events_created: totals.events_created + batch_totals.events_created,
        invoices_skipped: totals.invoices_skipped + batch_totals.invoices_skipped,
        invoices_failed: totals.invoices_failed + batch_totals.invoices_failed
      }

      process_batches(scope, today, {last_invoice.inserted_at, last_invoice.id}, totals)
    end
  end

  defp overdue_candidates(scope, today, cursor) do
    SalesInvoice
    |> overdue_candidate_query(today, cursor)
    |> Ash.Query.filter(not is_paid_advance_correction)
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.Query.limit(@batch_size)
    |> then(&SalesInvoice.list!(%{documents: true}, query: &1, scope: scope))
  end

  defp overdue_candidate_query(query, today, nil), do: overdue_candidate_base_query(query, today)

  defp overdue_candidate_query(query, today, {inserted_at, id}) do
    query
    |> overdue_candidate_base_query(today)
    |> Ash.Query.filter(inserted_at > ^inserted_at or (inserted_at == ^inserted_at and id > ^id))
  end

  defp overdue_candidate_base_query(query, today) do
    query
    |> Ash.Query.filter(not is_nil(ksef_number) or not is_nil(ksef_exemption))
    |> Ash.Query.filter(
      not is_nil(invoice_number) and
        not is_nil(due_date) and
        due_date < ^today and
        skip_invoicing == false and
        awaiting_history_reconciliation == false and
        gross_value != 0 and
        not exists(transactions, true) and
        not exists(expected_transactions, true)
    )
  end

  # The reminder goes for the document holding the invoice's current state, unless any document of its
  # chain, the original invoice or one of its corrections, is skipped or has a payment linked, even of
  # a part.
  defp latest_unpaid_invoice_ids_for_batch(invoices, scope) do
    root_ids = Enum.uniq(Enum.map(invoices, &(&1.corrected_invoice_id || &1.id)))

    SalesInvoice
    |> Ash.Query.filter(id in ^root_ids)
    |> Ash.Query.load([
      :is_cancelled,
      :reconciliation_status,
      :transferred_amount,
      :latest_correction,
      corrections: [:reconciliation_status, :transferred_amount]
    ])
    |> then(&SalesInvoice.list!(query: &1, scope: scope))
    |> Enum.reject(fn root ->
      root.is_cancelled or
        Enum.any?(
          [root | root.corrections],
          &(&1.reconciliation_status in [:matched, :skipped] or &1.transferred_amount != nil)
        )
    end)
    |> MapSet.new(&root_latest_id/1)
  end

  defp root_latest_id(%SalesInvoice{latest_correction: %SalesInvoice{id: id}}), do: id
  defp root_latest_id(%SalesInvoice{id: id}), do: id

  defp process_batch(invoices, latest_unpaid_invoice_ids, scope) do
    Enum.reduce(
      invoices,
      %{events_created: 0, invoices_skipped: 0, invoices_failed: 0},
      fn invoice, totals ->
        if MapSet.member?(latest_unpaid_invoice_ids, invoice.id) do
          case Communication.dispatch(invoice, :overdue_reminder, scope) do
            {:ok, :dispatched} -> %{totals | events_created: totals.events_created + 1}
            {:ok, :skipped} -> %{totals | invoices_skipped: totals.invoices_skipped + 1}
            {:error, _reason} -> %{totals | invoices_failed: totals.invoices_failed + 1}
          end
        else
          %{totals | invoices_skipped: totals.invoices_skipped + 1}
        end
      end
    )
  end
end
