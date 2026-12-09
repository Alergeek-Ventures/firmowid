---
title: "Termin płatności w KSeF: od kiedy liczyć i jak go zmienić"
description: "Termin płatności faktury z KSeF: od kiedy go liczyć, pola Termin i TerminOpis w FA(3), brak terminu, zmiana terminu korektą i to, co dzieje się po wpłacie."
published: 2026-12-19
updated: 2026-12-19
category: ksef-w-praktyce
---

> **Najważniejsze wnioski**
>
> - Faktura z KSeF jest otrzymana w dniu nadania numeru KSeF, więc termin opisany jako „14 dni od otrzymania” biegnie od tej daty.
> - Termin płatności jest na fakturze dobrowolny. W FA(3) można podać konkretną datę w polu Termin albo opis w polu TerminOpis.
> - Zmianę terminu po wysłaniu do KSeF dokumentuje się fakturą korygującą wystawioną przez sprzedawcę.
> - W Firmowidzie termin wybiera się jednym przyciskiem, a po jego upływie program sam szuka wpłaty i przypomina o zaległości.

Na fakturze stoi „14 dni od otrzymania”. Tylko kiedy klient ją właściwie otrzymał, skoro nikt mu jej nie wysłał mailem? Ustawa o VAT odpowiada w art. 106na ust. 3: „Faktura ustrukturyzowana jest uznana za otrzymaną przy użyciu Krajowego Systemu e-Faktur w dniu przydzielenia w tym systemie numeru identyfikującego tę fakturę”. Te 14 dni liczy się więc od numeru KSeF. Kiedy na fakturze jest konkretna data, na przykład 15 stycznia, problem znika.

## Od kiedy liczy się termin płatności faktury z KSeF?

Przykład z Podręcznika KSeF 2.0: faktura z datą 1 lutego trafia do systemu o 23:56, a numer dostaje 2 lutego o 00:01. Wystawiona jest 1 lutego, otrzymana 2 lutego, i o ten dzień przesuwa się koniec terminu liczonego od otrzymania.

Gdy konsument albo firma zagraniczna dostaje fakturę poza KSeF, liczy się dzień faktycznego otrzymania (art. 106na ust. 4).

## Gdzie w FA(3) wpisuje się termin płatności?

W elemencie Platnosc/TerminPlatnosci. Broszura MF o strukturze FA(3) przewiduje dwa pola, oba nieobowiązkowe:

| Pole       | Co zawiera                                         | Przykład                          |
| ---------- | -------------------------------------------------- | --------------------------------- |
| Termin     | data w formacie RRRR-MM-DD                         | 2026-12-30                        |
| TerminOpis | trzy części: Ilosc, Jednostka, ZdarzeniePoczatkowe | 14, dni, „od wystawienia faktury” |

TerminPlatnosci może wystąpić do 100 razy, co pozwala rozpisać płatność na raty. Gdy klient zapłacił przed wystawieniem, zamiast terminu podaje się pole Zaplacono z wartością 1 i datę zapłaty.

Czy termin jest obowiązkowy? Nie, dane o płatności podaje się dobrowolnie. MF dodaje jednak, że termin na fakturze ułatwia ulgę na złe długi, bo JPK_VAT wymaga wtedy daty jego upływu.

![Termin płatności w FA(3): pole Termin z datą albo TerminOpis z liczbą, jednostką i zdarzeniem początkowym. Termin opisowy liczony od otrzymania biegnie od dnia nadania numeru KSeF.](/images/guides/termin-platnosci-ksef.webp)

## Co, jeśli na fakturze nie ma terminu płatności?

Wtedy liczy się umowa. Gdy i ona milczy, działa ustawa o przeciwdziałaniu nadmiernym opóźnieniom w transakcjach handlowych. Według jej art. 6 ust. 1 wierzyciel ma prawo do odsetek ustawowych bez wezwania po upływie 30 dni od dnia, w którym spełnił swoje świadczenie.

Termin wpisany w umowie też ma granicę. Art. 7 ust. 2 ogranicza go do 60 dni od doręczenia faktury, chyba że strony wyraźnie ustalą inaczej, a ustalenie nie jest rażąco nieuczciwe wobec wierzyciela.

## Jak zmienić termin płatności po wysłaniu faktury do KSeF?

Faktury z numerem KSeF nie da się poprawić w miejscu, więc nowy termin trzeba udokumentować fakturą korygującą. Tak odczytuje przepisy interpretacja Dyrektora KIS z 10 lipca 2026 r. (0114-KDIP1-1.4012.365.2026.1.MM), opisywana w prasie podatkowej. Spółka twierdziła, że termin nie jest obowiązkowym elementem faktury, więc korekta jest zbędna. Organ się z tym nie zgodził, także w wariancie, w którym kwoty i VAT zostają bez zmian.

