---
title: "Budżet projektu: jak go przygotować i pilnować w Excelu"
description: "Budżet projektu w firmie usługowej: godziny razy koszt godziny, koszty bezpośrednie, rezerwa i marża, kontrola z godzinami i szablon do Excela."
published: 2027-01-02
updated: 2027-01-02
category: firma-uslugowa
read_next:
  - wycena-projektu-uslugowego
  - koszty-posrednie-projektu
  - rentownosc-projektu-firma-uslugowa
  - koszt-godziny-pracownika
---

> **Najważniejsze wnioski**
>
> - Budżet projektu usługowego to suma czterech pozycji: godziny każdej osoby razy jej koszt godziny, koszty bezpośrednie, rezerwa na ryzyko i narzut na koszty firmy. Cena powstaje dopiero z tej sumy i marży.
> - W firmie do 9 ubezpieczonych pracownik na umowie o pracę kosztuje 20,48% więcej niż jego pensja brutto, a z PPK 21,98%.
> - W trakcie projektu porównuje się dwie liczby: ile budżetu godzin zużyto i ile pracy faktycznie zrobiono. Gdy pierwsza rośnie szybciej, prognoza końcowa przekroczy plan.
> - Rezerwa nie jest zapasem na dowolne poprawki. Pokrywa znane ryzyka, a zmiana zakresu wymaga nowej wyceny dla klienta.

Jak przygotować budżet projektu? Rozpisać zakres na zadania, oszacować godziny każdej osoby, pomnożyć je przez jej koszt godziny, dodać koszty bezpośrednie i rezerwę. Tak powstaje budżet kosztów projektu. Narzut na koszty firmy i marża zamieniają go w cenę dla klienta. Dalej ten sam arkusz służy do kontroli: co tydzień obok planu wpisuje się przepracowane godziny i postęp prac.

## Z czego składa się budżet projektu?

W firmie usługowej większość kosztu projektu to czas pracy zespołu. Dlatego budżet zaczyna się od godzin, a dopiero potem dochodzą faktury od dostawców.

**Budżet kosztów projektu = Σ (godziny osoby × koszt godziny osoby) + koszty bezpośrednie + rezerwa**

**Cena = (budżet kosztów projektu + narzut na koszty firmy) ÷ (1 − marża)**

| Pozycja                | Co obejmuje                                                              | Skąd wziąć liczbę                                           |
| ---------------------- | ------------------------------------------------------------------------ | ----------------------------------------------------------- |
| Robocizna              | godziny każdej osoby przy zadaniach projektu                             | szacunek zespołu, godziny z podobnych projektów             |
| Koszt godziny          | pensja z kosztami pracodawcy albo stawka z faktury współpracownika       | lista płac, umowa, faktura                                  |
| Koszty bezpośrednie    | podwykonawcy, licencje i serwery tylko dla tego projektu, wyjazdy        | oferty dostawców, cenniki                                   |
| Rezerwa                | kwota na znane ryzyka, na przykład dłuższe testy albo opóźnienia klienta | procent od robocizny i kosztów bezpośrednich                |
| Narzut na koszty firmy | udział projektu w lokalu, programach, biurze księgowym i zarządzie       | koszty firmy z zeszłego roku podzielone przez koszt zespołu |
| Marża                  | zysk, który zostaje w firmie                                             | decyzja właściciela                                         |

PMI, organizacja wydająca standard PMBOK, rozróżnia dwa rodzaje zapasu. Rezerwa na ryzyko (contingency reserve) wchodzi do bazowego planu kosztów i jest przypisana do zidentyfikowanych ryzyk. Rezerwa zarządcza (management reserve) leży poza tym planem i pokrywa prace, których nikt nie przewidział. Arkusz małej firmy może mieć tylko jedną linię rezerwy, na znane ryzyka. Nieprzewidziane prace pokrywa wtedy marża.

## Ile kosztuje firmę godzina pracy osoby w projekcie?

Dla współpracownika na fakturze kosztem godziny jest jego stawka netto, bo firma nie płaci za niego składek. Pracownik na umowie o pracę kosztuje więcej niż pensja brutto: pracodawca dopłaca swoją część składek.

