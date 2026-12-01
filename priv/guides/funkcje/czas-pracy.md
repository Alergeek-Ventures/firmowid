---
title: "Program do ewidencji czasu pracy w projektach"
description: "Czasośledź mierzy czas pracy w projektach. Godziny trafiają do miesięcznej ewidencji, kosztu projektu i raportu wypłat, w tym samym programie co faktury i bank."
published: 2026-11-18
updated: 2026-11-27
landing:
  kicker: "Funkcje · Czas pracy"
  note: "start, stop i gotowe"
  facts:
    - label: "Cena"
      value: "0 zł do 3 projektów"
    - label: "Zespół"
      value: "cena za firmę, nie za osobę"
    - label: "Ewidencja"
      value: "miesięczny PDF do umowy zlecenia"
  timer:
    title: "Przegląd ofert na grudzień"
    project: "Firmowid"
    hours: 1
    minutes: 48
    seconds: 6
    month: "Listopad"
    total: "39 h 48 min"
    projects:
      - name: "TacoOverflow"
        hours: "13 h"
        share: 100
      - name: "GhostPet"
        hours: "11 h"
        share: 85
      - name: "FlatMate"
        hours: "10 h"
        share: 77
      - name: "Firmowid"
        hours: "5 h 48 min"
        share: 45
---

Korzystaliśmy z paru różnych programów do mierzenia czasu dostępnych na rynku, ale nic nie było tak proste i intuicyjne jak Czasośledź. Żaden nie dawał połączenia z kontrahentami ani analizy finansowej, a za każdy trzeba było płacić dodatkowo. Teraz licznik stoi pod projektem, a godziny same trafiają do miesięcznej ewidencji.

Czas mierzymy przy projektach, więc od razu wiadomo, ile go na nie spędzamy. Koszt pracy w projekcie pomaga nam wycenić kolejny projekt. Pomaga też w rozmowach z klientem, kiedy opowiadamy, ile czasu co zajęło. Dla klienta czas to koszt, więc rozmowy są dużo bardziej merytoryczne.

Faktury kosztowe też przypisujemy do projektów. Jeśli jakiś koszt wynikał z konkretnego projektu, widzimy, jak wpływa na końcowy zysk z projektu.

## Jak to działa

Wpisujesz, nad czym pracujesz, wybierasz projekt i klikasz „Start”. Licznik zatrzymujesz przyciskiem „Stop”. Zapomniany stoper program zatrzyma automatycznie po 12 godzinach, więc nie nabije doby.

| Krok                     | Gdzie            | Co                                        | Ekran                                                                                                                                          |
| ------------------------ | ---------------- | ----------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| Włącz licznik            | Czasośledź       | tytuł zadania, projekt i „Start”          | ![Czasośledź z włączonym licznikiem i listą ostatnich wpisów](/images/guides/funkcje/czas-formularz.webp)                                      |
| Dopisz godziny po fakcie | ikona ołówka     | data oraz godziny „od” i „do”             | ![Wpis ręczny w Czasośledziu: data, godzina od i do](/images/guides/pomoc/czas-wpis-reczny.webp)                                               |
| Zamknij miesiąc          | Ewidencja godzin | godziny według projektów i PDF do podpisu | ![Ewidencja godzin: projekty, podsumowanie i kroki „Pobierz”, „Podpisz”, „Wgraj”, „Wyślij”](/images/guides/funkcje/ewidencja-pazdziernik.webp) |
| Sprawdź projekt          | Projekty         | godziny całego zespołu w miesiącu         | ![Lista projektów z godzinami w miesiącu](/images/guides/funkcje/projekty.webp)                                                                |

Krok po kroku: [Mierzenie czasu pracy: licznik i wpisy ręczne](/pomoc/mierzenie-czasu-pracy).

## Dokąd trafiają godziny

Każdy wpis ma tytuł, projekt i czas. Z tych trzech rzeczy program składa cztery zestawienia, których nie trzeba przepisywać do arkusza.

Przykład na kartach: jedna osoba, 32 godziny w miesiącu i stawka 120 zł za godzinę.

| Zestawienie             | Przykład      | Opis                                                                                           |
| ----------------------- | ------------- | ---------------------------------------------------------------------------------------------- |
| Ewidencja godzin        | 32 h w PDF    | Miesięczny dokument do umowy zlecenia. Podpisujesz go Profilem Zaufanym i wgrywasz z powrotem. |
| Koszt projektu          | 32 h × 120 zł | Godziny każdej osoby razy jej stawka, z sumą za miesiąc i zmianą wobec poprzedniego.           |
| Raport wypłat           | 3 840 zł      | Plik CSV: osoba, stawka, liczba godzin z ewidencji i kwota.                                    |
| Zestawienie dla klienta | 14 wpisów     | Plik CSV projektu: osoba, data, czas trwania i tytuł każdego wpisu.                            |

Więcej: [Ewidencja godzin: PDF i podpis](/pomoc/ewidencja-godzin).

## Projekty

Projekt ma nazwę, kontrahenta i listę osób, które mogą mierzyć w nim czas. Firmowid liczy koszt pracy w projekcie: godziny każdej osoby razy jej stawka. W widoku miesiąca widać godziny każdej osoby w projekcie.

Faktury i przelewy przypisujesz do projektu w [Analizie](/funkcje/analiza). Widać tam przychody, koszty z faktur i koszt pracy projektu.

|                    |                               |
| ------------------ | ----------------------------- |
| Projekt            | nazwa, kontrahent, lista osób |
| Koszt pracy        | godziny razy stawka osoby     |
| Faktury i przelewy | przypisywane w Analizie       |
| Budżet projektu    | nie                           |
| Zakończony projekt | archiwum, godziny zostają     |

## Zespół

