defmodule FirmowidWeb.Invoicing.SalesInvoices.Views.CreatorTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures

  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers,
    only: [valid_counterparty_fixture!: 1]

  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Scope
  alias Firmowid.Test.Support.InvoicingCopyAssertions

  for deletion <- [:organization, :account] do
    @deletion deletion
    test "deleting #{@deletion} disconnects the creator before another wizard read", %{conn: conn} do
      owner = admin_fixture()
      accountant = user_in_org_fixture(owner.member.organization_id, %{role: :accountant})
      scope = scope_for(accountant)
      first = WizardState.create!(%{organization_id: owner.member.organization_id}, scope: scope)
      second = WizardState.create!(%{organization_id: owner.member.organization_id}, scope: scope)
      marker = "previously-unread-wizard-address"

      second =
        WizardState.populate_from_invoice!(
          second,
          %{
            buyer_type: :company,
            buyer_country: "PL",
            buyer_full_name: "Buyer",
            buyer_address: marker,
            items: [base_item_attrs(%{index: 0, name: "Unread item"})]
          },
          scope: scope
        )

      conn = log_in_user(conn, accountant)
      {:ok, _view, html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{first.id}&krok=1")
      refute html =~ marker
      # LiveViewTest runs the channel without the browser's socket transport.
      # Observe the real transport-disconnect topic rather than expecting the proxy to close itself.
      {:ok, %{"jti" => jti}} = AshAuthentication.Jwt.peek(accountant.__metadata__.token)
      topic = "users_sessions:#{jti}"
      :ok = FirmowidWeb.Core.Endpoint.subscribe(topic)
      owner_scope = scope_for(owner)

      result =
        case @deletion do
          :organization ->
            organization =
              Core.get_organization!(owner.member.organization_id, scope: owner_scope)

            Core.destroy_organization(organization, scope: owner_scope)

          :account ->
            Core.destroy_user(accountant, scope: scope_for(with_session_claims(accountant)))
        end

      assert :ok = result

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}

      case @deletion do
        :organization ->
          assert {:error, _error} = Invoicing.get_wizard_state(second.id, scope: scope)
          assert [] = WizardState.Item.read!(scope: scope)

        :account ->
          assert Invoicing.get_wizard_state!(second.id, scope: owner_scope).buyer_address ==
                   marker
      end
    end
  end

  test "payment step restores the bank account matching the draft currency", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)
    iban = "DE02120300000000202020202020"

    {:ok, pln_account} =
      Finances.create_manual_bank_account(
        %{iban: iban, name: "Rachunek PLN", currency: "PLN"},
        scope: scope
      )

    # Not the default, so only its number can select it.
    Finances.clear_bank_account_default!(pln_account, scope: scope)

    {:ok, eur_account} =
      Finances.create_manual_bank_account(
        %{iban: iban, name: "Rachunek EUR", currency: "EUR", is_default: true},
        scope: scope
      )

    draft = payment_step_draft!(admin)

    formatted_iban = "de02 1203 0000 0000 2020 2020 2020"

    {:ok, draft} =
      WizardState.update_payment(
        draft,
        %{
          seller_account_number: formatted_iban,
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), 14),
          payment_method: :transfer
        },
        scope: scope
      )

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=3")

    assert has_element?(view, "#bank-account-option-#{pln_account.id}", "PLN")
    assert has_element?(view, "#bank-account-option-#{eur_account.id}", "EUR")
    assert has_element?(view, "#bank-account-option-#{pln_account.id} button", "Odznacz")
    assert has_element?(view, "#bank-account-option-#{eur_account.id} button", "Wybierz")
  end

  test "payment step does not replace an unmatched IBAN with the currency default", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)

    {:ok, default_account} =
      Finances.create_manual_bank_account(
        %{
          iban: "PL61109010140000071219812874",
          name: "Rachunek PLN",
          currency: "PLN",
          is_default: true
        },
        scope: scope
      )

    draft = payment_step_draft!(admin)

    {:ok, draft} =
      WizardState.update_payment(
        draft,
        %{
          seller_account_number: "PL16109010140000071219812875",
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), 14),
          payment_method: :transfer
        },
        scope: scope
      )

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=3")

    assert has_element?(view, "#bank-account-option-#{default_account.id} button", "Wybierz")
  end

  test "payment step starts without dates and suggestions set the due date", %{conn: conn} do
    admin = admin_fixture()
    draft = payment_step_draft!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=3")

    refute has_element?(view, "input[name='form[sale_date]'][value]")
    refute has_element?(view, "input[name='form[due_date]'][value]")
    refute has_element?(view, "button", "jak ostatnio")

    view
    |> element("button[phx-click='suggest_payment_date'][phx-value-field='due_date'][phx-value-suggestion='days_7']")
    |> render_click()

    assert render(view) =~
             ~s(value="#{Date.to_iso8601(Date.add(Firmowid.LocalDate.today(), 7))}")
  end

  test "payment step offers the client's last payment term without filling it in", %{conn: conn} do
    admin = admin_fixture()
    counterparty = valid_counterparty_fixture!(admin)

    # The newest invoice was paid on issue, so the term comes from the one before.
    for {issue_date, due_date} <- [
          {~D[2026-01-10], ~D[2026-02-24]},
          {~D[2026-02-10], ~D[2026-02-24]},
          {~D[2026-03-10], nil}
        ] do
      InvoicingFixtures.seed_sales_invoice!(
        %{
          counterparty_id: counterparty.id,
          invoice_number: "FV/#{issue_date}",
          sale_date: issue_date,
          issue_date: issue_date,
          due_date: due_date,
          currency: "PLN",
          buyer_type: :company,
          sales_invoice_items: [base_item_attrs(%{})]
        },
        scope: scope_for(admin)
      )
    end

    draft =
      admin |> payment_step_draft!() |> Ash.Seed.update!(%{counterparty_id: counterparty.id})

    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=3")
    refute has_element?(view, "input[name='form[due_date]'][value]")

    # The selector alone matches one button: the term is not offered a second time.
    last_term =
      element(view, "button[phx-value-field='due_date'][phx-value-suggestion='days_14']")

    assert render(last_term) =~ "jak ostatnio: 14 dni"
    render_click(last_term)

    due_date = Date.add(Firmowid.LocalDate.today(), 14)
    assert has_element?(view, "input[name='form[due_date]'][value='#{due_date}']")
  end

  test "items step shows one empty row by default", %{conn: conn} do
    admin = admin_fixture()
    draft = items_step_draft!(admin)
    conn = log_in_user(conn, admin)

    {:ok, _view, html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")

    assert html =~ "Wprowadź nazwę"
  end

  test "items step gross price display uses unit price in net mode", %{conn: conn} do
    admin = admin_fixture()
    draft = items_step_draft!(admin)
    scope = [tenant: admin.member.organization_id, actor: admin]

    {:ok, draft} =
      WizardState.update_items(
        draft,
        %{
          currency: "PLN",
          items: [
            %{
              index: 0,
              name: "Usługa brutto",
              quantity: Decimal.new("2"),
              unit: "szt.",
              unit_price: Decimal.new("100.00"),
              vat_rate: "23"
            }
          ]
        },
        scope
      )

    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")

    selector =
      "button[phx-click='set_price_input_mode'][phx-value-mode='gross'][phx-value-index='0']"

    assert has_element?(view, selector, "123,00")
    refute has_element?(view, selector, "246,00")
    assert has_element?(view, "p.w-28", "23,00")
    refute has_element?(view, "p.w-28", "46,00")
  end

  test "items step can submit gross unit price while storing high-precision net", %{conn: conn} do
    admin = admin_fixture()
    draft = items_step_draft!(admin)
    scope = scope_for(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")

    html = render(view)

    assert has_element?(view, "#gross-price")
    assert html =~ ~s(name="form[items][0][unit_price]")
    refute html =~ ~s(name="form[items][0][gross_value]")
    assert has_element?(view, "input[type='number'][name='form[items][0][unit_price]']")
    refute has_element?(view, "input[type='number'][name='form[items][0][gross_value]']")

    html =
      view
      |> element("button[phx-click='set_price_input_mode'][phx-value-mode='gross'][phx-value-index='0']")
      |> render_click()

    assert html =~ ~s(name="form[items][0][gross_value]")
    assert html =~ ~s(placeholder="0,00")
    assert html =~ ~s(value="")
    assert has_element?(view, "input[type='number'][name='form[items][0][gross_value]']")
    refute has_element?(view, "input[type='number'][name='form[items][0][unit_price]']")

    html =
      view
      |> form("#invoice-form", %{
        "form" => %{
          "currency" => "PLN",
          "items" => %{
            "0" => %{
              "index" => "0",
              "name" => "Usługa brutto",
              "quantity" => "2",
              "unit" => "szt.",
              "unit_price" => "",
              "gross_value" => "",
              "vat_rate" => "23"
            }
          }
        }
      })
      |> render_change()

    refute html =~ ~s(data-for="gross-price")

    view
    |> form("#invoice-form", %{
      "form" => %{
        "currency" => "PLN",
        "items" => %{
          "0" => %{
            "index" => "0",
            "name" => "Usługa brutto",
            "quantity" => "2",
            "unit" => "szt.",
            "unit_price" => "",
            "gross_value" => "123.00",
            "vat_rate" => "23"
          }
        }
      }
    })
    |> render_submit()

    [item] =
      draft.id |> Invoicing.get_wizard_state!(load: [:items], scope: scope) |> Map.fetch!(:items)

    refute Decimal.eq?(item.unit_price, Decimal.new("81.30"))

    assert Decimal.eq?(
             Decimal.round(Decimal.mult(item.unit_price, Decimal.new("1.23")), 2),
             Decimal.new("123.00")
           )
  end

  test "items step keeps typed gross line value while required fields are invalid", %{conn: conn} do
    admin = admin_fixture()
    draft = items_step_draft!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")

    view
    |> element("button[phx-click='set_price_input_mode'][phx-value-mode='gross'][phx-value-index='0']")
    |> render_click()

    html =
      view
      |> form("#invoice-form", %{
        "form" => %{
          "currency" => "PLN",
          "items" => %{
            "0" => %{
              "index" => "0",
              "name" => "",
              "quantity" => "",
              "unit" => "szt.",
              "unit_price" => "",
              "gross_value" => "100.00",
              "vat_rate" => "23"
            }
          }
        }
      })
      |> render_change()

    assert html =~ ~s(name="form[items][0][gross_value]")
    assert html =~ ~s(value="100.00")

    view
    |> element("button[phx-click='set_price_input_mode'][phx-value-mode='net'][phx-value-index='0']")
    |> render_click()

    html =
      view
      |> element("button[phx-click='set_price_input_mode'][phx-value-mode='gross'][phx-value-index='0']")
      |> render_click()

    assert html =~ ~s(name="form[items][0][gross_value]")
    assert html =~ ~s(value="100.00")
  end

  test "items step only shows required errors after invalid submit", %{conn: conn} do
    admin = admin_fixture()
    draft = items_step_draft!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")

    refute html =~ "jest wymagane"

    html =
      view
      |> form("#invoice-form", %{
        "form" => %{
          "currency" => "PLN",
          "items" => %{
            "0" => %{
              "index" => "0",
              "name" => "",
              "quantity" => "",
              "unit" => "szt.",
              "unit_price" => "",
              "vat_rate" => "23"
            }
          }
        }
      })
      |> render_change()

    refute html =~ "jest wymagane"

    html =
      view
      |> form("#invoice-form", %{
        "form" => %{
          "currency" => "PLN",
          "items" => %{
            "0" => %{
              "index" => "0",
              "name" => "",
              "quantity" => "",
              "unit" => "szt.",
              "unit_price" => "",
              "vat_rate" => "23"
            }
          }
        }
      })
      |> render_submit()

    assert html =~ "jest wymagane"
  end

  test "counterparty step derives invoice defaults in wizard action", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    scope = [tenant: admin.member.organization_id, actor: admin, authorize?: false]

    {:ok, draft} = WizardState.create(%{organization_id: admin.member.organization_id}, scope)

    {:ok, updated_draft} =
      WizardState.update_counterparty(
        draft,
        %{
          buyer_type: :company,
          buyer_id: "123456789",
          buyer_full_name: "Buyer GmbH",
          buyer_address: "Teststrasse 1",
          buyer_country: "DE"
        },
        scope
      )

    assert updated_draft.invoice_type == :foreign
    assert updated_draft.currency == "EUR"
    assert updated_draft.is_reverse_charge == true

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{updated_draft.id}&krok=2")

    # The items step shows the rate the invoice is issued with.
    assert view |> element("select[name$='[vat_rate]']") |> render() =~ ~s(value="np II")
    refute view |> element("select[name$='[vat_rate]']") |> render() =~ ~s(value="oo")
  end

  test "the buyer's address in another country goes on the invoice", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    admin.member.organization_id
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Organizacyjna 1, Warszawa"})

    {:ok, draft} =
      WizardState.create(%{organization_id: admin.member.organization_id}, scope: scope)

    {:ok, draft} =
      WizardState.update_counterparty(
        draft,
        %{
          buyer_type: :company,
          buyer_id: "1234563218",
          buyer_full_name: "Acme Sp. z o.o.",
          buyer_address: "Testowa 1, 00-001 Warszawa",
          buyer_country: "PL"
        },
        scope: scope
      )

    {:ok, view, _html} =
      live(log_in_user(conn, admin), ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view |> element("#party-buyer button[phx-click='edit']") |> render_click()

    # Off by default: the address is in the country of the buyer's tax ID.
    refute has_element?(view, "#party-form-buyer_address_country")

    # A browser names the changed field in `_target`, which tells a choice from a stale value.
    view
    |> form("#party-form-buyer", party: %{different_address_country: "true"})
    |> render_change(%{_target: ["party", "different_address_country"]})

    assert has_element?(view, "#party-form-buyer_address_country")

    view
    |> form("#party-form-buyer",
      party: %{different_address_country: "true", address_country: "DE"}
    )
    |> render_change(%{_target: ["party", "address_country"]})

    view |> form("#party-form-buyer") |> render_submit()

    draft = Invoicing.get_wizard_state!(draft.id, scope: scope)
    assert draft.buyer_address_country == "DE"

    # Reopened, the switch is on and the chosen country is still there.
    view |> element("#party-buyer button[phx-click='edit']") |> render_click()
    assert has_element?(view, "input[name='party[address_country]'][value='DE']")

    {:ok, draft} =
      WizardState.update_items(
        draft,
        %{
          currency: "PLN",
          items: [
            %{
              index: 0,
              name: "Usługa",
              quantity: Decimal.new("1"),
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
        %{sale_date: ~D[2026-02-01], due_date: ~D[2026-02-14], payment_method: :cash},
        scope: scope
      )

    {:ok, invoice} = WizardState.issue(draft.id, %{draft: true}, scope: scope)

    assert invoice.buyer_address_country == "DE"
  end

  test "an address naming another country than the buyer's NIP answers the address question",
       %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    {:ok, draft} =
      WizardState.create(%{organization_id: admin.member.organization_id}, scope: scope)

    {:ok, draft} =
      WizardState.update_counterparty(
        draft,
        %{
          buyer_type: :company,
          buyer_id: "1234563218",
          buyer_full_name: "Acme Sp. z o.o.",
          buyer_address: "Testowa 1, 00-001 Warszawa",
          buyer_country: "PL"
        },
        scope: scope
      )

    {:ok, view, _html} =
      live(log_in_user(conn, admin), ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view |> element("#party-buyer button[phx-click='edit']") |> render_click()

    view
    |> form("#party-form-buyer", party: %{address: "Hauptstraße 1, 10115 Berlin, Niemcy"})
    |> render_change(%{_target: ["party", "address"]})

    assert has_element?(view, "input[name='party[address_country]'][value='DE']")
    assert has_element?(view, "#party-form-buyer-address-country-note")

    view |> form("#party-form-buyer") |> render_submit()

    draft = Invoicing.get_wizard_state!(draft.id, scope: scope)
    assert draft.buyer_country == "PL"
    assert draft.buyer_address_country == "DE"
  end

  test "a buyer typed by hand is saved to the counterparties", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)
    {view, draft} = open_counterparty_step(conn, admin)

    submit_typed_buyer(view, %{
      buyer_id: "123-456-32-18",
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_address: "Testowa 1, 00-001 Warszawa"
    })

    assert [counterparty] = Invoicing.list_counterparties!(%{status: :all}, scope: scope)
    assert counterparty.normalized_tax_id == "1234563218"
    assert counterparty.full_name == "Acme Sp. z o.o."
    assert counterparty.address == "Testowa 1, 00-001 Warszawa"
    assert Invoicing.get_wizard_state!(draft.id, scope: scope).counterparty_id == counterparty.id
  end

  test "a typed buyer that is already saved is linked and its card stays as it was", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    saved =
      Invoicing.create_counterparty!(
        %{
          type: :company,
          tax_id: "1234563218",
          full_name: "Acme Sp. z o.o.",
          address: "Testowa 1, 00-001 Warszawa",
          country: "PL"
        },
        scope: scope
      )

    {view, draft} = open_counterparty_step(conn, admin)

    submit_typed_buyer(view, %{
      buyer_id: "123-456-32-18",
      buyer_full_name: "Acme Oddział",
      buyer_address: "Nowa 2, 00-002 Warszawa"
    })

    assert [counterparty] = Invoicing.list_counterparties!(%{status: :all}, scope: scope)
    assert counterparty.id == saved.id
    assert counterparty.full_name == "Acme Sp. z o.o."
    assert counterparty.address == "Testowa 1, 00-001 Warszawa"

    draft = Invoicing.get_wizard_state!(draft.id, scope: scope)
    assert draft.counterparty_id == saved.id
    assert draft.buyer_full_name == "Acme Oddział"
    assert draft.buyer_address == "Nowa 2, 00-002 Warszawa"
  end

  test "another PESEL typed over a saved counterparty's wrong one is another buyer", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    # Its PESEL has a wrong check digit, so choosing it opens the form.
    saved =
      Ash.Seed.seed!(Counterparty, %{
        organization_id: admin.member.organization_id,
        type: :individual,
        given_name: "Jan",
        surname: "Kowalski",
        pesel: "44051401350",
        address: "Testowa 1, 00-001 Warszawa",
        country: "PL"
      })

    {view, draft} = open_counterparty_step(conn, admin)

    view
    |> element("[phx-click='select_counterparty'][phx-value-counterparty_id='#{saved.id}']")
    |> render_click()

    view
    |> form("#counterparty-form", form: %{buyer_given_name: "Anna", buyer_pesel: "44051401458"})
    |> render_submit()

    draft = Invoicing.get_wizard_state!(draft.id, scope: scope)
    buyer = Invoicing.get_counterparty!(draft.counterparty_id, scope: scope)
    assert buyer.id != saved.id
    assert buyer.pesel == "44051401458"
    assert Invoicing.get_counterparty!(saved.id, scope: scope).pesel == "44051401350"
  end

  test "a typed EU company without a VAT number stays on the invoice only" do
    admin = admin_fixture()
    scope = scope_for(admin)

    buyer = %{
      buyer_type: :company,
      buyer_id: "12-34",
      buyer_full_name: "Acme s.r.o.",
      buyer_address: "Testowa 1, Praha",
      buyer_country: "CZ"
    }

    draft =
      Ash.Seed.seed!(
        WizardState,
        Map.merge(buyer, %{
          organization_id: admin.member.organization_id,
          buyer_other_tax_id: true
        })
      )

    # A counterparty has no mark for such a number and would refuse it.
    {:ok, draft} =
      WizardState.update_counterparty(
        draft,
        Map.merge(buyer, %{buyer_address: "Nowa 2, Praha", save_buyer: true}),
        scope: scope
      )

    assert draft.buyer_address == "Nowa 2, Praha"
    assert draft.counterparty_id == nil
    assert Invoicing.list_counterparties!(%{status: :all}, scope: scope) == []
  end

  test "an individual abroad is a consumer identified by their country's number", %{
    conn: conn
  } do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    scope = [tenant: admin.member.organization_id, actor: admin, authorize?: false]

    {:ok, draft} = WizardState.create(%{organization_id: admin.member.organization_id}, scope)

    # A buyer first entered as a company abroad leaves a foreign draft behind
    {:ok, draft} =
      WizardState.update_counterparty(
        draft,
        %{
          buyer_type: :company,
          buyer_id: "123456789",
          buyer_full_name: "Buyer GmbH",
          buyer_address: "Teststrasse 1",
          buyer_country: "DE"
        },
        scope
      )

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view
    |> form("#counterparty-form", form: %{buyer_type: "individual"})
    |> render_change()

    view
    |> form("#counterparty-form",
      form: %{
        buyer_type: "individual",
        buyer_given_name: "Max",
        buyer_surname: "Mustermann",
        buyer_id: "12345678911",
        buyer_address: "Musterstraße 1, 10115 Berlin",
        buyer_country: "DE"
      }
    )
    |> render_submit()

    # The step goes on to the parties of the invoice, the buyer first, and then to the items.
    assert has_element?(view, "#party-buyer")
    view |> element("#parties-summary button[phx-click='next']") |> render_click()
    assert_patch(view)

    draft = Invoicing.get_wizard_state!(draft.id, [load: [:buyer_id_type]] ++ scope)
    assert draft.buyer_id_type == :no_id
    assert draft.is_reverse_charge == false
    # Charged Polish VAT, so the template that shows it
    assert draft.invoice_type == :poland
    assert draft.currency == "EUR"
    # Their country's number goes to KSeF as NrID, under its German name in the interface
    assert InvoiceRenderer.buyer_id_xml(draft) ==
             "<KodKraju>DE</KodKraju><NrID>12345678911</NrID>"

    assert render(view) =~ "Steuer-ID"
    refute render(view) =~ "PESEL"
  end

  test "copy route preserves toggles, payment method, derived account, and items while clearing dates",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    scope = scope_for(admin)

    {:ok, default_eur_account} =
      Finances.create_manual_bank_account(
        %{
          iban: "DE02120300000000202020202020",
          name: "EUR default",
          currency: "EUR",
          is_default: true
        },
        scope: scope
      )

    source_invoice =
      sales_invoice_fixture!(admin, %{
        payment_method: :transfer,
        seller_account_number: "DE44123456781234567812",
        invoice_note: "Uwagi dla klienta",
        internal_note: "Notatka wewnętrzna",
        buyer_display_name: "Buyer GmbH Display",
        buyer_email: "billing@example.com",
        buyer_phone: "+49 123 456 789",
        buyer_description: "Abonament roczny",
        is_reverse_charge: true,
        sales_invoice_items: [
          base_item_attrs(%{
            index: 0,
            name: "Usługa A",
            quantity: Decimal.new("2"),
            unit_price: Decimal.new("100.00"),
            discount: Decimal.new("10.00"),
            vat_rate: "23"
          }),
          base_item_attrs(%{
            index: 1,
            name: "Usługa B",
            quantity: Decimal.new("1.5"),
            unit_price: Decimal.new("250.00"),
            vat_rate: "8"
          })
        ]
      })

    conn = log_in_user(conn, admin)

    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")

    copied_draft = copied_draft!(admin)

    assert InvoicingCopyAssertions.assert_preserved_fields!(source_invoice, copied_draft)
    assert InvoicingCopyAssertions.assert_cleared_dates!(copied_draft)

    assert InvoicingCopyAssertions.assert_derived_seller_account!(
             copied_draft,
             default_eur_account.iban
           )

    assert InvoicingCopyAssertions.assert_line_items_match!(
             source_invoice.sales_invoice_items,
             copied_draft.items
           )
  end

  test "a copy opened for a month starts with its sale date", %{conn: conn} do
    admin = admin_fixture()
    source_invoice = sales_invoice_fixture!(admin, %{})
    conn = log_in_user(conn, admin)

    {:ok, _view, _html} =
      live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}&data_sprzedazy=2026-02-28")

    assert %{id: id, sale_date: ~D[2026-02-28], due_date: nil} = copied_draft!(admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{id}&krok=3")
    assert has_element?(view, "input[name='form[sale_date]'][value='2026-02-28']")
  end

  test "copy of a VAT invoice paid on issue is a VAT invoice, not an advance one", %{conn: conn} do
    admin = admin_fixture()
    source_invoice = sales_invoice_fixture!(admin, %{paid_on: ~D[2026-01-10]})
    conn = log_in_user(conn, admin)

    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")

    assert %{ksef_invoice_kind: :vat} = copied_draft!(admin)
  end

  test "an invoice under the margin scheme is not offered to copy, and its address says why", %{
    conn: conn
  } do
    admin = admin_fixture()

    invoice =
      sales_invoice_fixture!(admin, %{
        issue_date: Date.utc_today() |> Map.put(:day, 1) |> Date.shift(month: -1, day: 14),
        ksef_number: "KSEF-1",
        margin_scheme: :used_goods
      })

    conn = log_in_user(conn, admin)

    {:ok, draft} =
      WizardState.create(%{organization_id: admin.member.organization_id},
        scope: scope_for(admin)
      )

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")
    refute has_element?(view, "button[phx-value-invoice_id='#{invoice.id}']")

    {:ok, view, _html} = live(conn, "/sprzedazowe?skopiuj=#{invoice.id}")
    assert has_element?(view, "#flash-error", ~r/marży|margin scheme/)
  end

  test "a copy leaves out the item an imported correction removed and its note, and takes a cancelled invoice as before",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    issue_date = Date.utc_today() |> Map.put(:day, 1) |> Date.shift(month: -1, day: 14)
    kept = base_item_attrs(%{name: "Kept"})
    removed = base_item_attrs(%{index: 1, name: "Removed"})
    zero = Decimal.new(0)

    invoice =
      sales_invoice_fixture!(admin, %{
        issue_date: issue_date,
        ksef_number: "KSEF-1",
        invoice_note: "Note of the sale",
        sales_invoice_items: [kept, removed]
      })

    correction = %{
      ksef_invoice_kind: :kor,
      corrected_invoice_id: invoice.id,
      issue_date: issue_date,
      ksef_number: "KSEF-2",
      locked_at: ~U[2026-01-11 10:00:00Z],
      invoice_note: "Note of the correction",
      sales_invoice_items: [kept, %{removed | quantity: zero}]
    }

    %{id: correction_id} = sales_invoice_fixture!(admin, correction)
    conn = log_in_user(conn, admin)

    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{correction_id}")
    assert %{items: [%{name: "Kept"}], invoice_note: "Note of the sale"} = copied_draft!(admin)

    # The tile of a recent invoice names the original, not its correction.
    {:ok, draft} =
      WizardState.create(%{organization_id: admin.member.organization_id},
        scope: scope_for(admin)
      )

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view
    |> element("button[phx-click='select_base_invoice'][phx-value-invoice_id='#{invoice.id}']")
    |> render_click()

    assert [%{name: "Kept"}] =
             Invoicing.get_wizard_state!(draft.id, load: [:items], scope: scope_for(admin)).items

    cancellation =
      sales_invoice_fixture!(admin, %{
        correction
        | ksef_number: "KSEF-3",
          locked_at: ~U[2026-01-12 10:00:00Z],
          sales_invoice_items: [%{kept | quantity: zero}, %{removed | quantity: zero}]
      })

    Enum.each(
      Invoicing.list_wizard_states!(scope: scope_for(admin)),
      &Ash.destroy!(&1, scope: scope_for(admin))
    )

    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{cancellation.id}")

    assert [%{name: "Kept", quantity: quantity}] = copied_draft!(admin).items
    assert Decimal.equal?(quantity, 1)
  end

  test "a VAT payer's copy of an invoice from its former exemption leaves the exemption behind",
       %{conn: conn} do
    admin = admin_fixture()

    source_invoice =
      sales_invoice_fixture!(admin, %{
        vat_exemption_type: :art_113,
        sales_invoice_items: [base_item_attrs(%{vat_rate: "zw"})]
      })

    conn = log_in_user(conn, admin)

    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")

    assert %{vat_exemption_type: nil, items: [%{vat_rate: "np II"}]} = copied_draft!(admin)
  end

  test "copied invoice renders its Money total in the preview", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    {:ok, bank_account} =
      Finances.create_manual_bank_account(
        %{
          iban: "DE03120300000000303030303030",
          name: "EUR default",
          currency: "EUR",
          is_default: true
        },
        scope: scope
      )

    source_invoice =
      sales_invoice_fixture!(admin, %{
        sales_invoice_items: [
          base_item_attrs(%{
            name: "Usługa testowa",
            quantity: Decimal.new("1"),
            unit_price: Decimal.new("100.00"),
            vat_rate: "23"
          })
        ]
      })

    conn = log_in_user(conn, admin)
    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")
    copied_draft = copied_draft!(admin)

    {:ok, copied_draft} =
      WizardState.update_payment(
        copied_draft,
        %{
          sale_date: ~D[2026-02-01],
          due_date: ~D[2026-02-14],
          payment_method: :transfer,
          seller_account_number: bank_account.iban
        },
        scope: scope
      )

    {:ok, preview, html} =
      live(conn, ~p"/sprzedazowe?szkic_kreatora=#{copied_draft.id}&krok=4")

    assert has_element?(preview, "h1", "Podgląd faktury")
    assert html =~ Money.to_string!(Money.new("EUR", Decimal.new("123.00")))
  end

  test "recent invoices copy repopulates the current draft with matching values", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    {:ok, default_eur_account} =
      Finances.create_manual_bank_account(
        %{
          iban: "DE55120300000000505050505050",
          name: "EUR default",
          currency: "EUR",
          is_default: true
        },
        scope: scope
      )

    issue_date =
      Date.utc_today()
      |> Map.put(:day, 1)
      |> Date.shift(month: -1, day: 14)

    source_invoice =
      sales_invoice_fixture!(admin, %{
        issue_date: issue_date,
        sale_date: issue_date,
        due_date: Date.add(issue_date, 14),
        payment_method: :transfer,
        seller_account_number: "DE66123456781234567812",
        buyer_display_name: "Buyer GmbH Copy",
        invoice_note: "Skopiowana uwaga",
        internal_note: "Skopiowana notatka",
        sales_invoice_items: [
          base_item_attrs(%{
            index: 0,
            name: "Pakiet Premium",
            quantity: Decimal.new("3"),
            unit_price: Decimal.new("99.99"),
            discount: Decimal.new("9.99"),
            vat_rate: "23"
          })
        ]
      })

    {:ok, draft} =
      WizardState.create(%{organization_id: admin.member.organization_id}, scope: scope)

    conn = log_in_user(conn, admin)

    {:ok, view, _html} =
      live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view
    |> element("button[phx-click='select_base_invoice'][phx-value-invoice_id='#{source_invoice.id}']")
    |> render_click()

    copied_draft = Invoicing.get_wizard_state!(draft.id, load: [:items], scope: scope)

    assert InvoicingCopyAssertions.assert_preserved_fields!(source_invoice, copied_draft)
    assert InvoicingCopyAssertions.assert_cleared_dates!(copied_draft)

    assert InvoicingCopyAssertions.assert_derived_seller_account!(
             copied_draft,
             default_eur_account.iban
           )

    assert InvoicingCopyAssertions.assert_line_items_match!(
             source_invoice.sales_invoice_items,
             copied_draft.items
           )
  end

  test "copying a recent invoice into a draft finished in another tab starts the wizard over", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)
    issue_date = Date.utc_today() |> Map.put(:day, 1) |> Date.shift(month: -1, day: 14)

    source_invoice =
      sales_invoice_fixture!(admin, %{
        issue_date: issue_date,
        sale_date: issue_date,
        due_date: Date.add(issue_date, 14)
      })

    {:ok, draft} =
      WizardState.create(%{organization_id: admin.member.organization_id}, scope: scope)

    conn = log_in_user(conn, admin)

    {:ok, view, _html} =
      live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    :ok = Ash.destroy(draft, scope: scope)

    view
    |> element("button[phx-click='select_base_invoice'][phx-value-invoice_id='#{source_invoice.id}']")
    |> render_click()

    assert render(view) =~ "Szkic kreatora nie został znaleziony"
    assert [_new_draft] = Invoicing.list_wizard_states!(scope: scope)
  end

  test "copy with legacy invalid counterparty data opens correction modal and preserves items", %{
    conn: conn
  } do
    admin = admin_fixture()
    legacy_invoice = legacy_invoice_fixture!(admin)
    conn = log_in_user(conn, admin)

    {:ok, _view, html} = live(conn, "/sprzedazowe?skopiuj=#{legacy_invoice.id}")

    copied_draft = copied_draft!(admin)

    assert html =~ "Wprowadź dane kontrahenta"
    assert html =~ "Skopiowano pozycje z faktury, ale dane kontrahenta wymagają poprawy"
    assert copied_draft.step == :counterparty

    assert InvoicingCopyAssertions.assert_line_items_match!(
             legacy_invoice.sales_invoice_items,
             copied_draft.items
           )
  end

  test "copied draft can be confirmed into a new invoice with preserved business fields", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)

    {:ok, default_eur_account} =
      Finances.create_manual_bank_account(
        %{
          iban: "DE77120300000000707070707070",
          name: "EUR default",
          currency: "EUR",
          is_default: true
        },
        scope: scope
      )

    source_invoice =
      sales_invoice_fixture!(admin, %{
        payment_method: :transfer,
        seller_account_number: "DE88123456781234567812",
        invoice_note: "Notatka dla klienta",
        internal_note: "Notatka dla zespołu",
        buyer_display_name: "Byte Buyer",
        sales_invoice_items: [
          base_item_attrs(%{
            index: 0,
            name: "Pakiet Enterprise",
            quantity: Decimal.new("2"),
            unit_price: Decimal.new("500.00"),
            vat_rate: "23"
          })
        ]
      })

    conn = log_in_user(conn, admin)
    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")
    copied_draft = copied_draft!(admin)

    {:ok, copied_draft} =
      WizardState.update_payment(
        copied_draft,
        %{
          sale_date: ~D[2026-02-01],
          due_date: ~D[2026-02-14],
          payment_method: :transfer,
          seller_account_number: default_eur_account.iban
        },
        scope: scope
      )

    should_send_emails = false
    InvoicingFixtures.accept_ksef_submissions!(admin.member.organization_id)

    {:ok, copied_invoice} =
      WizardState.issue(
        copied_draft.id,
        %{
          invoice_number: "FV/COPY/#{System.unique_integer([:positive])}",
          should_send_emails: should_send_emails
        },
        scope: scope
      )

    copied_invoice = Ash.load!(copied_invoice, [:sales_invoice_items], scope: scope)

    assert InvoicingCopyAssertions.assert_preserved_fields!(source_invoice, copied_invoice)

    assert InvoicingCopyAssertions.assert_derived_seller_account!(
             copied_invoice,
             default_eur_account.iban
           )

    assert InvoicingCopyAssertions.assert_line_items_match!(
             source_invoice.sales_invoice_items,
             copied_invoice.sales_invoice_items
           )

    assert copied_invoice.sale_date == ~D[2026-02-01]
    assert copied_invoice.due_date == ~D[2026-02-14]
    assert copied_invoice.invoice_number != source_invoice.invoice_number
  end

  test "review step saves the invoice as an unnumbered draft", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)
    source_invoice = sales_invoice_fixture!(admin, %{})

    conn = log_in_user(conn, admin)
    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")

    {:ok, wizard_state} =
      WizardState.update_payment(
        copied_draft!(admin),
        %{sale_date: ~D[2026-02-01], due_date: ~D[2026-02-14], payment_method: :cash},
        scope: scope
      )

    {:ok, view, _html} = live(conn, "/sprzedazowe?krok=4&szkic_kreatora=#{wizard_state.id}")
    view |> element("#invoice-review button[phx-click='save_as_draft']") |> render_click()

    {path, _flash} = assert_redirect(view)

    [draft] =
      Enum.reject(Invoicing.list_sales_invoices!(scope: scope), &(&1.id == source_invoice.id))

    assert path == "/sprzedazowe/#{draft.id}"
    assert is_nil(draft.invoice_number)
    assert is_nil(draft.ksef_number)
    assert Invoicing.list_wizard_states!(scope: scope) == []
  end

  test "an exempt seller sees before issuing that the invoice exceeds the VAT exemption limit", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)

    source_invoice =
      sales_invoice_fixture!(admin, %{
        invoice_type: :poland,
        currency: "PLN",
        seller_account_number: "61109010140000071219812874",
        buyer_id: "1111111111",
        buyer_country: "PL",
        vat_exemption_type: :art_113,
        sales_invoice_items: [
          base_item_attrs(%{unit_price: Decimal.new("120000.01"), vat_rate: "zw"})
        ]
      })

    exempt =
      admin.member.organization_id
      |> Core.get_organization!(scope: scope)
      |> Ash.Seed.update!(%{is_vat_payer: false, vat_exemption_type: :art_113})

    conn = log_in_user(conn, admin)
    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")

    wizard_state =
      WizardState.update_payment!(
        copied_draft!(admin),
        %{sale_date: ~D[2026-02-01], due_date: ~D[2026-02-14], payment_method: :cash},
        scope: scope
      )

    review = "/sprzedazowe?krok=4&szkic_kreatora=#{wizard_state.id}"
    {:ok, view, _html} = live(conn, review)
    assert has_element?(view, "#exemption-limit[data-tone=danger]", "240\u00A0000,02")
    assert has_element?(view, "#exemption-limit a[href='/ustawienia/firma']")

    # A seller without a saved exemption type is exempt under art. 113 too, and so is an invoice
    # imported with another wording of it. Its deduction may settle an advance, which nothing links.
    exempt = Ash.Seed.update!(exempt, %{vat_exemption_type: nil})

    Ash.Seed.update!(source_invoice, %{
      vat_exemption_type: :other,
      vat_exemption_basis: "art. 113 ust. 1 ustawy o VAT"
    })

    Ash.Seed.seed!(SalesInvoiceSettlementEntry, %{
      organization_id: source_invoice.organization_id,
      sales_invoice_id: source_invoice.id,
      index: 0,
      kind: :deduction,
      amount: Decimal.new("100"),
      reason: "Zaliczka"
    })

    {:ok, view, _html} = live(conn, review)

    assert has_element?(view, "#exemption-limit[data-tone=danger]", "100,00")
    refute has_element?(view, "#exemption-limit a")

    Ash.Seed.update!(exempt, %{is_vat_payer: true})
    {:ok, view, _html} = live(conn, review)
    assert has_element?(view, "#invoice-review")
    refute has_element?(view, "#exemption-limit")
  end

  test "a private person's invoice is issued and corrected outside KSeF", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    buyer = %{
      invoice_type: :poland,
      currency: "PLN",
      seller_account_number: "61109010140000071219812874",
      buyer_type: :individual,
      buyer_id: nil,
      buyer_full_name: nil,
      buyer_given_name: "Anna",
      buyer_surname: "Nowak",
      buyer_country: "PL"
    }

    source_invoice = sales_invoice_fixture!(admin, buyer)
    conn = log_in_user(conn, admin)
    {:ok, _view, _html} = live(conn, "/sprzedazowe?skopiuj=#{source_invoice.id}")

    wizard_state =
      WizardState.update_payment!(
        copied_draft!(admin),
        %{sale_date: Date.utc_today(), due_date: Date.utc_today(), payment_method: :cash},
        scope: scope
      )

    # KSeF is not connected: only the way through it is closed.
    {:ok, view, _html} = live(conn, "/sprzedazowe?krok=4&szkic_kreatora=#{wizard_state.id}")
    assert has_element?(view, "#confirm-invoice-button[disabled]", "Wystaw w KSeF")
    refute has_element?(view, "#ksef-required-notice")
    assert has_element?(view, "#outside-ksef-confirmation", "Anna Nowak kupuje na własny użytek")

    # Enter in the number issues nothing.
    view |> form("#invoice-number-form", invoice_number: "B2C/1") |> render_submit()
    view |> element("#confirm-outside-ksef-button") |> render_click()
    {summary_path, _flash} = assert_redirect(view)

    {:ok, summary, _html} = live(conn, summary_path)
    assert has_element?(summary, "#outside-ksef-badge", "Wystawiona poza KSeF")
    refute has_element?(summary, "a", "Edytuj")

    [invoice] = Enum.filter(Invoicing.list_sales_invoices!(scope: scope), & &1.ksef_exemption)
    {:ok, page, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    assert has_element?(page, "#outside-ksef-badge")
    refute has_element?(page, "#delete-invoice-modal")

    {:ok, edit, _html} =
      page
      |> element("#edit-invoice-link", "Wystaw korektę")
      |> render_click()
      |> follow_redirect(conn)

    edit
    |> form("#invoice-form", form: %{sales_invoice_items: %{"0" => %{unit_price: "50"}}})
    |> render_submit(%{"outside_ksef" => "true"})

    assert_redirect(edit)

    assert %{latest_correction: %{ksef_exemption: :consumer}} =
             Ash.load!(invoice, :latest_correction, scope: scope)
  end

  test "items step chooses cash accounting whatever the payment method", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    admin.member.organization_id
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Organizacyjna 1, Warszawa"})

    draft = items_step_draft!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")
    assert has_element?(view, "#form_is_cash_account")
    refute has_element?(view, "#form_is_cash_account[checked]")

    view
    |> form("#invoice-form", %{
      "form" => %{
        "currency" => "PLN",
        "is_cash_account" => "true",
        "items" => %{
          "0" => %{
            "index" => "0",
            "name" => "Usługa",
            "quantity" => "1",
            "unit" => "szt.",
            "unit_price" => "100",
            "vat_rate" => "23"
          }
        }
      }
    })
    |> render_submit()

    assert_patch(view)

    {:ok, wizard_state} =
      WizardState.update_payment(
        Invoicing.get_wizard_state!(draft.id, scope: scope),
        %{sale_date: ~D[2026-02-01], due_date: ~D[2026-02-14], payment_method: :card},
        scope: scope
      )

    {:ok, view, _html} = live(conn, "/sprzedazowe?krok=4&szkic_kreatora=#{wizard_state.id}")
    view |> element("#invoice-review button[phx-click='save_as_draft']") |> render_click()

    assert [%{payment_method: :card, is_cash_account: true}] =
             Invoicing.list_sales_invoices!(scope: scope)
  end

  test "choosing the advance kind saves an advance invoice dated by its payment", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    admin.member.organization_id
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Organizacyjna 1, Warszawa"})

    draft = items_step_draft!(admin)
    sale_date = Firmowid.LocalDate.today()
    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")

    view
    |> form("#invoice-form", %{
      "form" => %{
        "ksef_invoice_kind" => "advance",
        "currency" => "PLN",
        "items" => %{
          "0" => %{
            "index" => "0",
            "name" => "Zaliczka",
            "quantity" => "1",
            "unit" => "szt.",
            "unit_price" => "100.00",
            "vat_rate" => "23"
          }
        }
      }
    })
    |> render_submit()

    assert has_element?(view, "input[name='form[sale_date]']")
    refute has_element?(view, "input[name='form[due_date]']")

    view
    |> form("#invoice-payment-form", %{
      "form" => %{"sale_date" => Date.to_iso8601(sale_date), "payment_method" => "cash"}
    })
    |> render_submit()

    assert has_element?(view, "#invoice-review")

    view |> element("#invoice-review button[phx-click='save_as_draft']") |> render_click()
    assert_redirect(view)

    assert [%{ksef_invoice_kind: :advance, sale_date: ^sale_date, due_date: nil}] =
             Invoicing.list_sales_invoices!(scope: scope)
  end

  test "charges and deductions from the items step are saved and set the amount due", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)

    admin.member.organization_id
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Organizacyjna 1, Warszawa"})

    draft = items_step_draft!(admin)
    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=2")

    refute has_element?(view, "#settlement-amount-due")
    # Each row starts as a charge; the second one is switched to a deduction below.
    view |> element("button[phx-click='add_settlement_entry']") |> render_click()
    view |> element("button[phx-click='add_settlement_entry']") |> render_click()

    params = %{
      "form" => %{
        "currency" => "PLN",
        "items" => %{
          "0" => %{
            "index" => "0",
            "name" => "Wynajem sprzętu",
            "quantity" => "1",
            "unit" => "szt.",
            "unit_price" => "1000",
            "vat_rate" => "23"
          }
        },
        "settlement_entries" => %{
          "0" => %{"kind" => "charge", "reason" => "Kaucja", "amount" => "50"},
          "1" => %{"kind" => "deduction", "reason" => "Zaliczka", "amount" => "200"}
        }
      }
    }

    # 1230.00 gross + 50.00 - 200.00
    view |> form("#invoice-form", params) |> render_change()
    assert has_element?(view, "#settlement-amount-due", "1080,00")

    view |> form("#invoice-form", params) |> render_submit()

    view
    |> form("#invoice-payment-form", %{
      "form" => %{
        "sale_date" => "2026-02-01",
        "due_date" => "2026-02-14",
        "payment_method" => "cash"
      }
    })
    |> render_submit()

    assert has_element?(view, "#invoice-review", "Obciążenie: Kaucja")
    assert has_element?(view, "#invoice-review", "Odliczenie: Zaliczka")

    view |> element("#invoice-review button[phx-click='save_as_draft']") |> render_click()
    assert_redirect(view)

    assert [invoice] =
             Invoicing.list_sales_invoices!(
               scope: scope,
               load: [:settlement_entries, :amount_due]
             )

    assert [
             %{index: 0, kind: :charge, reason: "Kaucja"} = charge,
             %{index: 1, kind: :deduction, reason: "Zaliczka"} = deduction
           ] = invoice.settlement_entries

    assert Decimal.equal?(charge.amount, 50)
    assert Decimal.equal?(deduction.amount, 200)
    assert Money.equal?(invoice.amount_due, Money.new(:PLN, "1080.00"))
  end

  defp scope_for(user), do: %Scope{actor: user, tenant: user.member.organization_id}

  defp open_counterparty_step(conn, admin) do
    {:ok, draft} =
      WizardState.create(%{organization_id: admin.member.organization_id},
        scope: scope_for(admin)
      )

    {:ok, view, _html} =
      live(log_in_user(conn, admin), ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    {view, draft}
  end

  defp submit_typed_buyer(view, buyer) do
    view |> form("#counterparty-form", form: buyer) |> render_submit()
  end

  defp copied_draft!(admin) do
    scope = scope_for(admin)

    scope
    |> then(&Invoicing.list_wizard_states!(scope: &1))
    |> List.first()
    |> Ash.load!([:items], scope: scope)
  end

  defp sales_invoice_fixture!(admin, overrides) do
    admin.member.organization_id
    |> Core.get_organization!(scope: scope_for(admin))
    |> Ash.Seed.update!(%{address: "ul. Organizacyjna 1, Warszawa"})

    default_attrs = %{
      invoice_type: :foreign,
      invoice_number: "FV/COPY/#{System.unique_integer([:positive])}",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      payment_method: :transfer,
      currency: "EUR",
      seller_nip: "1234567890",
      seller_display_name: "Seller Sp. z o.o.",
      seller_address: "ul. Testowa 1, 00-001 Warszawa",
      seller_account_number: "DE99123456781234567812",
      buyer_type: :company,
      buyer_id: "123456789",
      buyer_full_name: "Buyer GmbH",
      buyer_address: "Teststrasse 1, 10115 Berlin",
      buyer_country: "DE",
      ksef_invoice_kind: :vat,
      sales_invoice_items: [base_item_attrs(%{})]
    }

    invoice =
      InvoicingFixtures.seed_sales_invoice!(Map.merge(default_attrs, overrides),
        scope: scope_for(admin)
      )

    Ash.load!(invoice, [:sales_invoice_items], scope: scope_for(admin))
  end

  defp legacy_invoice_fixture!(admin) do
    invoice =
      Ash.Seed.seed!(SalesInvoice, %{
        invoice_number: "FV/LEGACY/#{System.unique_integer([:positive])}",
        sale_date: ~D[2026-01-10],
        issue_date: ~D[2026-01-10],
        due_date: ~D[2026-01-24],
        payment_method: :transfer,
        currency: "EUR",
        seller_nip: "1234567890",
        seller_display_name: "Seller Sp. z o.o.",
        seller_address: "ul. Testowa 1, 00-001 Warszawa",
        seller_account_number: "DE11123456781234567812",
        buyer_type: :company,
        buyer_id: nil,
        buyer_full_name: "Legacy Buyer GmbH",
        buyer_address: "Legacy Strasse 1",
        buyer_country: "DE",
        organization_id: admin.member.organization_id,
        ksef_invoice_kind: :vat,
        currency_rate_source: :nbp
      })

    Ash.Seed.seed!(Firmowid.Invoicing.SalesInvoiceItem, %{
      organization_id: admin.member.organization_id,
      sales_invoice_id: invoice.id,
      index: 0,
      name: "Legacy item",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("100.00"),
      vat_rate: "23",
      currency_rate: Decimal.new("4.0")
    })

    Ash.load!(invoice, [:sales_invoice_items], scope: scope_for(admin))
  end

  defp payment_step_draft!(admin) do
    scope = [tenant: admin.member.organization_id, actor: admin]

    {:ok, draft} = WizardState.create(%{organization_id: admin.member.organization_id}, scope)

    {:ok, draft} =
      WizardState.update_items(
        draft,
        %{
          currency: "PLN",
          items: [
            %{
              index: 0,
              name: "Usługa",
              quantity: Decimal.new("1"),
              unit: "szt.",
              unit_price: Decimal.new("100.00"),
              vat_rate: "23"
            }
          ]
        },
        scope
      )

    draft
  end

  defp items_step_draft!(admin) do
    scope = [tenant: admin.member.organization_id, actor: admin]

    {:ok, draft} = WizardState.create(%{organization_id: admin.member.organization_id}, scope)

    {:ok, draft} =
      WizardState.update_counterparty(
        draft,
        %{
          buyer_type: :individual,
          buyer_given_name: "Jan",
          buyer_surname: "Kowalski",
          buyer_pesel: "44051401359",
          buyer_address: "ul. Testowa 1",
          buyer_country: "PL"
        },
        scope
      )

    draft
  end

  defp base_item_attrs(overrides) do
    Enum.into(overrides, %{
      index: 0,
      name: "Programming service",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("100.00"),
      vat_rate: "23"
    })
  end
end
