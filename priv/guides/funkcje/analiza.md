---
title: "Program do analizy przychodów i kosztów małej firmy"
description: "Analiza Firmowida pokazuje, ile zostaje z każdych 100 zł przychodu, dzieli koszty na 12 kategorii i liczy wynik miesiąca. Cena, porównanie i ograniczenia."
published: 2026-11-18
updated: 2027-01-02
landing:
  kicker: "Funkcje · Analiza"
  note: "ile zostaje ze 100 zł"
  facts:
    - label: "Cena"
      value: "w każdym planie, także za 0 zł"
    - label: "Kategorie kosztów"
      value: "12, podpowiada AI"
    - label: "Dane"
      value: "opłacone faktury i przelewy"
  split:
    period: "Styczeń do października 2026"
    left: 23
    costs:
      - name: "Wynagrodzenia i ZUS"
        share: 38
      - name: "Podwykonawcy"
        share: 19
      - name: "Lokal i media"
        share: 11
      - name: "Pozostałe koszty"
        share: 9
---

Analiza daje nam szybki przegląd sytuacji. Zerkamy i od razu wiemy, co mówią ostatnie miesiące. Przede wszystkim pozwala nam jednak korzystać z Claude i robić analizy dopasowane do bieżącego problemu. Firmowid opisuje dane i zbiera je z kilku źródeł, więc Claude ma wszystko pod ręką i przygotowuje taką analizę, jakiej potrzebujemy.

Ten ekran robi wrażenie. Widać na nim, ile ostatecznie zostaje z każdych 100 zł przychodu. Spodziewałem się, że ta kwota będzie trochę wyższa.

Większość kategorii przypisuje już AI. Uczy się z każdym miesiącem, więc po kilku miesiącach zostaje niewiele do poprawienia. Ma się wtedy w Firmowidzie kogoś w rodzaju analityka finansowego, który od razu wyciąga wnioski z danych i przygotowuje pytania oraz analizy dopasowane do firmy.

## Jak to działa

Do Analizy niczego nie wpisujesz. Liczy się ona z tego, co już jest w Firmowidzie: z faktur pobranych z KSeF i z przelewów z banku.

| Krok                      | Gdzie        | Co                                                       | Ekran                                                                                                                                  |
| ------------------------- | ------------ | -------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| Faktury i przelewy        | KSeF i bank  | do wyniku wchodzą faktury opłacone przelewem             | ![Przelew z proponowaną fakturą i przyciskiem „Dopasuj”](/images/guides/pomoc/transakcja-sugestie.webp)                                |
| Kategorie                 | Podsumowanie | AI proponuje kategorię kontrahenta, a Ty ją zatwierdzasz | ![Analiza, „Podsumowanie”: zdanie o 100 zł, pasek kosztów i pytania do asystenta AI](/images/guides/funkcje/analiza-podsumowanie.webp) |
| Wynik miesiąc po miesiącu | Trendy       | jeden słupek na każdy domknięty miesiąc                  | ![Analiza, „Trendy”: wynik miesiąc po miesiącu](/images/guides/funkcje/analiza-trendy.webp)                                            |

Krok po kroku: [Analiza: jak czytać Podsumowanie i Trendy](/pomoc/analiza-podsumowanie-i-trendy).

## Ile zostaje ze 100 zł

Widok „Podsumowanie” zaczyna się od jednego zdania: „Z każdych 100 zł przychodu zostało…”. Pod nim jest pasek, na którym kolorowe odcinki to największe kategorie kosztów, a zielony to część, która zostaje w firmie.

**Porównania.** Pod głównym paskiem jest węższy pasek porównania. Jeden miesiąc porównuje się z poprzednim, a dłuższy okres z tymi samymi miesiącami rok wcześniej. Przy jednym miesiącu każda kategoria ma dopisek, ile wynosi zwykle, czyli średnio w pozostałych domkniętych miesiącach.

**Szczegóły.** Kliknięcie nazwy kategorii pokazuje kontrahentów, którzy się na nią składają, z kwotami.

**Nieopłacone faktury.** Są pokazane osobno, poza sumą, więc nie zawyżają wyniku. Z faktury opłaconej częściowo liczy się zapłacona część.

