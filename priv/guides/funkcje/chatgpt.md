---
title: "Faktury KSeF w ChatGPT"
description: "Fakturę przygotowujesz w rozmowie z ChatGPT, a do KSeF wysyłasz ją kliknięciem w oknie Firmowida. Plugin działa w darmowym ChatGPT i w planie Darmowym."
published: 2026-12-03
updated: 2026-12-29
landing:
  kicker: "Funkcje · ChatGPT"
  note: "Ty klikasz, nie czat"
  quote: "faq"
  sections: "wide"
  cta:
    label: "Dodaj do ChatGPT"
    href: "https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a"
  confirm:
    prompt: "Firmowid, wystaw fakturę dla Demopolu: 10 h konsultacji po 200 zł."
    number: "FV 12/2026"
    buyer: "Demopol sp. z o.o."
    items:
      - name: "Konsultacje, 10 h × 200,00 zł"
        amount: "2 000,00 zł"
      - name: "VAT 23%"
        amount: "460,00 zł"
    total: "2 460,00 zł"
    status: "Faktura FV 12/2026 jest w KSeF. Numer KSeF widzisz w rozmowie."
  facts:
    - label: "Plugin"
      value: "oficjalny, w katalogu ChatGPT"
    - label: "Cena"
      value: "0 zł w planie Darmowym i w darmowym ChatGPT"
    - label: "Faktura do KSeF"
      value: "dopiero po Twoim kliknięciu"
---

Fakturę do KSeF wystawisz, a rentowność firmy sprawdzisz w rozmowie z ChatGPT.

![Karta pluginu Firmowid w ChatGPT z trzema gotowymi poleceniami](/images/guides/funkcje/chatgpt-karta.webp)

## Polecenia na start

Kliknij polecenie, a otworzy się w ChatGPT, gotowe do wysłania. Trzy pierwsze czekają też na karcie pluginu.

| Polecenie w ChatGPT                                                                                                   | Co dostaniesz                                       |
| --------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------- |
| „Które faktury sprzedażowe są po terminie i o ile dni?”                                                               | listę zaległych faktur z liczbą dni po terminie     |
| „Chcę wystawić fakturę dla firmy. Zapytaj mnie o dane.”                                                               | pytania o nabywcę i pozycje, a potem okno faktury   |
| „Przeanalizuj finanse mojej firmy: co zmieniło się najbardziej w ostatnich miesiącach i które koszty rosną po cichu?” | porównanie miesięcy i koszty, które rosną           |
| „Które faktury sprzedaży nie mają przelewu?”                                                                          | faktury, do których nie przyszła jeszcze wpłata     |
| „Które przelewy z tego miesiąca nie mają faktury?”                                                                    | przelewy bez dokumentu razem z pasującymi fakturami |
| „Jakie faktury kosztowe przyszły z KSeF w tym tygodniu?”                                                              | nowe koszty ze sprzedawcą i kwotą                   |
| „Pokaż moje sesje pracy z tego tygodnia”                                                                              | Twój czas pracy z podziałem na projekty             |

## Jak to działa

Piszesz do ChatGPT tak, jak do człowieka. Firmowid dokłada do rozmowy dane Twojej firmy i okno, w którym zatwierdzasz fakturę.

