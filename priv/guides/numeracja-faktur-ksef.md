---
title: "Numeracja faktur w KSeF: własny numer, serie i kolejność"
description: "Numeracja faktur w KSeF: czym numer faktury z pola P_2 różni się od numeru KSeF, czy można mieć kilka serii i czy faktury muszą trafić do systemu po kolei."
published: 2026-12-22
updated: 2026-12-30
category: ksef-w-praktyce
read_next:
  - odrzucona-faktura-ksef
  - numer-ksef-w-przelewie-2027
  - zmiana-programu-do-faktur
---

> **Najważniejsze wnioski**
>
> - KSeF nie zmienia zasad numeracji. Fakturę nadal identyfikuje kolejny numer nadany przez sprzedawcę, w FA(3) wpisywany w pole P_2.
> - Numer KSeF nadaje system po przyjęciu pliku. W samej fakturze go nie ma.
> - Serii może być kilka, a wysłanie faktur w innej kolejności niż numery nie jest powodem odrzucenia ani korekty.
> - Firmowid podpowiada następny wolny numer w każdej serii i ostrzega przed duplikatem, luką i nietypowym formatem.

Od lutego 2026 r. faktura ma dwa numery. Pierwszy, na przykład FV/12/2026, nadaje jak dotąd sprzedawca. Ustawa o VAT w art. 106e ust. 1 pkt 2 wymaga, by był to „kolejny numer nadany w ramach jednej lub więcej serii, który w sposób jednoznaczny identyfikuje fakturę”. Drugi, numer KSeF, nadaje system po przyjęciu pliku. MF w broszurze o FA(3) zastrzega, że tych dwóch numerów nie należy utożsamiać.

## Czym różni się numer faktury od numeru KSeF?

|                | Numer faktury                      | Numer KSeF                                           |
| -------------- | ---------------------------------- | ---------------------------------------------------- |
| Kto nadaje     | sprzedawca, w programie            | KSeF, po przyjęciu pliku                             |
| Gdzie jest     | pole P_2 w pliku FA(3)             | UPO, w samym pliku FA(3) nie ma na niego pola        |
| Jaki ma format | dowolny, kolejny i jednoznaczny    | stały, nadawany przez system                         |
| Do czego służy | identyfikuje fakturę według ustawy | korekty, faktury rozliczające, JPK, przelewy od 2027 |

Podręcznik KSeF 2.0 dodaje, że numer KSeF „nie jest elementem faktury”. Gdy fakturę przekazuje się nabywcy poza systemem, numer KSeF jest pod kodem QR. Jak go używać w tytule przelewu, opisuje tekst o [numerze KSeF w przelewie od 2027 r.](/poradnik/numer-ksef-w-przelewie-2027)

## Czy po wejściu KSeF trzeba zmienić numerację faktur?

Nie trzeba. Wzór numeru stosowany przed KSeF może zostać, bo przepis go nie określa.

KSeF sprawdza natomiast powtórzenia. Plik z tym samym NIP sprzedawcy, numerem z P_2 i rodzajem faktury co dokument już przyjęty zostaje odrzucony. Szczegóły tego błędu są w poradniku o [odrzuconej fakturze w KSeF](/poradnik/odrzucona-faktura-ksef).

## Czy można mieć kilka serii numeracji?

Tak, przepis wprost dopuszcza więcej niż jedną serię. Firma usługowa może numerować osobno faktury z różnych oddziałów albo linii usług, o ile każdy numer da się przypisać do jednej faktury. Serię wyróżniają zwykle litery w numerze, na przykład „A” albo skrót nazwy firmy.

## Czy faktury muszą trafić do KSeF w kolejności numerów?

Nie muszą. Punkt 1.6.7 części II Podręcznika KSeF 2.0 opisuje przypadek, w którym plik faktury 7/02/2026 został odrzucony za niezgodność ze strukturą, a faktury 8/02/2026 i 9/02/2026 przeszły. Po poprawieniu faktura 7/02/2026 dostała numer KSeF jako ostatnia.