Każda osoba mierzy czas tylko w projektach, do których ją przypiszesz. Pracownik widzi swoje godziny, swoją ewidencję i swoje dokumenty. Faktur, przelewów ani stawek innych osób nie zobaczy.

Na liście zespołu masz godziny każdej osoby w wybranym miesiącu i znaczek, czy oddała ewidencję. Czasośledź działa w przeglądarce, także na telefonie.

## Ile to kosztuje

| Plan           | Cena netto za miesiąc | Osoby      | Projekty z mierzeniem czasu |
| -------------- | --------------------- | ---------- | --------------------------- |
| Darmowy        | 0 zł                  | 2          | 3                           |
| Mini           | 9 zł                  | 3          | 10                          |
| Przedsiębiorca | 29 zł                 | 5          | bez limitu                  |
| Firma          | 149 zł                | bez limitu | bez limitu                  |

Cena jest za firmę, a nie za osobę. Ewidencja godzin w PDF i raport wypłat są w każdym planie.

## Porównanie z innymi programami

Programy do samego czasu pracy liczą cenę od osoby, a faktury zostają w osobnym narzędziu. W Firmowidzie pięć osób mieści się w planie za 29 zł netto, a godziny są w tym samym programie co faktury z KSeF i przelewy z banku.

| Program     | Cena za 5 osób miesięcznie | Plan za 0 zł                 | Płatny plan dla 5 osób | Faktury z KSeF w cenniku |
| ----------- | -------------------------- | ---------------------------- | ---------------------- | ------------------------ |
| Firmowid    | 29 zł netto                | 2 osoby, 3 projekty          | Przedsiębiorca         | tak, bez limitu          |
| Clockify    | ok. 100 zł (24,95 USD)     | 5 osób, raporty z 1 miesiąca | Basic                  | nie wymienia             |
| TimeCamp    | ok. 110 zł (27,45 USD)     | bez limitu osób, bez faktur  | Starter                | nie wymienia             |
| Harvest     | ok. 221 zł (55 USD)        | 1 osoba, 2 projekty          | Teams                  | nie wymienia             |
| Toggl Track | ok. 241 zł (60 USD)        | 3 osoby                      | Starter                | nie wymienia             |
| inEwi       | 64,75 zł netto             | nie, 14 dni próbnie          | jeden plan             | nie wymienia             |

Stan na 19.11.2026, według cenników producentów, przy płatności co miesiąc. Ceny w dolarach przeliczone po średnim kursie NBP z 19.11.2026 (4,0176 zł) i zaokrąglone do złotówki: [Clockify](https://clockify.me/pricing), [TimeCamp](https://www.timecamp.com/pricing/), [Harvest](https://www.getharvest.com/pricing), [Toggl Track](https://toggl.com/track/pricing/), [inEwi](https://inewi.pl/cennik).

## Najważniejsze dane

|                                       |                                                           |
| ------------------------------------- | --------------------------------------------------------- |
| Licznik                               | start i stop, automatyczne zatrzymanie po 12 godzinach    |
| Wpis ręczny                           | do 24 godzin, w obrębie jednego miesiąca                  |
| Praca zdalna                          | przełącznik „pracuję z domu” przy wpisie                  |
| Podpis ewidencji                      | Profil Zaufany na podpis.gov.pl, plik wgrywasz z powrotem |
| Ewidencja czasu pracy z Kodeksu pracy | nie                                                       |
| Paski, listy płac, deklaracje ZUS     | nie                                                       |
| Poza przeglądarką                     | REST API, Raycast, Claude i ChatGPT                       |

Zobacz też: [Faktura za godziny pracy](/poradnik/fakturowanie-za-godziny-czas-pracy) · [Rentowność projektu w małej firmie](/poradnik/rentownosc-projektu-firma-uslugowa) · [Zespół i urlopy](/funkcje/zespol) · [Program do faktur dla firmy usługowej 2–20 osób](/poradnik/program-do-faktur-dla-firmy-uslugowej)

## Najczęstsze pytania

### Ile kosztuje mierzenie czasu pracy?

Dwie osoby i trzy projekty są w planie za 0 zł. Pięć osób bez limitu projektów obejmuje plan Przedsiębiorca za 29 zł netto miesięcznie. Tabela planów jest w sekcji [Ile to kosztuje](#ile-to-kosztuje).

### Czy płacę za każdą osobę w zespole?

Nie. Plan ma jedną cenę dla całej firmy i limit osób: 2, 3, 5 albo bez limitu.

### Czy pracownik widzi finanse firmy?

Nie. Widzi swój czas, swoją ewidencję i swoje dokumenty. Szczegóły są w sekcji [Zespół](#zespol).

### Co, jeśli zapomnę wyłączyć licznik?

Program zatrzyma go automatycznie po 12 godzinach. Wpis poprawisz ręcznie.

### Czy mogę dopisać godziny z poprzednich dni?

Tak, wpisem ręcznym z datą i godzinami. Po wysłaniu ewidencji za dany miesiąc wpisy z tego miesiąca są zablokowane.

### Czy to ewidencja czasu pracy z Kodeksu pracy?

Nie. Ewidencja godzin w Firmowidzie to miesięczne zestawienie do umowy zlecenia.

### Jak Firmowid liczy koszt pracy w projekcie?

Mnoży godziny każdej osoby przez jej stawkę. Opis jest w sekcji [Projekty](#projekty).

### Czy faktury i koszty można przypisać do projektu?

Tak, w Analizie. Widać tam przychody, koszty i koszt pracy projektu.

### Czy projekt ma budżet?

Nie. Firmowid pokazuje godziny i koszt pracy, ale nie pilnuje limitu godzin ani kwoty.

### Co się dzieje z zakończonym projektem?

Trafia do archiwum, a godziny zostają.
