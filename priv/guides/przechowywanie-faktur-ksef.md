---
title: "Przechowywanie faktur po KSeF: ile lat i kto archiwizuje"
description: "KSeF trzyma faktury 10 lat od końca roku wystawienia. Kiedy to za mało, które dokumenty archiwizuje się samemu i jak zrobić kopię przed zamknięciem firmy."
published: 2026-12-16
updated: 2026-12-31
category: ksef-w-praktyce
read_next:
  - biuro-ksiegowe-po-ksef
  - ksef-self-hosted
  - numer-ksef-w-jpk
---

> **Najważniejsze wnioski**
>
> - Faktura przesłana do KSeF jest w systemie przez 10 lat od końca roku, w którym ją wystawiono.
> - Drukować faktur z KSeF nie trzeba, a UPO nie trzeba przechowywać.
> - Dokumenty spoza KSeF, na przykład faktury od zagranicznych dostawców, przechowuje się samodzielnie do przedawnienia podatku.
> - Gdy przedawnienie trwa dłużej niż 10 lat, na przykład przy środkach trwałych, kopię trzyma się także poza KSeF.

Fakturę ustrukturyzowaną przechowuje KSeF przez 10 lat, licząc od końca roku jej wystawienia, i przez ten czas przedsiębiorca nie musi jej archiwizować. Dokumenty, których w KSeF nie ma, firma przechowuje sama, do upływu terminu przedawnienia zobowiązania podatkowego. Zwykle oznacza to 5 lat od końca roku, w którym minął termin zapłaty podatku.

## Jak długo KSeF przechowuje faktury i kiedy to nie wystarcza?

Okres 10 lat wynika z art. 112aa ust. 1 ustawy o VAT. Ten sam przepis wyłącza dla faktur w KSeF ogólne zasady przechowywania z art. 112 i 112a. Obejmuje też faktury wystawione w trybie offline24, w czasie awarii i niedostępności systemu, gdy trafią już do KSeF.

Dla większości faktur 10 lat wystarcza. Przykład: faktura z grudnia 2026 r. zostaje w KSeF do końca 2036 r. VAT za grudzień płaci się do 25 stycznia 2027 r., więc według art. 70 § 1 Ordynacji podatkowej zobowiązanie przedawnia się z końcem 2032 r. Różnica wynosi cztery lata.

Przypadki, w których 10 lat nie wystarcza, reguluje art. 112aa ust. 2: „Jeżeli okres przechowywania faktur, o którym mowa w ust. 1, upłynie przed upływem terminu przedawnienia zobowiązania podatkowego, podatnik przechowuje faktury, o których mowa w ust. 1, poza Krajowym Systemem e-Faktur do czasu upływu terminu przedawnienia zobowiązania podatkowego”. W praktyce chodzi o dwie sytuacje:

- środek trwały amortyzowany dłużej niż 10 lat. MF w odpowiedzi na pytanie 82 pisze, że wtedy „podatnik powinien przechowywać fakturę poza KSeF do czasu przedawnienia zobowiązań podatkowych”,
- zawieszony bieg przedawnienia, na przykład po wszczęciu postępowania w sprawie o przestępstwo skarbowe (art. 70 § 6 pkt 1 Ordynacji podatkowej) albo po skardze do sądu administracyjnego.

Spółkę prowadzącą księgi rachunkowe obowiązuje też ustawa o rachunkowości. Jej art. 73a ust. 2 każe w takiej sytuacji przechowywać dowody księgowe „w jednostce do czasu upływu tych terminów”, czyli terminów z art. 74 ust. 2.

## Czego nie ma w KSeF?

Faktur, których nie obejmuje obowiązek. Według MF poza obowiązkowym KSeF są faktury dla osób prywatnych i faktury podatników bez siedziby albo stałego miejsca działalności w Polsce. Część z nich można wystawić w KSeF dobrowolnie. Są wtedy przechowywane 10 lat jak każda inna faktura.

