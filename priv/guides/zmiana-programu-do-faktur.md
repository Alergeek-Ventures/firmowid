---
title: "Zmiana programu do faktur przed 2027: KSeF, numeracja, dane"
description: "Program do faktur można zmienić w każdej chwili, bo faktury z numerem KSeF zostają w systemie 10 lat. Przenosisz kontrahentów, numerację i połączenie."
published: 2026-11-26
updated: 2026-12-30
category: wybor-programu
read_next:
  - jak-wybrac-program-do-faktur
  - numeracja-faktur-ksef
  - przechowywanie-faktur-ksef
---

Sami zamieniliśmy Fakturownię na Firmowida, bo na początku działalności miała dla nas zbyt wiele opcji, a kilku funkcji nam w niej brakowało. Przejście nie sprawiło nam kłopotu. Dziś jest jeszcze prościej: do jednego konta w KSeF można podłączyć kilka programów do faktur, więc firmę da się przenosić stopniowo i przez pewien czas korzystać z dwóch programów naraz.

Same faktury zostają tam, gdzie były. Podręcznik KSeF 2.0 podaje, że w systemie ministerstwa „faktury są przechowywane przez okres 10 lat od końca roku, w którym zostały wystawione”, a „W każdej bowiem chwili sprzedawca lub nabywca mogą uwierzytelnić się w systemie i pobrać daną fakturę”.

| Dane                         | Gdzie są      |
| ---------------------------- | ------------- |
| Faktury z numerem KSeF       | KSeF, 10 lat  |
| Faktury wystawione poza KSeF | stary program |
| Kontrahenci                  | stary program |
| Numeracja                    | sprzedawca    |
| Token i certyfikat           | KSeF          |

## Czy można zmienić program do faktur?

Ministerstwo Finansów nie wiąże podatnika z żadnym narzędziem i w podręczniku wymienia obok siebie Aplikację Podatnika KSeF oraz programy komercyjne połączone z API. O samych fakturach pisze: „Nie ma możliwości, aby faktura wystawiona w KSeF zaginęła”.

Na forum jednego z programów użytkownik opisał w kwietniu 2026 r. sytuację odwrotną: „Dodam, że mam problem z utratą faktur sprzedaży na skutek awarii bazy danych”.

## Co z numeracją faktur po zmianie programu?

Art. 106e ust. 1 pkt 2 ustawy o VAT wymaga, żeby faktura zawierała, jak streszcza to podręcznik, „kolejny numer faktury nadany w ramach jednej lub więcej serii, który w sposób jednoznaczny identyfikuje fakturę”. Przepis mówi o serii i nie wspomina o programie, więc po zmianie narzędzia kontynuuje się dotychczasową serię albo zaczyna nową.

Kolejności numerów KSeF nie sprawdza. O fakturach przesłanych nie po kolei podręcznik pisze, że „nie będzie to przesłanką odrzucenia faktury przez system”.

## Jak przenieść kontrahentów?

W 2017 r. na forum elektroda.pl użytkownik starego programu pytał: „Pytanie, czy da się przenieść jakoś bazę danych z tego programu do jakiegoś innego darmowego???”. Miesiąc później inny odpisał w tym samym wątku: „Kontrahentów przeniosłem poprzez eksport do pliku xml i import do abc”.

| Program | Co musi umieć                 |
| ------- | ----------------------------- |
| Stary   | eksport kontrahentów do pliku |
| Nowy    | import kontrahentów z pliku   |

W KSeF listy kontrahentów nie ma, są tylko dane nabywców na fakturach.

## Jak połączyć nowy program z KSeF?

Tokenem albo certyfikatem KSeF. Token wytworzony przed 1 stycznia 2027 r. jest ważny do 30 listopada 2027 r., a późniejszy przez 90 dni albo przez okres wybrany przy wytwarzaniu, najwyżej 365 dni. Według podręcznika „Nie są przewidziane ograniczenia systemowe co do liczby posiadanych lub używanych tokenów”. Stary i nowy program mogą więc być połączone w tym samym czasie i stąd bierze się stopniowe przejście, o którym piszemy na początku. MF udostępnia na stronie Aplikacji Podatnika instrukcje wideo „Generowanie tokena” i „Unieważnienie tokena”. O certyfikatach jest osobny tekst: [certyfikat KSeF typu 1 i 2](/poradnik/certyfikat-ksef-typ-1-i-2).

## Czego nie znajdziesz w KSeF po zmianie programu

| Dokument                         | W KSeF |
| -------------------------------- | ------ |
| Faktura wystawiona poza KSeF     | nie    |
| Faktura pro forma                | nie    |
| Załącznik PDF albo zdjęcie       | nie    |
| Nota obciążeniowa albo uznaniowa | nie    |

