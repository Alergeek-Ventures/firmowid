defmodule Firmowid.Assistant.AnalysisToolsTest do
  @moduledoc """
  The assistant's writes on the analysis: which roles get them, what each saves and what it leaves alone.
  """
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.AiTools
  alias Firmowid.Analysis
  alias Firmowid.Analysis.CounterpartyCategory
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Finances.Transaction
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Timetracker.Project

  @writes ~w(confirm_counterparty_categories forget_counterparty_categories create_analysis_tag rename_analysis_tag
             set_analysis_tag_overhead)a

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})
    %{owner: owner, scope: Scope.new!(accountant, organization_id)}
  end

  test "an accountant gets the writes and lower roles do not", %{scope: scope} do
    names = scope |> ToolPolicy.tools() |> Enum.map(& &1.name)
    assert @writes -- names == []

    for role <- [:employee, :sales_invoicing, :invoicing] do
      member = user_in_org_fixture(scope.tenant, %{role: role})
      names = member |> Scope.new!(scope.tenant) |> ToolPolicy.tools() |> Enum.map(& &1.name)
      assert Enum.filter(@writes, &(&1 in names)) == [], "#{role} sees a write it may not use"
    end

    assert @writes -- (AiTools.mcp() ++ AiTools.api() ++ AiTools.script()) == @writes
  end

  test "a confirmed category decides all of the counterparty's entries until it is withdrawn", %{
    owner: owner,
    scope: scope
  } do
    for name <- ["Acme Software Sp. z o.o.", "ACME SOFTWARE", "Biuro Nowak"],
        do: expense(owner, name)

    assert {:ok, _result} = confirm(scope, "Acme Software", "software")
    assert %{"acme software" => :software, "biuro nowak" => nil} = categories(scope)

    for _repeated <- 1..2,
        do: assert({:ok, _result} = confirm(scope, "Acme Software", "marketing"))

    assert %{"acme software" => :marketing} = categories(scope)
    assert [_rule] = CounterpartyCategory.list!(scope: scope)

    for _repeated <- 1..2, do: assert({:ok, _result} = forget(scope, "ACME SOFTWARE"))
    assert %{"acme software" => nil} = categories(scope)
    assert [] = CounterpartyCategory.list!(scope: scope)
  end

  test "a category of the other side, or a counterparty the analysis does not know, saves nothing",
       %{
         owner: owner,
         scope: scope
       } do
    expense(owner, "Acme Software")

    assert {:error, _reason} = confirm(scope, "Acme Software", "sales")
    assert {:error, _reason} = confirm(scope, "Nieznana Firma", "software")

    other = admin_fixture(%{plan: :przedsiebiorca})

    assert {:error, _reason} =
             confirm(Scope.new!(other, other.member.organization_id), "Acme Software", "software")

    assert [] = CounterpartyCategory.list!(scope: scope)
  end

  test "a category of the organization is added, renamed and made a company function; a project's keeps its name",
       %{
         owner: owner,
         scope: scope
       } do
    assert {:ok, _result} =
             run(scope, :create_analysis_tag, %{
               "input" => %{"name" => "Szkolenia", "overhead" => false}
             })

    assert [%{id: id, overhead: false}] = TagDefinition.list_tag_definitions!(scope: scope)

    assert {:ok, _result} =
             run(scope, :rename_analysis_tag, %{"id" => id, "input" => %{"name" => "Rozwój"}})

    for _repeated <- 1..2 do
      assert {:ok, _result} =
               run(scope, :set_analysis_tag_overhead, %{
                 "id" => id,
                 "input" => %{"overhead" => true}
               })
    end

    assert %{name: "Rozwój", overhead: true} = TagDefinition.get_tag_definition!(id, scope: scope)

    project = Project.create!(%{name: "Sklep"}, scope: Scope.new!(owner, scope.tenant))
    rename = %{"id" => project.tag_definition_id, "input" => %{"name" => "Inny"}}
    assert {:error, _reason} = run(scope, :rename_analysis_tag, rename)

    assert %{name: "Sklep"} =
             TagDefinition.get_tag_definition!(project.tag_definition_id, scope: scope)
  end

  defp confirm(scope, name, category) do
    item = %{"side" => "expenses", "counterparty_name" => name, "category" => category}
    run(scope, :confirm_counterparty_categories, %{"input" => %{"categories" => [item]}})
  end

  defp forget(scope, name) do
    item = %{"side" => "expenses", "counterparty_name" => name}
    run(scope, :forget_counterparty_categories, %{"input" => %{"counterparties" => [item]}})
  end

  # Runs the tool as the assistant does once its card is approved.
  defp run(scope, name, arguments) do
    tool = Enum.find(ToolPolicy.tools(scope), &(&1.name == name))

    with {:ok, result, _raw} <-
           AshAi.Tools.execute(tool, arguments, %{actor: scope.actor, tenant: scope.tenant}),
         do: {:ok, result}
  end

  defp categories(scope) do
    LocalDate.today().year
    |> Analysis.get_category_review(scope)
    |> Map.fetch!(:groups)
    |> Map.new(&{&1.key, &1.category})
  end

  defp expense(user, counterparty) do
    Ash.Seed.seed!(
      Transaction,
      %{
        bank_account_id: bank_account_fixture!(user).id,
        amount: Money.new!(:PLN, "-500.00"),
        booking_date: LocalDate.today(),
        value_date: LocalDate.today(),
        creditor_name: counterparty,
        skip_invoicing: true
      },
      tenant: user.member.organization_id
    )
  end
end
