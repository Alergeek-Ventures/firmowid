---
title: "Jak podłączyć Firmowid do Claude i ChatGPT: krok po kroku"
description: "W ChatGPT instalujesz plugin Firmowid, w Claude dodajesz serwer MCP firmowid.pl/mcp. Logujesz się kontem Firmowida i na ekranie zgody wybierasz firmę."
published: 2026-12-01
updated: 2026-12-28
category: claude-i-chatgpt
---

Firmowid podłączasz do ChatGPT jako plugin z katalogu, a do Claude, Cursora i innych programów adresem serwera MCP: `https://firmowid.pl/mcp`. Logujesz się kontem Firmowida i na ekranie zgody wybierasz firmę. Hasła do KSeF ani do banku AI nie dostaje.

**Co trzeba mieć:** konto w Firmowidzie z dostępem do firmy oraz konto w Claude, ChatGPT albo innym programie, który obsługuje serwery MCP.

## Krok 1. Dodaj Firmowid w swoim programie

**ChatGPT.** Firmowid jest tam oficjalnym pluginem. Otwórz [kartę pluginu Firmowid](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a) i kliknij „Zainstaluj wtyczkę”. Do tej karty prowadzi też przycisk „Dodaj do ChatGPT” w Firmowidzie: Ustawienia → Integracje. Zrzuty z każdego ekranu ChatGPT są na stronie [Faktury KSeF w ChatGPT](/funkcje/chatgpt).

**Claude, Cursor i inne programy.** W ustawieniach programu znajdź miejsce na własny serwer MCP. W Claude otwórz Ustawienia, potem Konektory, i kliknij „Dodaj niestandardowy konektor”. Działa to w Claude w przeglądarce i w aplikacji Claude na komputerze. Wklej adres:

`https://firmowid.pl/mcp`

Klucza API ani hasła nie wpisujesz. Program sam przekieruje Cię do logowania.

## Krok 2. Zaloguj się kontem Firmowida

Otworzy się strona logowania Firmowida. Jeśli nie masz jeszcze konta albo firmy, najpierw je założysz, a potem wrócisz do zgody.

## Krok 3. Wybierz firmę na ekranie zgody

Ekran ma nagłówek „Połączyć Claude z Firmowidem?” albo z nazwą innego programu. Przy kilku firmach zobaczysz zdanie „Wybierz firmę, w której Claude będzie działać.”. Jedno połączenie obejmuje jedną firmę.

Pod spodem jest lista tego, co program dostanie:

| Napis na ekranie zgody                                                                                                                                                                                                             | Rodzaj dostępu         |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------- |
| „Czyta sprawy ze skrzynki, faktury, pro formy, kontrahentów, przelewy, wynagrodzenia, delegacje, czas pracy, urlopy i miejsca pracy zespołu”                                                                                       | odczyt                 |
| „Zapisuje czas pracy, urlopy i miejsce pracy, dodaje notatki i kategorie, poprawia spodziewane płatności, dopasowuje przelewy do faktur, wynagrodzeń i delegacji oraz zapamiętuje dla całej firmy, że przelew nie dotyczy faktury” | zapis                  |
| „Pomija przelewy i faktury, które nie wymagają dopasowania, np. koszty zapłacone poza podłączonymi kontami”                                                                                                                        | zapis                  |
| „Prosi podłączone banki o nowe przelewy, gdy tego chcesz”                                                                                                                                                                          | zapis                  |
| „Zmienia Twój profil, w tym numer konta do wypłaty”                                                                                                                                                                                | zapis                  |
| „Dodaje faktury kosztowe z plików, które udostępniasz w rozmowie”                                                                                                                                                                  | zapis                  |
| „Zapisuje szkice faktur, które trafiają do KSeF dopiero po Twoim potwierdzeniu”                                                                                                                                                    | zapis po potwierdzeniu |
| „Przygotowuje pro formy, które wystawia dopiero po Twoim potwierdzeniu”                                                                                                                                                            | zapis po potwierdzeniu |
| „Zgłasza zespołowi Firmowid problemy z narzędziami Firmowid”                                                                                                                                                                       | zapis                  |
| „Nie dostaje danych logowania do KSeF ani do banku”                                                                                                                                                                                | brak dostępu           |

Kliknij **Zezwól**. Przycisk „Odrzuć” przerywa połączenie. Stopka mówi, dokąd wrócisz po decyzji.

## Krok 4. Zadaj pierwsze pytanie

Wróć do rozmowy i sprawdź, czy połączenie działa.

| Polecenie                                                      | Co się stanie                                              |
| -------------------------------------------------------------- | ---------------------------------------------------------- |
| „Pokaż moje sesje pracy z tego tygodnia”                       | odczyt, widzisz tylko własne sesje                         |
| „Które faktury sprzedaży nie mają przelewu?”                   | odczyt, potrzebna rola z dostępem do finansów              |
| „Przygotuj fakturę dla klienta takiego jak w zeszłym miesiącu” | otwiera podgląd, fakturę wystawia dopiero Twoje kliknięcie |

AI widzi tyle, na ile pozwala Twoja rola w firmie. Pracownik zobaczy swój czas, urlopy i projekty oraz to, kto z zespołu dziś pracuje i gdzie, a faktur firmy nie.

## Jak wystawić fakturę przez Claude?

1. Napisz w rozmowie, komu i za co wystawiasz fakturę, np. „Faktura dla Pracowni Lipa sp. z o.o., 10 godzin konsultacji po 180 zł netto, termin 14 dni”.
2. Claude dopyta o brakujące dane, np. NIP nabywcy, i otworzy okno „Potwierdź fakturę” z podglądem.
3. Sprawdź numer, nabywcę i kwoty.
4. Kliknij „Potwierdź i wyślij do KSeF”. Numer KSeF pojawi się w oknie, gdy KSeF przyjmie fakturę.

Okno potwierdzenia działa w standardzie MCP Apps, który obsługują Claude i ChatGPT. Zgoda napisana w rozmowie faktury nie wystawi. Firmę trzeba wcześniej połączyć z KSeF w aplikacji, a nabywca musi mieć NIP albo zagraniczny numer podatkowy.

## Co warto wiedzieć po podłączeniu

| Sprawa                                   | Jak jest                                        |
| ---------------------------------------- | ----------------------------------------------- |
| Faktura i korekta                        | trafiają do KSeF po kliknięciu w oknie podglądu |
| Pozostałe zapisy, na przykład czas pracy | wykonują się od razu po poleceniu               |
| Ponowne logowanie                        | po 30 dniach bez użycia                         |
| Zmiana albo reset hasła                  | odwołuje wszystkie połączenia                   |
| Druga firma                              | osobne połączenie i osobna zgoda                |

Połączenie z Claude i ChatGPT jest w każdym planie, także Darmowym. Gdy z Firmowidem ma się łączyć program, przy którym nikt nie siedzi, na przykład sklep internetowy, użyj [publicznego API](/funkcje/api). Pełną listę narzędzi z rolami znajdziesz na stronie [Narzędzia MCP Firmowida](/pomoc/narzedzia-mcp), a przykłady użycia na stronie [asystent AI w aplikacji, w Claude i w ChatGPT](/funkcje/claude-chatgpt-mcp).