| Składka płacona przez pracodawcę           | Stopa  | Podstawa prawna                                           |
| ------------------------------------------ | ------ | --------------------------------------------------------- |
| emerytalna                                 | 9,76%  | ustawa o systemie ubezpieczeń społecznych                 |
| rentowa                                    | 6,50%  | ustawa o systemie ubezpieczeń społecznych                 |
| wypadkowa, firma do 9 ubezpieczonych       | 1,67%  | ustawa wypadkowa, stopa na rok składkowy od 1.04.2026 r.  |
| Fundusz Pracy z Funduszem Solidarnościowym | 2,45%  | ustawa o rynku pracy i ustawa o Funduszu Solidarnościowym |
| FGŚP                                       | 0,10%  | ustawa o ochronie roszczeń pracowniczych                  |
| **razem**                                  | 20,48% |                                                           |
| PPK, wpłata podstawowa pracodawcy          | 1,50%  | ustawa o pracowniczych planach kapitałowych               |
| **razem z PPK**                            | 21,98% |                                                           |

Firma z co najmniej 10 ubezpieczonymi ma własną stopę wypadkową, ustaloną dla jej grupy działalności, więc jej suma może wyjść niższa albo wyższa niż w tabeli.

Koszt roczny dzieli się przez godziny, w których osoba naprawdę może pracować. Wymiar czasu pracy na pełny etat w 2027 r. to 2008 godzin, czyli 251 dni po 8 godzin. Po odjęciu 26 dni urlopu, który przysługuje po 10 latach stażu, zostaje 1800 godzin. Przy krótszym stażu urlop wynosi 20 dni, a godzin zostaje 1848.

**Koszt godziny pracownika = pensja brutto × 1,2198 × 12 ÷ 1800**

Przykład: pensja 9 000 zł brutto kosztuje firmę 10 978,20 zł miesięcznie, czyli 131 738,40 zł rocznie. Podzielone przez 1800 godzin daje 73,19 zł za godzinę. Zwolnienia lekarskie i szkolenia zmniejszają liczbę godzin i podnoszą tę kwotę. Jak doliczyć czas, którego nie da się zafakturować, opisuje poradnik o [rentowności projektu](/poradnik/rentownosc-projektu-firma-uslugowa).

## Przykład: budżet projektu krok po kroku

Software house wdraża klientowi, firmie SaaS, płatności przez Stripe w jej aplikacji. Prace potrwają 12 tygodni. Programista rozlicza się fakturą za 120 zł netto za godzinę, a projektantka UX i tester mają umowy o pracę z pensją 9 000 zł brutto, czyli kosztują po 73,19 zł za godzinę.

| Pozycja                     | Wyliczenie                                 | Kwota netto  |
| --------------------------- | ------------------------------------------ | ------------ |
| Programista                 | 160 h × 120,00 zł                          | 19 200,00 zł |
| Projektantka UX             | 40 h × 73,19 zł                            | 2 927,60 zł  |
| Tester                      | 30 h × 73,19 zł                            | 2 195,70 zł  |
| **Robocizna**               | 230 h                                      | 24 323,30 zł |
| Koszty bezpośrednie         | serwer testowy 3 × 400 zł, licencja 600 zł | 1 800,00 zł  |
| Rezerwa 10%                 | 10% × (24 323,30 zł + 1 800,00 zł)         | 2 612,33 zł  |
| **Budżet kosztów projektu** |                                            | 28 735,63 zł |
| Narzut na koszty firmy 20%  | 20% × 24 323,30 zł                         | 4 864,66 zł  |
| **Koszt pełny**             |                                            | 33 600,29 zł |
| **Cena przy marży 20%**     | 33 600,29 zł ÷ 0,80, po zaokrągleniu       | 42 000,00 zł |

Narzut 20% pochodzi z danych firmy za poprzedni rok. Koszty, których nie da się przypisać do żadnego projektu, wyniosły 96 000 zł, a pensje i faktury zespołu 480 000 zł, więc każda złotówka robocizny pociągała za sobą 20 groszy kosztów firmy.

Marża i narzut na zysk to dwie różne liczby. Narzut liczy się od kosztu, marżę od ceny, a kto je pomyli, poda klientowi za niską cenę.

| Sposób              | Wzór         | Cena przy koszcie 33 600,29 zł | Zysk        |
| ------------------- | ------------ | ------------------------------ | ----------- |
| narzut 20% na koszt | koszt × 1,20 | 40 320,35 zł                   | 6 720,06 zł |
| marża 20% w cenie   | koszt ÷ 0,80 | 42 000,36 zł                   | 8 400,07 zł |

Różnica w tym projekcie to 1 680,01 zł. Przy narzucie 20% marża wynosi tylko 16,67% ceny.

## Jak zrobić budżet projektu w Excelu?

Wystarczy jeden arkusz z ośmioma kolumnami: cztery opisują plan, trzy wykonanie, a ostatnia pokazuje, ile planu już zużyto. Kolumny z wykonaniem zostają puste przy wycenie i zapełniają się w trakcie projektu.

