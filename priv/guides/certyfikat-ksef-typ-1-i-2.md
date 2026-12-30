---
title: "Certyfikat KSeF: jak pobrać, typ 1 i 2, ważność"
description: "Certyfikat KSeF pobiera się w Aplikacji Podatnika KSeF 2.0. Typ 1 loguje program do systemu, typ 2 podpisuje faktury offline, oba są ważne do 2 lat."
published: 2026-11-12
updated: 2026-12-30
category: ksef-w-praktyce
read_next:
  - tryb-offline-ksef
  - kod-qr-na-fakturze-ksef
  - dostep-do-ksef-jdg-i-ksiegowa
---

KSeF wydaje dwa typy certyfikatów. Typ 1 służy do logowania, typ 2 do drugiego kodu QR z napisem „CERTYFIKAT” na fakturze offline. O oba wnioskuje się w Aplikacji Podatnika KSeF 2.0, a od 1 stycznia 2027 r. także w [Nowej Aplikacji Podatnika KSeF](https://ksef.podatki.gov.pl/nowa-aplikacja-podatnika-ksef/). Oba są ważne najwyżej 2 lata.

|                                  | Certyfikat typu 1                                         | Certyfikat typu 2                                                  | Token                                                                                   |
| -------------------------------- | --------------------------------------------------------- | ------------------------------------------------------------------ | --------------------------------------------------------------------------------------- |
| Do czego                         | logowanie do KSeF przez program                           | drugi kod QR na fakturze offline wręczanej przed wysłaniem do KSeF | logowanie programu do KSeF                                                              |
| Gdzie powstaje                   | Aplikacja Podatnika KSeF 2.0 albo program połączony z API | Aplikacja Podatnika KSeF 2.0 albo program połączony z API          | Aplikacja Podatnika KSeF 2.0 albo program połączony z API                               |
| Ważność                          | do 2 lat                                                  | do 2 lat                                                           | sprzed 1.01.2027 r.: do 30.11.2027 r., późniejszy: 90 dni albo wybrany okres do 365 dni |
| Zawiera uprawnienia              | nie                                                       | nie                                                                | tak, wybrane przy generowaniu                                                           |
| Działa dla kilku firm            | tak                                                       | tak                                                                | nie                                                                                     |
| Można przekazać biuru księgowemu | nie, biuru księgowemu nadaje się uprawnienia              | nie                                                                | nie, tokenem posługuje się ten, kto go wygenerował                                      |

## Kto może wygenerować certyfikat KSeF?

Według podręcznika KSeF 2.0 certyfikat dostaje osoba fizyczna identyfikowana numerem NIP, czyli na przykład właściciel jednoosobowej działalności, albo numerem PESEL, czyli na przykład pracownik, o ile ma w KSeF jakiekolwiek uprawnienie. Spółka z o.o. i inny podmiot, który nie jest osobą fizyczną, występuje o certyfikat po zalogowaniu pieczęcią kwalifikowaną. Wtedy na fakturze wystawionej przez pracownika widać w systemie dane spółki, a nie jego nazwisko.

O certyfikat z danymi osoby fizycznej może wnioskować tylko ta osoba i tylko ona może go pobrać.

## Jak uzyskać certyfikat KSeF dla JDG?

Od listopada 2025 r. do końca stycznia 2026 r. wnioski przyjmował Moduł Certyfikatów i Uprawnień (MCU). Od lutego 2026 r. wnioskowanie i pobieranie działa w Aplikacji Podatnika KSeF 2.0 oraz przez API, z którego korzystają programy do faktur. Przedsiębiorca loguje się tam Profilem Zaufanym albo podpisem kwalifikowanym i składa wniosek z danymi zgodnymi z tymi, którymi się zalogował. We wniosku można wskazać dzień, od którego certyfikat ma być ważny. MF pokazuje te ekrany w instrukcji wideo „Składanie wniosku o certyfikat i zarządzanie certyfikatami” na stronie aplikacji.

Samym certyfikatem do Aplikacji Podatnika zalogować się nie da. Ministerstwo zaznacza, że działa on w programach komercyjnych połączonych z API KSeF 2.0.

## Ile ważny jest certyfikat w KSeF?

Nie dłużej niż 2 lata. Okres liczy się od daty wskazanej we wniosku, a gdy jej nie podano, od dnia wydania certyfikatu. MF podaje przykład: wniosek z 10 listopada 2025 r. z datą początkową 1 lutego 2026 r. daje certyfikat ważny przez 2 lata od 1 lutego. Przed tą datą nie da się nim uwierzytelnić.

Kolejny certyfikat system wyda najwcześniej na miesiąc przed końcem ważności najstarszego aktywnego.

## Ile certyfikatów KSeF można mieć?

| Na kogo wydany                     | Aktywne | Nowe, do użycia po wygaśnięciu obecnych | Wnioski w ciągu 30 dni |
| ---------------------------------- | ------- | --------------------------------------- | ---------------------- |
| PESEL osoby fizycznej              | 6       | 6                                       | 12                     |
| NIP osoby fizycznej                | 100     | 100                                     | 300                    |
| NIP spółki lub innego podmiotu     | 100     | 100                                     | 300                    |
| Podpis lub pieczęć bez NIP i PESEL | 6       | 6                                       | 12                     |

Limit wniosków liczy się niezależnie od unieważnień. W przykładzie z podręcznika pracownik dwanaście razy pobrał i unieważnił certyfikat w dwa tygodnie, a przy trzynastej próbie system odmówił do końca okresu 30 dni.

## Czy certyfikat KSeF jest obowiązkowy?

Ministerstwo nie wymaga certyfikatu od każdego podatnika, a w podręczniku nazywa typ 1 jedną z dopuszczalnych metod uwierzytelnienia, obok Węzła krajowego, podpisu kwalifikowanego, pieczęci i tokenu. W bezpłatnych narzędziach MF, w tym w Aplikacji Podatnika, certyfikatem zalogować się nie można, więc przedsiębiorca, który wystawia tam faktury po zalogowaniu Profilem Zaufanym, typu 1 nie używa wcale.

| Sposób pracy                                                  | Typ 1       | Typ 2                    |
| ------------------------------------------------------------- | ----------- | ------------------------ |
| Aplikacja Podatnika KSeF 2.0, logowanie Profilem Zaufanym     | nie         | nie                      |
| Program do faktur połączony tokenem                           | nie         | tylko dla faktur offline |
| Program do faktur połączony certyfikatem                      | tak         | tylko dla faktur offline |
| Faktury w trybie offline24, przy niedostępności i awarii KSeF | nie dotyczy | tak                      |

Certyfikat typu 2 służy do wygenerowania kodu QR, który według MF pozwala nabywcy potwierdzić tożsamość wystawcy faktury otrzymanej poza systemem. Tryby offline opisuje poradnik [tryb offline w KSeF](/poradnik/tryb-offline-ksef).

## Czy certyfikat KSeF jest nośnikiem uprawnień?

W rozdziale 2.5.9 podręcznika MF pisze: „Certyfikaty KSeF nie są natomiast nośnikiem uprawnień”, a typ 1 stanowi wyłącznie środek uwierzytelnienia, podobnie jak podpis kwalifikowany. Po zalogowaniu brane są pod uwagę uprawnienia powiązane z NIP-em lub PESEL-em zapisanym w certyfikacie, przy czym system uwzględnia powiązanie obu identyfikatorów tej samej osoby.

Podręcznik pokazuje to na przykładzie Anny Nowak, która prowadzi jednoosobową działalność, ma jeden certyfikat typu 1 i uprawnienia od firm X, Y i Z. MF pisze: „Jeżeli po określonym czasie firma Z odbierze Annie Nowak uprawnienia, to posiadany przez nią certyfikat KSeF nie ulegnie unieważnieniu”. Nowy klient też nie wymaga nowego certyfikatu, wystarczy, że nada uprawnienia.

O tokenie ten sam rozdział mówi, że „zawiera w sobie uprawnienia podatnika, które są deklarowane w momencie jego generowania”.

## Czy certyfikat KSeF można unieważnić?

Tak, i robi to wyłącznie właściciel certyfikatu. Podręcznik: „Nie jest możliwe wykonywanie jakichkolwiek operacji na certyfikatach należących do innych osób fizycznych lub podmiotów”. Żądanie unieważnienia wymaga uwierzytelnienia jedną z metod: Węzeł krajowy, podpis kwalifikowany, pieczęć kwalifikowana albo certyfikat KSeF. Unieważnienie certyfikatu typu 1, którym ktoś jest właśnie zalogowany, przerywa sesję.

Na liście swoich certyfikatów użytkownik widzi numer seryjny, nazwę własną, typ, status oraz okres ważności. Statusy są cztery: A (aktywny), Z (zablokowany), U (unieważniony) i W (wygasły).

## Do kiedy działają tokeny KSeF?

Token wytworzony przed 1 stycznia 2027 r. jest ważny do 30 listopada 2027 r., a wytworzony dotychczasowym sposobem od 1 stycznia do 30 września 2027 r. przez 90 dni od wytworzenia. Tak stanowi [rozporządzenie z 21 grudnia 2026 r. (Dz.U. poz. 1771)](https://dziennikustaw.gov.pl/DU/2026/1771), w tej części obowiązujące od 31 grudnia 2026 r.

To samo rozporządzenie wprowadza od 1 stycznia 2027 r. nowy token KSeF, któremu okres ważności nadaje się przy wytwarzaniu. Wynosi on najwyżej 365 dni, a gdy się go nie wskaże, 90 dni.

## Dlaczego token KSeF nie działa?

| Objaw                                            | Przyczyna                                                                                         |
| ------------------------------------------------ | ------------------------------------------------------------------------------------------------- |
| Program odrzuca token wygenerowany w KSeF 1.0    | według MF tokeny z KSeF 1.0 nie są zgodne z KSeF 2.0, trzeba wygenerować nowy                     |
| Tokenu nie da się odczytać ponownie              | Aplikacja Podatnika pokazuje go tylko raz, zaraz po wygenerowaniu                                 |
| Token loguje, ale wysyłka faktury jest odrzucana | token ma tylko te uprawnienia, które wybrano przy generowaniu                                     |
| Token jednej firmy nie działa w drugiej          | tokenu nie da się użyć w różnych kontekstach                                                      |
| Nie da się nim zalogować do Aplikacji Podatnika  | aplikacja MF nie przyjmuje tokenów                                                                |
| Token nie mieści się w polu programu na 64 znaki | zgłoszenia z forów: token z KSeF 2.0 jest dłuższy, potrzebna wersja programu obsługująca KSeF 2.0 |

## Certyfikat a biuro księgowe i bank

| Sytuacja                                            | Co działa                                                 |
| --------------------------------------------------- | --------------------------------------------------------- |
| Biuro księgowe ma wystawiać faktury za firmę        | uprawnienia nadane przez właściciela, nie jego certyfikat |
| Moduł KSeF w banku, np. Księgowość z Żubrem w Pekao | certyfikat pobrany z aplikacji MF i wgrany w banku        |
| Faktura offline wręczana klientowi przed wysłaniem  | certyfikat typu 2 wygenerowany wcześniej                  |

Według MF certyfikat jest osobistym poświadczeniem tożsamości i nie przekazuje się go innym osobom. Nadawanie uprawnień opisuje poradnik [dostęp do KSeF w JDG i dla biura księgowego](/poradnik/dostep-do-ksef-jdg-i-ksiegowa).

## Certyfikat w Firmowidzie

Firmowid, nasz [program do KSeF](/ksef), łączy się z KSeF na trzy sposoby: Profilem Zaufanym, certyfikatem KSeF albo tokenem. Połączenie ustawia administrator, a w ustawieniach KSeF widać typ autoryzacji i datę wygaśnięcia.

Najprościej połączyć go Profilem Zaufanym, bo wtedy Firmowid sam zamawia certyfikat w KSeF. Kto ma już własny certyfikat typu 1, wgrywa dwa pliki, `.crt` i `.key`, i podaje hasło do klucza prywatnego. Certyfikat Firmowid odnawia sam, gdy do końca ważności zostaje najwyżej 30 dni. Tokenu nie odnawia.

Certyfikatu typu 2 nie trzeba wgrywać. Gdy firma jest połączona certyfikatem, administrator włącza w ustawieniach KSeF tryb offline24, a Firmowid sam pobiera z KSeF certyfikat do faktur offline i sam go odnawia. Przy połączeniu tokenem tryb offline24 nie jest dostępny.

Zrzuty ekranu każdego kroku: [jak połączyć Firmowid z KSeF](/pomoc/polaczenie-z-ksef).

![Certyfikat typu 1 służy do logowania do KSeF, certyfikat typu 2 do drugiego kodu QR z napisem CERTYFIKAT na fakturze offline, a token do logowania programu. Oba certyfikaty są ważne do 2 lat, a token wytworzony przed 1 stycznia 2027 r. do 30 listopada 2027 r. Certyfikatu nie przekazuje się biuru księgowemu. Właściciel nadaje biuru uprawnienia.](/images/guides/certyfikat-ksef-typ-1-typ-2-token.webp)

## Źródła

- [MF: Podręcznik KSeF 2.0, cz. I, rozdziały 2.4 i 2.5](https://ksef.podatki.gov.pl/media/dmrfdixs/podrecznik-ksef-20-cz-i-rozpoczecie-korzystania-z-ksef-06082026.pdf) (wersja z sierpnia 2026 r.), dostęp 23.11.2026.
- [MF: Certyfikaty KSeF](https://ksef.podatki.gov.pl/informacje-ogolne-ksef-20/certyfikaty-ksef/), dostęp 23.11.2026.
- [Rozporządzenie Ministra Finansów i Gospodarki z 21 grudnia 2026 r. zmieniające rozporządzenie w sprawie korzystania z Krajowego Systemu e-Faktur (Dz.U. poz. 1771)](https://dziennikustaw.gov.pl/DU/2026/1771), § 1 pkt 3 i 4.
- [MF: specyfikacja API KSeF 2.0, operacje POST /tokens i POST /tokens/rev2](https://api.ksef.mf.gov.pl/docs/v2/index.html), dostęp 27.12.2026.
- [MF: Aplikacja Podatnika KSeF 2.0](https://ksef.podatki.gov.pl/aplikacja-podatnika-ksef-20/), dostęp 23.11.2026.
- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/), dostęp 23.11.2026.
- Rozporządzenie Ministra Finansów i Gospodarki z 12 grudnia 2025 r. w sprawie korzystania z Krajowego Systemu e-Faktur (Dz.U. poz. 1815), § 6 i § 13.
- [Bank Pekao: KSeF](https://www.pekao.com.pl/przedsiebiorcy/uslugi-dodatkowe/ksef.html), dostęp 10.11.2026.

_To informacja ogólna, nie porada podatkowa._
