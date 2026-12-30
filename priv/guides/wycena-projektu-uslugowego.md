---
title: "Wycena usług projektowych: time and materials, fixed price, retainer"
meta_title: "Wycena usług: time and materials, fixed price, retainer"
description: "Jak wycenić projekt usługowy: estymacja godzin metodą trzech punktów, bufor, koszt godziny i marża. Przykład liczbowy dla T&M, fixed price i retainera."
published: 2027-01-03
updated: 2027-01-03
category: firma-uslugowa
read_next:
  - budzet-projektu
  - koszt-godziny-pracownika
  - fakturowanie-za-godziny-czas-pracy
---

> **Najważniejsze wnioski**
>
> - Wycena usług projektowych to cztery liczby: szacowane godziny, bufor na ryzyko, pełny koszt godziny i marża. Model rozliczenia decyduje tylko o tym, kto płaci za pomyłkę w szacunku.
> - W time and materials ryzyko godzin bierze klient, w fixed price wykonawca, a retainer rozkłada je na stały pakiet miesięczny.
> - Suma najbardziej prawdopodobnych godzin zaniża wycenę. W przykładzie z tego tekstu daje 360 godzin, a wycena z buforem 423.
> - Cena z marżą 30% to koszt podzielony przez 0,7, a nie koszt razy 1,3. Druga metoda daje marżę 23,1%.

Jak przygotować wycenę usług projektowych? Rozbić projekt na zadania, każde oszacować w trzech wariantach, dodać bufor, pomnożyć godziny przez pełny koszt godziny i doliczyć marżę. Tak samo wycenia projekty software house, agencja interaktywna i studio projektowe. Różnią się dopiero modelem rozliczenia: time and materials (T&M), fixed price albo retainer. Od tej decyzji zależy, czy przekroczenie godzin obniży zysk wykonawcy, czy podniesie rachunek klienta.

## Czym różnią się time and materials, fixed price i retainer?

Każdy model odpowiada inaczej na pytanie, co się dzieje, gdy praca zajmie więcej godzin, niż zakładał szacunek.

| Model                    | Za co płaci klient                                       | Kto ponosi ryzyko godzin               | Kiedy pasuje                                              |
| ------------------------ | -------------------------------------------------------- | -------------------------------------- | --------------------------------------------------------- |
| time and materials (T&M) | przepracowane godziny razy stawka plus koszty zewnętrzne | klient                                 | zakres zmienia się w trakcie, produkt rozwija się etapami |
| fixed price (cena stała) | uzgodniona kwota za opisany zakres                       | wykonawca                              | zakres da się spisać, a podobne projekty już powstawały   |
| retainer                 | stała kwota co miesiąc za pakiet godzin albo zadań       | dzielone: pakiet ogranicza obie strony | utrzymanie, rozwój po wdrożeniu, stała obsługa            |
| model mieszany           | T&M za analizę, cena stała za budowę, retainer potem     | rozłożone na etapy                     | nowy klient i nowy produkt                                |

Model mieszany odpowiada na najczęstszy problem ceny stałej: brak specyfikacji. Płatna analiza przedwdrożeniowa (discovery) rozliczana godzinowo daje opis zakresu, a dopiero od niego liczy się cenę budowy. Klient wie wtedy, za co płaci, a wykonawca wycenia opisany zakres.

W umowie cenę stałą nazywa się zwykle wynagrodzeniem ryczałtowym. Kodeks cywilny przy umowie o dzieło jest tu jednoznaczny: przyjmujący zamówienie „nie może żądać podwyższenia wynagrodzenia, chociażby w czasie zawarcia umowy nie można było przewidzieć rozmiaru lub kosztów prac” (art. 632 § 1). Wyjątek z § 2 dotyczy tylko rażącej straty po zmianie stosunków, której nie dało się przewidzieć, i wymaga sądu.

