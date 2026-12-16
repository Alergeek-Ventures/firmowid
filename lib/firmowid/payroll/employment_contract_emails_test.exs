defmodule Firmowid.Payroll.EmploymentContractEmailsTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Payroll.EmploymentContractEmails

  test "links admins to the member's profile by membership id" do
    member_id = Ash.UUID.generate()

    employee = %{
      id: member_id,
      name: "Jan Kowalski",
      user: %{email: "jan@example.com"}
    }

    contract = %{
      signed_at: ~D[2026-01-10],
      starts_at: ~D[2026-02-01],
      contract_type: :uop,
      position: "Programista"
    }

    assert {:ok, [email]} =
             EmploymentContractEmails.deliver_signed_submitted_to_admins(
               [%{email: "admin@example.com", locale: nil}],
               contract,
               employee
             )

    assert email.html_body =~ "/zarzadzanie/pracownicy/#{member_id}/profil"
    refute email.html_body =~ "/pracownicy//"
  end
end
