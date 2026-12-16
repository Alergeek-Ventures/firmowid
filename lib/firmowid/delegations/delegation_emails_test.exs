defmodule Firmowid.Delegations.DelegationEmailsTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Delegations.DelegationEmails

  test "links admins to the member's delegations page by membership id" do
    member_id = Ash.UUID.generate()

    employee = %{
      id: member_id,
      name: "Jan Kowalski",
      user: %{email: "jan@example.com", locale: nil}
    }

    delegation = %{
      reference: "DEL-2026-09-1",
      start_date: ~D[2026-09-10],
      end_date: ~D[2026-09-11],
      purpose: "Spotkanie z klientem",
      expected_cost: Money.new(:PLN, 100)
    }

    assert {:ok, [email]} =
             DelegationEmails.deliver_new_delegation(
               [%{email: "admin@example.com", locale: nil}],
               delegation,
               employee
             )

    assert email.html_body =~ "/zarzadzanie/pracownicy/#{member_id}/delegacje/DEL-2026-09-1"
    assert email.text_body =~ "/zarzadzanie/pracownicy/#{member_id}/delegacje/DEL-2026-09-1"
    refute email.html_body =~ "/pracownicy//"
  end
end
