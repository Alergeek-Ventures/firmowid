---
title: "Ile odłożyć na podatki i ZUS: prognoza w Firmowidzie"
description: "Jak Firmowid prognozuje VAT, zaliczki PIT i CIT oraz ZUS w JDG, spółce cywilnej i sp. z o.o.: jak liczy, skąd zna ustawienia i co z prognozą zrobić."
published: 2026-12-14
updated: 2026-12-31
category: bank-i-platnosci
read_next:
  - metoda-kasowa-ksef
  - rentownosc-firmy-chatgpt-claude
  - program-do-faktur-z-bankiem
---

> **Najważniejsze wnioski**
>
> - Firmowid prognozuje VAT, zaliczki na PIT albo CIT i ZUS z faktur i przelewów, które już ma, z kwotą i terminem każdej płatności.
> - Ustawienia podatkowe podpowiada sam, z tytułów przelewów na mikrorachunek podatkowy i do ZUS.
> - Prognoza sięga do końca drugiego miesiąca po bieżącym i trafia na listę transakcji jako oczekiwane płatności.
> - Ten sam wynik zwraca narzędzie `forecast_taxes` w ChatGPT i Claude, z rozbiciem na liczby, z których wynika kwota.

Ile odłożyć na podatki i ZUS? Firmowid odpowiada na to pytanie bez arkusza i bez ręcznego liczenia. Z faktur sprzedaży i kosztowych, przelewów z banku i ustawień podatkowych firmy wylicza każdą płatność do urzędu skarbowego i ZUS osobno: VAT za okres, zaliczkę na podatek dochodowy i składki każdego wspólnika. Obsługuje jednoosobową działalność, spółkę cywilną i spółkę z o.o., a większość ustawień odczytuje z historii przelewów.

## Jak działa prognoza podatków w Firmowidzie?

| Płatność                 | Dla kogo                             | Jak często                 | Termin                        |
| ------------------------ | ------------------------------------ | -------------------------- | ----------------------------- |
| VAT                      | czynny podatnik VAT                  | co miesiąc albo co kwartał | 25. dzień miesiąca po okresie |
| zaliczka na PIT          | każdy wspólnik JDG i spółki cywilnej | co miesiąc albo co kwartał | 20. dzień miesiąca po okresie |
| zaliczka na CIT          | sp. z o.o.                           | co miesiąc albo co kwartał | 20. dzień miesiąca po okresie |
| ZUS z własnymi składkami | każdy wspólnik JDG i spółki cywilnej | co miesiąc                 | 20. dzień następnego miesiąca |
| ZUS spółki z o.o.        | sp. z o.o.                           | co miesiąc                 | 15. dzień następnego miesiąca |

Każda pozycja ma okres, kwotę w złotych, termin, opis i rozbicie na liczby, z których powstała. Termin, który wypada w sobotę, niedzielę albo święto, Firmowid przesuwa na następny dzień roboczy. W spółce cywilnej podatek i składki liczone są dla każdego wspólnika osobno, według jego udziału.

**VAT.** Od VAT z faktur sprzedaży Firmowid odejmuje VAT z faktur kosztowych z tego samego okresu. Nadwyżkę z wcześniejszych okresów odlicza najpierw, a zwrot VAT, który urząd przelał na konto, pomniejsza tę nadwyżkę. Okres z większym VAT naliczonym niż należnym daje 0 zł i przenosi różnicę dalej.

**Zaliczka na PIT albo CIT.** Liczona narastająco od 1 stycznia, zgodnie z przepisami. Przychód to faktury sprzedaży netto oraz wpływy bez faktury, które trafiły do kategorii przychodu. Koszty to faktury kosztowe netto, przelewy wynagrodzeń i wydatki bez faktury z kategorią kosztu. W PIT Firmowid odejmuje jeszcze składki społeczne i zdrowotną, a od podatku za cały rok do tej pory odlicza zaliczki z wcześniejszych miesięcy.

**ZUS.** Składki wspólnika: emerytalna, rentowa, wypadkowa, chorobowa, Fundusz Pracy i zdrowotna, policzone od podstaw i stawek na dany rok, każda osobno w rozbiciu. Gdy kwoty na nowy rok nie są jeszcze ogłoszone, Firmowid liczy z kwot poprzedniego roku i zaznacza w rozbiciu, że to szacunek. ZUS spółki z o.o. oraz zaliczki uproszczone na CIT przewiduje z dotychczasowych wpłat, bez wyliczenia z dokumentów.

Faktura kosztowa bez kwoty VAT nie daje VAT do odliczenia, a do kosztów wchodzi w kwocie brutto. Rozbicie podaje liczbę takich faktur w okresie.

### Bieżący miesiąc i dwa kolejne

Miesiąc, który jeszcze trwa, ma dopiero część faktur. Firmowid dolicza do nich typową resztę miesiąca, wyliczoną z trzech poprzednich miesięcy. Tak samo powstają kwoty za kolejne miesiące, aż do końca drugiego miesiąca po bieżącym. W rozbiciu widać, ile kwoty to dokumenty, a ile przewidywanie: `projected_output_vat` i `projected_input_vat` przy VAT, `projected_revenue` i `projected_costs` przy podatku dochodowym.

