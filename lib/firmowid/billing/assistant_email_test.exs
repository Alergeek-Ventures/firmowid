defmodule Firmowid.Billing.AssistantEmailTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Billing.AssistantEmail

  @recipient %{email: "anna@example.com", first_name: "Anna", locale: nil}

  test "leads the admins of a company whose plan includes the assistant to it" do
    email = AssistantEmail.build(@recipient)

    assert email.to == [{"", "anna@example.com"}]
    assert email.from == {"Stanisław z Firmowida", "stanislaw@firmowid.pl"}
    assert email.subject == AssistantEmail.subject()
    assert email.html_body =~ "Cześć Anna,"
    assert email.html_body =~ "Otwórz Asystenta"
    assert email.html_body =~ "/asystent"
    assert email.html_body =~ "images/email/asystent.png"
    assert email.text_body =~ "Otwórz Asystenta"

    for body <- [email.html_body, email.text_body] do
      refute body =~ "miesięcznie"
      refute body =~ "/ustawienia/abonament"
    end
  end

  test "has one action: the invoice card shows no buttons of its own" do
    email = AssistantEmail.build(%{@recipient | first_name: nil})

    assert email.html_body =~ "Cześć,"
    refute email.html_body =~ "Zatwierdź i wyślij"
    refute email.html_body =~ "Odrzuć"
  end

  test "keeps the brand's words" do
    email = AssistantEmail.build(@recipient)

    for body <- [email.html_body, email.text_body, email.subject] do
      refute body =~ "—"
      refute body =~ "Asystent AI"
    end
  end
end