## Kategorie kosztów

Koszty dzielą się na 12 kategorii:

- Wynagrodzenia i ZUS
- Podwykonawcy
- Lokal i media
- Oprogramowanie i IT
- Marketing
- Usługi zewnętrzne
- Opłaty i prowizje
- Transport i paliwo
- Wyposażenie i materiały biurowe
- Towary i surowce
- Podatki
- Pozostałe koszty

Kategorię proponuje AI na podstawie kontrahenta, jego kodu PKD z rejestru i pozycji faktury. Przelewy wynagrodzeń, składek ZUS i podatków Firmowid rozpoznaje bez pytania.

Propozycję zatwierdzasz albo zmieniasz jednym kliknięciem. Wybór obejmuje wszystkie wpisy tego kontrahenta, także przyszłe, więc z każdym miesiącem zostaje mniej do przejrzenia.

## Projekty i trendy

Widok „Trendy” pokazuje wynik każdego miesiąca jako słupek: zysk rośnie w górę, strata w dół. Kliknięcie słupka otwiera podsumowanie tego jednego miesiąca. Najdłuższy okres to 36 miesięcy.

**Jeden projekt.** Przełącznik „Cała firma” zawęża oba widoki do wybranego projektu, a także do kosztów ogólnych firmy albo podatków. Wynik projektu to jego przychody minus koszty do niego przypisane. Wynagrodzenia Firmowid dzieli na projekty według godzin z czasu pracy, a koszty firmy i podatki zostają w wyniku całej firmy.

Skąd wziąć godziny i koszty projektu: [Czas pracy w projektach](/funkcje/czas-pracy) · [Rentowność projektu w małej firmie](/poradnik/rentownosc-projektu-firma-uslugowa) · [Kalkulator rentowności projektu](/kalkulator-rentownosci-projektu).

## Pytania do asystenta AI

Pod liczbami są kafelki z gotowymi pytaniami do asystenta AI, dobranymi do tego, co widać na ekranie. Kliknięcie otwiera rozmowę, w której asystent AI zna już okres i kwoty.

- Gdzie mogę na tym zaoszczędzić?
- Dlaczego to rośnie?
- Kto mi jeszcze nie zapłacił?
- Dlaczego ten miesiąc był najsłabszy?

Te same dane są dostępne w Claude i ChatGPT. Tam zapytasz też o rzeczy, których nie ma na ekranie:

- Jaki powtarzalny koszt z ostatnich 3 miesięcy dałoby się ograniczyć?
- Jakie są prognozy na kolejne miesiące?
- Co się stanie z wynikiem na koniec roku, jeśli zmienimy jeden czynnik?

Jak podłączyć Claude: [Firmowid w Claude i ChatGPT](/funkcje/claude-chatgpt-mcp). W ChatGPT wystarczy [plugin Firmowida](/funkcje/chatgpt).

## Ile to kosztuje

| Plan           | Analiza | Banki zasilające Analizę | Claude i ChatGPT | Cena                     |
| -------------- | ------- | ------------------------ | ---------------- | ------------------------ |
| Darmowy        | tak     | 1                        | tak              | 0 zł                     |
| Mini           | tak     | 2                        | tak              | 9 zł netto miesięcznie   |
| Przedsiębiorca | tak     | 3                        | tak              | 29 zł netto miesięcznie  |
| Firma          | tak     | bez limitu               | tak              | 149 zł netto miesięcznie |

Analiza nie ma własnego limitu. Im więcej kont firmy jest podłączonych, tym pełniejszy obraz kosztów.

## Porównanie z innymi programami

W opisach programów, które sprawdziliśmy, analiza liczy się z wystawionych dokumentów, a kategorie kosztów nadaje się ręcznie albo wynikają z ksiąg. Firmowid liczy z tego, co faktycznie zapłacono, i kategorie proponuje automatycznie.