### Gdy faktury nie zgadzają się z wpłatami

Firmowid porównuje swoje wyliczenia z tym, co firma faktycznie wpłaciła w trzech ostatnich okresach. Gdy różnią się ponad półtora raza, a kwota nadchodzącej płatności odbiega tak samo od mediany tych wpłat, przyjmuje medianę zamiast wyliczenia z dokumentów. Chroni to przed nierealnymi kwotami, gdy część faktur nie trafia do Firmowida albo ustawienia są błędne. PIT i ZUS właściciela są tak korygowane tylko w jednoosobowej działalności. W rozbiciu zostają obie liczby: kwota z dokumentów i typowa wpłata.

Rok bez zapisanych ustawień korzysta z ustawień ostatniego zapisanego roku. Gdy firma nie zapisała żadnego roku, okres VAT Firmowid bierze z przelewów, a PIT, CIT i ZUS przewiduje z samych wpłat, bez rozbicia.

## Jak ustawić kartę „Podatki i ZUS”?

Karta jest w ustawieniach, w danych firmy. Najpierw wybiera się „Formę prawną”: „Działalność jednoosobowa”, „Spółka cywilna” albo „Sp. z o.o.”. Potem dla każdego „Roku podatkowego” zapisuje się osobny zestaw ustawień, bo forma opodatkowania czy wariant ZUS mogą zmienić się od stycznia.

| Pole              | Opcje                                                                                 | Dotyczy              |
| ----------------- | ------------------------------------------------------------------------------------- | -------------------- |
| Rozliczenie VAT   | „Miesięcznie”, „Co kwartał” albo brak, gdy firma nie jest podatnikiem VAT             | wszystkich           |
| Stawka CIT        | „9% – mały podatnik” albo „19%”                                                       | sp. z o.o.           |
| Zaliczki na CIT   | „Zaliczki co miesiąc”, „Co kwartał”, „Uproszczone”                                    | sp. z o.o.           |
| Wspólnicy         | osoba z zespołu i jej udział w procentach                                             | JDG i spółka cywilna |
| Podatek dochodowy | „Skala”, „Liniowy 19%”, „Ryczałt” ze „Stawką ryczałtu”                                | każdy wspólnik       |
| Zaliczki na PIT   | „Miesięcznie” albo „Co kwartał”                                                       | każdy wspólnik       |
| ZUS               | „Ulga na start”, „Preferencyjny”, „Mały ZUS Plus”, „Pełny”, „Bez składek społecznych” | każdy wspólnik       |
| Chorobowe         | włączone albo wyłączone                                                               | każdy wspólnik       |
| Składka wypadkowa | stawka w procentach                                                                   | firma                |

Wspólników wybiera się z zespołu, a ich udziały muszą dać razem 100%. W JDG jest jeden wspólnik, czyli właściciel, ze 100% udziału.

### Podpowiedzi z przelewów

Większości pól nie trzeba wypełniać ręcznie. Przelew na mikrorachunek podatkowy ma w tytule symbol formularza i okres, na przykład `26M04 VAT` za kwiecień albo `26K01` za pierwszy kwartał. Firmowid czyta te tytuły i podpowiada okres VAT, częstotliwość zaliczek i formę podatku dochodowego.

W JDG z zapisanym właścicielem podpowiada więcej. Wariant ZUS i chorobowe dobiera tak, żeby składki zgadzały się co do grosza z kwotą przelewaną co miesiąc do ZUS. Rozpoznaje w ten sposób ZUS preferencyjny, pełny i brak składek społecznych. „Ulgi na start” i „Małego ZUS Plus” nie podpowiada. Przy ryczałcie szuka stawki, przy której zaliczki zgadzają się z przelewami z dokładnością do złotówki.

Podpowiedź pojawia się, gdy dwa okresy wskazują to samo, a żadne inne ustawienie nie pasuje równie często. Pola są wtedy wypełnione i podpisane „Na podstawie transakcji”, a zatwierdza się je jednym przyciskiem. Gdy przelewy przeczą zapisanym ustawieniom, Firmowid też to sygnalizuje. Od 1 stycznia Skrzynka proponuje zapisanie zeszłorocznych ustawień na nowy rok jednym kliknięciem i wypisuje, co zapisze. Do karty odsyła tylko wtedy, gdy ustawienia mogły się zmienić, na przykład przy innej formie prawnej albo uldze w ZUS z limitem czasu.

## Co można zrobić z prognozą?

**Planować przelewy.** Prognoza trafia na listę transakcji jako oczekiwane płatności z kwotą i terminem. Nie zmienia salda konta, a przy kilku wspólnikach każda płatność ma nazwisko osoby, której dotyczy.

