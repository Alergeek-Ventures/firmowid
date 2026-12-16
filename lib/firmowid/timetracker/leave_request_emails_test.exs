defmodule Firmowid.Timetracker.LeaveRequestEmailsTest do
  use ExUnit.Case, async: true

  alias Firmowid.Timetracker.LeaveRequestEmails

  test "renders the leave request note safely while preserving line breaks" do
    leave_request = %{
      category: :absence,
      reason: :rest,
      starts_on: ~D[2026-09-01],
      ends_on: ~D[2026-09-03],
      note: "Pilne <sprawdź>\ndruga linia"
    }

    member_id = Ash.UUID.generate()

    employee = %{
      id: member_id,
      name: "Jan Kowalski",
      user: %{email: "jan@example.com"}
    }

    admin = %{email: "admin@example.com", locale: nil}

    assert {:ok, [email]} =
             LeaveRequestEmails.deliver_new_leave_request([admin], leave_request, nil, employee)

    assert email.html_body =~ "<!doctype html>"
    assert email.html_body =~ "Pilne &lt;sprawdź&gt;<br>druga linia"
    refute email.html_body =~ "&amp;lt;sprawdź&amp;gt;"
    assert email.html_body =~ "Otwórz wniosek w Firmowidzie"
    assert email.html_body =~ "/zarzadzanie/pracownicy/#{member_id}/urlopy"
    assert email.text_body =~ "Pilne <sprawdź>"
  end

  test "links to the member's leave tab even when the member has no account" do
    leave_request = %{
      category: :absence,
      reason: :rest,
      starts_on: ~D[2026-09-01],
      ends_on: ~D[2026-09-03],
      note: nil
    }

    member_id = Ash.UUID.generate()
    employee = %{id: member_id, name: nil, user: nil}
    admin = %{email: "admin@example.com", locale: nil}

    assert {:ok, [email]} =
             LeaveRequestEmails.deliver_new_leave_request([admin], leave_request, nil, employee)

    assert email.html_body =~ "/zarzadzanie/pracownicy/#{member_id}/urlopy"
    refute email.html_body =~ "/pracownicy//"
  end
end
