defmodule Firmowid.KsefTest do
  @moduledoc false
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures

  alias Ash.Error.Forbidden
  alias Firmowid.Core
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  setup do
    on_exit(fn -> Cachex.clear(:ksef) end)
  end

  test "invoice_url! refuses a sales invoice whose KSeF checksum was never stored" do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    invoice =
      InvoicingFixtures.seed_sales_invoice!(
        %{
          invoice_number: "FV/1",
          issue_date: ~D[2026-01-15],
          sale_date: ~D[2026-01-15],
          due_date: ~D[2026-01-29],
          payment_method: :cash,
          currency: "PLN",
          seller_nip: "6161525811",
          seller_display_name: "Acme Sp. z o.o.",
          seller_address: "ul. Przykładowa 1, 00-001 Warszawa",
          buyer_type: :company,
          buyer_id: "1111111111",
          buyer_full_name: "Buyer",
          buyer_address: "Buyer address",
          buyer_country: "PL",
          locked_at: DateTime.utc_now(:second),
          ksef_number: "6161525811-20260115-ABCDEF-ABCDEF-AB",
          ksef_invoice_checksum: nil,
          sales_invoice_items: [
            %{
              name: "Service",
              quantity: Decimal.new(1),
              unit: "szt",
              unit_price: Decimal.new(100)
            }
          ]
        },
        scope: scope
      )

    assert_raise ArgumentError, ~r/without a stored KSeF checksum/, fn ->
      Ksef.invoice_url!(invoice)
    end
  end

  test "invoice_url! links the hash KSeF reported in standard Base64 as Base64URL" do
    invoice = %{
      seller_nip: "6161525811",
      issue_date: ~D[2026-01-15],
      ksef_number: "6161525811-20260115-ABCDEF-ABCDEF-AB",
      ksef_invoice_checksum: "P1JKi8CTY08T+poVeR4JrOh9PIKEMAtgjSzm/q99+ak="
    }

    assert Ksef.invoice_url!(invoice) =~
             ~r"/invoice/6161525811/15-01-2026/P1JKi8CTY08T-poVeR4JrOh9PIKEMAtgjSzm_q99-ak$"
  end

  test "the next fetch of sales invoices starts at the oldest one an import skipped, however old" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }

    skipped_at = NaiveDateTime.shift(NaiveDateTime.utc_now(:second), day: -30)
    record_skipped_sales_invoice!("1111111111-20261001-ABCDEF-ABCDEF-AB", skipped_at, scope)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok = Ksef.fetch_new_invoices(%Scope{actor: admin, tenant: organization_id})

      assert_enqueued(
        worker: FetchWorker,
        args: %{"subject_type" => "Subject1", "date_from" => iso8601(skipped_at)}
      )
    end)

    # The fetch walks forward from the skipped invoice in windows, so an old one is no reason
    # to leave it out.
    long_ago = NaiveDateTime.shift(NaiveDateTime.utc_now(:second), day: -200)
    record_skipped_sales_invoice!("1111111111-20260501-ABCDEF-ABCDEF-AB", long_ago, scope)

    Oban.Testing.with_testing_mode(:manual, fn ->
      Repo.delete_all(Oban.Job, oban_jobs: true)
      assert :ok = Ksef.fetch_new_invoices(%Scope{actor: admin, tenant: organization_id})

      assert_enqueued(
        worker: FetchWorker,
        args: %{"subject_type" => "Subject1", "date_from" => iso8601(long_ago)}
      )
    end)
  end

  test "the first fetch of an organization starts when KSeF became mandatory" do
    admin = admin_fixture()

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok =
               Ksef.fetch_new_invoices(%Scope{actor: admin, tenant: admin.member.organization_id})

      assert %{
               "Subject1" => %{"date_from" => "2026-02-01T00:00:00Z"},
               "Subject2" => %{"date_from" => "2026-02-01T00:00:00Z"}
             } =
               Map.new(
                 all_enqueued(worker: FetchWorker),
                 &{&1.args["subject_type"], &1.args}
               )
    end)
  end

  test "a skipped cost invoice does not move the first fetch past the start of the history" do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    Firmowid.Invoicing.record_skipped_ksef_cost_invoice!(
      %{
        ksef_number: "1111111111-20261001-ABCDEF-ABCDEF-AB",
        reason: "stage=create",
        ksef_permanent_storage_date: NaiveDateTime.shift(NaiveDateTime.utc_now(:second), day: -30)
      },
      scope: %{scope | actor: %SystemActor{org_id: scope.tenant, role: :ksef_session}}
    )

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok = Ksef.fetch_new_invoices(scope)

      assert_enqueued(
        worker: FetchWorker,
        args: %{"subject_type" => "Subject2", "date_from" => "2026-02-01T00:00:00Z"}
      )
    end)
  end

  defp record_skipped_sales_invoice!(ksef_number, stored_at, scope) do
    Firmowid.Invoicing.record_skipped_ksef_sales_invoice!(
      %{
        ksef_number: ksef_number,
        invoice_number: "FV/#{ksef_number}",
        issue_date: NaiveDateTime.to_date(stored_at),
        gross_total: Decimal.new("123.00"),
        currency: "PLN",
        reason: "charges or deductions (Rozliczenie)",
        ksef_permanent_storage_date: stored_at
      },
      scope: scope
    )
  end

  defp iso8601(naive), do: naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_iso8601()

  test "a KSeF session actor reaches only its own organization's credential" do
    organization_id = admin_fixture().member.organization_id
    other_organization_id = admin_fixture().member.organization_id
    InvoicingFixtures.connect_ksef!(organization_id)

    other_session = %SystemActor{org_id: other_organization_id, role: :ksef_session}
    scope = %Scope{actor: other_session, tenant: organization_id}

    assert {:error, %Forbidden{}} = Ksef.get_credential(scope: scope)
    assert {:error, %Forbidden{}} = Credential.get_internal(scope: scope)

    own_scope = %{scope | actor: %{other_session | org_id: organization_id}}
    assert {:ok, %Credential{}} = Credential.get_internal(scope: own_scope)
  end

  test "an organization admin reaches only the credential actions of the connection screen" do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}
    InvoicingFixtures.connect_ksef!(scope.tenant)
    credential = Ksef.get_credential!(scope: scope)

    assert {:error, %Forbidden{}} = Credential.read(scope: scope)
    assert {:error, %Forbidden{}} = Credential.mark_working(credential, scope: scope)

    assert {:error, %Forbidden{}} =
             Credential.delete_failed(credential, :enrollment_failed, scope: scope)

    assert :ok = Credential.destroy(credential, scope: scope)
  end

  test "the cross-tenant reader lists only the organizations connected to KSeF" do
    organization_id = admin_fixture().member.organization_id

    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :certificate,
      credentials: "{}"
    })

    scope = %Scope{actor: %SystemActor{org_id: nil, role: :cross_tenant_reader}, tenant: nil}

    assert {:ok, credentials} = Credential.all_organization_ids(scope: scope)
    assert organization_id in Enum.map(credentials, & &1.organization_id)

    assert {:ok, %{results: []}} =
             Credential.refreshable_certificates(scope: scope, page: [limit: 1])
  end

  test "only the KSeF session reads the stored credential material" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :token,
      credentials: "ksef-token-example"
    })

    admin_scope = %Scope{actor: admin, tenant: organization_id}

    session_scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }

    assert %Credential{auth_type: :token, credentials: %Ash.ForbiddenField{}} =
             Ksef.get_credential!(scope: admin_scope)

    assert %Credential{credentials: "ksef-token-example"} =
             Ksef.get_credential!(scope: session_scope)
  end

  test "a token connection stores the last day the token is valid, and a renewed session keeps it" do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}
    nip = Core.get_organization!(scope.tenant, scope: scope).nip
    token = "20260405-EC-0000000000-0000000000-00|nip-#{nip}|0000"

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert %{expires_on: ~D[2027-11-30]} =
               Credential.authenticate_with_token!(token, scope: scope)
    end)

    session = %{scope | actor: %SystemActor{org_id: scope.tenant, role: :ksef_session}}
    credential = Credential.get_internal!(scope: session)
    assert %{expires_on: ~D[2027-11-30]} = Credential.mark_working!(credential, scope: session)
  end

  test "only a fetch that read the newest cost invoices counts as the last one" do
    tenant = admin_fixture().member.organization_id
    scope = %Scope{actor: nil, tenant: tenant}
    since = ~U[2026-03-01 00:00:00.000000Z]
    fetched_at = ~U[2026-03-10 08:00:00.000000Z]

    insert_cost_fetch!(tenant, ~U[2026-02-28 08:00:00.000000Z])

    # Each ran later than the valid ones below.
    later = DateTime.shift(fetched_at, day: 1)
    insert_cost_fetch!(tenant, later, meta: %{}, state: "discarded")
    insert_cost_fetch!(tenant, later, meta: %{})
    insert_cost_fetch!(tenant, later, meta: %{is_truncated: true})
    insert_cost_fetch!(tenant, later, args: %{"date_to" => "2026-03-05T00:00:00Z"})
    insert_cost_fetch!(tenant, later, args: %{"subject_type" => "Subject1"})
    insert_cost_fetch!(admin_fixture().member.organization_id, later)

    assert Ksef.last_cost_fetch_at(scope, since) == nil

    insert_cost_fetch!(tenant, DateTime.shift(fetched_at, day: -1))
    insert_cost_fetch!(tenant, fetched_at)
    assert Ksef.last_cost_fetch_at(scope, since) == fetched_at

    # It read the package but could not save one of the invoices.
    insert_cost_fetch!(tenant, later, meta: %{is_truncated: false, failed: 1}, state: "discarded")
    assert Ksef.last_cost_fetch_at(scope, since) == later
  end

  defp insert_cost_fetch!(organization_id, attempted_at, opts \\ []) do
    %{
      "action" => "poll_export",
      "organization_id" => organization_id,
      "subject_type" => "Subject2"
    }
    |> Map.merge(opts[:args] || %{})
    |> FetchWorker.new(meta: opts[:meta] || %{is_truncated: false})
    |> Ecto.Changeset.change(state: opts[:state] || "completed", attempted_at: attempted_at)
    |> Repo.insert!(prefix: "oban")
  end
end