| Kolumna | Nagłówek              | Zawartość w wierszu osoby (wiersz 2) |
| ------- | --------------------- | ------------------------------------ |
| A       | Pozycja               | rola, na przykład „Programista”      |
| B       | Godziny w planie      | 160                                  |
| C       | Koszt godziny         | 120                                  |
| D       | Kwota w planie        | `=B2*C2`                             |
| E       | Godziny przepracowane | wpisywane co tydzień                 |
| F       | Kwota wykonana        | `=E2*C2`                             |
| G       | Postęp prac           | procent oceniony przez osobę         |
| H       | Zużycie godzin        | `=E2/B2`                             |

Pod wierszami osób (tu wiersze 2–4) idą sumy i reszta budżetu. Formuły są w polskiej wersji Excela, ze średnikiem jako separatorem argumentów:

| Wiersz | Pozycja                 | Formuła w kolumnie D     |
| ------ | ----------------------- | ------------------------ |
| 5      | Robocizna               | `=SUMA(D2:D4)`           |
| 6      | Koszty bezpośrednie     | kwota z ofert dostawców  |
| 7      | Rezerwa 10%             | `=0,1*(D5+D6)`           |
| 8      | Budżet kosztów projektu | `=D5+D6+D7`              |
| 9      | Narzut na koszty firmy  | `=0,2*D5`                |
| 10     | Cena przy marży 20%     | `=ZAOKR((D8+D9)/0,8;-2)` |

Funkcja `ZAOKR` z argumentem −2 zaokrągla cenę do pełnych setek złotych. Stawki procentowe najlepiej trzymać w osobnych komórkach, na przykład rezerwę w J1, a narzut w J2. Wtedy zmiana jednej liczby przelicza cały arkusz, a formuła ma postać `=$J$1*(D5+D6)`.

![Szablon budżetu projektu w Excelu: programista 160 h po 120 zł, projektantka UX 40 h i tester 30 h po 73,19 zł, robocizna 24 323,30 zł, koszty bezpośrednie 1 800 zł, rezerwa 10% 2 612,33 zł, budżet kosztów projektu 28 735,63 zł, narzut na koszty firmy 4 864,66 zł i cena 42 000 zł przy marży 20%, z formułą każdego wiersza w kolumnie D.](/images/guides/budzet-projektu-szablon.webp)

## Jak zarządzać budżetem projektu w trakcie?

Sama liczba przepracowanych godzin niewiele mówi. 150 godzin z 230 może oznaczać projekt na dobrej drodze albo poważne opóźnienie, zależnie od tego, ile pracy jest już gotowe. Dlatego przy każdym przeglądzie zapisuje się dwie wielkości: zużycie budżetu godzin i postęp prac w procentach.

**Prognoza kosztu robocizny na koniec = koszt robocizny do dziś ÷ postęp prac**

To uproszczona wersja wzoru z metody wartości wypracowanej (EVM), w której PMI definiuje prognozę na zakończenie (EAC) jako koszt poniesiony plus koszt pozostałej pracy. Zakłada, że reszta projektu pójdzie w tym samym tempie co dotychczasowa część.

Ten sam projekt po 6 z 12 tygodni:

| Osoba           | Godziny w planie | Przepracowane | Zużycie | Kwota wykonana |
| --------------- | ---------------- | ------------- | ------- | -------------- |
| Programista     | 160              | 110           | 69%     | 13 200,00 zł   |
| Projektantka UX | 40               | 38            | 95%     | 2 781,22 zł    |
| Tester          | 30               | 2             | 7%      | 146,38 zł      |
| **Razem**       | 230              | 150           | 65%     | 16 127,60 zł   |

Zespół ocenia, że gotowe jest 55% prac. Prognoza kosztu robocizny wynosi 16 127,60 zł ÷ 0,55 = 29 322,91 zł, a w planie było 24 323,30 zł. Przekroczenie o 4 999,61 zł jest prawie dwa razy większe niż rezerwa 2 612,33 zł. Liczba godzin pokazuje to samo: 150 h ÷ 0,55 to 273 h, o 43 więcej niż plan.

Co zrobić z takim wynikiem, zależy od przyczyny:

1. **Klient dopisał wymagania.** To zmiana zakresu. Dostaje osobną wycenę, a rezerwa zostaje na ryzyka, na które była przeznaczona.
2. **Zadanie okazało się trudniejsze.** To jest ryzyko, które pokrywa rezerwa. Gdy jej nie wystarcza, przekroczenie obniża marżę albo zespół upraszcza mniej ważne części.
3. **Godziny trafiły do złego projektu.** Przed decyzją sprawdza się tytuły sesji. Pomyłka w wyborze projektu przy mierzeniu czasu zawyża jeden budżet i zaniża drugi.