Noty korygującej nabywca już nie wystawi. Interpretacja indywidualna wiąże tylko spółkę, która o nią pytała, dlatego przy nietypowej zmianie, np. rozłożeniu na raty, decyzję lepiej uzgodnić z biurem księgowym. Jak przygotować samą korektę, opisuje poradnik o [korekcie faktury w KSeF](/poradnik/korekta-faktury-ksef).

## Jak ustawić termin płatności w Firmowidzie?

W kreatorze faktury jest krok „Termin i forma płatności”. Pole „Termin płatności” na nowej fakturze VAT startuje puste i trzeba je wypełnić, więc żadna faktura nie wyjdzie z przypadkowym terminem. Obok pola stoją przyciski:

- „3 dni”, „7 dni”, „21 dni” i „30 dni”, liczone od daty wystawienia,
- „koniec obecnego miesiąca”, czyli ostatni dzień bieżącego miesiąca.

Do pliku FA(3) Firmowid wpisuje wynik jako konkretną datę w polu Termin. Nabywca nie musi więc niczego liczyć, a późne nadanie numeru KSeF nie przesuwa dnia zapłaty. Faktura zaliczkowa terminu nie ma, bo dokumentuje pieniądze, które już wpłynęły.

## Co dzieje się po terminie i po wpłacie?

Termin z faktury zasila dopasowanie przelewów. Firmowid szuka wpłaty wśród transakcji z banku zaksięgowanych od 30 dni przed wystawieniem do 60 dni po terminie, a gdy jest pewny pary, łączy ją z fakturą sam. Taka faktura dostaje plakietkę „Komplet”. Szczegóły i progi pewności opisuje strona [jak działa dopasowanie przelewów](/pomoc/dopasowanie-przelewow).

Kiedy dzień zapłaty minie, a przelewu brak:

- w [Skrzynce](/funkcje/skrzynka) pojawia się pozycja „Zaległa faktura sprzedażowa” z numerem, kwotą do zapłaty, kontrahentem, dopiskiem „termin” z datą i przyciskiem „Sprawdź”,
- jeśli przy wystawianiu zaznaczono „Wyślij fakturę e-mailem do kontrahenta po otrzymaniu numeru KSeF”, klient dostaje wiadomość „Przypomnienie o płatności” z numerem faktury, ponawianą nie częściej niż co 7 dni.

Przypomnienia kończą się, gdy wpłata zostanie przypięta albo fakturę oznaczy się przyciskiem „Pomiń” jako rozliczoną poza systemem. Po korekcie terminu Skrzynka liczy zaległość od nowej daty. Przelew za kilka faktur naraz rozlicza asystent AI, o czym mówi tekst [jeden przelew za kilka faktur](/poradnik/jeden-przelew-za-kilka-faktur), a od 2027 r. parowanie ułatwi [numer KSeF w tytule przelewu](/poradnik/numer-ksef-w-przelewie-2027).

## Najczęstsze pytania

### Czy trzeba podać termin płatności na fakturze w KSeF?

Przepisy tego nie wymagają, pole jest w FA(3) nieobowiązkowe. W Firmowidzie faktura VAT wymaga terminu, bo od niego zależą przypomnienia i szukanie wpłaty.

### Co wpisać w polu ZdarzeniePoczatkowe?

Zdarzenie, od którego biegnie termin opisowy, np. „wystawienie faktury”. Przy „otrzymaniu faktury” w KSeF tym dniem jest data nadania numeru KSeF.

## Źródła

- [Ustawa o podatku od towarów i usług, tekst jednolity (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 106na, dostęp 9.12.2026.
- [MF: Podręcznik KSeF 2.0, część II (6.08.2026)](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf), rozdział 5.1, dostęp 9.12.2026.
- [MF: Broszura informacyjna dotycząca struktury logicznej FA(3)](https://ksef.podatki.gov.pl/media/nuclnu0w/broszura-informacyjna-dotyczaca-struktury-logicznej-fa-3.pdf), tabele 52 do 55, dostęp 9.12.2026.
- [Ustawa o przeciwdziałaniu nadmiernym opóźnieniom w transakcjach handlowych, tekst jednolity (Dz.U. 2023 poz. 1790)](https://api.sejm.gov.pl/eli/acts/DU/2023/1790/text.html), art. 6 i 7, dostęp 9.12.2026.
- [Poradnik Przedsiębiorcy: Zmiana terminu płatności na fakturze ustrukturyzowanej w KSeF](https://poradnikprzedsiebiorcy.pl/-zmiana-terminu-platnosci-na-fakturze-ustrukturyzowanej-w-ksef), dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
