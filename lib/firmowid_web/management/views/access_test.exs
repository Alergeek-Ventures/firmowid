defmodule FirmowidWeb.Management.Views.AccessTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures
  import Firmowid.TimetrackerFixtures
  import Phoenix.LiveViewTest

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Ash.Error.Query.NotFound
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Delegations
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias FirmowidWeb.Core.Router

  # Routes of the :with_org live session an employee may open, each with its
  # reason. Any other route of that session must refuse an employee, so a new
  # route added there cannot be left open by accident: it fails the sweep
  # below until it is protected or listed here.
  @employee_routes %{
    "/skrzynka" => "the inbox belongs to every member",
    "/czasosledz" => "time tracking belongs to every member",
    "/czasosledz/ewidencja" => "every member keeps their own hours record",
    "/ustawienia" => "it only redirects to the account section",
    "/ustawienia/:section" => "the view checks each section against the role",
    "/ustawienia/integracje/:integration" => "the view checks each integration against the role",
    "/delegacje/dodaj" => "every member starts their own business trip",
    "/delegacje/:reference" => "every member opens their own business trip",
    "/delegacje/:reference/edycja" => "every member edits their own business trip"
  }

  test "non-admin is redirected away from management routes", %{conn: conn} do
    admin = admin_fixture()
    invoicing_user = user_in_org_fixture(admin.member.organization_id, %{role: :invoicing})

    conn = log_in_user(conn, invoicing_user)

    assert {:error, {:redirect, %{to: to, flash: flash}}} =
             live(conn, ~p"/zarzadzanie/pracownicy")

    assert to == ~p"/fakturowanie"
    assert flash["error"] =~ "Nie masz dostępu do sekcji zarządzania."
  end

  # The pages under /zarzadzanie come from the router, so one added there later
  # cannot be left open; the three outside it are listed by hand. Their path
  # params carry the ids of real records of a foreign organization, so a route
  # that opened before checking the record would get a live one.
  test "a non-admin is redirected away from every admin-only page, even with foreign ids",
       %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})
    foreign = foreign_records()
    conn = log_in_user(conn, employee)

    paths =
      for %{path: path, metadata: %{phoenix_live_view: _live}} <-
            Phoenix.Router.routes(Router),
          String.starts_with?(path, "/zarzadzanie") or
            path in [
              "/pierwsze-kroki",
              "/pierwsze-kroki/bank/powrot/:institution",
              "/limit-planu",
              "/ustawienia/bank/dodaj"
            ],
          do: substitute(path, foreign)

    assert paths != []

    for path <- paths do
      assert {:error, {:redirect, %{to: to}}} = live(conn, path)
      assert to == ~p"/czasosledz", "#{path} let a non-admin in"
    end
  end

  test "an admin opens employees, an employee cannot", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})

    admin_conn = log_in_user(conn, admin)
    assert {:ok, _view, _html} = live(admin_conn, ~p"/zarzadzanie/pracownicy")

    employee_conn = log_in_user(build_conn(), employee)
    assert {:error, {:redirect, %{to: to}}} = live(employee_conn, ~p"/zarzadzanie/pracownicy")
    assert to == ~p"/czasosledz"
  end

  test "an admin cannot open another organization's records", %{conn: conn} do
    admin = admin_fixture()
    own_employee = user_in_org_fixture(admin.member.organization_id, %{name: "Own Employee"})
    foreign = foreign_records()
    conn = log_in_user(conn, admin)

    # The same page opens for the admin's own employee.
    {:ok, _view, html} = live(conn, ~p"/zarzadzanie/pracownicy/#{own_employee.member.id}")
    assert html =~ "Own Employee"

    foreign_paths = [
      ~p"/zarzadzanie/pracownicy/#{foreign.employee.member.id}",
      ~p"/zarzadzanie/pracownicy/#{foreign.employee.member.id}/profil",
      ~p"/zarzadzanie/pracownicy/#{foreign.employee.member.id}/delegacje/#{foreign.delegation.reference}",
      ~p"/zarzadzanie/kontrahenci/#{foreign.counterparty.id}",
      ~p"/zarzadzanie/kontrahenci/#{foreign.counterparty.id}/edycja",
      ~p"/zarzadzanie/projekty/#{foreign.project.id}",
      ~p"/zarzadzanie/projekty/#{foreign.project.id}/edycja"
    ]

    for path <- foreign_paths do
      assert no_foreign_data?(conn, path, foreign),
             "#{path} opened a foreign organization's record"
    end
  end

  for {name, revocation} <- [demoted: :demoted, archived: :archived] do
    test "an admin #{name} while a management page is open cannot archive an employee",
         %{conn: conn} do
      admin = admin_fixture()
      target = user_in_org_fixture(admin.member.organization_id, %{name: "Target Employee"})

      {:ok, lv, _html} =
        conn
        |> log_in_user(admin)
        |> live(~p"/zarzadzanie/pracownicy/#{target.member.id}")

      # The destructive action is there for the admin (the happy path is
      # clicking it before any revocation, see EmployeesTest).
      assert has_element?(lv, "button[phx-click='archive_employee']")

      revoke_admin_access(admin, unquote(revocation))

      assert {:error, {:redirect, %{to: to}}} =
               lv |> element("button[phx-click='archive_employee']") |> render_click()

      assert to == ~p"/organizacja"
      assert Repo.get!(Member, target.member.id).archived_at == nil
    end
  end

  test "an employee is refused every with_org route outside the allowlist", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})
    own = own_records(admin, employee)
    conn = log_in_user(conn, employee)

    all_paths =
      for %{
            path: path,
            metadata: %{phoenix_live_view: {_view, _action, _opts, %{name: :with_org}}}
          } <-
            Phoenix.Router.routes(Router),
          do: path

    assert all_paths != []

    # The allowlist must not rot: every entry is still a route of the session.
    for path <- Map.keys(@employee_routes), do: assert(path in all_paths, "#{path} is not routed")

    for path <- all_paths, path not in Map.keys(@employee_routes) do
      concrete = substitute(path, own)
      assert refused?(conn, concrete), "employee opened #{concrete}"
    end
  end

  test "an employee still opens the pages the allowlist promises", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})
    conn = log_in_user(conn, employee)

    for path <- [~p"/czasosledz", ~p"/skrzynka", ~p"/ustawienia/konto"] do
      assert {:ok, _view, _html} = live(conn, path), "#{path} refused an employee"
    end
  end

  test "an employee is sent away from admin settings sections, Stripe and a colleague's delegation",
       %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    employee = user_in_org_fixture(organization_id, %{role: :employee})

    colleague =
      user_in_org_fixture(organization_id, %{role: :employee, name: "Colleague Employee"})

    grant_delegations_plan(organization_id)

    seed_open_delegation!(organization_id, employee.member.id, "OWN-2026-09-1", "Own open trip")

    colleague_delegation =
      seed_open_delegation!(
        organization_id,
        colleague.member.id,
        "COL-2026-09-1",
        "Colleague trip"
      )

    conn = log_in_user(conn, employee)

    # Admin and owner sections patch away to the account section before any of
    # their content renders, so the employee only ever lands on /konto.
    for section <- ~w(firma ksef konta-bankowe role abonament) do
      path = "/ustawienia/#{section}"

      assert {:error, {:live_redirect, %{to: to}}} = live(conn, path),
             "#{path} did not send the employee away"

      assert to == ~p"/ustawienia/konto"
    end

    assert {:error, {:live_redirect, %{to: to}}} = live(conn, ~p"/ustawienia/integracje/stripe")
    assert to == ~p"/ustawienia/integracje"

    assert {:ok, view, _html} = live(conn, "/delegacje/OWN-2026-09-1")
    assert has_element?(view, "#delegation-settlement-title", "Rozliczenie delegacji")

    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, "/delegacje/#{colleague_delegation.reference}")

    assert to == ~p"/ustawienia/profil"
  end

  defp seed_open_delegation!(organization_id, member_id, reference, title) do
    Ash.Seed.seed!(Delegation, %{
      organization_id: organization_id,
      member_id: member_id,
      title: title,
      billing_month: ~D[2026-09-01],
      destination: "Own City",
      transport_types: [:railway],
      purpose: "Own purpose",
      expected_cost: Money.new(:PLN, 100),
      advance_amount: Money.new(:PLN, 0),
      start_date: ~D[2026-09-10],
      end_date: ~D[2026-09-11],
      status: :in_progress,
      reference: reference
    })
  end

  defp revoke_admin_access(admin, :demoted), do: Ash.Seed.update!(admin.member, %{role: :employee})

  defp revoke_admin_access(admin, :archived), do: Ash.Seed.update!(admin.member, %{archived_at: Date.utc_today()})

  # Real records of one foreign organization, with names no own page shows.
  defp foreign_records do
    foreign_admin = admin_fixture(%{name: "Foreign Owner"})
    organization_id = foreign_admin.member.organization_id

    employee =
      user_in_org_fixture(organization_id, %{name: "Foreign Employee", role: :employee})

    counterparty =
      Ash.Seed.seed!(Counterparty, %{
        organization_id: organization_id,
        type: :company,
        country: "PL",
        tax_id: "1111111111",
        normalized_tax_id: "1111111111",
        full_name: "Foreign Counterparty Sp. z o.o."
      })

    project =
      project_fixture(%{organization_id: organization_id, name: "Foreign Project"})

    grant_delegations_plan(organization_id)
    employee = Core.load_member(employee, organization_id)

    delegation =
      Delegations.create_delegation!(
        %{
          title: "Foreign trip",
          billing_month: ~D[2026-09-01],
          destination: "Foreign City",
          transport_types: [:railway],
          purpose: "Foreign purpose",
          expected_cost: Money.new(:PLN, 100),
          start_date: ~D[2026-09-10],
          end_date: ~D[2026-09-11]
        },
        scope: %Scope{actor: employee, tenant: organization_id}
      )

    %{
      employee: employee,
      counterparty: counterparty,
      project: project,
      delegation: delegation,
      markers: ["Foreign Employee", "Foreign Counterparty", "Foreign Project", "Foreign Owner"]
    }
  end

  # Records of the employee's own organization, so a refused route below is
  # refused for the role and not for a missing record.
  defp own_records(admin, employee) do
    organization_id = admin.member.organization_id

    counterparty =
      Ash.Seed.seed!(Counterparty, %{
        organization_id: organization_id,
        type: :company,
        country: "PL",
        tax_id: "2222222222",
        normalized_tax_id: "2222222222",
        full_name: "Own Counterparty Sp. z o.o."
      })

    project = project_fixture(%{organization_id: organization_id, name: "Own Project"})

    grant_delegations_plan(organization_id)
    employee = Core.load_member(employee, organization_id)

    delegation =
      Delegations.create_delegation!(
        %{
          title: "Own trip",
          billing_month: ~D[2026-09-01],
          destination: "Own City",
          transport_types: [:railway],
          purpose: "Own purpose",
          expected_cost: Money.new(:PLN, 100),
          start_date: ~D[2026-09-10],
          end_date: ~D[2026-09-11]
        },
        scope: %Scope{actor: employee, tenant: organization_id}
      )

    cost_invoice =
      Ash.Seed.seed!(CostInvoice, %{
        seller: "Own Supplier Sp. z o.o.",
        seller_display_name: "Own Supplier Sp. z o.o.",
        invoice_identifier: "CI-OWN-1",
        description: "Own cost invoice",
        sale_date: ~D[2026-09-10],
        issue_date: ~D[2026-09-10],
        due_date: ~D[2026-09-24],
        amount: Money.new!("PLN", Decimal.new("-100.00")),
        organization_id: organization_id
      })

    sales_invoice =
      seed_sales_invoice!(
        %{
          invoice_number: nil,
          buyer_full_name: "Own Buyer",
          buyer_display_name: "Own Buyer",
          seller_display_name: "Acme Sp. z o.o.",
          sale_date: ~D[2026-09-10],
          issue_date: ~D[2026-09-10],
          due_date: ~D[2026-09-24],
          payment_method: :transfer,
          currency: "PLN",
          buyer_type: :company,
          sales_invoice_items: [
            %{
              name: "Own service",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(100),
              vat_rate: "23"
            }
          ]
        },
        scope: %Scope{actor: admin, tenant: organization_id}
      )

    pro_forma =
      Ash.Seed.seed!(ProFormaInvoice, %{
        number: "PF/OWN/1",
        invoice_type: :poland,
        issue_date: ~D[2026-09-10],
        due_date: ~D[2026-09-24],
        currency: "PLN",
        amount: Money.new!("PLN", Decimal.new(123)),
        buyer_type: :company,
        buyer_full_name: "Own Buyer",
        items: [
          %{
            index: 1,
            name: "Own service",
            quantity: Decimal.new(1),
            unit: "szt.",
            unit_price: Decimal.new(100),
            vat_rate: "23"
          }
        ],
        organization_id: organization_id
      })

    planned_invoice = %{
      invoice_type: :poland,
      issue_date: ~D[2026-09-10],
      payment_days: 14,
      currency: "PLN",
      amount: Money.new!("PLN", Decimal.new(123)),
      buyer_type: :company,
      buyer_full_name: "Own Buyer",
      items: [
        %{
          index: 1,
          name: "Own service",
          quantity: Decimal.new(1),
          unit: "szt.",
          unit_price: Decimal.new(100),
          vat_rate: "23"
        }
      ],
      organization_id: organization_id
    }

    expected_invoice = Ash.Seed.seed!(ExpectedInvoice, planned_invoice)

    recurring_invoice =
      Ash.Seed.seed!(
        RecurringInvoice,
        Map.merge(planned_invoice, %{rhythm: :monthly, issue_day: 10})
      )

    transaction =
      Ash.Seed.seed!(Transaction, %{
        transaction_id: "TX-OWN-1",
        internal_transaction_id: "INT-TX-OWN-1",
        creditor_name: "Own Supplier Sp. z o.o.",
        creditor_account: "PL02114020040000300201355387",
        debtor_name: "Acme Sp. z o.o.",
        debtor_account: "PL61109010140000071219812874",
        amount: Money.new!("PLN", Decimal.new("-100.00")),
        booking_date: ~D[2026-09-10],
        value_date: ~D[2026-09-10],
        remittance_information_unstructured: "Own payment",
        bank_account_id: bank_account_fixture!(admin).id,
        organization_id: organization_id
      })

    %{
      employee: employee,
      counterparty: counterparty,
      project: project,
      delegation: delegation,
      cost_invoice: cost_invoice,
      sales_invoice: sales_invoice,
      pro_forma: pro_forma,
      expected_invoice: expected_invoice,
      recurring_invoice: recurring_invoice,
      transaction: transaction,
      markers: []
    }
  end

  defp grant_delegations_plan(organization_id) do
    organization = Core.get_organization!(organization_id, authorize?: false)
    Ash.Seed.update!(organization, %{billing_plan: :firma})
  end

  # Puts the id of the record each path segment names in place of its param.
  defp substitute(path, records) do
    path
    |> String.split("/")
    |> Enum.map_join("/", fn
      ":reference" ->
        records.delegation.reference

      ":section" ->
        "konto"

      ":integration" ->
        "api"

      ":institution" ->
        "MBANK_RETAIL_BREXPLPW"

      ":" <> _param ->
        param_id(path, records)

      segment ->
        segment
    end)
  end

  defp param_id(path, records) do
    # Read one at a time: a test seeds only the records its pages need.
    record_by_segment = %{
      "kontrahenci" => & &1.counterparty,
      "projekty" => & &1.project,
      "pracownicy" => & &1.employee.member,
      "kosztowe" => & &1.cost_invoice,
      "sprzedazowe" => & &1.sales_invoice,
      "pro-forma" => & &1.pro_forma,
      "prognozy-faktur" => & &1.expected_invoice,
      "faktury-cykliczne" => & &1.recurring_invoice,
      "transakcje" => & &1.transaction
    }

    case Enum.find(record_by_segment, fn {segment, _record} ->
           String.contains?(path, "/#{segment}/")
         end) do
      {_segment, record} -> record.(records).id
      nil -> raise("param_id/2 has no record mapped for #{path}; seed one in own_records/2")
    end
  end

  # A route refuses when it redirects away, or when the record it was given
  # does not exist for the actor and the view answers with a not-found error
  # instead of rendering. It must never mount.
  defp refused?(conn, path) do
    case live(conn, path) do
      {:ok, _view, _html} -> false
      {:error, _refused} -> true
    end
  rescue
    _error in [Forbidden, Invalid, NotFound, Ecto.NoResultsError] -> true
  end

  defp no_foreign_data?(conn, path, foreign) do
    case live(conn, path) do
      {:ok, _view, html} ->
        Enum.all?(foreign.markers, fn marker -> not String.contains?(html, marker) end)

      {:error, _refused} ->
        true
    end
  rescue
    _error in [Forbidden, Invalid, NotFound, Ecto.NoResultsError] -> true
  end
end