Inaczej działa wynagrodzenie kosztorysowe, liczone z zestawienia planowanych prac. Gdy zestawienie przygotował wykonawca, o dopłatę za prace dodatkowe może wystąpić tylko wtedy, gdy mimo należytej staranności nie mógł ich przewidzieć (art. 630 § 1). Prace dodatkowe wykonane bez zgody zamawiającego nie dają prawa do podwyżki (art. 630 § 2). Wniosek dla wyceny: każda zmiana zakresu w projekcie z ceną stałą potrzebuje pisemnej zgody klienta, zanim zespół zacznie nad nią pracować.

Umowa rozliczana godzinowo za samą pracę, bez oddania dzieła, jest zwykle umową o świadczenie usług, do której stosuje się przepisy o zleceniu (art. 750). Kwalifikację konkretnej umowy ocenia prawnik, bo zależy od jej treści, a nie od nazwy.

## Jak software house szacuje godziny projektu?

Od podziału pracy na zadania tak małe, żeby jedna osoba umiała je ocenić: ekran, integracja, moduł, raport. Szacunek „cała aplikacja w trzy miesiące” nie nadaje się do wyceny, bo nie da się go sprawdzić ani obronić w rozmowie z klientem.

Każde zadanie dostaje trzy liczby: wariant optymistyczny (O), najbardziej prawdopodobny (M) i pesymistyczny (P). Metoda pochodzi z PERT, techniki planowania opisanej w 1959 r. w czasopiśmie Operations Research. Oczekiwany czas zadania liczy się ze średniej ważonej:

**E = (O + 4 × M + P) / 6**

**σ = (P − O) / 6**

Druga liczba to odchylenie standardowe, czyli miara niepewności. Zadanie oszacowane na 30 do 52 godzin jest pewniejsze niż takie, które może zająć 90 albo 250 godzin, nawet gdy oba mają podobną wartość oczekiwaną.

Przykład: aplikacja webowa z panelem klienta i integracją z zewnętrznym API.

| Zadanie               | O (h) | M (h) | P (h) | E (h) | σ (h) |
| --------------------- | ----- | ----- | ----- | ----- | ----- |
| Analiza i makiety     | 20    | 30    | 52    | 32    | 5,3   |
| Frontend              | 80    | 110   | 200   | 120   | 20,0  |
| Backend i API         | 90    | 140   | 250   | 150   | 26,7  |
| Testy i wdrożenie     | 30    | 40    | 74    | 44    | 7,3   |
| Zarządzanie projektem | 30    | 40    | 62    | 42    | 5,3   |
| **Razem**             | 250   | 360   | 638   | 388   | 35,0  |

Suma wariantów najbardziej prawdopodobnych to 360 godzin, a suma wartości oczekiwanych 388. Różnica bierze się z asymetrii: zadanie rzadko kończy się dużo szybciej, niż zakładano, za to potrafi trwać dwa razy dłużej. Wycena oparta tylko na kolumnie M jest więc z góry zaniżona, w tym przykładzie o 28 godzin.

Odchylenia nie sumuje się wprost. Dla całego projektu liczy się pierwiastek z sumy kwadratów odchyleń zadań: √(5,33² + 20² + 26,67² + 7,33² + 5,33²) ≈ 35 godzin. Ten rachunek zakłada, że zadania są od siebie niezależne. Gdy opóźnienie backendu przesuwa też testy, rzeczywista niepewność jest większa.

## Ile bufora doliczyć do wyceny?

Bufor to zapas godzin ponad wartość oczekiwaną, dobrany do tego, jak duże ryzyko wykonawca chce wziąć na siebie. Przy założeniu rozkładu zbliżonego do normalnego:

| Godziny w wycenie  | Wzór          | W przykładzie | Szansa, że wystarczą |
| ------------------ | ------------- | ------------- | -------------------- |
| wartość oczekiwana | E             | 388 h         | ok. 50%              |
| bufor jednego σ    | E + σ         | 423 h         | ok. 84%              |
| bufor 1,645 σ      | E + 1,645 × σ | 446 h         | ok. 95%              |
| suma pesymistyczna | suma P        | 638 h         | prawie pewne         |

