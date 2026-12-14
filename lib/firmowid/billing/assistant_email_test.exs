defmodule Firmowid.Billing.AssistantEmailTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Billing.AssistantEmail

  @recipient %{email: "anna@example.com", first_name: "Anna"}

  test "offers the free 60 days of the Przedsiębiorca plan to a company that never had a subscription" do
    email = AssistantEmail.build(@recipient, true)

    assert email.to == [{"", "anna@example.com"}]
    assert email.from == {"Stanisław z Firmowida", "stanislaw@firmowid.pl"}
    assert email.subject == AssistantEmail.subject()
    assert email.html_body =~ "Cześć Anna,"
    assert email.html_body =~ "Wypróbuj przez 60 dni za darmo"
    assert email.html_body =~ "29 zł netto miesięcznie"
    assert email.html_body =~ "/ustawienia/abonament"
    assert email.html_body =~ "images/email/asystent.png"
    assert email.text_body =~ "Wypróbuj przez 60 dni za darmo"
  end

  test "asks a company that used its trial to buy the plan, without a free period" do
    email = AssistantEmail.build(@recipient, false)

    assert email.html_body =~ "Przejdź na plan Przedsiębiorca"
    assert email.html_body =~ "276 zł netto za rok"
    refute email.html_body =~ "za darmo"
    refute email.text_body =~ "za darmo"
  end

  test "has one action: the invoice card shows no buttons of its own" do
    email = AssistantEmail.build(%{@recipient | first_name: nil}, true)

    assert email.html_body =~ "Cześć,"
    refute email.html_body =~ "Zatwierdź i wyślij"
    refute email.html_body =~ "Odrzuć"
  end

  test "keeps the brand's words" do
    email = AssistantEmail.build(@recipient, true)

    for body <- [email.html_body, email.text_body, email.subject] do
      refute body =~ "—"
      refute body =~ "Asystent AI"
    end
  end
end
