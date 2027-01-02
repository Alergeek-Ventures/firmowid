defmodule FirmowidWeb.Invoicing.SalesInvoices.Components.InvoicePartiesKsefTest do
  @moduledoc false
  # The third parties (FA(3) Podmiot3) the wizard's step 1 puts on an invoice, sent to the KSeF
  # test environment: parties typed by hand in Poland and abroad, and one suggested from the
  # buyer's earlier invoice. Excluded by default; run with `mix test --include external`.

  use FirmowidWeb.ConnCase, async: false
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Firmowid.AccountsFixtures

  import Firmowid.Ksef.KsefTestHelpers,
    only: [
      connect_to_ksef_test!: 1,
      random_nip: 0,
      compile_ksef_schema!: 0,
      validate_xml: 2
    ]

  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  @moduletag external: :keyless
  @moduletag capture_log: true
  @moduletag timeout: 300_000

  setup_all do
    %{model: compile_ksef_schema!()}
  end

  setup %{conn: conn} do
    # Only the test environment is ever sent these made-up invoices.
    assert Application.fetch_env!(:firmowid, :ksef)[:base_url] =~
             "https://api-test.ksef.mf.gov.pl"

    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    connect_to_ksef_test!(scope)
    on_exit(fn -> Cachex.clear(:ksef) end)

    buyer =
      Ash.Seed.seed!(
        Counterparty,
        %{
          organization_id: scope.tenant,
          type: :company,
          country: "PL",
          tax_id: random_nip(),
          full_name: "Gmina Przykładowo",
          display_name: "Gmina Przykładowo",
          address: "ul. Ratuszowa 1, 00-001 Przykładowo"
        },
        tenant: scope.tenant
      )

    %{conn: log_in_user(conn, admin), scope: scope, buyer: buyer}
  end

  describe "KSeF accepts an invoice naming a party typed by hand" do
    test "abroad in the EU, by its VAT number", ctx do
      xml =
        issue_with_manual_party!(ctx, %{
          field: "payer",
          name: "Beispiel GmbH",
          country: "DE",
          identifier: "DE 123 456 789",
          address: "Musterstrasse 1, 10115 Berlin"
        })

      assert xml =~ ~r"<KodUE>DE</KodUE>\s*<NrVatUE>123456789</NrVatUE>"

      assert xml =~
               ~r"<Adres>\s*<KodKraju>DE</KodKraju>\s*<AdresL1>Musterstrasse 1, 10115 Berlin</AdresL1>"
    end

    test "outside the EU, by its tax identifier", ctx do
      xml =
        issue_with_manual_party!(ctx, %{
          field: "other_recipient",
          name: "Example Trading Ltd",
          country: "GB",
          identifier: "GB123456789",
          address: "1 Sample Street, London"
        })

      assert xml =~ ~r"<KodKraju>GB</KodKraju>\s*<NrID>GB123456789</NrID>"
    end

    test "abroad without an identifier", ctx do
      xml =
        issue_with_manual_party!(ctx, %{
          field: "other_recipient",
          name: "Exemple SARL",
          country: "FR",
          identifier: "",
          address: "1 rue de l'Exemple, 75001 Paris"
        })

      assert xml =~ ~r"<BrakID>1</BrakID>\s*<Nazwa>Exemple SARL</Nazwa>"
      assert xml =~ "<KodKraju>FR</KodKraju>"
    end

    test "in Poland, by its NIP", ctx do
      nip = random_nip()

      xml =
        issue_with_manual_party!(ctx, %{
          field: "payer",
          name: "Acme Holding S.A.",
          country: "PL",
          identifier: nip,
          address: "ul. Finansowa 20, 00-003 Warszawa"
        })

      assert xml =~ ~r"<NIP>#{nip}</NIP>\s*<Nazwa>Acme Holding S.A.</Nazwa>"
    end
  end

  test "KSeF accepts an invoice whose party was suggested from the buyer's earlier invoice",
       ctx do
    school_nip = random_nip()

    earlier =
      InvoicingFixtures.seed_sales_invoice!(
        %{
          invoice_number: "FV/#{System.unique_integer([:positive])}/2026",
          issue_date: LocalDate.today(),
          sale_date: LocalDate.today(),
          due_date: LocalDate.today(),
          payment_method: :cash,
          invoice_type: :poland,
          currency: "PLN",
          seller_nip: "1234563218",
          seller_display_name: "Sprzedawca",
          seller_address: "ul. Testowa 1, 00-001 Warszawa",
          counterparty_id: ctx.buyer.id,
          buyer_type: :company,
          buyer_id: ctx.buyer.tax_id,
          buyer_full_name: "Gmina Przykładowo",
          buyer_address: "ul. Ratuszowa 1, 00-001 Przykładowo",
          buyer_country: "PL",
          sales_invoice_items: [
            %{
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(100)
            }
          ]
        },
        scope: ctx.scope
      )

    # A party typed by hand on that invoice: no counterparty stands behind it.
    Ash.Seed.seed!(
      SalesInvoiceThirdParty,
      %{
        organization_id: ctx.scope.tenant,
        sales_invoice_id: earlier.id,
        index: 0,
        role: :local_government_unit,
        type: :company,
        country: "PL",
        tax_id: school_nip,
        full_name: "Szkoła Podstawowa nr 5 w Przykładowie",
        address: "ul. Szkolna 5, 00-005 Przykładowo"
      },
      tenant: ctx.scope.tenant
    )

    xml =
      issue!(ctx, fn view ->
        view |> element("#suggested button[phx-click='add_history']") |> render_click()
      end)

    assert xml =~
             ~r"<NIP>#{school_nip}</NIP>\s*<Nazwa>Szkoła Podstawowa nr 5 w Przykładowie</Nazwa>"

    assert xml =~ "<Rola>8</Rola>"
  end

  defp issue_with_manual_party!(ctx, party) do
    issue!(ctx, fn view ->
      view |> element("#add-manual-party") |> render_click()
      view |> form("#party-form-new", party: party) |> render_submit()
    end)
  end

  # The parties as the user adds them in the wizard, the rest of the draft filled in, and the
  # invoice issued from the wizard, sent to KSeF and verified. Returns the document KSeF accepted.
  defp issue!(%{conn: conn, scope: scope, buyer: buyer, model: model}, add_party) do
    draft = WizardState.create!(%{organization_id: scope.tenant}, scope: scope)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view
    |> element("#party-results button[phx-value-counterparty_id='#{buyer.id}']")
    |> render_click()

    add_party.(view)
    assert has_element?(view, "#party-0")

    draft = Firmowid.Invoicing.get_wizard_state!(draft.id, scope: scope)

    {:ok, draft} =
      WizardState.update_items(
        draft,
        %{
          currency: "PLN",
          items: [
            %{
              index: 0,
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new("100.00"),
              vat_rate: "23"
            }
          ]
        },
        scope: scope
      )

    {:ok, draft} =
      WizardState.update_payment(
        draft,
        %{sale_date: LocalDate.today(), due_date: LocalDate.today(), payment_method: :cash},
        scope: scope
      )

    Oban.Testing.with_testing_mode(:manual, fn ->
      number = "FV/#{System.unique_integer([:positive])}/#{System.os_time(:second)}"
      {:ok, invoice} = WizardState.issue(draft.id, %{invoice_number: number}, scope: scope)

      xml =
        invoice.id
        |> SalesInvoice.by_id!(scope: scope)
        |> InvoiceRenderer.render_fa3(scope: scope)
        |> IO.iodata_to_binary()

      assert :ok = validate_xml(xml, model)

      [submit] = all_enqueued(worker: SubmissionWorker)
      assert :ok = perform_job(SubmissionWorker, submit.args)
      [verify] = all_enqueued(worker: SubmissionWorker, args: %{action: "verify"})
      # A rejection shows here with KSeF's status code and description.
      assert :ok = poll_until_done(SubmissionWorker, verify.args, 90)

      assert SalesInvoice.by_id!(invoice.id, scope: scope).ksef_number
      xml
    end)
  end

  defp poll_until_done(worker, args, attempts_left) do
    case perform_job(worker, args) do
      {:snooze, _seconds} when attempts_left > 0 ->
        Process.sleep(2_000)
        poll_until_done(worker, args, attempts_left - 1)

      result ->
        result
    end
  end
end