Przy cenie stałej rozsądny punkt wyjścia to E + σ: w przykładzie 423 godziny, czyli 35 godzin bufora ponad wartość oczekiwaną i 63 godziny ponad sumę kolumny M. Oferta wyceniona według sumy wariantów pesymistycznych zwykle przegrywa z konkurencyjnymi, bo zakłada, że wszystkie zadania pójdą źle jednocześnie.

W modelu T&M bufor nie trafia do ceny, tylko do budżetu, który klient zatwierdza. Rzetelna oferta podaje wtedy przedział, na przykład od 388 do 446 godzin, i zasadę, że po przekroczeniu górnej granicy zespół zatrzymuje się i pyta o zgodę.

Bufor nie zastępuje rezerwy na zmiany zakresu. Nowe funkcje zamówione w trakcie projektu wycenia się osobno, jako aneks albo zlecenie zmiany.

## Skąd wziąć stawkę: koszt godziny i marża

Godziny z szacunku mnoży się przez pełny koszt godziny, a nie przez stawkę z cennika konkurencji. Pełny koszt obejmuje wynagrodzenie z narzutami pracodawcy, podzielone przez godziny, które da się zafakturować, oraz udział kosztów firmy. Szczegółowo ten rachunek opisuje poradnik o [rentowności projektu w firmie usługowej](/poradnik/rentownosc-projektu-firma-uslugowa). Tu wystarczy wersja skrócona.

W przykładzie programista ma umowę o pracę z wynagrodzeniem 11 000 zł brutto. Składki po stronie pracodawcy w 2026 i 2027 r. to 9,76% emerytalnej, 6,50% rentowej, 1,67% wypadkowej (stopa płatnika zgłaszającego do 9 ubezpieczonych), 2,45% na Fundusz Pracy z Funduszem Solidarnościowym i 0,10% na FGŚP. Z wpłatą podstawową do PPK, 1,50%, miesięczny koszt rośnie do 13 417,80 zł, a roczny do 161 013,60 zł. Przy 1 300 godzinach zafakturowanych w roku daje to 123,86 zł za godzinę. Po doliczeniu 10% na koszty firmy, czyli biuro, programy i sprzedaż, pełny koszt godziny wynosi 136,24 zł, w zaokrągleniu 136 zł.

Marżę dolicza się do pełnego kosztu i tu najłatwiej o błąd. Marża to udział zysku w cenie, a narzut to procent dodany do kosztu:

**cena = koszt / (1 − marża)**

| Metoda                        | Rachunek     | Stawka    | Rzeczywista marża |
| ----------------------------- | ------------ | --------- | ----------------- |
| narzut 30% na koszt           | 136 zł × 1,3 | 176,80 zł | 23,1%             |
| marża 30% w cenie             | 136 zł / 0,7 | 194,29 zł | 30,0%             |
| stawka w ofercie, zaokrąglona | 195 zł       | 195,00 zł | 30,3%             |

Różnica 17,49 zł na godzinie daje przy 388 godzinach 6 786 zł zysku, który znika tylko przez pomylenie marży z narzutem.

## Przykład: ta sama aplikacja w trzech modelach

Dane wejściowe z poprzednich sekcji: wartość oczekiwana 388 godzin, bufor do 423 godzin, pełny koszt godziny 136 zł, docelowa marża 30%. Kwoty netto.

**Fixed price.** Cena to 423 h × 136 zł / 0,7 = 82 182,86 zł, w ofercie zaokrąglona do 82 200 zł netto, czyli 101 106 zł brutto z VAT 23%.

**Time and materials.** Stawka 195 zł za godzinę, z szacunkiem 388 godzin i przedziałem do 446 godzin w ofercie.

