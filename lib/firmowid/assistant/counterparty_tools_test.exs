defmodule Firmowid.Assistant.CounterpartyToolsTest do
  @moduledoc """
  The assistant's writes on counterparties and the third parties of their invoices: which roles get
  them, what each saves and what it refuses.
  """
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures

  alias Firmowid.AiTools
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Invoicing
  alias Firmowid.Scope

  @details ~w(create_counterparty edit_counterparty create_counterparty_third_party edit_counterparty_third_party
              delete_counterparty_third_party)a
  @archiving ~w(archive_counterparty unarchive_counterparty)a

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})

    %{scope: Scope.new!(accountant, organization_id)}
  end

  test "accounting gets every write, invoicing staff all but archiving, and the others none", %{
    scope: scope
  } do
    tools = ToolPolicy.tools(scope)

    for name <- @details ++ @archiving do
      assert ToolPolicy.approve(%{name: to_string(name)}, tools) == :ask
    end

    assert ToolPolicy.approve(%{name: "look_up_company"}, tools) == :ok
    assert available(scope, :sales_invoicing) == Enum.sort([:look_up_company | @details])

    for role <- [:employee, :invoicing], do: assert(available(scope, role) == [])

    assert MapSet.disjoint?(
             MapSet.new([:look_up_company | @details ++ @archiving]),
             MapSet.new(AiTools.mcp() ++ AiTools.api() ++ AiTools.script())
           )
  end

  test "the nulls a strict schema sends do not reach a new counterparty", %{scope: scope} do
    assert {:ok, _result} =
             run(scope, :create_counterparty, %{
               "input" => %{
                 "country" => "PL",
                 "type" => nil,
                 "full_name" => "Acme Sp. z o.o.",
                 "tax_id" => "123-456-32-18",
                 "krs" => nil,
                 "is_different_mail_address" => nil,
                 "unit_of_id" => nil
               }
             })

    assert [%{type: :company, full_name: "Acme Sp. z o.o.", normalized_tax_id: "1234563218"}] =
             Invoicing.list_counterparties!(%{}, scope: scope)
  end

  test "an edit changes and clears only the listed fields", %{scope: scope} do
    counterparty =
      counterparty(scope, %{
        email: "biuro@example.com",
        phone: "500600700",
        address: "ul. Prosta 1"
      })

    assert {:ok, _result} =
             edit(scope, :edit_counterparty, counterparty.id,
               email: "faktury@example.com",
               phone: nil
             )

    assert %{
             email: "faktury@example.com",
             phone: nil,
             address: "ul. Prosta 1",
             full_name: "Acme Sp. z o.o."
           } =
             Invoicing.get_counterparty!(counterparty.id, scope: scope)

    assert {:error, _reason} = edit(scope, :edit_counterparty, counterparty.id, full_name: nil)

    assert {:error, _reason} =
             edit(scope, :edit_counterparty, counterparty.id, organization_id: scope.tenant)

    assert Invoicing.get_counterparty!(counterparty.id, scope: scope).full_name ==
             "Acme Sp. z o.o."
  end

  test "archiving and restoring set the state", %{scope: scope} do
    %{id: id} = counterparty(scope)

    for _repeated <- 1..2,
        do: assert({:ok, _result} = run(scope, :archive_counterparty, %{"id" => id}))

    assert Invoicing.get_counterparty!(id, scope: scope).archived_at

    for _repeated <- 1..2,
        do: assert({:ok, _result} = run(scope, :unarchive_counterparty, %{"id" => id}))

    refute Invoicing.get_counterparty!(id, scope: scope).archived_at
  end

  test "a third party is added, changed and removed by the person who issues invoices", %{
    scope: scope
  } do
    buyer = counterparty(scope)
    party = counterparty(scope, %{full_name: "Oddział Testowy", tax_id: "1111111111"})

    seller =
      scope.tenant |> user_in_org_fixture(%{role: :sales_invoicing}) |> Scope.new!(scope.tenant)

    assert {:ok, _result} =
             run(seller, :create_counterparty_third_party, %{
               "input" => %{
                 "buyer_id" => buyer.id,
                 "party_id" => party.id,
                 "role" => "co_buyer",
                 "share" => "40",
                 "role_description" => nil,
                 "is_default" => nil
               }
             })

    assert [%{role: :co_buyer, is_default: false} = relation] = third_parties(scope, buyer)

    assert {:ok, _result} =
             edit(seller, :edit_counterparty_third_party, relation.id,
               is_default: "true",
               share: nil
             )

    assert [%{role: :co_buyer, share: nil, is_default: true}] = third_parties(scope, buyer)

    assert {:ok, _result} = run(seller, :delete_counterparty_third_party, %{"id" => relation.id})
    assert [] == third_parties(scope, buyer)
  end

  test "another organization's counterparty is out of reach", %{scope: scope} do
    other = admin_fixture(%{plan: :przedsiebiorca})
    other_scope = Scope.new!(other, other.member.organization_id)
    counterparty = counterparty(other_scope)

    assert {:error, _reason} =
             edit(scope, :edit_counterparty, counterparty.id, email: "faktury@example.com")

    assert {:error, _reason} = run(scope, :archive_counterparty, %{"id" => counterparty.id})

    assert %{email: nil, archived_at: nil} =
             Invoicing.get_counterparty!(counterparty.id, scope: other_scope)
  end

  defp available(scope, role) do
    names =
      scope.tenant
      |> user_in_org_fixture(%{role: role})
      |> Scope.new!(scope.tenant)
      |> ToolPolicy.tools()
      |> MapSet.new(& &1.name)

    [:look_up_company | @details ++ @archiving] |> Enum.filter(&(&1 in names)) |> Enum.sort()
  end

  # Runs the tool as the assistant does once its card is approved.
  defp run(scope, name, arguments) do
    tool = Enum.find(ToolPolicy.tools(scope), &(&1.name == name))

    with {:ok, result, _raw} <-
           AshAi.Tools.execute(tool, arguments, %{actor: scope.actor, tenant: scope.tenant}),
         do: {:ok, result}
  end

  defp edit(scope, name, id, changes) do
    changes = for {field, value} <- changes, do: %{"field" => to_string(field), "value" => value}
    run(scope, name, %{"id" => id, "input" => %{"changes" => changes}})
  end

  defp counterparty(scope, attributes \\ %{}) do
    Invoicing.create_counterparty!(
      Map.merge(%{country: "PL", full_name: "Acme Sp. z o.o.", tax_id: "1234563218"}, attributes),
      scope: scope
    )
  end

  defp third_parties(scope, buyer), do: Invoicing.list_counterparty_third_parties!(%{buyer_id: buyer.id}, scope: scope)
end
