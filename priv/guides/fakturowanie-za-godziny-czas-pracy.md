---
title: "Faktura za godziny pracy: jak ją wystawić w KSeF"
description: "Faktura za godziny ma pozycję z jednostką godz., liczbą godzin i stawką. Jak wpisać niepełną godzinę, kiedy ją wystawić i co z raportem godzin w KSeF."
published: 2026-11-12
updated: 2026-12-30
category: firma-uslugowa
read_next:
  - wycena-projektu-uslugowego
  - rentownosc-projektu-firma-uslugowa
  - ewidencja-godzin-umowa-zlecenie
  - koszty-posrednie-projektu
---

Kiedyś zbieraliśmy czas pracy w Excelu i w kilku innych narzędziach, a potem ręcznie przypisywaliśmy godziny do projektów. Teraz każdy pracownik ma w Firmowidzie przypisane projekty. Wybiera projekt, klika „Start” i licznik mierzy czas w tym projekcie. Projekt można zmienić w trakcie pracy.

W widoku projektu widać, ile godzin przepracowała każda osoba. Z tych godzin korzystamy przy wystawianiu faktury. Wpisujemy je sami albo prosimy asystenta AI w aplikacji, który przygotowuje szkic z liczbą godzin i stawką. Szkic można poprawić, a do KSeF faktura trafia dopiero po naszym potwierdzeniu.

Klient dostaje fakturę, a osobno zestawienie godzin projektu, które Firmowid generuje jako PDF. Klienci doceniają, że dokładnie rozliczamy czas pracy nad ich projektami.

## Jak wystawić fakturę za godziny pracy?

Godziny wpisuje się w pozycji faktury tak samo jak każdą inną usługę.

| Co                   | Pole w FA(3) | Opis w schemacie                                                   |
| -------------------- | ------------ | ------------------------------------------------------------------ |
| Nazwa usługi         | P_7          | „Nazwa (rodzaj) towaru lub usługi”                                 |
| Jednostka, np. godz. | P_8A         | „Miara dostarczonych towarów lub zakres wykonanych usług”          |
| Liczba godzin        | P_8B         | „Ilość (liczba) dostarczonych towarów lub zakres wykonanych usług” |
| Stawka za godzinę    | P_9A         | „cena jednostkowa netto”                                           |

Liczba godzin nie musi być całkowita. Schemat opisuje to pole tak: „Wartość numeryczna 22 znaki max, w tym 6 po przecinku”.

## Jak wpisać niepełną godzinę?

| Czas pracy     | Na fakturze |
| -------------- | ----------- |
| 15 minut       | 0,25 godz.  |
| 30 minut       | 0,5 godz.   |
| 45 minut       | 0,75 godz.  |
| 1 godz. 20 min | 1,33 godz.  |

## Czy do faktury w KSeF można dołączyć raport godzin?

Nie jako PDF. Ministerstwo Finansów: „Faktura w KSeF musi mieć format pliku XML. Dlatego nie można dołączyć PDF czy Worda”. O protokołach odbioru: „Protokoły odbioru nadal będą przekazywane poza KSeF”. Pliki PDF według MF „można oczywiście przekazywać kontrahentom, ale tylko poza systemem KSeF”. KSeF przyjmuje jedynie załącznik zapisany w samym pliku XML, po wcześniejszym zgłoszeniu w e-Urzędzie Skarbowym. Zwykłe zestawienie godzin prościej wysłać klientowi osobno.

O dopiskach na fakturze: „Dodatkowe informacje na fakturze będzie można zamieścić w polu DodatkowyOpis lub polu StopkaFaktury (zawiera ono maksymalnie 3500 znaków)”. O polu DodatkowyOpis ministerstwo pisze też: „Dane te mogą być podawane w odniesieniu do konkretnego wiersza faktury lub w odniesieniu do faktury jako całości”.

## Kiedy wystawić fakturę za godziny?

