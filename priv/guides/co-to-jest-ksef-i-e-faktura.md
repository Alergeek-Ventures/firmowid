---
title: "Co to jest KSeF i czym e-faktura różni się od PDF-a"
description: "KSeF w skrócie: czym e-faktura różni się od PDF-a, kogo i od kiedy obejmuje KSeF, co zmienia się 1 stycznia 2027 r. i czym wystawić pierwszą fakturę."
published: 2026-10-29
updated: 2026-12-30
category: ksef-w-praktyce
read_next:
  - pierwsza-faktura-ksef
  - ksef-od-1-stycznia-2027-male-firmy
  - limit-10000-ksef
---

Krajowy System e-Faktur działał dobrowolnie od 2022 r. Obowiązkowy stał się 1 lutego 2026 r. Faktury zaczęli w nim wtedy wystawiać najwięksi podatnicy, ze sprzedażą powyżej 200 mln zł brutto w 2024 r., a odbierać wszystkie firmy. Pozostałe przedsiębiorstwa dołączyły 1 kwietnia 2026 r. Najmniejsze, których faktury objęte obowiązkiem nie przekraczały [10 000 zł brutto miesięcznie](/poradnik/limit-10000-ksef), miały wyjątek do końca 2026 r. Od 1 stycznia 2027 r. fakturę dla innej firmy wystawia w KSeF każdy przedsiębiorca.

KSeF przyjmuje faktury ustrukturyzowane, czyli pliki XML zgodne ze wzorem Ministerstwa Finansów. Fakturę przyjętą przez system uważa się za wystawioną w dniu jej przesłania, a w trybie offline w dniu z pola P_1. O przyjęciu świadczy dopiero numer KSeF. Sam komunikat o wysłaniu niczego nie przesądza.

![Terminy KSeF: od 2022 r. system dobrowolny. 1 lutego 2026 r. faktury w KSeF wystawiają najwięksi podatnicy ze sprzedażą powyżej 200 mln zł brutto w 2024 r., a odbierają wszystkie firmy. 1 kwietnia 2026 r. dołączają pozostałe firmy, z wyjątkiem do końca 2026 r. dla faktur do 10 000 zł brutto miesięcznie. 1 stycznia 2027 r. limit 10 000 zł wygasa, a czynni podatnicy VAT podają numer KSeF w tytule przelewu. Faktura jest przyjęta dopiero z numerem KSeF, PDF to tylko jej czytelna wersja.](/images/guides/ksef-terminy-2022-2027.webp)

## Co to jest KSeF i do czego służy?

Definicja Ministerstwa Finansów: „Krajowy System e-Faktur (KSeF) to system służący do wystawiania, przesyłania, odbierania i przechowywania faktur ustrukturyzowanych”. O celu MF pisze krótko: system „Pozwala także unikać błędów przy ich wystawianiu”.

## Co to jest e-faktura?

Według MF: „To zgodny z wzorem plik XML, przesłany do systemu KSeF, któremu został nadany unikalny numer”. Dalej ministerstwo dodaje: „W KSeF znajdzie ją odbiorca (podatnik posiadający NIP) i tu jest archiwizowana przez 10 lat”.

## Kogo obowiązuje KSeF?

Ministerstwo: „Co do zasady każdy podatnik (czynny i zwolniony), który ma obowiązek wystawienia faktury, będzie wystawiał ją w KSeF”. Osoba prywatna nie musi mieć dostępu do systemu. Opisuje to tekst [faktura dla osoby prywatnej a KSeF](/poradnik/faktura-dla-osoby-prywatnej-ksef).

## Co daje KSeF firmie?

| Korzyść       | Jak opisuje ją MF                                           |
| ------------- | ----------------------------------------------------------- |
| Szybszy obieg | „faktury trafiają do odbiorcy niemal w czasie rzeczywistym” |
| Archiwum      | „Stały dostęp do faktur przez 10 lat”                       |
| Zwrot VAT     | „w 40 dni zamiast 60”                                       |

## Czy KSeF sprawdza kontrahenta?

Nie. Na pytanie, czy system sprawdza status kontrahenta w Wykazie Podatników VAT, MF odpowiada: „Aktualnie nie jest planowane wprowadzenie takiej funkcjonalności”. Fakturę z pomylonym NIP nabywcy poprawia [korekta do zera](/poradnik/korekta-faktury-ksef) i nowa faktura.

## E-faktura a PDF