**Pilnować terminów.** Firmowid przelicza prognozę codziennie, od razu po zapisaniu ustawień i około minuty po nowej fakturze, przelewie czy zmianie kategorii. Skrzynka pokazuje podatki i ZUS od tygodnia przed terminem, z kwotą i datą płatności. Po dopasowaniu przelewu do urzędu skarbowego albo ZUS oczekiwana płatność się zamyka. Gdy przelewu nie widać, Skrzynka o niego pyta.

**Wpisać kwotę od księgowej.** Gdy biuro księgowe poda dokładną kwotę podatku albo składek, asystent AI zapisze ją w miejsce szacunku. Prognoza takiej kwoty już nie zmienia.

**Pytać w ChatGPT i Claude.** Prognozę zwraca narzędzie `forecast_taxes` przez MCP, w każdym planie, także Darmowym, osobom z rolą admin. Po podłączeniu [pluginu w ChatGPT](/funkcje/chatgpt) albo [Claude](/pomoc/podlaczenie-claude-chatgpt) sprawdzają się pytania takie jak:

- „Ile mam odłożyć na podatki i ZUS do końca stycznia?”
- „Dlaczego zaliczka za listopad jest wyższa niż za październik?”
- „Ile z VAT-u za grudzień to faktury, a ile przewidywanie?”
- „Jakie ustawienia podatkowe wynikają z moich przelewów?”

Asystent AI widzi rozbicie każdej kwoty, więc tłumaczy ją liczbami: przychodem, kosztami, składkami i wcześniejszymi zaliczkami. Narzędzie `suggest_tax_settings` zwraca podpowiedzi z przelewów, `list_tax_years` zapisane ustawienia, a `list_tax_payments` podaje, ile w danym miesiącu zostało do zapłaty i czy przelew widać już w banku. Żadne z nich niczego w Firmowidzie nie zmienia. Ustawienia roku zapisuje administrator na karcie „Podatki i ZUS” albo w rozmowie z asystentem w aplikacji, po zatwierdzeniu karty ze zmianą.

![Prognoza podatków i ZUS w Firmowidzie: VAT do 25. dnia miesiąca po okresie, zaliczka na PIT albo CIT do 20., ZUS wspólnika do 20., a spółki z o.o. do 15., ustawienia rozpoznane z tytułów przelewów, a przy niepełnych dokumentach mediana trzech ostatnich wpłat.](/images/guides/prognoza-podatkow-jdg-spolka.webp)

## Czego prognoza nie uwzględnia?

To szacunek do planowania pieniędzy, a nie deklaracja. Prognoza pomija amortyzację, ulgi i straty z poprzednich lat i nie wyłącza wydatków, które nie są kosztami uzyskania przychodu. W VAT nie uwzględnia odwrotnego obciążenia, ulgi na złe długi ani podatku od marży ze sprzedaży w procedurze marży, o czym mówi opis takiej płatności. Nie obejmuje zeznania rocznego ani podatków pobieranych od wynagrodzeń, czyli PIT-4.

Wpływy bez faktury wchodzą do przychodu w kwocie brutto, więc u czynnego podatnika VAT zawyżają przychód o zawarty w nich VAT. VAT od takiej sprzedaży nie jest prognozowany.

## Najczęstsze pytania

### Czy prognoza zastępuje biuro księgowe?

Nie. Biuro księgowe składa deklaracje i odpowiada za rozliczenie. Prognoza pokazuje, ile pieniędzy trzeba mieć na koncie przed terminem.

### Czy wszystkie ustawienia trzeba wpisać ręcznie?

Nie. Po kilku miesiącach przelewów Firmowid sam wypełnia większość pól. Wystarczy je zatwierdzić.

### Czy prognoza działa, gdy faktury powstają w innym programie?

Tak. Faktury z KSeF Firmowid pobiera sam, niezależnie od tego, gdzie zostały wystawione. Gdy dokumentów brakuje, kwotą staje się mediana ostatnich wpłat.

### Kiedy kwota w prognozie się zmienia?

Po każdej nowej fakturze, przelewie, zmianie kategorii albo ustawień i raz dziennie. Kwoty wpisanej ręcznie prognoza nie zmienia.

## Źródła

- [Ustawa o podatku od towarów i usług (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 103, dostęp 9.12.2026.
- [Ustawa o podatku dochodowym od osób fizycznych (Dz.U. 2026 poz. 592)](https://api.sejm.gov.pl/eli/acts/DU/2026/592/text.pdf), art. 44, dostęp 9.12.2026.
- [Ustawa o podatku dochodowym od osób prawnych (Dz.U. 2026 poz. 554)](https://api.sejm.gov.pl/eli/acts/DU/2026/554/text.pdf), art. 25, dostęp 9.12.2026.
- [Ustawa o systemie ubezpieczeń społecznych (Dz.U. 2026 poz. 1474)](https://api.sejm.gov.pl/eli/acts/DU/2026/1474/text.pdf), art. 47, dostęp 9.12.2026.
- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp), opis `forecast_taxes`, `suggest_tax_settings` i `list_tax_payments`, dostęp 29.12.2026.

_To informacja ogólna, nie porada podatkowa._
