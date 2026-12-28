defmodule Firmowid.Invoicing.KsefInvoiceDigestTest do
  @moduledoc false
  use Firmowid.DataCase

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Swoosh.TestAssertions

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.KsefInvoiceDigest
  alias Firmowid.Invoicing.Workers.SendKsefInvoiceDigestWorker
  alias Firmowid.Ksef.Credential
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  test "send_digest marks persisted digest as delivered when active admins exist" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    drain_swoosh_email_messages()

    invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-SEND-1",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}"
      })

    assert {:ok, digest} =
             KsefInvoiceDigest.create_digest(
               %{cost_invoice_ids: [invoice.id]},
               scope: digest_scope(organization_id)
             )

    assert digest.delivered_at == nil

    assert {:ok, sent_digest} =
             KsefInvoiceDigest.send_digest(digest, %{}, scope: digest_scope(organization_id))

    assert %DateTime{} = sent_digest.delivered_at

    assert_email_sent(subject: "Nowa faktura w Firmowidzie", to: [to_string(admin.email)])
  end

  test "the email calls only a transfer made in time a possible one, not a late one that names the invoice" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = digest_scope(organization_id)
    today = Date.utc_today()

    invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "FV 17/2026",
        issue_date: Date.shift(today, day: -100),
        due_date: Date.shift(today, day: -86)
      })

    # Its dates make the digest read the late transfer too.
    new_invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "FV 18/2026",
        amount: Money.new!("PLN", "-500.00"),
        issue_date: today,
        due_date: today
      })

    transfer =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture_for_organization!(organization_id).id,
        organization_id: organization_id,
        amount: invoice.amount,
        booking_date: Date.shift(today, day: -1),
        value_date: Date.shift(today, day: -1),
        creditor_name: invoice.seller,
        remittance_information_unstructured: "FV 17/2026"
      })

    digest =
      KsefInvoiceDigest.create_digest!(%{cost_invoice_ids: [invoice.id, new_invoice.id]},
        scope: scope
      )

    drain_swoosh_email_messages()
    KsefInvoiceDigest.send_digest!(digest, %{}, scope: scope)
    assert [email] = received_emails()
    refute email.text_body =~ "Możliwy przelew"

    Ash.Seed.update!(transfer, %{booking_date: Date.shift(today, day: -50)})
    KsefInvoiceDigest.send_digest!(digest, %{}, scope: scope)
    assert [email] = received_emails()
    assert email.text_body =~ "Możliwy przelew"
  end

  test "send_digest fails when there are no active admin recipients" do
    employee = user_fixture()
    organization_id = employee.member.organization_id

    drain_swoosh_email_messages()

    invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-NO-ADMIN",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}"
      })

    assert {:ok, digest} =
             KsefInvoiceDigest.create_digest(
               %{cost_invoice_ids: [invoice.id]},
               scope: digest_scope(organization_id)
             )

    assert {:error, error} =
             KsefInvoiceDigest.send_digest(digest, %{}, scope: digest_scope(organization_id))

    assert_has_error_message(error, "cannot send KSeF digest without recipients")

    assert_no_email_sent()
  end

  test "send_digest fails when there are no persisted invoices" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    drain_swoosh_email_messages()

    digest =
      Ash.Seed.seed!(KsefInvoiceDigest, %{organization_id: organization_id})

    assert {:error, error} =
             KsefInvoiceDigest.send_digest(digest, %{}, scope: digest_scope(organization_id))

    assert_has_error_message(error, "cannot send KSeF digest without persisted invoices")

    assert_no_email_sent()
  end

  test "selects only undigested KSeF invoices stored in KSeF within the last week, before run cutoff" do
    user = user_fixture()
    organization_id = user.member.organization_id

    seed_ksef_credential!(organization_id)

    now = DateTime.utc_now()

    included_invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-INCLUDED-1",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, minute: -20)
      })

    _future_invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-FUTURE-1",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, minute: 10)
      })

    _history_invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-HISTORY-1",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        ksef_permanent_storage_date: now |> DateTime.shift(day: -8) |> DateTime.to_naive(),
        inserted_at: DateTime.shift(now, minute: -20)
      })

    _manual_invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-MANUAL-1",
        ksef_number: nil,
        ksef_permanent_storage_date: nil,
        ksef_downloaded_at: nil
      })

    assert {:ok, 1} =
             KsefInvoiceDigest.create_scheduled_digests(
               %{
                 organization_ids: [organization_id],
                 enqueue_send?: false
               },
               actor: digest_actor(organization_id)
             )

    digest = latest_digest!(organization_id)

    loaded_digest =
      Ash.load!(digest, [:cost_invoices], scope: digest_scope(organization_id))

    included_ids = Enum.map(loaded_digest.cost_invoices, & &1.id)
    assert included_invoice.id in included_ids
    assert length(included_ids) == 1

    undigested =
      Invoicing.list_cost_invoices!(
        %{source: :ksef, in_digest: :yes},
        scope: digest_scope(organization_id)
      )

    assert length(undigested) == 1
    assert hd(undigested).id == included_invoice.id
  end

  test "excludes previously digested invoices on subsequent scheduled runs" do
    user = user_fixture()
    organization_id = user.member.organization_id

    seed_ksef_credential!(organization_id)

    now = DateTime.utc_now()

    invoice_a =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-R1",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, second: -4_000)
      })

    invoice_b =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-R1-B",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, minute: -65)
      })

    assert {:ok, 1} =
             KsefInvoiceDigest.create_scheduled_digests(
               %{
                 organization_ids: [organization_id],
                 enqueue_send?: false
               },
               actor: digest_actor(organization_id)
             )

    second_invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-R2",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, second: -700)
      })

    assert {:ok, 1} =
             KsefInvoiceDigest.create_scheduled_digests(
               %{
                 organization_ids: [organization_id],
                 enqueue_send?: false
               },
               actor: digest_actor(organization_id)
             )

    assert digest_item_count_for_invoice(invoice_a.id, organization_id) == 1
    assert digest_item_count_for_invoice(invoice_b.id, organization_id) == 1
    assert digest_item_count_for_invoice(second_invoice.id, organization_id) == 1

    loaded_second_digest = digest_with_invoice!(organization_id, second_invoice.id)

    second_ids = Enum.map(loaded_second_digest.cost_invoices, & &1.id)

    assert second_invoice.id in second_ids
    refute invoice_a.id in second_ids
    refute invoice_b.id in second_ids
  end

  test "prevents reusing already digested invoices across digest creation attempts" do
    user = user_fixture()
    organization_id = user.member.organization_id

    seed_ksef_credential!(organization_id)

    now = DateTime.utc_now()

    invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-DUP",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, second: -3_500)
      })

    assert {:ok, 1} =
             KsefInvoiceDigest.create_scheduled_digests(
               %{
                 organization_ids: [organization_id],
                 enqueue_send?: false
               },
               actor: digest_actor(organization_id)
             )

    assert {:error, _} =
             KsefInvoiceDigest.create_digest(
               %{cost_invoice_ids: [invoice.id]},
               scope: digest_scope(organization_id)
             )

    assert digest_item_count_for_invoice(invoice.id, organization_id) == 1
  end

  test "skips organizations without credentials and only creates digests for credentialed orgs" do
    no_credentials_user = user_fixture()
    with_credentials_user = user_fixture()

    seed_ksef_credential!(with_credentials_user.member.organization_id)

    now = DateTime.utc_now()

    with_credentials_org_id = with_credentials_user.member.organization_id
    without_credentials_org_id = no_credentials_user.member.organization_id

    with_credentials_invoice =
      insert_cost_invoice!(with_credentials_org_id, %{
        invoice_identifier: "CI-KSEF-WITH-CRED",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, minute: -50)
      })

    _without_credentials_invoice =
      insert_cost_invoice!(without_credentials_org_id, %{
        invoice_identifier: "CI-KSEF-WITHOUT-CRED",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, minute: -50)
      })

    assert {:ok, 1} =
             KsefInvoiceDigest.create_scheduled_digests(
               %{
                 organization_ids: [with_credentials_org_id, without_credentials_org_id],
                 enqueue_send?: false
               },
               actor: digest_actor(with_credentials_org_id)
             )

    digest = latest_digest!(with_credentials_org_id)

    digest =
      Ash.load!(digest, [:cost_invoices], scope: digest_scope(with_credentials_org_id))

    included_ids = Enum.map(digest.cost_invoices, & &1.id)

    assert with_credentials_invoice.id in included_ids

    assert [] == list_digests(without_credentials_org_id)
  end

  test "does not create digest when organization list includes only uncredentialed orgs" do
    no_credentials_user = user_fixture()

    now = DateTime.utc_now()

    without_credentials_org_id = no_credentials_user.member.organization_id

    insert_cost_invoice!(without_credentials_org_id, %{
      invoice_identifier: "CI-KSEF-NO-CRED-ONLY",
      ksef_number: "KSEF-#{System.unique_integer([:positive])}",
      inserted_at: DateTime.shift(now, minute: -15)
    })

    assert {:ok, 0} =
             KsefInvoiceDigest.create_scheduled_digests(
               %{
                 organization_ids: [without_credentials_org_id],
                 enqueue_send?: false
               },
               actor: digest_actor(without_credentials_org_id)
             )

    assert [] == list_digests(without_credentials_org_id)
  end

  test "after its first 60 days the Free plan gets one last email, then digests without it" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    start_welcome_period!(organization_id, DateTime.shift(DateTime.utc_now(), day: -61))
    seed_ksef_credential!(organization_id)

    assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-LAST")
    assert %DateTime{} = latest_digest!(organization_id).delivered_at

    assert_email_sent(fn email ->
      email.to == [{"", to_string(admin.email)}] and email.text_body =~ "To ostatni taki mail"
    end)

    assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-FREE")

    # Jobs run inline in tests, so a queued email would have been delivered by now.
    assert [_unsent] = Enum.filter(list_digests(organization_id), &is_nil(&1.delivered_at))
    refute_email_sent()
  end

  test "a digest created while the last email is still waiting to go out does not send another" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    start_welcome_period!(organization_id, DateTime.shift(DateTime.utc_now(), day: -61))
    seed_ksef_credential!(organization_id)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-LAST-WAITING")
      assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-NEXT")
      Oban.drain_queue(queue: :default)

      assert [email] = received_emails()
      assert email.text_body =~ "To ostatni taki mail"

      assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-AFTER")
      Oban.drain_queue(queue: :default)
      assert [] == received_emails()
    end)

    assert length(list_digests(organization_id)) == 3
  end

  test "a digest that did not reach one admin is retried for that admin only" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    other_admin = admin_fixture(%{organization_id: organization_id})
    start_welcome_period!(organization_id, DateTime.shift(DateTime.utc_now(), day: -61))
    seed_ksef_credential!(organization_id)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-PARTIAL")

      Swoosh.Adapters.Test.fail_next_delivery(:timeout)

      capture_log(fn ->
        Oban.drain_queue(queue: :default, with_recursion: true, with_scheduled: true)
      end)
    end)

    assert Enum.sort(Enum.map(received_emails(), & &1.to)) ==
             Enum.sort(for user <- [admin, other_admin], do: [{"", to_string(user.email)}])
  end

  test "the Free plan gets the email in its first 60 days" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    start_welcome_period!(organization_id, DateTime.shift(DateTime.utc_now(), day: -59))
    seed_ksef_credential!(organization_id)

    assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-WELCOME")

    assert %DateTime{} = latest_digest!(organization_id).delivered_at

    assert_email_sent(fn email ->
      email.to == [{"", to_string(admin.email)}] and
        not (email.text_body =~ "To ostatni taki mail")
    end)
  end

  test "a company that turned the emails off gets none, and only new invoices once they are on again" do
    admin = admin_fixture(%{plan: :mini})
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}
    seed_ksef_credential!(organization_id)

    organization_id
    |> Firmowid.Core.get_organization!(scope: scope)
    |> Firmowid.Core.set_organization_ksef_invoice_emails!(false, scope: scope)

    assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-OFF")
    assert latest_digest!(organization_id).delivered_at == nil
    refute_email_sent()

    organization_id
    |> Firmowid.Core.get_organization!(scope: scope)
    |> Firmowid.Core.set_organization_ksef_invoice_emails!(true, scope: scope)

    assert {:ok, 1} = create_digest_with_invoice(organization_id, "CI-KSEF-ON")

    assert_email_sent(fn email ->
      email.to == [{"", to_string(admin.email)}] and email.text_body =~ "CI-KSEF-ON" and
        not (email.text_body =~ "CI-KSEF-OFF")
    end)
  end

  test "dedicated send worker delivers a persisted digest after creation" do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = admin.member.organization_id

    seed_ksef_credential!(organization_id)
    drain_swoosh_email_messages()

    now = DateTime.utc_now()

    invoice =
      insert_cost_invoice!(organization_id, %{
        invoice_identifier: "CI-KSEF-ENQUEUE",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        inserted_at: DateTime.shift(now, minute: -5)
      })

    assert {:ok, 1} =
             KsefInvoiceDigest.create_scheduled_digests(
               %{
                 organization_ids: [organization_id],
                 enqueue_send?: true
               },
               actor: digest_actor(organization_id)
             )

    digest = latest_digest!(organization_id)
    # Jobs run inline in tests: the queued email is already delivered.
    assert %DateTime{} = digest.delivered_at

    assert :ok =
             perform_job(SendKsefInvoiceDigestWorker, %{
               "digest_id" => digest.id,
               "organization_id" => organization_id
             })

    reloaded = Repo.get!(KsefInvoiceDigest, digest.id)
    assert %DateTime{} = reloaded.delivered_at
    assert_email_sent(subject: "Nowa faktura w Firmowidzie", to: [to_string(admin.email)])

    assert digest_item_count_for_invoice(invoice.id, organization_id) == 1
  end

  defp seed_ksef_credential!(organization_id) do
    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :token,
      credentials: "token-#{System.unique_integer([:positive])}"
    })
  end

  defp received_emails do
    receive do
      {:email, email} -> [email | received_emails()]
    after
      0 -> []
    end
  end

  defp drain_swoosh_email_messages do
    receive do
      {:email, _} ->
        drain_swoosh_email_messages()
    after
      0 -> :ok
    end
  end

  defp assert_has_error_message(%Ash.Error.Invalid{errors: errors}, expected_fragment) do
    assert Enum.any?(errors, fn error ->
             error
             |> Exception.message()
             |> String.contains?(expected_fragment)
           end)
  end

  defp latest_digest!(organization_id) do
    organization_id
    |> list_digests()
    |> List.first()
    |> case do
      nil -> raise "expected at least one digest for organization #{organization_id}"
      digest -> digest
    end
  end

  defp digest_with_invoice!(organization_id, invoice_id) do
    organization_id
    |> list_digests()
    |> Enum.map(fn digest ->
      Ash.load!(digest, [:cost_invoices], scope: digest_scope(organization_id))
    end)
    |> Enum.find(fn digest ->
      Enum.any?(digest.cost_invoices, &(&1.id == invoice_id))
    end)
    |> case do
      nil -> raise "expected a digest containing invoice #{invoice_id}"
      digest -> digest
    end
  end

  defp list_digests(organization_id) do
    KsefInvoiceDigest.list!(%{},
      scope: digest_scope(organization_id),
      query: [sort: [inserted_at: :desc]]
    )
  end

  defp digest_scope(organization_id) do
    %Scope{actor: digest_actor(organization_id), tenant: organization_id}
  end

  defp digest_actor(organization_id) do
    %SystemActor{org_id: organization_id, role: :ksef_digest}
  end

  defp insert_cost_invoice!(organization_id, attrs) do
    {inserted_at, attrs} = Map.pop(attrs, :inserted_at)

    invoice =
      Ash.Seed.seed!(CostInvoice, map_invoice_attrs(organization_id, attrs))

    if inserted_at do
      {:ok, invoice_id_bin} = Ecto.UUID.dump(invoice.id)

      Repo.update_all(
        from(ci in "cost_invoices",
          where: ci.id == ^invoice_id_bin,
          update: [set: [inserted_at: ^inserted_at]]
        ),
        []
      )
    end

    invoice
  end

  defp map_invoice_attrs(organization_id, attrs) do
    base_attrs =
      Map.new(
        seller: "KSeF Supplier",
        seller_display_name: "KSeF Supplier",
        seller_address: "ul. KSeF 1, 00-001 Warszawa",
        sale_date: ~D[2026-01-01],
        issue_date: ~D[2026-01-01],
        due_date: ~D[2026-01-30],
        amount: Money.new!("PLN", "-100.00"),
        description: "Invoice for scheduled KSeF digest tests",
        invoice_identifier: attrs[:invoice_identifier] || "CI-KSEF-#{System.unique_integer([:positive])}",
        skip_invoicing: false,
        organization_id: organization_id,
        ksef_number: nil,
        ksef_permanent_storage_date: NaiveDateTime.utc_now(),
        ksef_downloaded_at: DateTime.utc_now()
      )

    Map.merge(base_attrs, attrs)
  end

  defp digest_item_count_for_invoice(invoice_id, organization_id) do
    {:ok, invoice_id_bin} = Ecto.UUID.dump(invoice_id)
    {:ok, organization_id_bin} = Ecto.UUID.dump(organization_id)

    Repo.one!(
      from(item in "ksef_invoice_digest_items",
        where: item.cost_invoice_id == ^invoice_id_bin,
        where: item.organization_id == ^organization_id_bin,
        select: count(item.id)
      )
    )
  end

  defp start_welcome_period!(organization_id, started_at) do
    organization_id
    |> Firmowid.Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{welcome_period_started_at: started_at})
  end

  defp create_digest_with_invoice(organization_id, invoice_identifier) do
    drain_swoosh_email_messages()

    insert_cost_invoice!(organization_id, %{
      invoice_identifier: invoice_identifier,
      ksef_number: "KSEF-#{System.unique_integer([:positive])}",
      inserted_at: DateTime.shift(DateTime.utc_now(), minute: -5)
    })

    KsefInvoiceDigest.create_scheduled_digests(
      %{organization_ids: [organization_id], enqueue_send?: true},
      actor: digest_actor(organization_id)
    )
  end
end