| Dokument                                                          | W KSeF            | Kto przechowuje      | Jak długo                            |
| ----------------------------------------------------------------- | ----------------- | -------------------- | ------------------------------------ |
| faktura dla firmy z Polski                                        | tak               | KSeF                 | 10 lat od końca roku wystawienia     |
| faktura dla osoby prywatnej wystawiona poza KSeF                  | nie               | wystawca             | do przedawnienia                     |
| faktura od zagranicznego dostawcy, np. za chmurę albo reklamy     | nie               | odbiorca             | do przedawnienia                     |
| faktura z 2026 r. poza KSeF w ramach limitu 10 000 zł miesięcznie | nie               | wystawca i odbiorca  | do przedawnienia                     |
| paragon z NIP do 450 zł jako faktura uproszczona w 2026 r.        | nie               | sprzedawca i nabywca | do przedawnienia                     |
| faktura wystawiona przed obowiązkowym KSeF                        | zwykle nie        | wystawca i odbiorca  | do przedawnienia                     |
| faktura za środek trwały z długą amortyzacją                      | tak, przez 10 lat | KSeF, potem firma    | do przedawnienia, także po 10 latach |

Dla dokumentów spoza KSeF obowiązuje art. 112a ustawy o VAT. Faktury przechowuje się w podziale na okresy rozliczeniowe, w sposób zapewniający łatwe ich odszukanie oraz autentyczność pochodzenia, integralność treści i czytelność. Firma z siedzibą w Polsce przechowuje je w kraju albo w postaci elektronicznej z dostępem on-line dla organów podatkowych.

Szczegóły dwóch pozycji z tabeli opisują poradniki o [fakturze dla osoby prywatnej](/poradnik/faktura-dla-osoby-prywatnej-ksef) i o [limicie 10 000 zł](/poradnik/limit-10000-ksef).

![Tabela dokumentów w KSeF i poza KSeF: faktury dla firm z Polski są w KSeF 10 lat od końca roku wystawienia, a faktury dla osób prywatnych, od zagranicznych dostawców, z limitu 10 000 zł, paragony z NIP i faktury sprzed KSeF przechowuje firma do przedawnienia podatku.](/images/guides/przechowywanie-faktur-ksef.webp)

## Jak Firmowid przechowuje faktury z KSeF i spoza KSeF?

W [Firmowidzie](/ksef) oba rodzaje dokumentów są na jednej liście na stronie „Fakturowanie”, przeglądanej miesiąc po miesiącu, co odpowiada wymogowi podziału na okresy rozliczeniowe.

**Faktury kosztowe z KSeF.** Firmowid pobiera je z KSeF sam, co 2 godziny. Zapisuje oryginalny plik XML w strukturze FA(3), nazwany numerem KSeF, a obok dane faktury, numer KSeF i datę jego nadania. Faktury pobranej z KSeF nie można usunąć. Pozycję „Usuń” mają tylko faktury wgrane z pliku i widzi ją administrator. Faktury sprzedażowe wystawione w innym programie Firmowid też pobiera z KSeF i pokazuje wśród sprzedażowych.

**Faktury wystawione w Firmowidzie.** Po przyjęciu przez KSeF przy fakturze pojawia się jej numer KSeF. Faktury z numerem KSeF nie da się edytować ani usunąć.

**Dokumenty spoza KSeF.** Fakturę za reklamy od dostawcy z Irlandii, paragon ze stacji paliw albo papierową fakturę wgrywasz jako zdjęcie lub PDF przyciskiem „Faktura spoza KSeF”, do 50 plików naraz. Sprzedawcę, NIP, daty i kwoty Firmowid odczytuje z dokumentu sam. W planie Darmowym takich odczytów jest 10 na miesiąc, w Mini 25, w Przedsiębiorcy 50, a w planie Firma nie ma limitu. Przy próbie wgrania tego samego pliku drugi raz pojawia się komunikat „Ta faktura jest już w systemie”. Faktura w euro zostaje w euro, a w Analizie Firmowid pokazuje ją w złotych.

Wgrane pliki Firmowid przechowuje, dopóki istnieje konto firmy. Opis funkcji zawiera strona [faktury kosztowe](/funkcje/faktury-kosztowe).

## Jak zrobić kopię faktur?

Najprościej pobrać paczkę za miesiąc. Na komputerze kliknij trzy kropki nad listą faktur, potem „Pobierz faktury za…” z nazwą miesiąca. Otworzy się okno „Pobierz faktury” z czterema opcjami. Do kopii archiwalnej zaznacz wszystkie:

- „Wgrane dokumenty cyfrowe (PDF)”,
- „Faktury sprzedażowe”,
- „Kosztowe z KSeF (PDF generowane z danych KSeF)”, domyślnie odznaczone,
- „Zdjęcia i skany dokumentów”, też domyślnie odznaczone.

