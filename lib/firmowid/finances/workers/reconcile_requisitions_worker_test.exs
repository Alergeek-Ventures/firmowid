defmodule Firmowid.Finances.Workers.ReconcileRequisitionsWorkerTest do
  @moduledoc false
  use Firmowid.DataCase

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures

  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Finances.Requisition
  alias Firmowid.Finances.Workers.ReconcileRequisitionsWorker
  alias FirmowidWeb.Core.Endpoint

  test "deletes only the forgotten requisitions of this instance whose consent may still count" do
    forgotten = remote()
    ours = remote()
    drafted = remote()

    kept = [
      ours,
      drafted,
      remote(%{"created" => ago(minute: -10)}),
      remote(%{"created" => ago(day: -91)}),
      remote(%{"redirect" => "https://other.example/bank"}),
      remote(%{"redirect" => Endpoint.url() <> ".other.example/bank"})
    ]

    Ash.Seed.seed!(Requisition, %{id: ours["id"], status: :accepted}, tenant: admin_fixture().member.organization_id)

    Ash.Seed.seed!(OnboardingDraft, %{
      token_hash: :crypto.strong_rand_bytes(32),
      bank_state: :connected,
      bank_requisition_id: drafted["id"],
      last_activity_at: DateTime.utc_now()
    })

    # The forgotten one is on the second page.
    stub_gocardless([kept, [forgotten]])

    assert reconcile() == :ok
    assert deleted_ids() == [forgotten["id"]]
  end

  test "a requisition GoCardless fails to delete is retried and does not stop the others" do
    [refused, deleted] = [remote(), remote()]
    stub_gocardless([[refused, deleted]], refuse: refused["id"])

    assert {:error, {:requisition_deletion_failed, :server_error}} = reconcile()
    assert deleted_ids() == [deleted["id"]]
  end

  defp reconcile do
    {result, _log} = with_log(fn -> ReconcileRequisitionsWorker.perform(%Oban.Job{}) end)
    result
  end

  defp remote(attrs \\ %{}) do
    Map.merge(
      %{
        "id" => Ecto.UUID.generate(),
        "created" => ago(day: -2),
        "status" => "LN",
        "institution_id" => "MBANK_RETAIL_BREXPLPW",
        "redirect" => Endpoint.url() <> "/rejestracja/bank/powrot/MBANK_RETAIL_BREXPLPW",
        "agreement" => Ecto.UUID.generate()
      },
      attrs
    )
  end

  defp ago(shift), do: DateTime.utc_now() |> DateTime.shift(shift) |> DateTime.to_iso8601()

  defp stub_gocardless(pages, opts \\ []) do
    test = self()
    by_id = pages |> List.flatten() |> Map.new(&{&1["id"], &1})
    refused = opts[:refuse]

    Req.Test.stub(:bank_data_requisition, fn conn ->
      case {conn.method, List.last(conn.path_info)} do
        {"GET", "requisitions"} ->
          page = conn |> Plug.Conn.fetch_query_params() |> page_number()
          next = if page + 1 < length(pages), do: "https://bankaccountdata.gocardless.com/next"
          Req.Test.json(conn, %{"next" => next, "results" => Enum.at(pages, page)})

        {"GET", id} ->
          Req.Test.json(conn, Map.fetch!(by_id, id))

        {"DELETE", ^refused} ->
          Plug.Conn.send_resp(conn, 500, "")

        {"DELETE", id} ->
          if is_map_key(by_id, id), do: send(test, {:deleted, id})
          Req.Test.json(conn, %{})
      end
    end)
  end

  defp page_number(%{query_params: %{"offset" => offset, "limit" => limit}}),
    do: div(String.to_integer(offset), String.to_integer(limit))

  defp deleted_ids do
    receive do
      {:deleted, id} -> [id | deleted_ids()]
    after
      0 -> []
    end
  end
end