Plik PDF jest przy e-fakturze wizualizacją, czyli czytelną wersją danych, na której umieszcza się kod QR z numerem KSeF. Fakturą ustrukturyzowaną nie jest.

Odbiorca nie musi faktury akceptować. MF: „W KSeF nie jest wymagana akceptacja faktur przez odbiorcę. Faktura jest uznana za otrzymaną w momencie, gdy system nada jej numer”.

## Czy do faktury w KSeF można dodać załącznik?

Można, ale tylko jako dane w pliku XML faktury. Osobnego PDF-a ani zdjęcia dołączyć się nie da. Załącznik dopuszcza art. 106gba ustawy o VAT przy usługach i dostawach z dużą liczbą pozycji, na przykład z wieloma jednostkami miary, ilościami i cenami. Cenników, umów, protokołów odbioru i treści reklamowych dołączać nie wolno.

| Zasada       | Szczegóły                                                                          |
| ------------ | ---------------------------------------------------------------------------------- |
| Zgłoszenie   | formularz ZGL_ZAL w e-Urzędzie Skarbowym, realizacja do 3 dni roboczych            |
| Struktura    | tylko FA(3)                                                                        |
| Rozmiar      | faktura z załącznikiem do 3 MB, zwykła do 1 MB                                     |
| Wysyłka      | w sesji wsadowej, z programu połączonego z API KSeF                                |
| Narzędzia MF | Aplikacja Podatnika, aplikacja mobilna i e-mikrofirma taką fakturę tylko odbierają |

Błąd w załączniku poprawia się fakturą korygującą, tak jak błąd w samej fakturze.

## Co zmienia się 1 stycznia 2027 r.

Z początkiem 2027 r. [wygasa wyjątek dla sprzedaży do 10 000 zł brutto miesięcznie](/poradnik/ksef-od-1-stycznia-2027-male-firmy), a do płatności między czynnymi podatnikami VAT stosuje się art. 108g ustawy o VAT, który wymaga podania w tytule przelewu [numeru KSeF opłacanej faktury](/poradnik/numer-ksef-w-przelewie-2027).

Dla sprzedaży konsumenckiej nic się nie zmienia. MF: „Wystawianie w KSeF faktur na rzecz konsumentów nie jest obowiązkowe”. O firmach zwolnionych z VAT jest osobny tekst: [zwolnienie z VAT a KSeF](/poradnik/zwolnienie-z-vat-a-ksef-2027).

## Czym wystawić fakturę w KSeF

MF wymienia dwie drogi: „programów finansowo-księgowych, o ile są zintegrowane z KSeF (integracja przez API)” oraz „bezpłatnych narzędzi Ministerstwa Finansów”. [Zakup programu](/poradnik/ksef-w-banku-aplikacja-mf-czy-program) nie jest więc warunkiem. Nasz [Firmowid](/ksef) łączy się z KSeF przez API, wystawia faktury bez limitu także w planie Darmowym, co dwie godziny pobiera faktury kosztowe i dopasowuje przelewy z konta firmowego do faktur. Próbną fakturę bez skutków prawnych opisuje tekst [pierwsza faktura w KSeF](/poradnik/pierwsza-faktura-ksef).

## Źródła

- [MF: Zakres obowiązkowego KSeF](https://ksef.podatki.gov.pl/informacje-ogolne-ksef-20/zakres-obowiazkowego-ksef/), dostęp 11.11.2026.
- [MF: Etapy wdrożenia KSeF 2.0](https://ksef.podatki.gov.pl/etapy-wdrozenia-ksef/), dostęp 11.11.2026.
- [MF: Aplikacja Podatnika KSeF 2.0](https://ksef.podatki.gov.pl/aplikacja-podatnika-ksef-20/), dostęp 11.11.2026.
- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/), dostęp 11.11.2026 i 24.11.2026.
- [MF: Moduł zgłoszeń faktur z załącznikiem w e-US](https://ksef.podatki.gov.pl/wyjasnienia/ministerstwo-finansow-udostepnilo-w-e-us-modul-zgloszen-faktur-z-zalacznikiem-dla-ksef-20/) i [Podręcznik KSeF 2.0, cz. III, rozdział 1](https://ksef.podatki.gov.pl/media/pr2dfos2/podrecznik-ksef-20-cz-iii-dodatkowe-funkcjonalnosci-ksef-06112026.pdf), dostęp 14.12.2026.

_To informacja ogólna, nie porada podatkowa._