Wynik wykonawcy zależy od tego, ile godzin projekt naprawdę zajmie:

| Faktyczne godziny | Koszt pracy | Zysk przy cenie stałej | Marża ceny stałej | Zysk w T&M | Marża T&M |
| ----------------- | ----------- | ---------------------- | ----------------- | ---------- | --------- |
| 360 (suma M)      | 48 960 zł   | 33 240 zł              | 40,4%             | 21 240 zł  | 30,3%     |
| 388 (oczekiwane)  | 52 768 zł   | 29 432 zł              | 35,8%             | 22 892 zł  | 30,3%     |
| 423 (z buforem)   | 57 528 zł   | 24 672 zł              | 30,0%             | 24 957 zł  | 30,3%     |
| 638 (suma P)      | 86 768 zł   | −4 568 zł              | −5,6%             | 37 642 zł  | 30,3%     |

Cena stała nagradza zespół, który szacuje trafnie i pracuje sprawnie, ale w najgorszym wariancie przynosi stratę. T&M daje stałą marżę na godzinie, a cały rozrzut kosztów przenosi na klienta, który przy 638 godzinach zapłaciłby 124 410 zł zamiast 75 660 zł.

**Retainer po wdrożeniu.** Utrzymanie i drobny rozwój w pakiecie 20 godzin miesięcznie za 3 700 zł, czyli 185 zł za godzinę. To mniej niż w T&M, bo stały pakiet zapewnia przychód także w miesiącach, w których klient zgłasza mniej pracy. Godziny ponad pakiet kosztują 195 zł, a niewykorzystane nie przechodzą na kolejny miesiąc.

| Miesiąc                  | Przychód | Koszt pracy | Zysk     | Marża |
| ------------------------ | -------- | ----------- | -------- | ----- |
| klient wykorzystał 12 h  | 3 700 zł | 1 632 zł    | 2 068 zł | 55,9% |
| klient wykorzystał 20 h  | 3 700 zł | 2 720 zł    | 980 zł   | 26,5% |
| 26 h: pakiet i 6 h ponad | 4 870 zł | 3 536 zł    | 1 334 zł | 27,4% |

Zasada przenoszenia godzin to część ceny retainera. Gdy niewykorzystane godziny przechodzą na kolejny miesiąc bez limitu, pakiet zamienia się w przedpłatę za T&M ze zniżką.

![Trzy modele wyceny tej samej aplikacji: fixed price 82 200 zł netto daje 29 432 zł zysku przy 388 godzinach i 4 568 zł straty przy 638, time and materials po 195 zł za godzinę daje 22 892 zł i 37 642 zł, a retainer 3 700 zł miesięcznie za 20 godzin daje 980 zł zysku przy pełnym pakiecie i 2 068 zł przy 12 godzinach.](/images/guides/wycena-projektu-uslugowego-modele.webp)

## Jak sprawdzić wycenę po zakończeniu projektu?

Wycena poprawia się tylko wtedy, gdy po projekcie ktoś porówna ją z wykonaniem: godziny z szacunkiem zadanie po zadaniu i koszt pracy z ceną. Bez tego zespół powtarza te same błędy, bo nie wie, które zadania niedoszacowuje.

W Firmowidzie godziny zbiera [czas pracy w projektach](/funkcje/czas-pracy). Sesja czasu pracy ma tytuł, projekt i czas trwania, a projekt ma klienta i listę osób, które mogą w nim mierzyć czas. Sesje zatytułowane tak jak zadania z wyceny, na przykład „Backend i API”, pozwalają po projekcie zsumować godziny w tym samym podziale, w jakim powstał szacunek. Plik CSV projektu ma osobę, datę, czas trwania i tytuł każdej sesji. Przy rozliczeniu godzinowym przydaje się też raport dla klienta: jedna strona z zadaniami i godzinami miesiąca, bez osób, stawek i kosztów, do wydruku albo zapisania jako PDF.

