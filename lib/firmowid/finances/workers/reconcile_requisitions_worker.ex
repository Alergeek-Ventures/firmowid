defmodule Firmowid.Finances.Workers.ReconcileRequisitionsWorker do
  @moduledoc """
  Compares the requisitions GoCardless holds for us with ours once a day: deletes those we have
  forgotten and warns before the month's limit is used up.

  Our GoCardless account may have 50 active requisitions in a calendar month (UTC). One counts when
  it was linked and its consent was valid at any time of the month, so deleting it frees its place
  only from the next month
  (https://bankaccountdata.zendesk.com/hc/en-gb/articles/11528933493916). The job therefore runs
  shortly before midnight UTC, which on the last day is before the new month begins.

  ## Forgotten requisitions

  A requisition is forgotten when neither an organization nor a sign-up draft has it: the visitor
  of the sign-up flow chose another bank, skipped the step or let the draft expire, or a deletion at
  GoCardless failed after ours. Only requisitions that return to this instance's address are
  deleted, so another application or environment on the same account keeps its own. A fresh one
  is left alone, since it may not be saved yet, and so is one older than its consent, which no
  longer counts.

  ## The warning

  The count covers what is linked now. Connections that ended earlier in the month still count at
  GoCardless but are gone from its list, so the warning comes well below the limit.
  """

  use Oban.Worker, queue: :requisition_checks, max_attempts: 3

  import Ecto.Query, only: [from: 2]

  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Degradation
  alias Firmowid.Finances.GoCardless.ApiClient
  alias Firmowid.Finances.Requisition
  alias Firmowid.Repo
  alias FirmowidWeb.Core.Endpoint

  require Logger

  @warn_at 35

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    # Developers share one GoCardless account and one local address, so each would delete the others'.
    if Application.get_env(:firmowid, :environment) == :dev, do: :ok, else: reconcile()
  end

  defp reconcile do
    with {:ok, remote} <- ApiClient.with_token_refresh(&ApiClient.list_requisitions/0) do
      recent = Enum.filter(remote, &(age_in(&1, :day) < ApiClient.access_valid_for_days()))
      active = Enum.count(recent, &active?/1)
      forgotten = forgotten(recent)

      Logger.info("GoCardless requisitions: active=#{active} forgotten=#{length(forgotten)}")

      if active >= @warn_at,
        do: Degradation.report(:requisition_limit_near, :bank_connection_limit)

      delete(forgotten)
    end
  end

  # GoCardless's mock bank does not count towards the limit.
  defp active?(requisition) do
    requisition["status"] == "LN" and
      not String.starts_with?(requisition["institution_id"], "SANDBOXFINANCE")
  end

  defp forgotten(requisitions) do
    # Read after GoCardless answered, so whatever is on its list has had the time to be saved.
    known = known_ids()

    Enum.filter(requisitions, fn requisition ->
      requisition["id"] not in known and age_in(requisition, :hour) >= 1 and
        String.starts_with?(requisition["redirect"], Endpoint.url() <> "/")
    end)
  end

  # One query, because founding a company moves the requisition from the draft to the organization.
  defp known_ids do
    drafts =
      from(draft in OnboardingDraft,
        where: not is_nil(draft.bank_requisition_id),
        select: type(draft.bank_requisition_id, Ecto.UUID)
      )

    known =
      from(requisition in Requisition, select: type(requisition.id, Ecto.UUID), union: ^drafts)

    known
    |> Repo.all(skip_organization_id: true)
    |> MapSet.new()
  end

  # One refusal does not keep the rest from being deleted; the retry finds only what is left.
  defp delete(requisitions) do
    failures =
      for %{"id" => id} <- requisitions,
          {:error, reason} when reason not in [:not_found, :expired_eua] <- [delete_remote(id)],
          do: reason

    case failures do
      [] -> :ok
      [reason | _rest] -> {:error, {:requisition_deletion_failed, reason}}
    end
  end

  defp delete_remote(id), do: ApiClient.with_token_refresh(fn -> ApiClient.delete_requisition(id) end)

  defp age_in(%{"created" => created}, unit) do
    {:ok, created_at, _offset} = DateTime.from_iso8601(created)
    DateTime.diff(DateTime.utc_now(), created_at, unit)
  end
end
