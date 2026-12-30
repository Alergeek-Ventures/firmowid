defmodule Firmowid.PayrollFixtures do
  @moduledoc "Made-up payroll data for tests."

  alias Firmowid.Payroll

  @doc "A complete employee declaration in force from the start of 2026; `attrs` override it."
  def declaration_fixture!(member_id, scope, attrs \\ %{}) do
    Payroll.create_tax_declaration!(
      Map.merge(
        %{
          member_id: member_id,
          received_on: ~D[2026-01-01],
          applies_from: ~D[2026-01-01],
          tax_residency: :poland,
          pit2: :one_twelfth,
          employee_costs: :standard,
          youth_relief: :waived,
          pit0: :none,
          tax_mode: :standard,
          preferential: :none,
          copyright_costs: false,
          ppk: :none
        },
        attrs
      ),
      scope: scope
    )
  end
end
