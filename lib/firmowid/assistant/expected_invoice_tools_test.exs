defmodule Firmowid.Assistant.ExpectedInvoiceToolsTest do
  @moduledoc "The expected invoice tools of the assistant, and what an expected invoice becomes."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers,
    only: [valid_counterparty_fixture!: 1]

  alias Firmowid.AiTools
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Assistant.Utilities.Changes

  @writes ~w(create_expected_invoice update_expected_invoice skip_expected_invoice delete_expected_invoice
             create_invoice_draft_from_expected_invoice)a

  setup do
    admin = admin_fixture(%{plan: :mini})
    scope = Scope.new!(admin, admin.member.organization_id)

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    %{scope: scope}
  end

  test "an expected invoice is no sale until it becomes one invoice", %{scope: scope} do
    today = LocalDate.today()
    planned = Date.add(today, 30)

    assert {:ok, %{"id" => id}} = create(scope, %{})
    expected = Invoicing.get_expected_invoice!(id, scope: scope)
    assert Money.equal?(expected.amount, Money.new(:PLN, "1230.00"))
    assert expected.issue_date == planned
    assert Invoicing.list_sales_invoices!(%{}, scope: scope, page: false) == []

    draft = %{"input" => %{"expected_invoice_id" => id}}

    assert {:ok, %{"id" => invoice_id}} =
             run(scope, :create_invoice_draft_from_expected_invoice, draft)

    invoice = Invoicing.get_sales_invoice!(invoice_id, scope: scope, load: [:amount])
    assert invoice.invoice_number == nil
    # Issued ahead of the planned day, it is sold today, and the term counts from today.
    assert invoice.sale_date == today
    assert invoice.due_date == Date.add(today, 14)
    assert invoice.internal_note == "Agreed by phone"
    assert Money.equal?(invoice.amount, Money.new(:PLN, "1230.00"))
    assert [] = Invoicing.list_expected_invoices!(%{open: true}, scope: scope)

    # A second invoice is refused and leaves no draft behind; deleting the draft allows another.
    assert {:error, reason} = run(scope, :create_invoice_draft_from_expected_invoice, draft)
    assert inspect(reason) =~ "already created"
    assert [_one] = Invoicing.list_sales_invoices!(%{}, scope: scope, page: false)

    assert {:ok, _deleted} = run(scope, :delete_sales_invoice_draft, %{"id" => invoice_id})
    assert [%{id: ^id}] = Invoicing.list_expected_invoices!(%{open: true}, scope: scope)
  end

  test "an invoice issued late keeps the planned sale date and gets the whole payment term", %{
    scope: scope
  } do
    today = LocalDate.today()
    {:ok, %{"id" => id}} = create(scope, %{})

    id
    |> Invoicing.get_expected_invoice!(scope: scope)
    |> Ash.Seed.update!(%{issue_date: Date.add(today, -5)})

    assert {:ok, invoice} =
             Invoicing.create_invoice_draft_from_expected_invoice(%{expected_invoice_id: id},
               scope: scope
             )

    assert invoice.sale_date == Date.add(today, -5)
    assert invoice.due_date == Date.add(today, 14)
  end

  test "a change touches only its fields, and wrong data is refused", %{scope: scope} do
    {:ok, %{"id" => id}} = create(scope, %{})
    {:ok, %{"id" => other_id}} = create(scope, %{})
    later = LocalDate.today() |> Date.add(45) |> Date.to_iso8601()

    change = %{
      "id" => id,
      "input" => %{"expected_invoice" => %{"issue_date" => later, "currency" => nil}}
    }

    assert {:ok, [{:expected_invoice, ^id}], changes} =
             Changes.preview(%{name: "update_expected_invoice", arguments: change}, scope)

    assert length(changes) == 2, "only the planned day and the due date after it change"

    assert {:ok, _changed} = run(scope, :update_expected_invoice, change)
    changed = Invoicing.get_expected_invoice!(id, scope: scope)
    other = Invoicing.get_expected_invoice!(other_id, scope: scope)
    assert Date.to_iso8601(changed.issue_date) == later

    assert Map.take(changed, [:items, :amount, :internal_note]) ==
             Map.take(other, [:items, :amount, :internal_note])

    assert other.issue_date == Date.add(LocalDate.today(), 30)

    yesterday = LocalDate.today() |> Date.add(-1) |> Date.to_iso8601()
    assert {:error, _past} = create(scope, %{"issue_date" => yesterday})
    assert {:error, _incomplete} = create(scope, %{"buyer_address" => nil})
    assert {:error, _no_term} = create(scope, %{"payment_days" => nil})
  end

  test "two changes made from the same version keep both, with the amount of the result", %{
    scope: scope
  } do
    {:ok, %{"id" => id}} = create(scope, %{})
    stale = Invoicing.get_expected_invoice!(id, scope: scope)
    [line] = data(%{})["sales_invoice_items"]

    Invoicing.update_expected_invoice!(
      stale,
      %{sales_invoice_items: [%{line | "unit_price" => "200"}]},
      scope: scope
    )

    changed =
      Invoicing.update_expected_invoice!(
        stale,
        %{settlement_entries: [%{kind: :deduction, amount: "100", reason: "Deposit"}]},
        scope: scope
      )

    assert Money.equal?(changed.amount, Money.new(:PLN, "2360.00"))

    # Removing the deduction shows on the approval card.
    arguments = %{"id" => id, "input" => %{"expected_invoice" => %{"settlement_entries" => []}}}
    call = %{name: "update_expected_invoice", arguments: arguments}
    assert {:ok, _references, changes} = Changes.preview(call, scope)
    assert Enum.any?(changes, &(&1.from =~ "Deposit" and is_nil(&1.to)))
  end

  test "another buyer takes nothing of the previous one, and a corrected name keeps the rest", %{
    scope: scope
  } do
    counterparty = valid_counterparty_fixture!(scope.actor)

    {:ok, %{"id" => id}} =
      create(scope, %{"counterparty_id" => counterparty.id, "buyer_email" => "acme@example.com"})

    assert {:ok, _changed} =
             update_forecast(scope, id, %{"buyer_full_name" => "Acme spółka z o.o."})

    renamed = Invoicing.get_expected_invoice!(id, scope: scope)
    assert {renamed.counterparty_id, renamed.buyer_email} == {counterparty.id, "acme@example.com"}

    other = %{"buyer_full_name" => "Beta Sp. z o.o.", "buyer_id" => "1234563218"}
    assert {:error, _no_address} = update_forecast(scope, id, other)

    assert {:ok, _changed} =
             update_forecast(scope, id, Map.put(other, "buyer_address", "ul. Leśna 2, Kraków"))

    changed = Invoicing.get_expected_invoice!(id, scope: scope)
    assert {changed.counterparty_id, changed.buyer_email} == {nil, nil}
  end

  test "another person does not take the previous one's PESEL", %{scope: scope} do
    person = %{
      "buyer_type" => "individual",
      "buyer_id" => nil,
      "buyer_full_name" => nil,
      "buyer_given_name" => "Anna",
      "buyer_surname" => "Nowak",
      "buyer_pesel" => "44051401359"
    }

    {:ok, %{"id" => id}} = create(scope, person)

    other = %{
      "buyer_given_name" => "Jan",
      "buyer_surname" => "Kowalski",
      "buyer_address" => "ul. Leśna 2, Kraków"
    }

    assert {:ok, _changed} = update_forecast(scope, id, other)

    assert %{buyer_surname: "Kowalski", buyer_pesel: nil} =
             Invoicing.get_expected_invoice!(id, scope: scope)
  end

  test "a buyer is another one by what identifies them, not by how it is written", %{scope: scope} do
    {:ok, %{"id" => id}} = create(scope, %{"buyer_email" => "acme@example.com"})
    acme = Invoicing.get_expected_invoice!(id, scope: scope)

    same = %{"buyer_id" => "PL " <> acme.buyer_id, "buyer_address" => "ul. Nowa 3, Kraków"}
    assert {:ok, _changed} = update_forecast(scope, id, same)
    assert Invoicing.get_expected_invoice!(id, scope: scope).buyer_email == "acme@example.com"

    foreigner = %{
      "invoice_type" => "foreign",
      "buyer_type" => "individual",
      "buyer_id" => nil,
      "buyer_full_name" => nil,
      "buyer_given_name" => "Anna",
      "buyer_surname" => "Schmidt",
      "buyer_country" => "DE"
    }

    {:ok, %{"id" => id}} = create(scope, foreigner)

    other = %{
      "buyer_given_name" => "Eva",
      "buyer_surname" => "Braun",
      "buyer_address" => "Hauptstr. 1, Berlin"
    }

    assert {:error, reason} = update_forecast(scope, id, other)
    assert inspect(reason) =~ "Country is required"
    assert {:ok, _changed} = update_forecast(scope, id, Map.put(other, "buyer_country", "DE"))
  end

  test "the free plan adds no new ones and keeps those it has usable", %{scope: scope} do
    {:ok, %{"id" => id}} = create(scope, %{})

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{billing_plan: :free})

    free = Scope.new!(Core.load_member(scope.actor, scope.tenant), scope.tenant)

    assert exposed(free, [:create_expected_invoice]) == []

    assert {:error, %Ash.Error.Forbidden{}} =
             Invoicing.create_expected_invoice(data(%{}), scope: free)

    assert {:ok, _changed} = update_forecast(free, id, %{"payment_days" => 7})

    draft = %{"input" => %{"expected_invoice_id" => id}}
    assert {:ok, _invoice} = run(free, :create_invoice_draft_from_expected_invoice, draft)
  end

  test "a skipped one gives no invoice until it is restored", %{scope: scope} do
    {:ok, %{"id" => id}} = create(scope, %{})
    assert {:ok, _skipped} = run(scope, :skip_expected_invoice, %{"id" => id})
    draft = %{"input" => %{"expected_invoice_id" => id}}

    assert {:error, reason} = run(scope, :create_invoice_draft_from_expected_invoice, draft)
    assert inspect(reason) =~ "was skipped"
    assert Invoicing.list_sales_invoices!(%{}, scope: scope, page: false) == []

    id
    |> Invoicing.get_expected_invoice!(scope: scope)
    |> Invoicing.unskip_expected_invoice!(scope: scope)

    assert {:ok, _draft} = run(scope, :create_invoice_draft_from_expected_invoice, draft)
  end

  test "only who may issue invoices writes them, and another company sees none", %{scope: scope} do
    {:ok, %{"id" => id}} = create(scope, %{})

    for {role, tools} <- [
          employee: [],
          invoicing: [:list_expected_invoices],
          sales_invoicing: [:list_expected_invoices | @writes],
          accountant: [:list_expected_invoices | @writes]
        ] do
      member = scope.tenant |> user_in_org_fixture(%{role: role}) |> Scope.new!(scope.tenant)
      names = member |> exposed(AiTools.assistant()) |> Enum.map(& &1.name)

      assert Enum.filter([:list_expected_invoices | @writes], &(&1 in names)) == tools,
             "#{role} sees other tools"
    end

    reader = scope.tenant |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(scope.tenant)
    readable = Invoicing.get_expected_invoice!(id, scope: reader)
    assert {:error, _forbidden} = Invoicing.skip_expected_invoice(readable, scope: reader)

    assert {:error, _forbidden} =
             Invoicing.create_invoice_draft_from_expected_invoice(%{expected_invoice_id: id},
               scope: reader
             )

    stranger = admin_fixture()
    other = Scope.new!(stranger, stranger.member.organization_id)
    assert {:ok, %{"results" => []}} = run(other, :list_expected_invoices, %{})

    assert {:error, _missing} =
             run(other, :create_invoice_draft_from_expected_invoice, %{
               "input" => %{"expected_invoice_id" => id}
             })

    # Written only in the app, where the person approves each change.
    assert Enum.filter(@writes, &(&1 in (AiTools.mcp() ++ AiTools.api()))) == []
  end

  defp create(scope, changes) do
    arguments = %{"input" => %{"expected_invoice" => data(changes)}}
    run(scope, :create_expected_invoice, arguments)
  end

  defp update_forecast(scope, id, changes),
    do: run(scope, :update_expected_invoice, %{"id" => id, "input" => %{"expected_invoice" => changes}})

  defp run(scope, name, arguments) do
    [tool] = exposed(scope, [name])

    with {:ok, result, _raw} <-
           AshAi.Tools.execute(tool, arguments, %{
             actor: scope.actor,
             tenant: scope.tenant,
             context: %{}
           }),
         do: {:ok, Jason.decode!(result)}
  end

  defp exposed(scope, names),
    do: AshAi.exposed_tools(otp_app: :firmowid, tools: names, actor: scope.actor, tenant: scope.tenant)

  defp data(changes) do
    Map.merge(
      %{
        "issue_date" => LocalDate.today() |> Date.add(30) |> Date.to_iso8601(),
        "payment_days" => 14,
        "buyer_type" => "company",
        "buyer_full_name" => "Acme Sp. z o.o.",
        "buyer_id" => "5261040828",
        "buyer_address" => "ul. Polna 1, 00-001 Warszawa",
        "seller_account_number" => "61109010140000071219812874",
        "internal_note" => "Agreed by phone",
        "sales_invoice_items" => [
          %{
            "name" => "Stage 1",
            "quantity" => "10",
            "unit" => "godz.",
            "unit_price" => "100",
            "vat_rate" => "23"
          }
        ]
      },
      changes
    )
  end
end
