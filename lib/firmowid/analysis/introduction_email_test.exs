defmodule Firmowid.Analysis.IntroductionEmailTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Analysis.IntroductionEmail

  @recipient %{email: "anna@example.com", first_name: "Anna", locale: nil}

  defp story(kept, spent, segments) do
    %{
      kept: kept,
      spent: spent,
      segments:
        Enum.map(segments, fn {label, share, tone} ->
          %{key: label, label: label, per_100: nil, share: share, tone: tone}
        end)
    }
  end

  defp profit,
    do:
      story(23, 77, [
        {"Wynagrodzenia i ZUS", 38_000.0, {:expenses, 0}},
        {"Podwykonawcy", 19_000.0, {:expenses, 1}},
        {"Oprogramowanie i IT", 11_000.0, {:expenses, 2}},
        {"Reszta · 6 kategorii", 9_000.0, {:expenses, 3}},
        {"zostaje w firmie", 23_000.0, :kept}
      ])

  defp loss,
    do:
      story(nil, 112, [
        {"Wynagrodzenia i ZUS", 70_000.0, {:expenses, 0}},
        {"Podwykonawcy", 25_000.0, {:expenses, 1}},
        {"Lokal i media", 9_000.0, {:expenses, 2}},
        {"Reszta · 5 kategorii", 8_000.0, {:expenses, 3}}
      ])

  test "a profit shows the company's strip and leads to its costs" do
    email =
      IntroductionEmail.build(@recipient, %{
        variant: :profit,
        story: profit(),
        period: "Styczeń – listopad 2026",
        last_year?: false
      })

    assert email.to == [{"", "anna@example.com"}]
    assert email.from == {"Stanisław z Firmowida", "stanislaw@firmowid.pl"}
    assert email.subject == "Ile zostaje z każdych 100\u00A0zł? Analiza jest już w Firmowidzie"

    assert email.html_body =~ "Cześć Anna,"
    assert email.html_body =~ "Twoja firma · Styczeń – listopad 2026"
    assert email.html_body =~ "Z każdych 100\u00A0zł przychodu zostało"
    assert email.html_body =~ "23\u00A0zł"
    assert email.html_body =~ "Zobacz, na co idą koszty"
    assert email.html_body =~ "/analiza"
    assert email.html_body =~ "/pomoc/analiza-podsumowanie-i-trendy"
    assert email.html_body =~ "Szybkie sprawdzenie"
    assert email.html_body =~ "Wolisz przejść przez to razem?"

    # The parts take the strip's width in proportion to their amounts.
    assert email.html_body =~ ~s(width="38%")
    assert email.html_body =~ ~s(width="23%")

    assert email.text_body =~ "z każdych 100\u00A0zł przychodu zostało 23\u00A0zł."
    assert email.text_body =~ "Zobacz, na co idą koszty: "
  end

  test "in January it speaks of last year" do
    email =
      IntroductionEmail.build(@recipient, %{
        variant: :profit,
        story: profit(),
        period: "Styczeń – grudzień 2026",
        last_year?: true
      })

    assert email.html_body =~ "ile zostało w Twojej firmie w zeszłym roku"
  end

  test "a loss says what went out of every 100 zł and leaves no part that stayed" do
    email =
      IntroductionEmail.build(@recipient, %{
        variant: :loss,
        story: loss(),
        period: "Styczeń – listopad 2026",
        last_year?: false
      })

    assert email.html_body =~ "Na każde 100\u00A0zł przychodu wydano"
    assert email.html_body =~ "112\u00A0zł"
    assert email.html_body =~ "Zobacz, na co idą pieniądze"
    assert email.html_body =~ "Asystent AI"
    assert email.html_body =~ "przejrzeć to razem?"
    refute email.html_body =~ "zostaje w firmie"
    refute email.html_body =~ "Szybkie sprawdzenie"
  end

  test "neither the subject nor the preheader shows the company's amounts" do
    for {variant, story} <- [profit: profit(), loss: loss()] do
      email =
        IntroductionEmail.build(@recipient, %{
          variant: variant,
          story: story,
          period: "Styczeń – listopad 2026",
          last_year?: false
        })

      refute email.subject =~ ~r/\b(23|112)[ \x{00A0}]zł/u
      assert email.html_body =~ "Policzyliśmy to z Twoich faktur i przelewów."
    end
  end

  test "without KSeF it shows the example and leads to KSeF, then the bank" do
    email =
      IntroductionEmail.build(%{@recipient | first_name: nil}, %{
        variant: :connect_ksef,
        bank?: false
      })

    assert email.html_body =~ "Cześć,"
    assert email.html_body =~ "Przykład · Styczeń – październik"
    assert email.html_body =~ "Połącz KSeF, a Firmowid policzy to za Ciebie."
    assert email.html_body =~ "/ustawienia/ksef"
    assert email.html_body =~ "Połącz bank"
    refute email.html_body =~ "Dopasuj przelewy"
    refute email.html_body =~ "/ustawienia/konta-bankowe"
  end

  test "without KSeF but with the bank the second section is about matching transfers" do
    email = IntroductionEmail.build(@recipient, %{variant: :connect_ksef, bank?: true})

    assert email.html_body =~ "Dopasuj przelewy"
    refute email.html_body =~ "Dostęp tylko do odczytu"
  end

  test "without the bank it leads to connecting the account" do
    email = IntroductionEmail.build(@recipient, %{variant: :connect_bank})

    assert email.html_body =~ "Połącz bank, a Firmowid policzy to za Ciebie."
    assert email.html_body =~ "Połącz konto"
    assert email.html_body =~ "/ustawienia/konta-bankowe"
    assert email.html_body =~ "Dopasuj przelewy"
    assert email.text_body =~ "Połącz konto: "
  end

  test "before the first closed month it shows the example and says when the company's figures come" do
    email = IntroductionEmail.build(@recipient, %{variant: :first_month})

    assert email.html_body =~ "Przykład · Styczeń – październik"
    assert email.html_body =~ "gdy zamknie się pierwszy miesiąc"
    assert email.html_body =~ "/analiza"
    refute email.html_body =~ "/ustawienia/ksef"
  end
end
