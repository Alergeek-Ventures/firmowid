defmodule Firmowid.Invoicing.CostInvoiceTest do
  @moduledoc false
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Ash.Error.Invalid
  alias Firmowid.Blobs
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope

  require Ash.Query

  defmodule FailingSellerDisplayNameGenerator do
    @moduledoc false
    def generate_display_name(_document, _opts), do: {:error, RuntimeError.exception("OpenAI is down")}
  end

  describe "destroy_cost_invoice/2" do
    test "returns error for KSeF-imported invoice and does not delete it" do
      user = admin_fixture()
      invoice = insert_ksef_cost_invoice!(user.member.organization_id)

      scope = %Scope{actor: user, tenant: user.member.organization_id}

      assert {:error, %Invalid{}} = Invoicing.destroy_cost_invoice(invoice, scope: scope)

      assert {:ok, _} = Invoicing.get_cost_invoice(invoice.id, scope: scope)
    end

    test "deletes a document invoice together with its stored file" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      {:ok, path} = Briefly.create(extname: ".pdf")
      File.write!(path, "%PDF-1.4 cost invoice")
      {:ok, blob} = Blobs.create_blob(path, "application/pdf", "faktura.pdf", scope: scope)
      invoice = insert_cost_invoice!(scope.tenant, %{blob_id: blob.id})

      assert :ok = Invoicing.destroy_cost_invoice(invoice, scope: scope)

      assert {:ok, nil} =
               Invoicing.get_cost_invoice(invoice.id, scope: scope, not_found_error?: false)

      assert {:ok, nil} = Blobs.get_blob(blob.id, scope: scope, not_found_error?: false)
    end
  end

  describe "cost invoice lists" do
    test "linked corrections cannot be skipped or connected to payments" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}
      original = insert_ksef_cost_invoice!(scope.tenant)

      correction =
        insert_cost_invoice!(scope.tenant, %{
          invoice_type: :kor,
          original_invoice_ksef_number: original.ksef_number,
          amount: Money.new!("PLN", "0")
        })

      payment =
        Ash.Seed.seed!(Transaction, %{
          transaction_id: "TX-CORRECTION-#{System.unique_integer([:positive])}",
          internal_transaction_id: "INT-CORRECTION-#{System.unique_integer([:positive])}",
          amount: original.amount,
          booking_date: original.issue_date,
          value_date: original.issue_date,
          bank_account_id: bank_account_fixture!(user).id,
          organization_id: scope.tenant
        })

      assert {:error, %Invalid{}} = Invoicing.toggle_cost_invoice_skip(correction, scope: scope)

      assert {:error,
              %Invalid{
                errors: [
                  %Ash.Error.Changes.InvalidAttribute{field: :transaction_ids, message: message}
                ]
              }} =
               Invoicing.connect_cost_invoice_transactions(correction, [payment.id], scope: scope)

      assert message ==
               "A correction is settled with the invoice it corrects. Choose that invoice instead."

      correction = Invoicing.get_cost_invoice!(correction.id, load: [:transactions], scope: scope)
      refute correction.skip_invoicing
      assert correction.transactions == []
    end

    test "hides only corrections whose original invoice exists in list_for_month" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      visible_invoice =
        insert_cost_invoice!(user.member.organization_id, %{invoice_identifier: "VISIBLE-REGULAR"})

      original_invoice =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "ORIGINAL-INVOICE",
          ksef_number: "KSEF-ORIGINAL-123"
        })

      visible_correction =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "VISIBLE-CORRECTION",
          invoice_type: :kor,
          original_invoice_ksef_number: nil,
          amount: Money.new!("PLN", "10.00")
        })

      _hidden_correction =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "HIDDEN-CORRECTION",
          invoice_type: :kor,
          original_invoice_ksef_number: "KSEF-ORIGINAL-123",
          amount: Money.new!("PLN", "10.00")
        })

      orphaned_correction =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "ORPHANED-CORRECTION",
          invoice_type: :kor,
          original_invoice_ksef_number: "KSEF-MISSING-ORIGINAL-123",
          amount: Money.new!("PLN", "10.00")
        })

      invoices =
        Invoicing.list_cost_invoices!(
          %{
            date_from: ~D[2026-02-01],
            date_to: ~D[2026-02-28],
            date_field: :issue_date,
            merge_corrections: true
          },
          scope: scope
        )

      invoice_ids = Enum.map(invoices, & &1.id)

      assert visible_invoice.id in invoice_ids
      assert original_invoice.id in invoice_ids
      assert visible_correction.id in invoice_ids
      assert orphaned_correction.id in invoice_ids
      refute Enum.any?(invoices, &(&1.invoice_identifier == "HIDDEN-CORRECTION"))
    end

    test "hides only corrections whose original invoice exists from list_unmatched" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      visible_invoice =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "VISIBLE-UNMATCHED"
        })

      original_invoice =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "ORIGINAL-UNMATCHED-INVOICE",
          ksef_number: "KSEF-ORIGINAL-456"
        })

      visible_correction =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "VISIBLE-UNMATCHED-CORRECTION",
          invoice_type: :kor,
          original_invoice_ksef_number: nil,
          amount: Money.new!("PLN", "12.34")
        })

      _hidden_correction =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "HIDDEN-UNMATCHED-CORRECTION",
          invoice_type: :kor,
          original_invoice_ksef_number: "KSEF-ORIGINAL-456",
          amount: Money.new!("PLN", "12.34")
        })

      orphaned_correction =
        insert_cost_invoice!(user.member.organization_id, %{
          invoice_identifier: "ORPHANED-UNMATCHED-CORRECTION",
          invoice_type: :kor,
          original_invoice_ksef_number: "KSEF-MISSING-ORIGINAL-456",
          amount: Money.new!("PLN", "12.34")
        })

      invoices =
        Invoicing.list_cost_invoices!(
          %{
            date_from: ~D[2026-02-01],
            date_to: ~D[2026-02-28],
            date_field: :due_date,
            reconciliation: :pending,
            merge_corrections: true
          },
          scope: scope
        )

      invoice_ids = Enum.map(invoices, & &1.id)

      assert visible_invoice.id in invoice_ids
      assert original_invoice.id in invoice_ids
      assert visible_correction.id in invoice_ids
      assert orphaned_correction.id in invoice_ids
      refute Enum.any?(invoices, &(&1.invoice_identifier == "HIDDEN-UNMATCHED-CORRECTION"))
    end

    test "query searches every indexed column of the organization's invoices only" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      acme = %{
        seller: "Acme Solutions",
        seller_display_name: "Acmeware",
        invoice_identifier: "CI-ACME-456",
        description: "Software license"
      }

      invoice = insert_cost_invoice!(scope.tenant, acme)

      insert_cost_invoice!(scope.tenant, %{
        seller: "Other Supplier",
        seller_display_name: "Other Supplier",
        invoice_identifier: "CI-OTHER-987",
        description: "Office supplies"
      })

      insert_cost_invoice!(admin_fixture().member.organization_id, acme)

      for query <- ["Solutions", "Acmeware", "CI-ACME-456", "license"] do
        assert Enum.map(Invoicing.list_cost_invoices!(%{query: query}, scope: scope), & &1.id) ==
                 [invoice.id]
      end

      assert Invoicing.list_cost_invoices!(%{query: "NonExistent"}, scope: scope) == []
    end

    test "amount_from and amount_to compare the absolute amount" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      insert_cost_invoice!(scope.tenant, %{amount: Money.new!("PLN", "-100.00")})
      in_range = insert_cost_invoice!(scope.tenant, %{amount: Money.new!("PLN", "-230.00")})
      insert_cost_invoice!(scope.tenant, %{amount: Money.new!("PLN", "-300.00")})

      invoices =
        Invoicing.list_cost_invoices!(
          %{amount_from: Decimal.new("210.00"), amount_to: Decimal.new("250.00")},
          scope: scope
        )

      assert Enum.map(invoices, & &1.id) == [in_range.id]
    end

    test "reconciliation :pending leaves out invoices paid in installments or skipped" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}
      pending = insert_cost_invoice!(scope.tenant, %{})
      paid = insert_cost_invoice!(scope.tenant, %{})
      insert_cost_invoice!(scope.tenant, %{skip_invoicing: true})
      bank_account_id = bank_account_fixture!(user).id

      installment_ids =
        for suffix <- ["FIRST-INSTALLMENT", "SECOND-INSTALLMENT"] do
          Ash.Seed.seed!(Transaction, %{
            transaction_id: "TX-#{suffix}-#{System.unique_integer([:positive])}",
            internal_transaction_id: "INT-#{suffix}-#{System.unique_integer([:positive])}",
            amount: Money.new!("PLN", "-61.73"),
            booking_date: paid.issue_date,
            value_date: paid.issue_date,
            bank_account_id: bank_account_id,
            organization_id: scope.tenant
          }).id
        end

      Invoicing.connect_cost_invoice_transactions!(paid, installment_ids, scope: scope)

      invoices = Invoicing.list_cost_invoices!(%{reconciliation: :pending}, scope: scope)

      assert Enum.map(invoices, & &1.id) == [pending.id]
    end
  end

  describe "update_blob_id" do
    test "attaches a blob only for document processing" do
      admin = admin_fixture()
      organization_id = admin.member.organization_id
      invoice = insert_ksef_cost_invoice!(organization_id)

      blob =
        Ash.Seed.seed!(Firmowid.Blobs.Blob, %{
          blob_path: "/test/path/invoice_#{System.unique_integer([:positive])}.xml",
          blob_checksum: "cost-invoice-#{System.unique_integer([:positive])}",
          original_filename: "invoice.xml",
          organization_id: organization_id
        })

      assert {:error, %Ash.Error.Forbidden{}} =
               CostInvoice.update_blob_id(invoice, blob.id, scope: %Scope{actor: admin, tenant: organization_id})

      processor = %Firmowid.SystemActor{org_id: organization_id, role: :cost_invoice_processor}

      assert {:ok, %{blob_id: blob_id}} =
               CostInvoice.update_blob_id(invoice, blob.id, scope: %Scope{actor: processor, tenant: organization_id})

      assert blob_id == blob.id
    end
  end

  test "the cost invoice processor runs only the actions of its jobs" do
    organization_id = admin_fixture().member.organization_id
    invoice = insert_ksef_cost_invoice!(organization_id)
    actor = %Firmowid.SystemActor{org_id: organization_id, role: :cost_invoice_processor}
    opts = [tenant: organization_id]

    assert Ash.can?({invoice, :update_blob_id}, actor, opts)
    assert Ash.can?({invoice, :refresh_seller_display_name}, actor, opts)
    assert Ash.can?({CostInvoice, :create_from_ksef, %{}}, actor, opts)
    refute Ash.can?({invoice, :toggle_skip}, actor, opts)
    refute Ash.can?({invoice, :update_internal_note}, actor, opts)
    refute Ash.can?({invoice, :refresh_description}, actor, opts)

    # The AshOban default actor has no organization, and the global read is not among its actions.
    default_actor = %Firmowid.SystemActor{org_id: nil, role: :cost_invoice_processor}
    assert %{results: []} = CostInvoice.read_global!(actor: default_actor, page: [limit: 5])
  end

  describe "create" do
    test "persists a Money amount" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      assert {:ok, invoice} =
               CostInvoice.create(
                 %{
                   seller: "Supplier Sp. z o.o.",
                   sale_date: ~D[2026-02-01],
                   issue_date: ~D[2026-02-01],
                   items_list: [],
                   amount: Money.new!("PLN", "-123.45"),
                   invoice_identifier: "FV/2026/02/AMOUNT"
                 },
                 scope: scope
               )

      assert Money.to_decimal(invoice.amount) == Decimal.new("-123.45")
      assert Money.to_currency_code(invoice.amount) == :PLN
    end

    test "keeps the original amount when the latest correction changes currency" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      original =
        insert_cost_invoice!(user.member.organization_id, %{
          ksef_number: "KSEF-ORIGINAL-CURRENCY"
        })

      assert {:ok, _correction} =
               CostInvoice.create(
                 %{
                   seller: "Supplier Sp. z o.o.",
                   sale_date: ~D[2026-02-01],
                   issue_date: ~D[2026-02-01],
                   items_list: [],
                   amount: Money.new!("EUR", "10.00"),
                   invoice_identifier: "FV/2026/02/WRONG-CURRENCY",
                   invoice_type: :kor,
                   original_invoice_ksef_number: original.ksef_number
                 },
                 scope: scope
               )

      invoice = Ash.load!(original, [:effective_amount], scope: scope)

      assert Money.to_decimal(invoice.effective_amount) == Decimal.new("-123.45")
      assert Money.to_currency_code(invoice.effective_amount) == :PLN
    end

    test "allows an orphan correction" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      assert {:ok, invoice} =
               CostInvoice.create(
                 %{
                   seller: "Supplier Sp. z o.o.",
                   sale_date: ~D[2026-02-01],
                   issue_date: ~D[2026-02-01],
                   items_list: [],
                   amount: Money.new!("EUR", "10.00"),
                   invoice_identifier: "FV/2026/02/ORPHAN",
                   invoice_type: :kor,
                   original_invoice_ksef_number: "KSEF-MISSING-ORIGINAL"
                 },
                 scope: scope
               )

      assert Money.to_currency_code(invoice.amount) == :EUR
    end

    test "allows an original after an orphan correction with a different currency" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      assert {:ok, _orphan} =
               CostInvoice.create(
                 %{
                   seller: "Supplier Sp. z o.o.",
                   sale_date: ~D[2026-02-01],
                   issue_date: ~D[2026-02-01],
                   items_list: [],
                   amount: Money.new!("EUR", "10.00"),
                   invoice_identifier: "FV/2026/02/ORPHAN-CORRECTION",
                   invoice_type: :kor,
                   original_invoice_ksef_number: "KSEF-LATE-ORIGINAL"
                 },
                 scope: scope
               )

      assert {:ok, _original} =
               Invoicing.create_cost_invoice_from_ksef(%{
                 organization_id: user.member.organization_id,
                 seller: "Supplier Sp. z o.o.",
                 sale_date: ~D[2026-02-01],
                 issue_date: ~D[2026-02-01],
                 items_list: [],
                 amount: Money.new!("PLN", "-100.00"),
                 invoice_identifier: "FV/2026/02/LATE-ORIGINAL",
                 ksef_number: "KSEF-LATE-ORIGINAL"
               })
    end

    # Tests generate no display names (`BlankSellerDisplayNameEnrichment`).
    test "falls back to the seller when the model returns no display name" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      assert {:ok, invoice} =
               CostInvoice.create(
                 %{
                   seller: "Supplier Sp. z o.o.",
                   sale_date: ~D[2026-02-01],
                   issue_date: ~D[2026-02-01],
                   items_list: [],
                   amount: Money.new!("PLN", "-123.45"),
                   invoice_identifier: "FV/2026/02/NO-DISPLAY-NAME"
                 },
                 scope: scope
               )

      assert invoice.seller_display_name == "Supplier Sp. z o.o."

      named_invoice =
        insert_cost_invoice!(user.member.organization_id, %{seller_display_name: "Supplier"})

      assert {:ok, %{seller_display_name: "Supplier"}} =
               CostInvoice.refresh_seller_display_name(named_invoice, scope: scope)
    end

    test "a failed display name generation leaves the invoice to a refresh that fails" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}
      previous_generator = Application.get_env(:firmowid, :seller_display_name_enrichment_module)

      Application.put_env(
        :firmowid,
        :seller_display_name_enrichment_module,
        __MODULE__.FailingSellerDisplayNameGenerator
      )

      on_exit(fn -> restore_env(:seller_display_name_enrichment_module, previous_generator) end)

      invoice =
        Oban.Testing.with_testing_mode(:manual, fn ->
          assert {:ok, invoice} =
                   CostInvoice.create(
                     %{
                       seller: "Supplier Sp. z o.o.",
                       sale_date: ~D[2026-02-01],
                       issue_date: ~D[2026-02-01],
                       items_list: [],
                       amount: Money.new!("PLN", "-123.45"),
                       invoice_identifier: "FV/2026/02/OPENAI-DOWN"
                     },
                     scope: scope
                   )

          assert invoice.seller_display_name == nil
          assert_enqueued(worker: CostInvoice.Worker.RefreshMissingSellerDisplayName)
          invoice
        end)

      assert {:error, _error} = CostInvoice.refresh_seller_display_name(invoice, scope: scope)
    end

    # Background jobs run for a company kept out of the app until it accepts the legal texts,
    # which name the providers of the AI features.
    test "a company that has not accepted the legal texts gets its AI texts once it does" do
      owner = without_terms_acceptance(admin_fixture(), nil)
      organization_id = owner.member.organization_id
      scope = %Scope{actor: owner, tenant: organization_id}

      assert {:ok, %{id: id}} =
               Invoicing.create_cost_invoice_from_ksef(%{
                 organization_id: organization_id,
                 seller: "Supplier Sp. z o.o.",
                 sale_date: ~D[2026-02-01],
                 issue_date: ~D[2026-02-01],
                 items_list: [],
                 amount: Money.new!("PLN", "-100.00"),
                 invoice_identifier: "FV/2026/02/NOT-ACCEPTED",
                 ksef_number: "KSEF-NOT-ACCEPTED"
               })

      refresh = fn ->
        AshOban.Test.schedule_and_run_triggers({CostInvoice, :refresh_missing_seller_display_name})

        Invoicing.get_cost_invoice!(id, scope: scope)
      end

      assert %{seller_display_name: nil, description: ""} = refresh.()

      Core.decide_terms!(:accepted, "203.0.113.7", "x", scope: scope)

      assert %{seller_display_name: "Supplier Sp. z o.o.", description: description} = refresh.()
      assert description != ""
    end

    test "a company that accepted only the previous legal texts gets AI texts until the new ones take effect" do
      owner = without_terms_acceptance(admin_fixture())
      organization_id = owner.member.organization_id
      scope = %Scope{actor: owner, tenant: organization_id}

      create = fn number ->
        {:ok, %{id: id}} =
          Invoicing.create_cost_invoice_from_ksef(%{
            organization_id: organization_id,
            seller: "Supplier Sp. z o.o.",
            sale_date: ~D[2026-02-01],
            issue_date: ~D[2026-02-01],
            items_list: [],
            amount: Money.new!("PLN", "-100.00"),
            invoice_identifier: number,
            ksef_number: "KSEF-#{number}"
          })

        Invoicing.get_cost_invoice!(id, scope: scope)
      end

      pin_terms_today(Date.add(Terms.effective_on(), -1))

      assert %{seller_display_name: "Supplier Sp. z o.o.", description: description} =
               create.("ANNOUNCED")

      assert description != ""

      pin_terms_today(Terms.effective_on())
      assert %{seller_display_name: nil, description: ""} = held = create.("IN-EFFECT")

      # The hourly triggers follow the same day, so they do not queue a held company's invoice.
      for trigger <- [:refresh_missing_description, :refresh_missing_seller_display_name] do
        pin_terms_today(Date.add(Terms.effective_on(), -1))
        AshOban.Test.assert_would_schedule(held, trigger)

        pin_terms_today(Terms.effective_on())
        AshOban.Test.refute_would_schedule(held, trigger)
      end
    end

    test "rejects a positive non-correction amount" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      assert {:error, error} =
               CostInvoice.create(
                 %{
                   seller: "Supplier Sp. z o.o.",
                   sale_date: ~D[2026-02-01],
                   issue_date: ~D[2026-02-01],
                   items_list: [],
                   amount: Money.new!("PLN", "100.00"),
                   invoice_identifier: "FV/2026/02/POSITIVE"
                 },
                 scope: scope
               )

      assert Exception.message(error) =~
               "must be <= 0 except for corrections and settlement invoices"
    end
  end

  describe "effective amount" do
    test "sums same-currency correction deltas as Money" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      original =
        insert_cost_invoice!(user.member.organization_id, %{
          ksef_number: "KSEF-EFFECTIVE-AMOUNT",
          amount: Money.new!("PLN", "-100.00")
        })

      insert_cost_invoice!(user.member.organization_id, %{
        invoice_type: :kor,
        original_invoice_ksef_number: original.ksef_number,
        amount: Money.new!("PLN", "20.00")
      })

      insert_cost_invoice!(user.member.organization_id, %{
        invoice_type: :kor,
        original_invoice_ksef_number: original.ksef_number,
        amount: Money.new!("PLN", "-5.00")
      })

      invoice = Ash.load!(original, [:corrections_amount, :effective_amount], scope: scope)

      assert invoice.corrections_amount == Decimal.new("15.00")
      assert Money.to_decimal(invoice.effective_amount) == Decimal.new("-85.00")
      assert Money.to_currency_code(invoice.effective_amount) == :PLN
    end

    test "excludes a historical correction in another currency" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      original =
        insert_cost_invoice!(user.member.organization_id, %{
          ksef_number: "KSEF-EFFECTIVE-MULTI-CURRENCY",
          amount: Money.new!("PLN", "-100.00")
        })

      insert_cost_invoice!(user.member.organization_id, %{
        invoice_type: :kor,
        original_invoice_ksef_number: original.ksef_number,
        amount: Money.new!("EUR", "10.00"),
        ksef_permanent_storage_date: ~N[2026-02-01 12:00:00]
      })

      insert_cost_invoice!(user.member.organization_id, %{
        invoice_type: :kor,
        original_invoice_ksef_number: original.ksef_number,
        amount: Money.new!("PLN", "5.00"),
        ksef_permanent_storage_date: ~N[2026-02-02 12:00:00]
      })

      invoice = Ash.load!(original, [:corrections_amount, :effective_amount], scope: scope)

      assert invoice.corrections_amount == Decimal.new("5.00")
      assert Money.to_decimal(invoice.effective_amount) == Decimal.new("-95.00")
      assert Money.to_currency_code(invoice.effective_amount) == :PLN
    end

    test "keeps an orphan correction out of an invoice effective amount" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      original =
        insert_cost_invoice!(user.member.organization_id, %{amount: Money.new!("PLN", "-100.00")})

      insert_cost_invoice!(user.member.organization_id, %{
        invoice_type: :kor,
        original_invoice_ksef_number: "KSEF-NOT-PRESENT",
        amount: Money.new!("PLN", "20.00")
      })

      invoice = Ash.load!(original, [:effective_amount], scope: scope)

      assert Money.to_decimal(invoice.effective_amount) == Decimal.new("-100.00")
    end

    test "filters and sorts effective amounts in PostgreSQL" do
      user = admin_fixture()
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      first_invoice =
        insert_cost_invoice!(user.member.organization_id, %{
          ksef_number: "KSEF-EFFECTIVE-QUERY-FIRST",
          amount: Money.new!("PLN", "-100.00")
        })

      second_invoice =
        insert_cost_invoice!(user.member.organization_id, %{
          ksef_number: "KSEF-EFFECTIVE-QUERY-SECOND",
          amount: Money.new!("PLN", "-100.00")
        })

      insert_cost_invoice!(user.member.organization_id, %{
        invoice_type: :kor,
        original_invoice_ksef_number: first_invoice.ksef_number,
        amount: Money.new!("PLN", "15.00")
      })

      insert_cost_invoice!(user.member.organization_id, %{
        invoice_type: :kor,
        original_invoice_ksef_number: second_invoice.ksef_number,
        amount: Money.new!("PLN", "25.00")
      })

      invoices =
        CostInvoice
        |> Ash.Query.filter(
          is_nil(original_invoice_ksef_number) and
            effective_amount > ^Money.new!("PLN", Decimal.new("-90.00"))
        )
        |> Ash.Query.sort(effective_amount: :desc)
        |> Ash.Query.load(:effective_amount)
        |> then(&CostInvoice.list!(query: &1, scope: scope))

      assert Enum.map(invoices, & &1.id) == [second_invoice.id, first_invoice.id]

      assert Enum.map(invoices, &Money.to_decimal(&1.effective_amount)) == [
               Decimal.new("-75.00"),
               Decimal.new("-85.00")
             ]
    end
  end

  defp insert_ksef_cost_invoice!(organization_id) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: "KSeF Supplier Sp. z o.o.",
      seller_display_name: "KSeF Supplier",
      seller_address: "ul. Przykładowa 1, 00-001 Warszawa",
      sale_date: ~D[2026-02-01],
      issue_date: ~D[2026-02-01],
      due_date: ~D[2026-02-14],
      amount: Money.new!("PLN", Decimal.new("-123.45")),
      description: "Import z KSeF",
      invoice_identifier: "FV/2026/02/001",
      skip_invoicing: false,
      organization_id: organization_id,
      ksef_number: "KSEF-2026-TEST-#{System.unique_integer([:positive])}",
      ksef_permanent_storage_date: ~N[2026-02-01 12:00:00],
      ksef_downloaded_at: DateTime.utc_now()
    })
  end

  defp restore_env(key, nil), do: Application.delete_env(:firmowid, key)
  defp restore_env(key, value), do: Application.put_env(:firmowid, key, value)

  defp insert_cost_invoice!(organization_id, attrs) do
    base_attrs = %{
      seller: "Supplier Sp. z o.o.",
      seller_display_name: "Supplier",
      seller_address: "ul. Testowa 1, 00-001 Warszawa",
      sale_date: ~D[2026-02-01],
      issue_date: ~D[2026-02-01],
      due_date: ~D[2026-02-14],
      amount: Money.new!("PLN", "-123.45"),
      description: "Test invoice",
      invoice_identifier: "FV/2026/02/#{System.unique_integer([:positive])}",
      skip_invoicing: false,
      organization_id: organization_id
    }

    Ash.Seed.seed!(CostInvoice, Map.merge(base_attrs, attrs))
  end
end
