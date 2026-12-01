---
title: "Jak podłączyć Firmowid do Claude i ChatGPT: krok po kroku"
description: "W ChatGPT instalujesz wtyczkę Firmowid, w Claude dodajesz serwer MCP firmowid.pl/mcp. Logujesz się kontem Firmowida i na ekranie zgody wybierasz firmę."
published: 2026-12-01
updated: 2026-12-01
category: claude-i-chatgpt
---

Firmowid podłączasz do ChatGPT jako wtyczkę z katalogu, a do Claude, Cursora i innych programów adresem serwera MCP: `https://firmowid.pl/mcp`. Logujesz się kontem Firmowida i na ekranie zgody wybierasz firmę. Hasła do KSeF ani do banku AI nie dostaje.

**Co trzeba mieć:** konto w Firmowidzie z dostępem do firmy oraz konto w Claude, ChatGPT albo innym programie, który obsługuje serwery MCP.

## Krok 1. Dodaj Firmowid w swoim programie

**ChatGPT.** Firmowid jest tam oficjalną wtyczką (plugin). W Firmowidzie otwórz Ustawienia → Integracje i kliknij „Dodaj do ChatGPT”, a potem zainstaluj wtyczkę w ChatGPT.

**Claude, Cursor i inne programy.** W ustawieniach programu znajdź miejsce na własny serwer MCP. W Claude nazywa się to konektorem. Wklej adres:

`https://firmowid.pl/mcp`

Klucza API ani hasła nie wpisujesz. Program sam przekieruje Cię do logowania.

## Krok 2. Zaloguj się kontem Firmowida

Otworzy się strona logowania Firmowida. Jeśli nie masz jeszcze konta albo firmy, najpierw je założysz, a potem wrócisz do zgody.

## Krok 3. Wybierz firmę na ekranie zgody

Ekran ma nagłówek „Połączyć Claude z Firmowidem?” albo z nazwą innego programu. Przy kilku firmach zobaczysz zdanie „Wybierz firmę, w której Claude będzie działać.”. Jedno połączenie obejmuje jedną firmę.

Pod spodem jest lista tego, co program dostanie:

| Napis na ekranie zgody                                                                                      | Rodzaj dostępu         |
| ----------------------------------------------------------------------------------------------------------- | ---------------------- |
| „Czyta faktury, kontrahentów, przelewy, wynagrodzenia, czas pracy i urlopy w firmie”                        | odczyt                 |
| „Zapisuje czas pracy i urlopy, dodaje notatki i kategorie oraz dopasowuje przelewy do faktur i wynagrodzeń” | zapis                  |
| „Zmienia Twój profil, w tym numer konta do wypłaty”                                                         | zapis                  |
| „Zapisuje szkice faktur, które trafiają do KSeF dopiero po Twoim potwierdzeniu”                             | zapis po potwierdzeniu |
| „Nie dostaje danych logowania do KSeF ani do banku”                                                         | brak dostępu           |

Kliknij **Zezwól**. Przycisk „Odrzuć” przerywa połączenie. Stopka mówi, dokąd wrócisz po decyzji.

## Krok 4. Zadaj pierwsze pytanie

Wróć do rozmowy i sprawdź, czy połączenie działa.

| Polecenie                                                      | Co się stanie                                              |
| -------------------------------------------------------------- | ---------------------------------------------------------- |
| „Pokaż moje sesje pracy z tego tygodnia”                       | odczyt, widzisz tylko własne sesje                         |
| „Które faktury sprzedaży nie mają przelewu?”                   | odczyt, potrzebna rola z dostępem do finansów              |
| „Przygotuj fakturę dla klienta takiego jak w zeszłym miesiącu” | otwiera podgląd, fakturę wystawia dopiero Twoje kliknięcie |

AI widzi tyle, na ile pozwala Twoja rola w firmie. Pracownik zobaczy swój czas, urlopy i projekty, a faktur firmy nie.

## Co warto wiedzieć po podłączeniu

| Sprawa                                   | Jak jest                                        |
| ---------------------------------------- | ----------------------------------------------- |
| Faktura i korekta                        | trafiają do KSeF po kliknięciu w oknie podglądu |
| Pozostałe zapisy, na przykład czas pracy | wykonują się od razu po poleceniu               |
| Ponowne logowanie                        | po 30 dniach bez użycia                         |
| Zmiana albo reset hasła                  | odwołuje wszystkie połączenia                   |
| Druga firma                              | osobne połączenie i osobna zgoda                |

Połączenie z Claude i ChatGPT jest w każdym planie, także Darmowym. Gdy z Firmowidem ma się łączyć program, przy którym nikt nie siedzi, na przykład sklep internetowy, użyj [publicznego API](/funkcje/api). Pełną listę narzędzi z rolami znajdziesz na stronie [Narzędzia MCP Firmowida](/pomoc/narzedzia-mcp), a przykłady użycia na stronie [asystent AI w aplikacji, w Claude i w ChatGPT](/funkcje/claude-chatgpt-mcp).