| Program     | Z czego liczy                             | Kategorie kosztów          | Wynik projektu                          | Najtańszy plan z analizą                 |
| ----------- | ----------------------------------------- | -------------------------- | --------------------------------------- | ---------------------------------------- |
| Firmowid    | opłacone faktury i przelewy z banku       | 12, proponuje AI           | tak, z kosztów przypisanych do projektu | 0 zł, plan Darmowy                       |
| Fakturownia | wystawione dokumenty                      | nadawane ręcznie           | nie opisano                             | Start, 12,49 zł netto                    |
| inFakt      | dokumenty, z podatkami i ZUS              | księgowe, AI w planie Plus | nie opisano                             | Mini, 9,90 zł netto, koszty tylko z KSeF |
| wFirma      | dokumenty                                 | nie opisano                | nie opisano                             | pakiet niepodany, cennik od 25 zł netto  |
| iFirma      | księga przychodów i rozchodów             | 6 stałych                  | tak, dokumenty podpinane ręcznie        | wymaga księgowości w serwisie            |
| Fakturoza   | pulpit z przychodami, kosztami i wynikiem | nadawane ręcznie           | nie opisano                             | 0 zł z limitem 5 kosztów miesięcznie     |

Stan na 20.11.2026, według stron producentów, ceny za miesiąc przy płatności rocznej, bez kodów rabatowych: [Fakturownia](https://pomoc.fakturownia.pl/100540679-raporty-przychody-i-wydatki), [inFakt](https://pomoc.infakt.pl/hc/pl/articles/9886759016722-Statystyki), [wFirma](https://pomoc.wfirma.pl/-analizy-ogolne-przychody-i-koszty), [iFirma](https://pomoc.ifirma.pl/pomoc-artykul/raporty/), [Fakturoza](https://fakturoza.pl/funkcje). Fakturoza nie podaje wprost, czy pulpit jest w planie za 0 zł.

## Jak liczy Analiza

|                                  |                                                                         |
| -------------------------------- | ----------------------------------------------------------------------- |
| Przychody                        | faktury sprzedażowe opłacone w całości albo w części                    |
| Koszty                           | faktury kosztowe opłacone w całości albo w części, przelewy bez faktury |
| Kwoty                            | brutto, w złotych po kursie z dnia                                      |
| Miesiące                         | tylko domknięte: zakończone, najwyżej 2 faktury bez zapłaty             |
| Faktura trafia do miesiąca       | według daty sprzedaży                                                   |
| Przelewy między własnymi kontami | pomijane                                                                |
| Kategorie                        | 12 kategorii kosztów, podpowiada AI, zatwierdzasz Ty                    |
| Widoki                           | Podsumowanie, Trendy, filtr projektu                                    |
| Podatki do zapłaty               | poza Analizą: prognozę VAT, CIT, PIT i ZUS pokazuje Skrzynka            |
| Eksport                          | nie                                                                     |

Zobacz też: [Bank i dopasowanie przelewów](/funkcje/bank) · [Faktury kosztowe](/funkcje/faktury-kosztowe) · [cennik](/cennik)

## Najczęstsze pytania

### Skąd Analiza bierze dane?

Z opłaconych faktur i z przelewów na podłączonych kontach. Niczego nie wpisujesz ręcznie. Dokładne zasady są w sekcji [Jak liczy Analiza](#jak-liczy-analiza).

### Czy muszę sam przypisywać kategorie?

Nie. Kategorię proponuje AI, a Ty ją zatwierdzasz. Lista jest w sekcji [Kategorie kosztów](#kategorie-kosztow).

### Ile kosztuje Analiza?

Jest w każdym planie, także za 0 zł. Plany różnią się liczbą banków, co pokazuje sekcja [Ile to kosztuje](#ile-to-kosztuje).

### Czy Analiza pokazuje rentowność projektu?

Tak. Pokazuje wynik projektu: jego przychody minus koszty do niego przypisane, razem z częścią wynagrodzeń wynikającą z godzin pracy w tym projekcie.

### Czy Analiza zastąpi biuro księgowe?

Nie. Kwoty są brutto i bez podatków do zapłaty. To obraz do zarządzania firmą, a nie księgi.

### Kto w firmie widzi Analizę?

Osoby z rolą fakturowanie, księgowość albo admin. Kategorie zmieniają księgowość i admin. Pracownik nie ma do niej dostępu.

### Czy dane można wyeksportować?

Nie. Możesz za to pytać o nie asystenta AI albo Claude i ChatGPT.
