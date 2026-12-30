---
title: "Termin płatności w KSeF: od kiedy liczyć i jak go zmienić"
description: "Termin płatności faktury z KSeF: od kiedy go liczyć, pola Termin i TerminOpis w FA(3), brak terminu, zmiana terminu korektą i to, co dzieje się po wpłacie."
published: 2026-12-19
updated: 2026-12-29
category: ksef-w-praktyce
read_next:
  - nieoplacone-faktury-asystent-ai
  - jeden-przelew-za-kilka-faktur
  - metoda-kasowa-ksef
---

> **Najważniejsze wnioski**
>
> - Faktura z KSeF jest otrzymana w dniu nadania numeru KSeF, więc termin opisany jako „14 dni od otrzymania” biegnie od tej daty.
> - Termin płatności nie musi być na fakturze. Jeśli jest, w FA(3) trafia jako data (pole Termin) albo opis (TerminOpis).
> - Termin faktury wysłanej do KSeF zmienia tylko faktura korygująca od sprzedawcy. Noty korygującej nabywca już nie wystawi.
> - W Firmowidzie termin ustawiasz jednym przyciskiem, np. „7 dni”. Program szuka wpłaty w banku, a po terminie przypomina o zaległości.

Na fakturze jest termin „14 dni od otrzymania”, a nikt nie wysłał jej klientowi e-mailem. Kiedy ją otrzymał, rozstrzyga art. 106na ust. 3 ustawy o VAT: „Faktura ustrukturyzowana jest uznana za otrzymaną przy użyciu Krajowego Systemu e-Faktur w dniu przydzielenia w tym systemie numeru identyfikującego tę fakturę”. Termin biegnie więc od dnia nadania numeru KSeF. Przy terminie podanym datą, np. „płatne do 15 stycznia”, tej wątpliwości nie ma.

## Od kiedy liczy się termin płatności faktury z KSeF?

Przykład z Podręcznika KSeF 2.0: faktura z datą 1 lutego trafia do systemu o 23:56, a numer dostaje 2 lutego o 00:01. Termin „14 dni od otrzymania” kończy się wtedy 16 lutego zamiast 15.

Inaczej jest z konsumentem i firmą z zagranicy, którzy faktury w KSeF nie widzą i dostają ją np. jako PDF. Dla nich art. 106na ust. 4 każe przyjąć „datę jej faktycznego otrzymania przez tego nabywcę”.

## Gdzie w FA(3) wpisuje się termin płatności?

W elemencie Platnosc/TerminPlatnosci. Broszura MF o strukturze FA(3) przewiduje dwa pola, oba nieobowiązkowe:

| Pole       | Co zawiera                                         | Przykład                          |
| ---------- | -------------------------------------------------- | --------------------------------- |
| Termin     | data w formacie RRRR-MM-DD                         | 2026-12-30                        |
| TerminOpis | trzy części: Ilosc, Jednostka, ZdarzeniePoczatkowe | 14, dni, „od wystawienia faktury” |

TerminPlatnosci może wystąpić do 100 razy, co pozwala rozpisać płatność na raty. Gdy klient zapłacił przed wystawieniem, zamiast terminu podaje się pole Zaplacono z wartością 1 i datę zapłaty.

Termin nie jest obowiązkowy, bo dane o płatności podaje się dobrowolnie. MF dodaje jednak, że termin na fakturze ułatwia ulgę na złe długi, bo JPK_VAT wymaga wtedy daty jego upływu.

![Termin płatności w FA(3): pole Termin z datą albo TerminOpis z liczbą, jednostką i zdarzeniem początkowym. Termin opisowy liczony od otrzymania biegnie od dnia nadania numeru KSeF.](/images/guides/termin-platnosci-ksef.webp)

## Co, jeśli na fakturze nie ma terminu płatności?

Wtedy obowiązuje termin z umowy. Gdy umowa też go nie określa, ustawa o przeciwdziałaniu nadmiernym opóźnieniom w transakcjach handlowych stanowi w art. 6 ust. 1, że wierzycielowi „bez wezwania, przysługują odsetki ustawowe za opóźnienie w transakcjach handlowych, po upływie 30 dni liczonych od dnia spełnienia przez niego świadczenia”. Doręczenie faktury nie ma tu znaczenia. Liczy się dzień spełnienia świadczenia, np. wykonania usługi.

Termin w umowie też nie może być dowolny. Art. 7 ust. 2: „Termin zapłaty określony w umowie nie może przekraczać 60 dni, liczonych od dnia doręczenia dłużnikowi faktury”, chyba że strony wyraźnie umówią się inaczej i nie jest to rażąco nieuczciwe wobec wierzyciela. Przy fakturze z KSeF dniem otrzymania jest dla ustawy o VAT, jak wyżej, dzień nadania numeru.

## Jak zmienić termin płatności po wysłaniu faktury do KSeF?

Faktury z numerem KSeF nie da się edytować, więc nowy termin trzeba udokumentować fakturą korygującą. Tak odczytuje przepisy interpretacja Dyrektora KIS z 10 lipca 2026 r. (0114-KDIP1-1.4012.365.2026.1.MM), opisywana w prasie podatkowej. Spółka chciała przesunąć termin bez korekty, bo termin nie jest obowiązkowym elementem faktury. Organ uznał, że korekta jest potrzebna także wtedy, gdy kwota i VAT się nie zmieniają.