Koszt pracy w projekcie to godziny każdej osoby razy jej stawka. Stawka jest zapisana z datą, od której obowiązuje, a widok projektu bierze tę z końca danego miesiąca, więc późniejsza podwyżka nie zmienia kosztu wcześniejszych miesięcy. Koszt spisz przed archiwizacją, bo projekt w archiwum przelicza wszystkie godziny po obecnych stawkach.

Wynik projektu pokazuje [Analiza](/funkcje/analiza). Po zawężeniu do jednego projektu zestawia:

| Pozycja                | Skąd w wyniku projektu                                                                     |
| ---------------------- | ------------------------------------------------------------------------------------------ |
| przychód               | opłacone faktury sprzedaży przypisane do projektu, przy częściowej zapłacie wpłacona część |
| koszty bezpośrednie    | faktury kosztowe i wydatki przypisane do projektu, np. podwykonawca albo licencja          |
| wynagrodzenia          | przelewy wynagrodzeń podzielone według godzin z czasu pracy                                |
| koszty firmy i podatki | poza wynikiem projektu, w wyniku całej firmy                                               |

Analiza pokazuje kwoty brutto, a wycena jest zwykle netto, więc przed porównaniem trzeba odjąć VAT. Ostatni wiersz tabeli ma znaczenie przy porównaniu z wyceną. Do projektu trafia przelew na konto pracownika, a ZUS i podatek od jego pensji zostają w wyniku firmy, tak samo jak biuro i programy. Wynik projektu w Analizie jest więc wyższy niż zysk z wyceny. Żeby je porównać, odejmij od niego składki i podatek od wynagrodzeń oraz udział w kosztach firmy, w przykładzie 12,39 zł na godzinie, czyli ok. 4 800 zł przy 388 godzinach.

Pensja pracownika, który nie zapisał godzin w danym miesiącu, nie trafia do żadnego projektu i zostaje w wyniku firmy. Gdy zespół nie mierzy czasu rzetelnie, koszt pracy w projekcie przestaje odpowiadać rzeczywistości, a porównanie z wyceną traci sens.

Faktura kosztowa przypisana do kilku projektów dzieli się na równe części albo według procentów, które zapisze asystent AI. Rozłożenie kosztów całej firmy na projekty, na przykład według godzin, asystent AI liczy w rozmowie: [plugin Firmowida w ChatGPT](/funkcje/chatgpt) albo Claude podłączony przez MCP. Taki rachunek nie zmienia zapisów w programie. Przykładowe polecenia:

- „Policz wynik projektu Platforma z kwot netto od marca do sierpnia i porównaj z wyceną 82 200 zł netto.”
- „Rozłóż koszty firmy z tego okresu na projekty proporcjonalnie do wynagrodzeń i podaj wynik Platformy po tym podziale.”
- „Która kategoria kosztów projektu Platforma była najwyższa i od których kontrahentów pochodzi?”

Przez MCP asystent AI widzi wynagrodzenia już podzielone na projekty, ale sesje czasu pracy tylko zalogowanej osoby. Godziny całego zespołu w projekcie są w widoku projektu i w pliku CSV, a administrator zapyta o nie także asystenta w aplikacji. Plan Darmowy obejmuje 3 aktywne projekty, Mini za 9 zł netto miesięcznie 10, a plany od Przedsiębiorcy za 29 zł netto miesięcznie nie mają limitu projektów. Jak poukładać koszty, żeby wynik projektu był wiarygodny, opisuje poradnik o [kosztach firmy w projektach](/poradnik/koszty-firmy-w-projektach-ai).

## Najczęstsze pytania

### Jak wycenić projekt bez specyfikacji?

Podzielić go na etapy. Pierwszy etap, analizę wymagań i makiety, rozliczyć godzinowo albo za stałą niewielką kwotę. Jego wynikiem jest lista zadań, którą da się oszacować metodą trzech punktów. Cenę stałą na budowę podaje się dopiero na podstawie tej listy.