Plik `RRRR-MM-dokumenty.zip` ma katalogi `sprzedazowe/` i `kosztowe/`. Pliki sprzedażowe mają w nazwie numer faktury i nazwę klienta, a kosztowe datę wystawienia i nazwę sprzedawcy, np. `2026-11-03_hydro-serwis_...pdf`, więc po rozpakowaniu układają się chronologicznie. Przełącznik „Dołącz komentarze wewnętrzne do generowanych PDF-ów” jest domyślnie włączony. Wyłącz go, jeśli notatki z Firmowida nie mają trafić na PDF. Instrukcję krok po kroku zawiera strona [paczka dla biura księgowego](/pomoc/paczka-dla-biura-ksiegowego).

Na stronie pojedynczej faktury kosztowej jest przycisk „Pobierz”. Gdy faktura ma korekty, przycisk „Pobierz ZIP” pobiera ją razem z nimi. Przydaje się to przy środku trwałym, gdy kopię trzeba mieć dłużej niż 10 lat.

PDF z danych KSeF to wizualizacja faktury, a fakturą ustrukturyzowaną pozostaje plik XML. Pobierzesz go ze strony każdej faktury z numerem KSeF: kliknij „Pobierz” i wybierz „XML z KSeF”. Sam KSeF pozwala na masowe pobieranie faktur, ale według MF „wyłącznie w postaci xml”.

## Co przy likwidacji firmy albo zamknięciu konta?

Obowiązek przechowywania nie kończy się z dniem zamknięcia firmy. Trwa do przedawnienia, a w spółce trzeba jeszcze wskazać miejsce przechowywania dokumentów. Według art. 86 § 2 Ordynacji podatkowej likwidator zawiadamia na piśmie organ podatkowy o miejscu przechowywania ksiąg i dokumentów, najpóźniej w ostatnim dniu istnienia spółki. W pełnej księgowości art. 76 ustawy o rachunkowości przewiduje osobę albo jednostkę, która przechowuje zbiory zlikwidowanej firmy.

Faktury wysłane do KSeF zostają w KSeF niezależnie od programu, z którego je wystawiono. Inaczej jest z dokumentami wgranymi do Firmowida. Według regulaminu po usunięciu konta albo organizacji dane znikają z usługi od razu, a kopie zapasowe istnieją jeszcze do 30 dni. Przed usunięciem pobierz więc paczki za wszystkie miesiące, które jeszcze się nie przedawniły, z zaznaczonymi zdjęciami i skanami.

## Najczęstsze pytania

### Czy trzeba drukować faktury z KSeF do KPiR?

Nie. Na pytanie o papierową archiwizację MF odpowiada, że „nie występuje obowiązek ich drukowania”.

### Czy trzeba trzymać UPO?

Nie. W odpowiedzi na pytanie 81 MF pisze: „Przepisy podatkowe nie zobowiązują podatników do przechowywania UPO”. Osoba z uprawnieniami pobierze je z KSeF w dowolnym momencie.

### Jak długo przechowywać faktury za środki trwałe?

Do przedawnienia zobowiązań podatkowych, na które wpływa amortyzacja. Gdy odpisy trwają dłużej niż 10 lat, MF każe przechowywać fakturę poza KSeF aż do tego przedawnienia.

### Czy faktury można trzymać w chmurze za granicą?

Tak, pod warunkiem z art. 112a ust. 3 ustawy o VAT. Przechowywanie elektroniczne poza Polską musi dawać organom podatkowym dostęp on-line do faktur.

## Źródła

- [Ustawa o podatku od towarów i usług, tekst jednolity (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), przepisy o przechowywaniu faktur z art. 112 do 112aa, dostęp 9.12.2026.
- [Ordynacja podatkowa, tekst jednolity (Dz.U. 2026 poz. 622)](https://api.sejm.gov.pl/eli/acts/DU/2026/622/text.pdf), art. 70 i 86, dostęp 9.12.2026.
- [Ustawa o rachunkowości, tekst jednolity (Dz.U. 2026 poz. 522)](https://api.sejm.gov.pl/eli/acts/DU/2026/522/text.pdf), art. 73a, 74 i 76, dostęp 9.12.2026.
- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/), pytania 75, 81 i 82 oraz pytanie techniczne 1, dostęp 9.12.2026.
- [MF: Zakres obowiązkowego KSeF](https://ksef.podatki.gov.pl/informacje-ogolne-ksef-20/zakres-obowiazkowego-ksef/), dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