Podręcznik wymienia je wprost: „w KSeF nie jest możliwe wystawienie faktury pro forma, dowodu wewnętrznego, noty uznaniowej czy noty obciążeniowej”, a o plikach dodaje: „Innego rodzaju załączniki, np. w postaci plików pdf czy zdjęć nie są przyjmowane przez system”.

## Zmiana programu na Firmowida

[Firmowid](/ksef), nasz program, po połączeniu z KSeF sam pobiera faktury kosztowe i sprzedażowe zapisane tam od 1 lutego 2026 r. Starszych nie pobiera. Zakres opisuje instrukcja [pobierania faktur z KSeF](/pomoc/pobieranie-faktur-z-ksef).

| Co                                      | W Firmowidzie                                               |
| --------------------------------------- | ----------------------------------------------------------- |
| Połączenie z KSeF                       | Profilem Zaufanym, certyfikatem KSeF albo tokenem           |
| Faktury z KSeF                          | od 1 lutego 2026 r., potem co 2 godziny                     |
| Faktury sprzedażowe ze starego programu | pobrane z KSeF, do wglądu, bez edycji                       |
| Starsze faktury kosztowe                | dodajesz z PDF albo ze zdjęcia                              |
| Przelewy z banku                        | do 90 dni wstecz przy pierwszym połączeniu                  |
| Kontrahenci                             | propozycje z faktur pobranych z KSeF, bez wczytywania pliku |
| Kontrahent po NIP                       | tak, „Pobierz dane”                                         |
| Numeracja                               | dowolna seria                                               |
| Faktury pro forma i cykliczne           | wystawiasz od nowa, cykliczne od planu Mini                 |

Kontrahentów nie musisz przepisywać. Firmowid znajduje ich na fakturach pobranych z KSeF, uzupełnia dane z publicznych rejestrów i podsuwa gotowe karty do zatwierdzenia. Nowego klienta dodasz po NIP-ie. Pliku z listą kontrahentów ani bazy innego programu Firmowid nie wczytuje.

Przy pierwszej fakturze wpisz kolejny numer ze starego programu, na przykład FV 8/12/2026, a Firmowid podpowie następne w tym samym formacie. Format możesz też ustawić w danych firmy, w sekcji „Numery faktur”. Ostrzeżenia są dwa: „Numer tworzy lukę w numeracji.” i „Numer faktury już istnieje.”

## Co sprawdzić przed wyborem nowego programu

Z naszego doświadczenia najważniejsze jest jedno: sprawdź, czy program nie ograniczy Cię w przyszłości i czy jego cena nie wzrośnie znacznie razem z firmą. Sprawdź też, jak pobierzesz z niego swoje dane. W Firmowidzie faktury są bez limitu w każdym planie, cena jest za firmę, a faktury z miesiąca pobierasz w [paczce ZIP](/pomoc/paczka-dla-biura-ksiegowego).

Porównanie planów bez opłat jest w tekście [darmowe programy do KSeF](/poradnik/darmowe-programy-ksef), a lista kryteriów w tekście [jak wybrać program do faktur](/poradnik/jak-wybrac-program-do-faktur).

![Przy zmianie programu do faktur faktury z numerem KSeF zostają w KSeF przez 10 lat, faktury wystawione poza KSeF i kontrahenci są w starym programie, numerację ustala sprzedawca, a token i certyfikat są w KSeF. Do jednego konta w KSeF można podłączyć kilka programów naraz, więc przejście może być stopniowe.](/images/guides/zmiana-programu-do-faktur-gdzie-sa-dane.webp)

## Źródła

- [MF: Podręcznik KSeF 2.0, cz. I](https://ksef.podatki.gov.pl/media/dmrfdixs/podrecznik-ksef-20-cz-i-rozpoczecie-korzystania-z-ksef-06082026.pdf) (wersja z sierpnia 2026 r., przechowywanie faktur, tokeny, załączniki), dostęp 23.11.2026.
- [Rozporządzenie Ministra Finansów i Gospodarki z 21 grudnia 2026 r. zmieniające rozporządzenie w sprawie korzystania z Krajowego Systemu e-Faktur (Dz.U. poz. 1771)](https://dziennikustaw.gov.pl/DU/2026/1771), § 1 pkt 3 i 4.
- [MF: Podręcznik KSeF 2.0, cz. II, rozdział 1.6.7](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf) (wersja z sierpnia 2026 r., numeracja), dostęp 23.11.2026.
- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/) (proforma), dostęp 23.11.2026.

_To informacja ogólna, nie porada podatkowa._