### Czy cenę stałą można podnieść w trakcie projektu?

Za dodatkowy zakres tak, jeśli klient go zamówi i zaakceptuje wycenę zmiany. Za ten sam zakres, który okazał się pracochłonniejszy, przy wynagrodzeniu ryczałtowym zwykle nie: art. 632 Kodeksu cywilnego dopuszcza zmianę tylko przy rażącej stracie po nieprzewidywalnej zmianie stosunków i tylko przez sąd.

### Czym różni się marża od narzutu?

Marża to zysk podzielony przez cenę, narzut to zysk podzielony przez koszt. Ten sam zysk 40 zł przy koszcie 100 zł i cenie 140 zł to 40% narzutu i 28,6% marży.

### Czy estymacja w story pointach nadaje się do wyceny?

Do planowania pracy zespołu tak, do ceny dopiero po przeliczeniu na godziny. Klient płaci złotówkami, więc punkty trzeba zamienić na godziny według tempa zespołu z poprzednich projektów, a potem dodać bufor jak przy każdej innej estymacji.

### Jak często aktualizować koszt godziny?

Przy każdej zmianie wynagrodzeń i co najmniej raz w roku, gdy zmieniają się składki i koszty firmy. Stawka w ofercie liczona z zeszłorocznego kosztu obniża marżę bez żadnej zmiany w samym projekcie.

### Czy retainer to to samo co abonament?

Podobnie wygląda na fakturze, ale różni się zobowiązaniem. Abonament to zwykle stała usługa, na przykład hosting. Retainer rezerwuje czas zespołu, więc umowa musi określić liczbę godzin, czas reakcji i los godzin niewykorzystanych.

## Źródła

- [Kodeks cywilny, t.j. Dz. U. z 2026 r. poz. 795](https://isap.sejm.gov.pl/isap.nsf/DocDetails.xsp?id=WDU19640160093), art. 628 do 632 i 750, dostęp 14.12.2026.
- [ZUS: finansowanie składek na ubezpieczenia społeczne](https://www.zus.pl/pl/pracujacy/system-ubezpieczen-spolecznych-w-polsce/finansowanie-skladek-na-ubezpieczenia-spoleczne), podział składek między pracownika i płatnika, dostęp 14.12.2026.
- [ZUS: wysokość składek na ubezpieczenia społeczne](https://www.zus.pl/baza-wiedzy/skladki-wskazniki-odsetki/skladki/wysokosc-skladek-na-ubezpieczenia-spoleczne), stopy na 2026 r., w tym wypadkowa 1,67% i Fundusz Pracy z Funduszem Solidarnościowym 2,45%, dostęp 14.12.2026.
- [ZUS: składki na FP, FS i FGŚP](https://www.zus.pl/firmy/rozliczenia-z-zus/skladki-na-ubezpieczenia/fp-fs-i-fgsp), składka na FGŚP 0,10%, dostęp 14.12.2026.
- [ZUS: PPK od 1 lipca 2019 r.](https://www.zus.pl/-/ppk-od-1-lipca-2019-r-), wpłata podstawowa pracodawcy 1,5% wynagrodzenia, dostęp 14.12.2026.
- [Malcolm, Roseboom, Clark, Fazar: Application of a Technique for Research and Development Program Evaluation, Operations Research 7(5), 1959, s. 646 do 669](https://doi.org/10.1287/opre.7.5.646), dostęp 14.12.2026.
- [Kod źródłowy Firmowida](https://github.com/Alergeek-Ventures/firmowid) (AGPL-3.0): czas pracy, raport dla klienta, stawki godzinowe i Analiza, stan z 29.12.2026.

_Przykłady liczbowe służą do nauki metody. Przed podpisaniem umowy z klientem jej postanowienia o wynagrodzeniu ocenia prawnik._
