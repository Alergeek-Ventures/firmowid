defmodule FirmowidWeb.Management.Controllers.DelegationArchiveTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures

  alias Firmowid.Blobs
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Delegations.DelegationExpense
  alias FirmowidWeb.Management.Utilities.Navigation

  test "gives the organization's admin every document and nobody else anything", %{conn: conn} do
    admin = admin_fixture(%{plan: :firma})
    organization_id = admin.member.organization_id
    employee = user_in_org_fixture(organization_id, %{role: :employee})
    scope = %Firmowid.Scope{actor: admin, tenant: organization_id}

    delegation =
      Ash.Seed.seed!(Delegation, %{
        organization_id: organization_id,
        member_id: employee.member.id,
        title: "Wyjazd służbowy",
        billing_month: ~D[2026-08-01],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        advance_amount: Money.new(:PLN, 0),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :submitted,
        settlement_sequence: 1,
        settlement_year: 2026,
        reference: "ZIP-2026-08-1",
        signed_command_blob_id: blob(scope, "polecenie.pdf", "order").id,
        signed_settlement_blob_id: blob(scope, "rozliczenie.pdf", "settlement").id
      })

    Ash.Seed.seed!(DelegationExpense, %{
      delegation_id: delegation.id,
      organization_id: organization_id,
      blob_id: blob(scope, "Bilet PKP.pdf", "ticket").id,
      kind: :transport,
      original_filename: "Bilet PKP.pdf",
      document_number: "TICKET/1",
      expense_amount: Money.new(:PLN, 100),
      details: %{
        type: "transport",
        trips: [%{departure_city: "Warszawa", arrival_city: "Kraków"}]
      }
    })

    path = Navigation.employee_delegation_archive_path(employee.member.id, delegation.reference)
    archive = conn |> log_in_user(admin) |> get(path)

    assert get_resp_header(archive, "content-type") == ["application/zip; charset=utf-8"]
    assert {:ok, entries} = :zip.extract(response(archive, 200), [:memory])

    assert Enum.sort(entries) == [
             {~c"Polecenie_wyjazdu_1-2026.pdf", "%PDF-1.4 order"},
             {~c"Rozliczenie_delegacji_1-2026.pdf", "%PDF-1.4 settlement"},
             {~c"zalaczniki/bilet_pkp.pdf", "%PDF-1.4 ticket"}
           ]

    for user <- [employee, admin_fixture(%{plan: :firma})] do
      assert build_conn() |> log_in_user(user) |> get(path) |> response(404)
    end
  end

  defp blob(scope, filename, body) do
    {:ok, path} = Briefly.create()
    File.write!(path, "%PDF-1.4 #{body}")
    {:ok, blob} = Blobs.create_blob(path, "application/pdf", filename, scope: scope)
    blob
  end
end