Według ministerstwa nie jest to powód do odrzucenia faktury przez system. Nie trzeba też wystawiać korekty, żeby poprawić numer w P_2. Warunek jest jeden: faktury były numerowane narastająco, gdy powstawały pliki. Inne sytuacje, w których korekta jest potrzebna, zbiera poradnik o [korekcie faktury w KSeF](/poradnik/korekta-faktury-ksef).

![Każda faktura w KSeF ma dwa numery: numer faktury z pola P_2 nadaje sprzedawca, numer KSeF nadaje system po przyjęciu pliku. Faktury wysłane w innej kolejności niż numery nie są odrzucane i nie wymagają korekty.](/images/guides/numeracja-faktur-ksef.webp)

## Jak działa numeracja w Firmowidzie?

Firmowid podpowiada kolejny numer w formacie ostatniej faktury. Po FV 7/12/2026 następna dostanie FV 8/12/2026, także wtedy, gdy poprzedni numer pochodzi z innego programu i został wpisany ręcznie. Faktury dla firm i dla osób prywatnych mają osobne podpowiedzi, więc seria z dopiskiem FIZ nie miesza się z firmową. Pierwsza faktura w nowej firmie dostaje numer w formacie NN/MM/RRRR.

W numerze musi być licznik i rok, a przy numeracji miesięcznej także miesiąc:

| Numeracja  | Przykłady                                | Licznik zaczyna od nowa |
| ---------- | ---------------------------------------- | ----------------------- |
| miesięczna | 01/12/2026, FV 7/12/2026, FV/2026/12/001 | co miesiąc              |
| roczna     | 1/2026, BC/1/2026, 1/2026/FIZ            | co rok                  |

Inny format wybiera się w ustawieniach firmy, w karcie „Numery faktur”. Wpisujesz przykładowy numer, a program od razu pokazuje numery na ten miesiąc i dwa następne. Tam też wyłącza się osobną numerację dla osób prywatnych. Faktury z płatności Stripe mogą mieć własny format, ustawiany przy połączeniu ze Stripe.

Pod polem „Numer faktury” są przyciski z następnym wolnym numerem: najpierw podpowiadany, potem w formatach używanych ostatnio i w standardowych. Następny numer to najwyższy licznik w danym miesiącu albo roku powiększony o jeden, z pominięciem numerów zajętych. Faktura cykliczna wystawiana automatycznie dostaje kolejny numer w ten sam sposób.

Numer można też wpisać ręcznie. Program sprawdza go wtedy na bieżąco i pokazuje ostrzeżenia:

- „Format numeru może być nieprawidłowy.”, gdy program nie znajduje w numerze licznika i roku,
- „Numer faktury już istnieje.”, gdy firma wystawiła już fakturę z tym numerem,
- „Numer tworzy lukę w numeracji.”, gdy numer wyprzedza następny wolny w swojej serii.

Obok ostrzeżenia jest przycisk „Użyj …” z numerem, który pasuje. Zajętego numeru Firmowid nie przyjmie, więc dwie faktury nie dostaną tego samego. Lukę i nietypowy format możesz zostawić. Przydaje się to, gdy firma przechodzi z innego programu i chce kontynuować dotychczasową numerację. Na stronie wystawionej faktury widać oba numery: numer faktury i numer KSeF.

## Najczęstsze pytania

### Czy numer KSeF musi być na wydruku faktury?

Tylko na fakturze przekazanej nabywcy poza systemem. Według podręcznika jest on wtedy pod kodem QR.

### Czy w nowym roku numeracja zaczyna się od 1?

W numeracji rocznej tak, w miesięcznej licznik wraca do 1 co miesiąc. Rok w numerze sprawia, że 1/2026 i 1/2027 to różne numery.

## Źródła

- [Ustawa o podatku od towarów i usług, tekst jednolity (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 106e ust. 1 pkt 2, dostęp 9.12.2026.
- [MF: Podręcznik KSeF 2.0, część II (6.08.2026)](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf), pkt 1.6.7 i 4.1, dostęp 9.12.2026.
- [MF: Broszura informacyjna dotycząca struktury logicznej FA(3)](https://ksef.podatki.gov.pl/media/nuclnu0w/broszura-informacyjna-dotyczaca-struktury-logicznej-fa-3.pdf), opis pola P_2, dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
