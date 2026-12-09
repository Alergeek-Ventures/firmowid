---
title: "Numeracja faktur w KSeF: własny numer, serie i kolejność"
description: "Numeracja faktur w KSeF: czym numer faktury z pola P_2 różni się od numeru KSeF, czy można mieć kilka serii i czy faktury muszą trafić do systemu po kolei."
published: 2026-12-22
updated: 2026-12-22
category: ksef-w-praktyce
---

> **Najważniejsze wnioski**
>
> - KSeF nie zmienia zasad numeracji. Fakturę nadal identyfikuje kolejny numer nadany przez sprzedawcę, w FA(3) wpisywany w pole P_2.
> - Numer KSeF przychodzi z systemu, kiedy ten przyjmie plik. W samej fakturze go nie ma.
> - Serii może być kilka, a wysłanie faktur w innej kolejności niż numery nie jest powodem odrzucenia ani korekty.
> - Firmowid podpowiada następny wolny numer w każdej serii i ostrzega przed duplikatem, luką i nietypowym formatem.

Od lutego 2026 r. faktura ma dwa numery. Swój, na przykład FV/12/2026, nadaje jak dawniej sprzedawca. Ustawa o VAT w art. 106e ust. 1 pkt 2 wymaga od niego tego samego co zawsze: „kolejny numer nadany w ramach jednej lub więcej serii, który w sposób jednoznaczny identyfikuje fakturę”. Drugi numer, KSeF, dokłada system, kiedy przyjmie plik. MF w broszurze o FA(3) zastrzega, że tych dwóch numerów nie należy utożsamiać.

## Czym różni się numer faktury od numeru KSeF?

|                | Numer faktury                        | Numer KSeF                                           |
| -------------- | ------------------------------------ | ---------------------------------------------------- |
| Kto nadaje     | sprzedawca, w programie              | KSeF, po przyjęciu pliku                             |
| Gdzie jest     | pole P_2 w pliku FA(3)               | UPO; w samym pliku FA(3) nie ma na niego pola        |
| Jaki ma format | dowolny, byle kolejny i jednoznaczny | stały, nadawany przez system                         |
| Do czego służy | identyfikuje fakturę według ustawy   | korekty, faktury rozliczające, JPK, przelewy od 2027 |

Podręcznik KSeF 2.0 dodaje, że numer KSeF „nie jest elementem faktury”. Kiedy fakturę przekazuje się nabywcy poza systemem, numer KSeF stoi pod kodem QR. Jak go używać w tytule przelewu, opisuje tekst o [numerze KSeF w przelewie od 2027 r.](/poradnik/numer-ksef-w-przelewie-2027)

## Czy po wejściu KSeF trzeba zmienić numerację faktur?

Nie trzeba. Jaki wzór był w grudniu 2025 r., taki może zostać w styczniu 2026 r., bo przepis o samym wzorze nic nie mówi.

Jedną rzecz KSeF jednak sprawdza. Plik z tym samym NIP sprzedawcy, numerem z P_2 i rodzajem faktury co dokument już przyjęty zostaje odrzucony. Szczegóły tego błędu są w poradniku o [odrzuconej fakturze w KSeF](/poradnik/odrzucona-faktura-ksef).

## Czy można mieć kilka serii numeracji?

Tak, przepis wprost dopuszcza więcej niż jedną serię. Firma usługowa może numerować osobno faktury z różnych oddziałów albo linii usług, o ile każdy numer da się przypisać do jednej faktury. Seria wyróżnia się zwykle literami w numerze, np. „A” albo skrótem nazwy firmy.

## Czy faktury muszą trafić do KSeF w kolejności numerów?

Nie muszą. Punkt 1.6.7 części II Podręcznika KSeF 2.0 opisuje przypadek, w którym plik faktury 7/02/2026 został odrzucony za niezgodność ze strukturą, a faktury 8/02/2026 i 9/02/2026 przeszły. Po poprawieniu siódemka dostała numer KSeF jako ostatnia.

Według ministerstwa nie jest to powód do odrzucenia faktury przez system. Nie trzeba też wystawiać korekty, żeby poprawić numer w P_2. Warunek jest jeden: przy przygotowaniu plików numeracja była narastająca. Inne sytuacje, w których korekta jest potrzebna, zbiera poradnik o [korekcie faktury w KSeF](/poradnik/korekta-faktury-ksef).

![Każda faktura w KSeF ma dwa numery: numer faktury z pola P_2 nadaje sprzedawca, numer KSeF nadaje system po przyjęciu pliku. Faktury wysłane w innej kolejności niż numery nie są odrzucane i nie wymagają korekty.](/images/guides/numeracja-faktur-ksef.webp)

## Jak działa numeracja w Firmowidzie?

Firmowid rozpoznaje dwa formaty numeru:

| Format     | Wzór               | Przykład                 | Licznik zaczyna od nowa |
| ---------- | ------------------ | ------------------------ | ----------------------- |
| miesięczny | NN/MM/RRRR[/SERIA] | 01/12/2026, 01/12/2026/A | co miesiąc              |
| roczny     | [PREFIKS/]N/RRRR   | 1/2026, BC/1/2026        | co rok                  |

Pod polem „Numer faktury” program pokazuje przyciski z następnym wolnym numerem w kolejnych seriach. Zawsze są wśród nich NN/MM/RRRR, NN/MM/RRRR/A i N/RRRR. Do tego dochodzi seria roczna z inicjałami firmy, wyliczonymi z nazwy bez formy prawnej („Bytecraft Collective sp. z o.o.” daje „BC”), i każda seria miesięczna, której firma już użyła, np. FK. Następny numer to najwyższy licznik w danym miesiącu albo roku plus jeden, z pominięciem numerów zajętych.

Numer można też wpisać ręcznie. Program sprawdza go wtedy na bieżąco i pokazuje ostrzeżenia:

- „Format numeru może być nieprawidłowy.”, gdy numer nie pasuje do żadnego z dwóch formatów,
- „Numer faktury już istnieje.”, gdy firma wystawiła już fakturę z tym numerem,
- „Numer tworzy lukę w numeracji.”, gdy numer wyprzedza następny wolny w swojej serii.

Obok ostrzeżenia stoi przycisk „Użyj …” z numerem, który pasuje. Można go kliknąć, można też zignorować, bo faktura i tak się wystawi. Przydaje się to w grudniu, kiedy firma przechodzi z innego programu i chce dalej ciągnąć swoją numerację. Na stronie wystawionej faktury widać oba numery, numer faktury i numer KSeF.

## Najczęstsze pytania

### Czy numer KSeF musi być na wydruku faktury?

Tylko na fakturze przekazanej nabywcy poza systemem. Według podręcznika stoi on wtedy pod kodem QR.

### Czy w nowym roku numeracja zaczyna się od 1?

W formacie rocznym tak, w miesięcznym licznik wraca do 1 co miesiąc. Rok w numerze sprawia, że 1/2026 i 1/2027 to różne numery.

## Źródła

- [Ustawa o podatku od towarów i usług, tekst jednolity (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 106e ust. 1 pkt 2, dostęp 9.12.2026.
- [MF: Podręcznik KSeF 2.0, część II (6.08.2026)](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf), pkt 1.6.7 i 4.1, dostęp 9.12.2026.
- [MF: Broszura informacyjna dotycząca struktury logicznej FA(3)](https://ksef.podatki.gov.pl/media/nuclnu0w/broszura-informacyjna-dotyczaca-struktury-logicznej-fa-3.pdf), opis pola P_2, dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
