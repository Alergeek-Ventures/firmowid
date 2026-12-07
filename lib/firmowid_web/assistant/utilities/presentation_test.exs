defmodule FirmowidWeb.Assistant.Utilities.PresentationTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Assistant.Conversation
  alias Firmowid.Core.Member
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Assistant.Utilities.Presentation

  test "presents an employee subject whose account was closed by their membership" do
    admin = admin_fixture()

    member =
      Ash.Seed.seed!(Member, %{
        organization_id: admin.member.organization_id,
        name: "Anna Zamknieta",
        archived_at: LocalDate.today()
      })

    scope = Scope.new!(admin, admin.member.organization_id)

    assert %{type: "employee", record: %{label: "Anna Zamknieta", path: path}} =
             Presentation.subject(
               %{subject: %{"type" => "employee", "id" => member.id}},
               scope
             )

    assert path == "/zarzadzanie/pracownicy/#{member.id}"
  end

  test "presents an employee subject stored with the account id by their membership" do
    admin = admin_fixture(%{name: "Anna Kontowa"})
    scope = Scope.new!(admin, admin.member.organization_id)

    conversation =
      Ash.Seed.seed!(Conversation, %{
        organization_id: admin.member.organization_id,
        user_id: admin.id,
        subject: %{"type" => "employee", "id" => admin.id}
      })

    assert %{type: "employee", record: %{label: "Anna Kontowa", path: path}} =
             Presentation.subject(conversation, scope)

    assert path == "/zarzadzanie/pracownicy/#{admin.member.id}"
  end
end
