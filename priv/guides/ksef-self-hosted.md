---
title: "KSeF self-hosted: czy własny serwer jest bezpieczniejszy?"
description: "Porównaj KSeF self-hosted z chmurą i programem desktopowym. Sprawdź kopie, aktualizacje, dostęp użytkowników i koszty utrzymania."
published: 2026-11-07
updated: 2026-12-29
category: ai-api-i-open-source
read_next:
  - polskie-programy-open-source-do-faktur
  - chatgpt-faktury-bank-bezpieczenstwo
  - przechowywanie-faktur-ksef
---

Własny serwer nie jest z założenia bezpieczniejszy od chmury dostawcy. Daje kontrolę nad tym, gdzie leżą dane, ale aktualizacje aplikacji, certyfikat TLS, konta użytkowników i kopie zapasowe obsługuje wtedy administrator firmy. CISA zaleca przechowywanie kopii oddzielnie od systemu, którego dotyczą. Dotyczy to również naszego Firmowida, którego [kod na licencji AGPL-3.0](/open-source) można uruchomić na własnym serwerze. Przed przeniesieniem prawdziwych faktur zrób próbę opisaną w poradniku [Jak bezpiecznie przetestować KSeF](/poradnik/jak-bezpiecznie-przetestowac-ksef) i dodaj do niej odtworzenie bazy z kopii na innym serwerze.

## Trzy sposoby przechowywania danych

| Model              | Gdzie działa program           | Kto robi aktualizacje i kopie | Typowe zastosowanie                                 |
| ------------------ | ------------------------------ | ----------------------------- | --------------------------------------------------- |
| chmura dostawcy    | infrastruktura dostawcy        | dostawca                      | firma bez własnego administratora                   |
| self-hosting       | własny serwer albo wybrany VPS | firma lub jej administrator   | firma wymagająca kontroli nad serwerem i wdrożeniem |
| program desktopowy | jeden komputer                 | użytkownik tego komputera     | praca z jednego stanowiska                          |

![Chmura dostawcy, self-hosting i program desktopowy: gdzie działa program, kto robi aktualizacje i kopie zapasowe oraz dla kogo jest każdy model.](/images/guides/ksef-self-hosted-chmura-czy-wlasny-serwer.webp)
_Na własnym serwerze aktualizacje i kopie robi firma albo jej administrator._

## Kontrola przed uruchomieniem self-hostingu

1. Włącz automatyczne aktualizacje systemu operacyjnego albo wyznacz ich stały termin.
2. Ogranicz panel administracyjny do osób, które go potrzebują.
3. Włącz uwierzytelnianie wieloskładnikowe, jeśli program je obsługuje.
4. Szyfruj połączenie certyfikatem TLS.
5. Rób kopię bazy i kluczy szyfrujących poza serwerem produkcyjnym.
6. Odtwórz kopię na osobnym środowisku i zapisz czas odtworzenia.
7. Ustal, kto reaguje po nieudanej wysyłce do KSeF.
8. Sprawdź dziennik logowań i zmian uprawnień.

## Kiedy własny serwer ma sens

| Sytuacja                                               | Decyzja do rozważenia                                 |
| ------------------------------------------------------ | ----------------------------------------------------- |
| masz administratora i procedurę kopii                  | self-hosting daje kontrolę nad infrastrukturą         |
| klient wymaga określonego miejsca przetwarzania danych | porównaj wymaganie z dokumentacją programu i hostingu |
| nie masz osoby odpowiedzialnej za aktualizacje         | wybierz usługę hostowaną albo zleć utrzymanie         |
| chcesz tylko wystawiać i odbierać kilka faktur         | sprawdź bezpłatną Aplikację Podatnika KSeF 2.0        |
| program ma działać tylko na jednym komputerze          | rozważ program desktopowy zamiast serwera             |

## Koszt, którego nie ma w cenniku licencji

- serwer lub VPS,
- domena i certyfikat,
- kopie zapasowe poza głównym serwerem,
- monitoring,
- czas na aktualizacje programu i systemu,
- próbne odtworzenie bazy,
- obsługa awarii poza godzinami pracy.

## Firmowid na własnym serwerze

| Element                     | Stan                                                                                                                                          |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| kod                         | AGPL-3.0-or-later, publiczne repozytorium, ten sam kod co na firmowid.pl                                                                      |
| sposób działania            | aplikacja webowa w Phoenix LiveView, obok PostgreSQL, magazyn plików zgodny z S3 i Gotenberg do PDF-ów                                        |
| aktualizacje                | bez wydań z numerem wersji, instalację budujesz z gałęzi `main`                                                                               |
| KSeF                        | połączenie Profilem Zaufanym, certyfikatem albo tokenem, wystawianie i wysyłka faktur, korekty, tryb offline24 i pobieranie faktur kosztowych |
| bank                        | Open Banking przez własne konto w GoCardless i automatyczne dopasowanie przelewów do faktur                                                   |
| asystent AI i odczyt plików | własne klucze OpenRouter i OpenAI                                                                                                             |
| czas pracy i zespół         | ewidencja według projektu i pracownika, urlopy, delegacje, analiza rentowności                                                                |
| utrzymanie                  | po stronie firmy                                                                                                                              |

Bez kluczy do zewnętrznych usług program działa, tylko bez funkcji, które z nich korzystają. Instrukcja uruchomienia jest w pliku README, a opis wersji z otwartym kodem na stronie [open source](/open-source).

## Test przed przeniesieniem prawdziwych faktur

1. Uruchom osobne środowisko testowe.
2. Dodaj użytkownika z ograniczonymi uprawnieniami.
3. Wystaw i wyślij fakturę z fikcyjnymi danymi do środowiska testowego KSeF (w Firmowidzie ustawienie `KSEF_ENV=test`).
4. Pobierz dokument oraz numer KSeF.
5. Wystaw fakturę korygującą.
6. Zrób kopię bazy.
7. Zainstaluj aktualizację.
8. Odtwórz bazę z kopii.
9. Usuń dostęp osobie testowej.

## Dalsze czytanie

- [Polskie programy open source do faktur](/poradnik/polskie-programy-open-source-do-faktur)
- [Jak bezpiecznie przetestować KSeF](/poradnik/jak-bezpiecznie-przetestowac-ksef)
- [Jak wybrać program do faktur](/poradnik/jak-wybrac-program-do-faktur)
- [Cennik Firmowida](/cennik)

## Źródła

- [Firmowid: kod źródłowy, README i licencja AGPL-3.0](https://github.com/Alergeek-Ventures/firmowid), dostęp 29.12.2026.
- [Ministerstwo Finansów: Aplikacja Podatnika KSeF 2.0](https://ksef.podatki.gov.pl/aplikacja-podatnika-ksef-20/), dostęp 27.10.2026.
- [CISA: Back Up Business Data](https://www.cisa.gov/secure-our-world/back-business-data), dostęp 6.11.2026.
- [CISA: Require Multifactor Authentication](https://www.cisa.gov/secure-our-world/require-multifactor-authentication), dostęp 6.11.2026.