Serwis Biznes.gov.pl: „Fakturę wystawia się nie wcześniej niż 60. dnia przed dokonaniem dostawy towaru lub wykonaniem usługi, ale nie później niż 15. dnia miesiąca następującego po miesiącu, w którym dokonano dostawy lub wykonano usługę”.

Miesiąc rozliczenia ma w schemacie FA(3) własny element OkresFa, czyli „Okres, którego dotyczy faktura”.

## Godziny w Firmowidzie

Licznik czasu w [Firmowidzie](/funkcje/czas-pracy) działa w projekcie. Wpisujesz tytuł w polu „Nad czym pracujesz?”, wybierasz projekt i klikasz „Start”. Pominięte godziny dopisujesz wpisem ręcznym z datą i godzinami „od” i „do”.

| Krok            | Gdzie           | Co                                                           |
| --------------- | --------------- | ------------------------------------------------------------ |
| Zmierz czas     | Czasośledź      | licznik albo wpis ręczny w projekcie klienta                 |
| Sprawdź godziny | widok projektu  | godziny każdej osoby w wybranym miesiącu                     |
| Wystaw fakturę  | kreator faktury | pozycja z jednostką „godz.”, liczbą godzin i stawką          |
| Wyślij raport   | widok projektu  | zestawienie godzin dla klienta w PDF albo lista wpisów w CSV |

Zestawienie w PDF podaje obie firmy z NIP, okres, zadania z czasem pracy i sumę, także w godzinach dziesiętnych. W kreatorze faktury jednostka to „szt.” albo „godz.”. Plan Darmowy obejmuje czas pracy w 3 projektach.

Fakturę za godziny przygotuje też asystent AI w aplikacji albo Claude i ChatGPT podłączone przez MCP. Claude i ChatGPT czytają przez MCP tylko godziny osoby, która je podłączyła, więc godziny zespołu trzeba podać w rozmowie. W obu przypadkach faktura trafia do KSeF dopiero po Twoim potwierdzeniu.

## Inne programy

| Program               | Czas pracy w projektach | KSeF | Faktura przez asystenta AI |
| --------------------- | ----------------------- | ---- | -------------------------- |
| Firmowid              | tak                     | tak  | tak, po potwierdzeniu      |
| Fakturownia           | w module Zadania        | tak  | MCP do odczytu             |
| inFakt                | nie                     | tak  | MCP w płatnym planie       |
| Kadromierz, RCPonline | tak                     | nie  | nie                        |

Serwer MCP Firmowida jest dostępny w każdym planie, także w [Darmowym](/cennik). Więcej o łączeniu programu z asystentem AI: [faktury w KSeF z ChatGPT i Claude](/funkcje/claude-chatgpt-mcp) oraz [plugin Firmowida w ChatGPT](/funkcje/chatgpt).

![Porównanie programów: Firmowid ma czas pracy w projektach, KSeF i fakturę przez asystenta AI po potwierdzeniu. Fakturownia ma KSeF i czas pracy w module Zadania, inFakt ma KSeF i MCP, ale nie czas pracy w projektach. Kadromierz i RCPonline mają czas pracy, ale nie KSeF.](/images/guides/faktura-za-godziny-czas-pracy-programy.webp)

## Źródła

- [Firmowid: kod źródłowy](https://github.com/Alergeek-Ventures/firmowid) (AGPL-3.0), moduły czasu pracy, faktur i MCP, stan 29.12.2026.
- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/) (wersja z 10.11.2026), dostęp 24.11.2026.
- Struktura logiczna FA(3), opisy pól P_7, P_8A, P_8B, P_9A i elementu OkresFa (schemat MF).
- [Biznes.gov.pl: Jak wystawiać faktury VAT](https://www.biznes.gov.pl/pl/portal/00239) (aktualizacja 01.07.2026), dostęp 24.11.2026.
- Cenniki i opisy funkcji Fakturowni, inFaktu, Kadromierza i RCPonline, stan na listopad 2026.
