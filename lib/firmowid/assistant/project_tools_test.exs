defmodule Firmowid.Assistant.ProjectToolsTest do
  @moduledoc """
  The assistant's writes on projects: which roles get them, what each saves and what it leaves alone.
  """
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures

  alias Firmowid.AiTools
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Invoicing
  alias Firmowid.Scope
  alias Firmowid.Timetracker.Project

  @writes ~w(create_project edit_project add_project_members remove_project_members archive_project unarchive_project)a

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    %{scope: Scope.new!(owner, owner.member.organization_id)}
  end

  test "only an administrator gets the writes, and each asks for approval", %{scope: scope} do
    tools = ToolPolicy.tools(scope)
    for name <- @writes, do: assert(ToolPolicy.approve(%{name: to_string(name)}, tools) == :ask)

    forbidden =
      for role <- [:employee, :sales_invoicing, :invoicing, :accountant],
          member = user_in_org_fixture(scope.tenant, %{role: role}),
          tool <- member |> Scope.new!(scope.tenant) |> ToolPolicy.tools(),
          tool.name in @writes,
          do: {role, tool.name}

    assert forbidden == []
    refute Enum.any?(AiTools.mcp() ++ AiTools.api() ++ AiTools.script(), &(&1 in @writes))
  end

  test "a write that lacks its arguments goes back to the model instead of a card", %{
    scope: scope
  } do
    tools = ToolPolicy.tools(scope)

    arguments = %{
      "id" => Ash.UUID.generate(),
      "changes" => [%{"field" => "name", "value" => "Sklep"}]
    }

    assert {:deny, reason} =
             ToolPolicy.approve(%{name: "edit_project", arguments: arguments}, tools)

    assert reason =~ "input"

    nested = %{
      name: "edit_project",
      arguments: %{"id" => arguments["id"], "input" => Map.take(arguments, ["changes"])}
    }

    assert ToolPolicy.approve(nested, tools) == :ask
  end

  test "a project is added with its client and people, and an edit keeps what it does not list",
       %{
         scope: scope
       } do
    client =
      Invoicing.create_counterparty!(%{country: "DE", full_name: "Acme GmbH"}, scope: scope)

    [first, second] =
      for _person <- 1..2, do: user_in_org_fixture(scope.tenant, %{role: :employee}).member

    assert {:ok, _result} =
             run(scope, :create_project, %{
               "input" => %{
                 "name" => "Sklep",
                 "counterparty_id" => client.id,
                 "member_ids" => [first.id]
               }
             })

    assert [%{id: id}] = Project.list!(%{}, scope: scope)

    assert {:ok, _result} = edit(scope, id, name: "Nowy sklep")
    project = Project.get!(id, scope: scope)
    assert project.name == "Nowy sklep"
    assert project.counterparty_id == client.id
    assert member_ids(project) == [first.id]

    assert TagDefinition.get_tag_definition!(project.tag_definition_id, scope: scope).name ==
             "Nowy sklep"

    for _repeated <- 1..2,
        do: assert({:ok, _result} = members(scope, :add_project_members, id, [second.id]))

    assert member_ids(Project.get!(id, scope: scope)) == Enum.sort([first.id, second.id])

    for _repeated <- 1..2,
        do: assert({:ok, _result} = members(scope, :remove_project_members, id, [first.id]))

    assert member_ids(Project.get!(id, scope: scope)) == [second.id]

    assert {:ok, _result} = edit(scope, id, counterparty_id: nil)
    assert %{counterparty_id: nil, name: "Nowy sklep"} = Project.get!(id, scope: scope)
  end

  test "archiving and restoring set the state, and never mark it as the plan's", %{
    scope: scope
  } do
    project = Project.create!(%{name: "Sklep"}, scope: scope)

    for _repeated <- 1..2,
        do: assert({:ok, _result} = run(scope, :archive_project, %{"id" => project.id}))

    assert %{archived_at: %Date{}, suspended_by_plan_at: nil} =
             Project.get!(project.id, scope: scope)

    for _repeated <- 1..2,
        do: assert({:ok, _result} = run(scope, :unarchive_project, %{"id" => project.id}))

    assert %{archived_at: nil} = Project.get!(project.id, scope: scope)
  end

  test "another organization's project and people are out of reach", %{scope: scope} do
    other = admin_fixture(%{plan: :przedsiebiorca})
    other_scope = Scope.new!(other, other.member.organization_id)
    foreign = Project.create!(%{name: "Sklep"}, scope: other_scope)
    own = Project.create!(%{name: "Sklep"}, scope: scope)

    assert {:error, _reason} = edit(scope, foreign.id, name: "Cudzy")
    assert {:error, _reason} = run(scope, :archive_project, %{"id" => foreign.id})
    assert {:error, _reason} = members(scope, :add_project_members, own.id, [other.member.id])

    assert %{name: "Sklep", archived_at: nil} = Project.get!(foreign.id, scope: other_scope)
    assert member_ids(Project.get!(own.id, scope: scope)) == []
  end

  # Runs the tool as the assistant does once its card is approved.
  defp run(scope, name, arguments) do
    tool = Enum.find(ToolPolicy.tools(scope), &(&1.name == name))

    with {:ok, result, _raw} <-
           AshAi.Tools.execute(tool, arguments, %{actor: scope.actor, tenant: scope.tenant}),
         do: {:ok, result}
  end

  defp edit(scope, id, changes) do
    changes = for {field, value} <- changes, do: %{"field" => to_string(field), "value" => value}
    run(scope, :edit_project, %{"id" => id, "input" => %{"changes" => changes}})
  end

  defp members(scope, name, id, member_ids), do: run(scope, name, %{"id" => id, "input" => %{"member_ids" => member_ids}})

  defp member_ids(project), do: project.members |> Enum.map(& &1.id) |> Enum.sort()
end
