defmodule Firmowid.Core.WelcomeEmailTest do
  use ExUnit.Case, async: true

  alias Firmowid.Core.WelcomeEmail

  @organization %{onboarding_completed_at: nil}
  @nothing %{ksef: :missing, bank: :missing}
  @ksef_only %{ksef: :connected, bank: :missing}
  @both %{ksef: :connected, bank: :connected}

  test "comes from a person and invites to a call and to report errors" do
    assert {:ok, email} = deliver(@nothing)

    assert email.from == {"Stanisław z Firmowida", "stanislaw@firmowid.pl"}
    assert email.to == [{"", "anna@example.com"}]
    assert email.subject == "Firmowid: od czego zacząć"

    for body <- [email.html_body, email.text_body] do
      assert body =~ "https://cal.com/stanislawmadej/firmowid-onboarding"
      assert body =~ "Feedback"
      refute body =~ "60 dni"
      refute body =~ "chatgpt.com"
    end
  end

  test "greets by the first name, or nobody when the name is missing or an address" do
    greeting = fn name ->
      {:ok, email} = WelcomeEmail.deliver("anna@example.com", name, @organization, @nothing)
      email.text_body |> String.split("\n") |> hd()
    end

    assert greeting.("Anna Kowalska") == "Cześć Anna,"
    assert greeting.(nil) == "Cześć,"
    assert greeting.("anna@example.com") == "Cześć,"
  end

  test "asks for KSeF first and shows both connections as waiting, with their help pages" do
    assert {:ok, email} = deliver(@nothing)

    assert email.html_body =~ "Połącz KSeF"
    assert email.html_body =~ "/pierwsze-kroki?krok=ksef"
    assert email.text_body =~ "KSeF: czeka na połączenie"
    assert email.text_body =~ "Konto bankowe: czeka na połączenie"
    assert email.text_body =~ "/pomoc/polaczenie-z-ksef"
    assert email.text_body =~ "/pomoc/podlaczenie-konta-bankowego"
  end

  test "asks for the bank once KSeF works, and keeps only the bank's help page" do
    assert {:ok, email} = deliver(@ksef_only)

    assert email.html_body =~ "Połącz konto bankowe"
    assert email.html_body =~ "/pierwsze-kroki?krok=bank"
    assert email.text_body =~ "KSeF: połączono"
    assert email.text_body =~ "Konto bankowe: czeka na połączenie"
    refute email.text_body =~ "/pomoc/polaczenie-z-ksef"
    assert email.text_body =~ "/pomoc/podlaczenie-konta-bankowego"
  end

  test "does not ask for a KSeF connection that is still being made" do
    assert {:ok, email} = deliver(%{ksef: :connecting, bank: :missing})

    assert email.html_body =~ "Połącz konto bankowe"
    assert email.text_body =~ "KSeF: łączenie trwa"
  end

  test "leads to the settings once the first steps are done" do
    organization = %{onboarding_completed_at: ~U[2026-11-30 10:00:00Z]}

    assert {:ok, ksef} =
             WelcomeEmail.deliver("anna@example.com", "Anna Kowalska", organization, @nothing)

    assert ksef.html_body =~ "/ustawienia/ksef"

    assert {:ok, bank} =
             WelcomeEmail.deliver("anna@example.com", "Anna Kowalska", organization, @ksef_only)

    assert bank.html_body =~ "/ustawienia/konta-bankowe"
  end

  test "opens the inbox of a company connected to KSeF and the bank" do
    assert {:ok, email} = deliver(@both)

    assert email.html_body =~ "Otwórz skrzynkę firmy"
    assert email.html_body =~ "/skrzynka"
    assert email.text_body =~ "Konto bankowe: połączono"
    refute email.text_body =~ "Instrukcja"
    assert email.text_body =~ "w razie pytań jestem pod ręką."
    assert email.text_body =~ "Przez pierwsze 60 dni, w okresie próbnym, wysyłamy"

    assert email.text_body =~
             "https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a"

    assert email.html_body =~ "Zobacz wtyczkę"
    assert email.text_body =~ "CO JUŻ DZIAŁA\n"
    assert email.text_body =~ "jak pracować ze skrzynką firmy"
    refute email.text_body =~ "jak połączyć KSeF"
  end

  defp deliver(status), do: WelcomeEmail.deliver("anna@example.com", "Anna Kowalska", @organization, status)
end