Przegląd raz w tygodniu wystarcza w projektach trwających kilka miesięcy. Przy krótszych zleceniach ten sam rachunek robi się co kilka dni, bo na reakcję zostaje mniej czasu.

## Skąd brać przepracowane godziny i koszty w Firmowidzie?

Budżet powstaje w arkuszu, a liczby do kolumn z wykonaniem daje Firmowid. Godziny zespół mierzy w [czasie pracy](/funkcje/czas-pracy), wybierając projekt przy każdej sesji. Dwa ekrany odpowiadają na dwa różne pytania.

| Ekran                        | Co pokazuje                                                                           | Kiedy go używać                        |
| ---------------------------- | ------------------------------------------------------------------------------------- | -------------------------------------- |
| Projekty, widok projektu     | godziny i koszt każdej osoby w wybranym miesiącu: godziny razy jej stawka godzinowa   | w trakcie miesiąca, przy przeglądzie   |
| Analiza zawężona do projektu | przychody i koszty przypisane do projektu oraz wynagrodzenia podzielone według godzin | po zamknięciu miesiąca, do rozliczenia |

**Widok projektu.** Karty „Przepracowane godziny” i „Koszty pracowników” pokazują też zmianę względem poprzedniego miesiąca w procentach, na przykład +12%. Tabela pod kartami rozbija oba wyniki na osoby: stawka, godziny, koszt, a po kliknięciu „Pokaż sesje” także pojedyncze wpisy z tytułami. Przycisk „Pobierz CSV” zapisuje sesje miesiąca do pliku CSV z kolumnami „Użytkownik”, „Data”, „Czas trwania” i „Tytuł”, który otwiera się w Excelu obok budżetu. Z tego samego ekranu administrator otwiera raport dla klienta: jedną stronę z zadaniami i godzinami miesiąca, bez osób, stawek i kosztów, do wydruku albo zapisania jako PDF. Ekran widzi tylko administrator. Projekt przeniesiony do archiwum pokazuje sumy z całego czasu trwania z dopiskiem „Stan końcowy”.

**Analiza projektu.** Przycisk „Cała firma” obok zakładek „Podsumowanie” i „Trendy” zawęża oba widoki do wybranego projektu. Wynik projektu to jego przychody minus dwa rodzaje kosztów: wpisy przypisane do projektu i jego część wynagrodzeń. Wynagrodzenie każdej osoby dzieli się między projekty w proporcji do zapisanych godzin. Pensja z miesiąca bez godzin zostaje w wyniku firmy. Faktura kosztowa przypisana do kilku projektów dzieli się na równe części albo według procentów ustalonych z asystentem AI. Koszty firmy i podatki, w tym składki ZUS, nie są rozkładane na projekty i zostają w wyniku całej firmy. Analiza liczy tylko miesiące domknięte i faktury opłacone, a z faktury sprzedaży opłaconej częściowo wpłaconą część, co opisuje [instrukcja Podsumowania i Trendów](/pomoc/analiza-podsumowanie-i-trendy).

Z tego wynikają dwie zasady porównywania. Analiza liczy kwoty brutto, więc od faktur trzeba odjąć VAT. Nie dolicza też do projektu kosztów firmy ani składek pracodawcy, więc jej kwoty zestawia się z budżetem kosztów projektu, a nie z kosztem pełnym. Po odjęciu VAT koszt pracownika na etacie będzie niższy niż w arkuszu, bo arkusz obejmuje składki. Projekt, który w Analizie ledwo mieści się w budżecie, po doliczeniu składek już go przekracza.

**Asystent AI w ChatGPT i Claude.** Przez [połączenie MCP](/funkcje/claude-chatgpt-mcp) asystent AI czyta te same wpisy z podziałem na projekty. Można mu wkleić tabelę budżetu i zapytać, które pozycje rosną szybciej niż plan albo ile zostało z rezerwy po ostatnim miesiącu. Inne proporcje niż godziny i równy podział, na przykład rozłożenie licencji według przychodu, asystent AI policzy w rozmowie, ale nie zapisze ich w programie. Godziny całego zespołu w projekcie administrator sprawdzi w rozmowie z asystentem w aplikacji, bo przez MCP każdy widzi tylko własne sesje. Przypisywanie kosztów do projektów poleceniem w rozmowie opisuje poradnik o [kosztach firmy w projektach](/poradnik/koszty-firmy-w-projektach-ai).