Nie masz jeszcze pluginu? [Dodasz go w czterech krokach](#jak-dodac-firmowida-do-chatgpt).

| Krok    | Gdzie                   | Co                                                      |
| ------- | ----------------------- | ------------------------------------------------------- |
| Napisz  | czat w ChatGPT          | „Chcę wystawić fakturę dla firmy. Zapytaj mnie o dane.” |
| Sprawdź | okno Firmowida w czacie | podgląd faktury: numer, nabywca, pozycje i kwoty        |
| Kliknij | przycisk w oknie        | faktura idzie do KSeF, a numer KSeF wraca do rozmowy    |

## Faktura nie wyjdzie bez Twojego kliknięcia

ChatGPT zbiera dane w rozmowie i otwiera okno „Potwierdź fakturę”. W tym oknie wybierasz numer i sprawdzasz podgląd.

Fakturę wystawia dopiero przycisk **„Potwierdź i wyślij do KSeF”**. Zgoda napisana w czacie nie wystarczy.

![Okno „Potwierdź fakturę” w ChatGPT z podglądem faktury i przyciskiem „Potwierdź i wyślij do KSeF”](/images/guides/funkcje/mcp-potwierdz-fakture.webp)

Po kliknięciu okno pokazuje, co dzieje się z fakturą: wysyłka, przyjęcie przez KSeF z numerem KSeF albo powrót do szkicu. Korekta działa tak samo.

Drugie kliknięcie nie wystawi drugiej faktury. Jeśli po podglądzie zmienisz dane, potwierdzasz jeszcze raz.

## Co jeszcze umie

| Zadanie                              | W ChatGPT                                |
| ------------------------------------ | ---------------------------------------- |
| Czyta faktury sprzedażowe i kosztowe | tak                                      |
| Wystawia fakturę i korektę dla firmy | tak, po kliknięciu w oknie               |
| Wystawia pro formę dla firmy         | tak, po kliknięciu w oknie               |
| Łączy przelewy z fakturami           | tak                                      |
| Analizuje przychody i koszty         | tak                                      |
| Mierzy czas pracy                    | tak, tylko Twój                          |
| Składa wniosek o urlop               | tak, tylko Twój, od planu Przedsiębiorca |
| Łączy konto z KSeF albo bankiem      | nie, to robisz w aplikacji               |

ChatGPT widzi tyle, na ile pozwala Twoja rola w firmie. Hasła do KSeF ani do banku nie dostaje. Połączenie możesz w aplikacji przełączyć na „Tylko odczyt”.

## Jak dodać Firmowida do ChatGPT

| Krok             | Gdzie                     | Co                                                                                                                                                 | Ekran                                                                                                                                           |
| ---------------- | ------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| Znajdź plugin    | ChatGPT, sekcja „Wtyczki” | wpisz „Firmowid” w wyszukiwarce albo otwórz [kartę pluginu Firmowid](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a) | ![Krok 1: plugin Firmowid w wyszukiwarce wtyczek w ChatGPT](/images/guides/funkcje/chatgpt-krok-1-szukaj.webp)                                  |
| Zainstaluj       | karta pluginu             | kliknij „Zainstaluj wtyczkę”                                                                                                                       | ![Krok 2: przycisk „Zainstaluj wtyczkę” na karcie pluginu Firmowid](/images/guides/funkcje/chatgpt-krok-2-zainstaluj.webp)                      |
| Połącz z kontem  | okno pluginu              | kliknij „Połącz aplikację Firmowid”, zaloguj się kontem Firmowida albo załóż nowe, wybierz firmę i kliknij „Zezwól”                                | ![Krok 3: przyciski „Połącz aplikację Firmowid” i „Anuluj” w oknie pluginu](/images/guides/funkcje/chatgpt-krok-3-polacz.webp)                  |
| Napisz polecenie | rozmowa w ChatGPT         | wpisz @Firmowid i pytanie, na przykład o faktury po terminie                                                                                       | ![Krok 4: pole rozmowy w ChatGPT z oznaczeniem Firmowid i pytaniem o faktury po terminie](/images/guides/funkcje/chatgpt-krok-4-polecenie.webp) |

Tę samą kartę otworzysz z aplikacji: strona „Integracje”, przycisk „Dodaj do ChatGPT”. Wszystkie ekrany po kolei opisuje instrukcja [Jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).

## Ile to kosztuje

|                           | Cena            |
| ------------------------- | --------------- |
| Plan Darmowy Firmowida    | 0 zł, bez karty |
| ChatGPT, plan Free        | 0 zł            |
| Faktury i wysyłka do KSeF | bez limitu      |

Płatne plany Firmowida dodają między innymi więcej banków i wyższy limit pytań do asystenta AI w aplikacji. Szczegóły są w [cenniku](/cennik).

## Firmowid a inne programy w ChatGPT

Fakturę z ChatGPT wystawi też inFakt, ale w płatnym planie i z potwierdzeniem odpowiedzią w rozmowie. Fakturownia daje ChatGPT swoje dane tylko do odczytu.

| Program     | Faktura do KSeF z rozmowy | Jak zatwierdzasz fakturę                   | Przelewy z banku          | Czas pracy i zysk z projektu | Najtańszy plan z AI     |
| ----------- | ------------------------- | ------------------------------------------ | ------------------------- | ---------------------------- | ----------------------- |
| Firmowid    | tak                       | przyciskiem pod podglądem faktury w czacie | tak, łączy je z fakturami | tak                          | 0 zł                    |
| inFakt      | tak                       | odpowiedzią w rozmowie                     | nie                       | nie                          | płatny, brak planu 0 zł |
| Fakturownia | nie, tylko odczyt         | nie dotyczy                                | nie                       | nie                          | 0 zł, tylko odczyt      |

Pozostałe programy porównuje poradnik [Faktura w ChatGPT: które programy wystawiają ją do KSeF](/poradnik/faktura-w-chatgpt-ksef).

## Najważniejsze dane

|                       |                                                         |
| --------------------- | ------------------------------------------------------- |
| Nazwa pluginu         | Firmowid, w katalogu pluginów ChatGPT od 27.11.2026     |
| Autor                 | Alergeek Ventures sp. z o.o.                            |
| Plan ChatGPT          | każdy, także Free                                       |
| Plan Firmowida        | każdy, także Darmowy                                    |
| Logowanie             | konto Firmowida, ekran zgody z wyborem firmy            |
| Faktury przez ChatGPT | tylko dla firm                                          |
| Wysyłka do KSeF       | przycisk „Potwierdź i wyślij do KSeF” w oknie Firmowida |
| Ponowne logowanie     | po 30 dniach bez użycia                                 |
| Druga firma           | osobne połączenie i osobna zgoda                        |

Zobacz też: [porównanie programów, które wystawiają faktury z ChatGPT](/poradnik/faktura-w-chatgpt-ksef) · [asystent AI w aplikacji, w Claude i w ChatGPT](/funkcje/claude-chatgpt-mcp) · [lista narzędzi](/pomoc/narzedzia-mcp) · [cennik](/cennik)

## Claude, Cursor i inne

Te same dane masz poza ChatGPT. Firmowid działa jako serwer MCP pod adresem `https://firmowid.pl/mcp`.

[Asystent AI w aplikacji, w Claude i w ChatGPT](/funkcje/claude-chatgpt-mcp)

## Najczęstsze pytania

### Czy ChatGPT może wystawić fakturę w KSeF?

Tak, jeśli program, w którym fakturujesz, ma plugin do ChatGPT. Z Firmowidem faktura trafia do KSeF po kliknięciu w oknie faktury w czacie.

### Jak podłączyć ChatGPT do programu do faktur?

Program musi mieć plugin w katalogu ChatGPT albo serwer MCP. Firmowid instalujesz z karty pluginu i logujesz się kontem Firmowida, bez kluczy API. Kroki ze zrzutami są w sekcji [Jak dodać Firmowida do ChatGPT](#jak-dodac-firmowida-do-chatgpt).

### Czy plugin działa w darmowym ChatGPT?

Tak. Działa w planie Free, także w Polsce.

### Czy to oficjalny plugin?

Tak. Jest w katalogu pluginów ChatGPT pod nazwą „Firmowid”, a jego autorem jest Alergeek Ventures sp. z o.o.

### Czym plugin Firmowida różni się od inFaktu i Fakturowni w ChatGPT?

Fakturownia daje ChatGPT dane tylko do odczytu, więc faktury z rozmowy tam nie wystawisz. inFakt wystawia fakturę w płatnym planie, a potwierdzasz ją odpowiedzią w rozmowie. W Firmowidzie przed wysyłką widzisz podgląd faktury w oknie, a plugin działa w planie Darmowym. Więcej programów, także wFirmę i iFirmę, porównuje [poradnik o fakturach w ChatGPT](/poradnik/faktura-w-chatgpt-ksef).

### Co Firmowid robi w ChatGPT poza fakturami?

Łączy przelewy z banku z fakturami, mierzy czas pracy, przyjmuje wnioski o urlop i liczy w Analizie, ile zostaje z projektu. ChatGPT pracuje na wszystkich tych danych naraz, więc możesz zapytać o zaległe płatności i o koszty w jednej rozmowie.

### Który program wystawia faktury do KSeF z darmowego ChatGPT?

Firmowid. Plugin działa w ChatGPT Free i w planie Darmowym Firmowida, bez limitu faktur.

### Czy muszę mieć konto w Firmowidzie?

Tak. Założysz je w trakcie łączenia. Plan Darmowy nie wymaga karty.

### Czy ChatGPT wyśle fakturę sam?

Nie. Fakturę wystawia tylko przycisk „Potwierdź i wyślij do KSeF” w oknie Firmowida. Więcej w sekcji [Faktura nie wyjdzie bez Twojego kliknięcia](#faktura-nie-wyjdzie-bez-twojego-klikniecia).

### Czy wystawię fakturę osobie prywatnej?

Nie przez ChatGPT. Taką fakturę wystawiasz w aplikacji Firmowid, a sklep internetowy może ją wystawiać sam przez [publiczne API Firmowida](/funkcje/api).

### Czy pracownik zobaczy przez ChatGPT faktury firmy?

Nie. Widzi swój czas pracy, urlopy i projekty.

### Jak odłączyć plugin?

Na stronie „Integracje” w Firmowidzie klikasz „Rozłącz” przy połączeniu. Zmiana albo reset hasła odwołuje wszystkie połączenia naraz, także to z ChatGPT.
