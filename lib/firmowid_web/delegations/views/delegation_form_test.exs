defmodule FirmowidWeb.Delegations.Views.DelegationFormTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Blobs.Blob
  alias Firmowid.Delegations
  alias Firmowid.Payroll
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  test "renders and validates a delegation", %{conn: conn} do
    employee = user_fixture(%{plan: :firma})
    create_employment_contract(employee)
    {:ok, view, html} = conn |> log_in_user(employee) |> live(~p"/delegacje/dodaj")

    assert html =~ "Planowanie delegacji"
    assert html =~ "Gdy zostanie zaakceptowany otrzymasz maila z potwierdzeniem."
    assert html =~ "Software Developer"
    assert html =~ to_string(employee.email)
    assert html =~ "px-0 pb-12 sm:px-32"
    assert html =~ "grid-cols-1 gap-y-2 sm:grid-cols-[auto_1fr]"
    assert html =~ "flex flex-wrap items-start gap-2"
    assert html =~ ">od</span>"
    assert html =~ ">do</span>"

    invalid_html =
      render_change(view, "validate", %{
        "delegation" =>
          delegation_params(%{
            "end_date" => delegation_start_date() |> Date.add(-1) |> Date.to_iso8601()
          })
      })

    assert invalid_html =~ "nie może być wcześniejsza niż data wyjazdu"
  end

  for transport_type <- ["railway", "airplane", "bus", "public_transport", "other"] do
    test "submits a delegation with #{transport_type}", %{conn: conn} do
      employee = user_fixture(%{plan: :firma})
      scope = %Scope{actor: employee, tenant: employee.member.organization_id}
      {:ok, view, _html} = conn |> log_in_user(employee) |> live(~p"/delegacje/dodaj")

      view
      |> form("#delegation-form",
        delegation: delegation_params(%{"transport_types" => [unquote(transport_type)]})
      )
      |> render_submit()

      assert_redirect(view, ~p"/ustawienia/profil")

      [delegation] = Delegations.list_delegations_for_member!(employee.member.id, scope: scope)
      assert delegation.transport_types == [String.to_existing_atom(unquote(transport_type))]
      assert delegation.purpose == "Spotkanie z klientem"
      assert delegation.destination == "Kraków"
      assert delegation.expected_cost == Money.new(:PLN, "123.45")
      assert delegation.start_date == delegation_start_date()
      assert delegation.end_date == Date.add(delegation_start_date(), 1)
    end
  end

  test "edits the existing pending order and preserves unedited data", %{conn: conn} do
    employee = user_fixture(%{plan: :firma})
    scope = %Scope{actor: employee, tenant: employee.member.organization_id}

    delegation =
      Delegations.create_delegation!(
        %{
          title: "Original purpose",
          purpose: "Original purpose",
          billing_month: current_billing_month(),
          command_date: Date.add(Date.utc_today(), -2),
          destination: "Kraków",
          destination_country: "PL",
          transport_types: [:railway, :bus],
          expected_cost: Money.new(:PLN, "123.45"),
          start_date: delegation_start_date(),
          end_date: Date.add(delegation_start_date(), 1)
        },
        scope: scope
      )

    {:ok, view, _html} =
      conn |> log_in_user(employee) |> live(~p"/delegacje/#{delegation.reference}/edycja")

    assert has_element?(view, "#delegation_amount[value='123.45']")
    assert has_element?(view, "#delegation_command_date[value='#{delegation.command_date}']")
    assert has_element?(view, "#delegation_transport_types_1 option[value='bus'][selected]")

    view
    |> form("#delegation-form",
      delegation: %{
        purpose: "Updated purpose",
        command_date: Date.to_iso8601(Date.add(Date.utc_today(), -1))
      }
    )
    |> render_submit()

    assert_redirect(view, ~p"/ustawienia/profil")
    [stored] = Delegations.list_delegations_for_member!(employee.member.id, scope: scope)
    assert stored.id == delegation.id
    assert stored.reference == delegation.reference
    assert stored.inserted_at == delegation.inserted_at
    assert stored.member_id == delegation.member_id
    assert stored.organization_id == delegation.organization_id
    assert stored.purpose == "Updated purpose"
    assert stored.title == stored.purpose
    assert stored.command_date == Date.add(Date.utc_today(), -1)
    assert stored.expected_cost == delegation.expected_cost
    assert stored.transport_types == delegation.transport_types
    assert stored.destination_country == delegation.destination_country
    assert stored.billing_month == delegation.billing_month
  end

  test "an admin edits a pending delegation from the employee page", %{conn: conn} do
    employee = user_fixture(%{plan: :firma})
    admin = admin_fixture(%{organization_id: employee.member.organization_id})
    create_employment_contract(employee)
    scope = %Scope{actor: employee, tenant: employee.member.organization_id}

    delegation =
      Delegations.create_delegation!(
        %{
          title: "Original purpose",
          purpose: "Original purpose",
          billing_month: current_billing_month(),
          command_date: Date.add(Date.utc_today(), -2),
          destination: "Kraków",
          destination_country: "PL",
          transport_types: [:railway],
          expected_cost: Money.new(:PLN, "123.45"),
          start_date: delegation_start_date(),
          end_date: Date.add(delegation_start_date(), 1)
        },
        scope: scope
      )

    back_link =
      "a[href='/zarzadzanie/pracownicy/#{employee.member.id}/delegacje/#{delegation.reference}']"

    {:ok, view, html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/zarzadzanie/pracownicy/#{employee.member.id}/delegacje/#{delegation.reference}/edycja")

    assert html =~ "Edytuj polecenie wyjazdu"
    assert has_element?(view, back_link)
  end

  test "a plan without delegations shows the notice instead of the form", %{conn: conn} do
    owner = user_fixture()
    {:ok, view, _html} = conn |> log_in_user(owner) |> live(~p"/delegacje/dodaj")

    refute has_element?(view, "#delegation-form")
    assert has_element?(view, ~s(main a[href="/ustawienia/abonament"]))
  end

  test "keeps the form live when the billing month is malformed", %{conn: conn} do
    employee = user_fixture(%{plan: :firma})
    {:ok, view, _html} = conn |> log_in_user(employee) |> live(~p"/delegacje/dodaj")

    assert render_hook(view, "change-month", %{"month" => "not-a-date"}) =~
             "Wybierz poprawny miesiąc rozliczeniowy."

    assert render(view) =~ "Planowanie delegacji"
  end

  test "renders without an employment contract", %{conn: conn} do
    employee = user_fixture(%{plan: :firma})
    {:ok, _view, html} = conn |> log_in_user(employee) |> live(~p"/delegacje/dodaj")

    assert html =~ "Stanowisko"
    assert html =~ "—"
  end

  test "adds and removes transport type selects", %{conn: conn} do
    employee = user_fixture(%{plan: :firma})
    {:ok, view, html} = conn |> log_in_user(employee) |> live(~p"/delegacje/dodaj")

    assert html =~ "Miejsce podróży"
    assert html =~ "Środek lokomocji"
    assert html =~ "Wybierz z listy"
    assert html =~ ~r/<option[^>]*value=""[^>]*disabled[^>]*hidden[^>]*>\s*Wybierz z listy/
    assert html =~ "Autobus (z wyłączeniem komunikacji miejskiej)"
    assert html =~ "Komunikacja miejska"
    assert html =~ "+ Dodaj kolejny"

    html = render_click(view, "add_transport_type")
    assert html =~ "delegation_transport_types_1"
    assert html =~ "Usuń środek lokomocji"

    refute render_click(view, "remove_transport_type", %{"index" => "0"}) =~
             "delegation_transport_types_1"
  end

  defp delegation_params(overrides) do
    billing_month = current_billing_month()

    Map.merge(
      %{
        "billing_month" => Date.to_iso8601(billing_month),
        "destination" => "Kraków",
        "transport_types" => ["railway", "bus"],
        "purpose" => "Spotkanie z klientem",
        "expected_cost" => "123.45",
        "start_date" => Date.to_iso8601(delegation_start_date()),
        "end_date" => delegation_start_date() |> Date.add(1) |> Date.to_iso8601()
      },
      overrides
    )
  end

  defp current_billing_month do
    Date.beginning_of_month(Date.utc_today())
  end

  defp delegation_start_date, do: Date.add(Date.utc_today(), 9)

  defp create_employment_contract(employee) do
    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "/test/contracts/#{System.unique_integer([:positive])}.pdf",
        blob_checksum: "contract-#{System.unique_integer([:positive])}",
        original_filename: "contract.pdf",
        organization_id: employee.member.organization_id
      })

    Payroll.create_employment_contract!(
      %{
        starts_at: ~D[2026-01-01],
        salary: Money.new(:PLN, "10000"),
        member_id: employee.member.id,
        blob_id: blob.id,
        position: "Software Developer"
      },
      scope: %Scope{
        actor: %SystemActor{
          org_id: employee.member.organization_id,
          role: :document_blob_processor
        },
        tenant: employee.member.organization_id
      }
    )
  end
end
