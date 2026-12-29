defmodule Firmowid.Analysis.TagDefinitionPoliciesTest do
  @moduledoc "Checks that only the organization's own members and named system actors read its tag definitions."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Ash.Error.Invalid
  alias Ash.Error.Query.NotFound
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Core
  alias Firmowid.Core.ServiceAccount
  alias Firmowid.SystemActor

  test "who reads the organization's tag definitions" do
    employee = user_fixture()
    organization_id = employee.member.organization_id

    service_account =
      Ash.Seed.seed!(ServiceAccount, %{organization_id: organization_id, role: :employee})

    tag = Ash.Seed.seed!(TagDefinition, %{name: "Sklep"}, tenant: organization_id)

    list = &TagDefinition.list_tag_definitions(actor: &1, tenant: organization_id)
    get = &TagDefinition.get_tag_definition(tag.id, actor: &1, tenant: organization_id)
    system_actor = &%SystemActor{org_id: organization_id, role: &1}

    for actor <- [
          employee,
          service_account,
          system_actor.(:analysis_classifier),
          system_actor.(:organization_cleanup)
        ] do
      assert {:ok, [%{name: "Sklep"}]} = list.(actor)
      assert {:ok, %{name: "Sklep"}} = get.(actor)
    end

    # Keeps a project's tag in step with the project, so it reads one tag and lists none.
    assert {:ok, %{name: "Sklep"}} = get.(system_actor.(:project_tag_manager))

    # A denied read is an empty result, as for any filtered read action.
    for actor <- [nil, %{}, admin_fixture(), user_without_company(), system_actor.(:anonymous)] do
      assert list.(actor) == {:ok, []}
      assert {:error, %Invalid{errors: [%NotFound{}]}} = get.(actor)
    end
  end

  defp user_without_company, do: Core.load_member(user_without_company_fixture())
end