Noty korygującej nabywca do faktury z KSeF nie wystawi. Interpretacja chroni tylko spółkę, która o nią wystąpiła, więc rozłożenie zapłaty na raty i podobne zmiany warto najpierw omówić z biurem rachunkowym. Jak przygotować samą korektę, opisuje poradnik o [korekcie faktury w KSeF](/poradnik/korekta-faktury-ksef).

## Jak ustawić termin płatności w Firmowidzie?

W kreatorze faktury jest krok „Termin i forma płatności”. Pole „Termin płatności” na nowej fakturze VAT jest puste i trzeba je wypełnić, więc faktura nie dostanie przypadkowego terminu. Obok pola są przyciski:

- „3 dni”, „7 dni”, „14 dni”, „21 dni” i „30 dni”, liczone od daty wystawienia,
- „koniec obecnego miesiąca”, czyli ostatni dzień bieżącego miesiąca,
- na początku, gdy ten kontrahent miał już fakturę z odroczoną płatnością, „jak ostatnio” z jej terminem, na przykład „jak ostatnio: 14 dni”.

Do pliku FA(3) Firmowid wpisuje termin jako datę w polu Termin. Nabywca nie musi więc niczego liczyć, a późniejsze nadanie numeru KSeF nie przesuwa dnia zapłaty. Faktura zaliczkowa terminu nie ma, bo dokumentuje wpłatę, którą już otrzymałeś.

## Co dzieje się po terminie i po wpłacie?

Firmowid szuka wpłaty wśród przelewów z banku od 30 dni przed wystawieniem faktury do 60 dni po terminie. Dla faktury z terminem 31 grudnia okno kończy się więc 1 marca. Gdy znajdzie wpłatę, co do której nie ma wątpliwości, łączy ją z fakturą sam, a faktura dostaje status „Zapłacono”. Po wpłacie na część kwoty faktura jest oznaczona jako częściowo zapłacona, a na liście i na jej stronie widać, ile zostało do zapłaty. Progi pewności opisuje strona [jak działa dopasowanie przelewów](/pomoc/dopasowanie-przelewow).

Gdy termin minie, a wpłaty nie ma:

- faktura czeka w [Skrzynce](/funkcje/skrzynka), dopóki Firmowid nie dopasuje do niej wpłaty albo ktoś jej nie pominie. Z rozwiniętego wiersza skopiujesz gotowe przypomnienie dla klienta, otworzysz fakturę albo ją pominiesz,
- jeśli przy wystawianiu zaznaczono „Wyślij fakturę e-mailem do kontrahenta po otrzymaniu numeru KSeF” (przy fakturze poza KSeF: „po wystawieniu”), klient dostaje e-mail „Przypomnienie o płatności” z numerem faktury, nie częściej niż co 7 dni. Automatyczne przypomnienia są dostępne od planu Mini i można je wyłączyć w ustawieniach.

Fakturę zapłaconą gotówką oznaczasz przyciskiem „Pomiń”, a bez podłączonego konta bankowego „Oznacz jako opłaconą”. Przypomnienia ustają wtedy tak samo jak po połączeniu z przelewem. O resztę kwoty po częściowej wpłacie Firmowid sam nie przypomina, ale przypomnienie wyśle na prośbę asystent. Po korekcie z nowym terminem liczy się nowa data.

Przelew, który wymienia w tytule kilka faktur jednego kontrahenta i pokrywa je co do grosza, Firmowid rozlicza sam. W pozostałych przypadkach podział zaproponuje asystent, co opisuje poradnik [jeden przelew za kilka faktur](/poradnik/jeden-przelew-za-kilka-faktur). Od 2027 r. dopasowanie ułatwi [numer KSeF w tytule przelewu](/poradnik/numer-ksef-w-przelewie-2027).

## Najczęstsze pytania

### Co wpisać w polu ZdarzeniePoczatkowe?

Zdarzenie, od którego liczy się termin opisowy, np. „wystawienie faktury” albo „otrzymanie faktury”. Przy tym drugim trzeba pamiętać, że fakturę z KSeF nabywca otrzymuje w dniu nadania numeru, nawet jeśli zaloguje się do systemu tydzień później.

## Źródła

- [Ustawa o podatku od towarów i usług, tekst jednolity (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 106na, dostęp 9.12.2026.
- [MF: Podręcznik KSeF 2.0, część II (6.08.2026)](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf), rozdział 5.1, dostęp 9.12.2026.
- [MF: Broszura informacyjna dotycząca struktury logicznej FA(3)](https://ksef.podatki.gov.pl/media/nuclnu0w/broszura-informacyjna-dotyczaca-struktury-logicznej-fa-3.pdf), tabele 52 do 55, dostęp 9.12.2026.
- [Ustawa o przeciwdziałaniu nadmiernym opóźnieniom w transakcjach handlowych, tekst jednolity (Dz.U. 2023 poz. 1790)](https://api.sejm.gov.pl/eli/acts/DU/2023/1790/text.html), art. 6 i 7, dostęp 9.12.2026.
- [Poradnik Przedsiębiorcy: Zmiana terminu płatności na fakturze ustrukturyzowanej w KSeF](https://poradnikprzedsiebiorcy.pl/-zmiana-terminu-platnosci-na-fakturze-ustrukturyzowanej-w-ksef), dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
