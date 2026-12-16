defmodule Firmowid.Core.ChatgptPluginEmailTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Core.ChatgptPluginEmail

  @plugin_url "https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a"

  test "shows the plugin's prompts and leads to adding it" do
    email =
      ChatgptPluginEmail.build(%{email: "anna@example.com", first_name: "Anna", locale: nil})

    assert email.to == [{"", "anna@example.com"}]
    assert email.from == {"Stanisław z Firmowida", "stanislaw@firmowid.pl"}
    assert email.subject == "Używasz ChatGPT? Wystawisz w nim fakturę do KSeF"

    assert email.html_body =~ "Cześć Anna,"
    assert email.html_body =~ @plugin_url
    assert email.html_body =~ "Dodaj Firmowida do ChatGPT"
    assert email.html_body =~ "Które faktury sprzedażowe są po terminie i o ile dni?"
    assert email.html_body =~ "images/email/chatgpt.png"
    assert email.html_body =~ "/funkcje/chatgpt"
    assert email.html_body =~ "Faktura do KSeF"

    assert email.text_body =~ "Dodaj Firmowida do ChatGPT: #{@plugin_url}"
    assert email.text_body =~ "- @Firmowid Chcę wystawić fakturę dla firmy. Zapytaj mnie o dane."
  end

  test "greets a member without a name" do
    email = ChatgptPluginEmail.build(%{email: "anna@example.com", first_name: nil, locale: nil})

    assert email.html_body =~ "Cześć,"
    assert email.text_body =~ "Cześć,"
  end
end
