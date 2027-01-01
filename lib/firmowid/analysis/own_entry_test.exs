defmodule Firmowid.Analysis.OwnEntryTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Ash.Error.Invalid
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Analysis.EntryCategory
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope

  test "a tag and a category take only an entry of the organization" do
    %{scope: scope, invoice: own} = company!()
    %{invoice: foreign} = company!()

    category = %{category: :other, probability: 0.9, probabilities: %{"other" => 0.9}}

    for {write, attrs} <- [
          {&EntityTag.tag/2, %{kind: :company}},
          {&EntityTag.create_classified/2, %{kind: :taxes}},
          {&EntryCategory.assign/2, category}
        ] do
      attrs = Map.put(attrs, :entity_type, :cost_invoice)

      assert {:error, %Invalid{errors: [%{field: :resource_id}]}} =
               write.(Map.put(attrs, :resource_id, foreign.id), scope: scope)
    end

    assert {:error, %Invalid{}} =
             EntryCategory.assign(Map.put(category, :resource_id, own.id), scope: scope)

    assert {:ok, _tag} =
             EntityTag.tag(%{kind: :company, entity_type: :cost_invoice, resource_id: own.id},
               scope: scope
             )

    assert {:ok, _category} =
             EntryCategory.assign(
               Map.merge(category, %{entity_type: :cost_invoice, resource_id: own.id}),
               scope: scope
             )
  end

  defp company! do
    admin = admin_fixture()
    tenant = admin.member.organization_id
    attrs = %{organization_id: tenant, amount: Money.new!(:PLN, "-100.00")}

    %{
      scope: %Scope{actor: admin, tenant: tenant},
      invoice: Ash.Seed.seed!(CostInvoice, attrs, tenant: tenant)
    }
  end
end