Analiza i połączenie z ChatGPT i Claude są w każdym planie, także w Darmowym za 0 zł. Limit aktywnych projektów z mierzeniem czasu zależy od planu: 3 w Darmowym, 10 w Mini za 9 zł netto miesięcznie i bez limitu w planach Przedsiębiorca (29 zł) i Firma (149 zł).

## Najczęstsze pytania

### Ile procent rezerwy przyjąć w budżecie projektu?

Tyle, ile kosztują ryzyka wypisane dla tego projektu. Rezerwę liczy się od dołu: przy każdym ryzyku szacuje się dodatkowe godziny i szansę, że się zdarzy. W powtarzalnych projektach, gdzie zespół zna pracę, suma wychodzi niska. Pierwszy projekt w nowej technologii albo dla nowego klienta potrzebuje wyraźnie więcej. Procent z przykładu, 10%, jest tylko punktem wyjścia.

### Czym budżet projektu różni się od wyceny dla klienta?

Budżet mówi, ile projekt kosztuje firmę. Wycena mówi, ile zapłaci klient. Między nimi stoją narzut na koszty firmy i marża, więc klient zwykle nie widzi arkusza budżetu, tylko cenę i zakres.

### Jak budżetować projekt rozliczany za godziny?

Przy rozliczeniu godzinowym ryzyko przekroczenia ponosi głównie klient, więc budżet pilnuje przede wszystkim marży na godzinie. Stawka dla klienta musi pokryć koszt godziny, narzut i zysk. Jak wystawić fakturę na podstawie zapisanych godzin, opisuje poradnik o [fakturze za godziny pracy](/poradnik/fakturowanie-za-godziny-czas-pracy).

### Czy w koszcie godziny uwzględniać urlop pracownika?

Tak. Pensja za czas urlopu jest kosztem firmy, a w tym czasie nikt nie pracuje nad projektem. Dzielenie rocznego kosztu przez godziny po odjęciu urlopu rozkłada ten koszt na godziny przepracowane.

### Co zrobić, gdy budżet projektu jest przekroczony?

Najpierw ustalić przyczynę: zmiana zakresu, trudniejsza praca albo źle przypisane godziny. Zmiana zakresu to rozmowa z klientem o dopłacie. Przekroczenie z własnego błędu szacunku zostaje w firmie, ale poprawia następną wycenę, bo pokazuje, ile godzin naprawdę zajmuje taki projekt.

## Źródła

- [Kodeks pracy](https://isap.sejm.gov.pl/isap.nsf/DocDetails.xsp?id=WDU19740240141): art. 130 o wymiarze czasu pracy i art. 154 o wymiarze urlopu, dostęp 14.12.2026.
- [ZUS: składki na ubezpieczenia społeczne, finansowanie przez płatnika](https://www.zus.pl/firmy/rozliczenia-z-zus/skladki-na-ubezpieczenia/spoleczne), dostęp 14.12.2026.
- [ZUS: stopy procentowe składek na ubezpieczenia społeczne](https://www.zus.pl/baza-wiedzy/skladki-wskazniki-odsetki/skladki/stopy-procentowe-skladek-na-ubezpieczenia-spoleczne), dostęp 14.12.2026.
- [ZUS: składki na FP, FS i FGŚP](https://www.zus.pl/firmy/rozliczenia-z-zus/skladki-na-ubezpieczenia/fp-fs-i-fgsp), dostęp 14.12.2026.
- [ZUS: ustalanie stopy procentowej składki na ubezpieczenie wypadkowe](https://www.zus.pl/documents/10182/167567/poradnik_wypadkowe.pdf), dostęp 14.12.2026.
- [mojePPK: wpłata podstawowa pracodawcy i pracownika](https://mojeppk.pl/strefa-wiedzy/ile-wynosi-wplata-podstawowa-pracodawcy-a-ile-pracownika), dostęp 14.12.2026.
- [PMI Lexicon of Project Management Terms, wersja 5.0 ze stycznia 2026 r.](https://www.pmi.org/-/media/pmi/documents/registered/pdf/pmbok-standards/pmi-lexicon-pm-terms.pdf): definicje rezerwy na ryzyko, rezerwy zarządczej, bazowego planu kosztów i prognozy na zakończenie, dostęp 14.12.2026.
- [Kod źródłowy Firmowida](https://github.com/Alergeek-Ventures/firmowid): ekran projektu, raport dla klienta, eksport sesji do CSV, Analiza i cennik planów, stan z 29.12.2026.

_To informacja ogólna, nie porada podatkowa ani kadrowa._
