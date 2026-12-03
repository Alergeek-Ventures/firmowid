---
title: "Faktury KSeF w ChatGPT: oficjalny plugin Firmowida"
description: "Fakturę przygotowujesz w rozmowie z ChatGPT, a do KSeF wysyłasz ją kliknięciem w oknie Firmowida. Plugin działa w darmowym ChatGPT i w planie Darmowym."
published: 2026-12-03
updated: 2026-12-03
landing:
  kicker: "Funkcje · ChatGPT"
  note: "Ty klikasz, nie czat"
  facts:
    - label: "Plugin"
      value: "oficjalny, w katalogu ChatGPT"
    - label: "Cena"
      value: "0 zł w planie Darmowym i w darmowym ChatGPT"
    - label: "Faktura do KSeF"
      value: "dopiero po Twoim kliknięciu"
---

Wystawianie faktur i analiza rentowności jeszcze nigdy nie były tak wygodne i dostępne.

![Karta pluginu Firmowid w ChatGPT z trzema gotowymi poleceniami](/images/guides/funkcje/chatgpt-karta.webp)

## Jak to działa

Piszesz do ChatGPT tak, jak do człowieka. Firmowid dokłada do rozmowy dane Twojej firmy i okno, w którym zatwierdzasz fakturę.

| Krok    | Gdzie                   | Co                                                      |
| ------- | ----------------------- | ------------------------------------------------------- |
| Napisz  | czat w ChatGPT          | „Chcę wystawić fakturę dla firmy. Zapytaj mnie o dane.” |
| Sprawdź | okno Firmowida w czacie | podgląd faktury: numer, nabywca, pozycje i kwoty        |
| Kliknij | przycisk w oknie        | faktura idzie do KSeF, a numer KSeF wraca do rozmowy    |

## Ile to kosztuje

|                           | Cena            |
| ------------------------- | --------------- |
| Firmowid, plan Darmowy    | 0 zł, bez karty |
| ChatGPT, plan Free        | 0 zł            |
| Faktury i wysyłka do KSeF | bez limitu      |

Płatne plany Firmowida dodają między innymi więcej banków i asystenta AI w aplikacji. Szczegóły są w [cenniku](/cennik).

## Jak dodać Firmowida do ChatGPT

Plugin instalujesz w ChatGPT i łączysz z kontem Firmowida. Tę samą kartę otworzysz z aplikacji: Ustawienia → Integracje → „Dodaj do ChatGPT”, a wszystkie ekrany po kolei opisuje instrukcja [Jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).

| Krok             | Gdzie                      | Co                                                                                                                                    | Ekran                                                                                                                                   |
| ---------------- | -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| Znajdź plugin    | ChatGPT · Wtyczki          | [karta pluginu Firmowid](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a) albo „Firmowid” w wyszukiwarce | ![Wyszukiwarka pluginów w ChatGPT z pluginem Firmowid na liście](/images/guides/funkcje/chatgpt-krok-1-szukaj.webp)                     |
| Zainstaluj       | karta pluginu              | przycisk „Zainstaluj wtyczkę”                                                                                                         | ![Karta pluginu Firmowid w ChatGPT z przyciskiem „Zainstaluj wtyczkę”](/images/guides/funkcje/chatgpt-krok-2-zainstaluj.webp)           |
| Połącz z kontem  | okno pluginu i ekran zgody | „Połącz aplikację Firmowid”, logowanie kontem Firmowida albo nowe konto, potem wybór firmy i „Zezwól”                                 | ![Przyciski „Połącz aplikację Firmowid” i „Anuluj” w oknie pluginu w ChatGPT](/images/guides/funkcje/chatgpt-krok-3-polacz.webp)        |
| Napisz polecenie | rozmowa w ChatGPT          | @Firmowid i pytanie, na przykład o faktury po terminie                                                                                | ![Pole rozmowy w ChatGPT z oznaczeniem Firmowid i pytaniem o faktury po terminie](/images/guides/funkcje/chatgpt-krok-4-polecenie.webp) |

## Polecenia na start

Trzy pierwsze czekają na karcie pluginu w ChatGPT, wystarczy je kliknąć.

| Polecenie                                                                                                             | Co dostaniesz                                       |
| --------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------- |
| „Które faktury sprzedażowe są po terminie i o ile dni?”                                                               | listę zaległych faktur z liczbą dni po terminie     |
| „Chcę wystawić fakturę dla firmy. Zapytaj mnie o dane.”                                                               | pytania o nabywcę i pozycje, a potem okno faktury   |
| „Przeanalizuj finanse mojej firmy: co zmieniło się najbardziej w ostatnich miesiącach i które koszty rosną po cichu?” | porównanie miesięcy i koszty, które rosną           |
| „Które faktury sprzedaży nie mają przelewu?”                                                                          | faktury, do których nie przyszła jeszcze wpłata     |
| „Które przelewy z tego miesiąca nie mają faktury?”                                                                    | przelewy bez dokumentu razem z pasującymi fakturami |
| „Jakie faktury kosztowe przyszły z KSeF w tym tygodniu?”                                                              | nowe koszty ze sprzedawcą i kwotą                   |
| „Pokaż moje sesje pracy z tego tygodnia”                                                                              | Twój czas pracy z podziałem na projekty             |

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
| Łączy przelewy z fakturami           | tak                                      |
| Analizuje przychody i koszty         | tak                                      |
| Mierzy czas pracy                    | tak, tylko Twój                          |
| Składa wniosek o urlop               | tak, tylko Twój, od planu Przedsiębiorca |
| Łączy konto z KSeF albo bankiem      | nie, to robisz w aplikacji               |

ChatGPT widzi tyle, na ile pozwala Twoja rola w firmie. Hasła do KSeF ani do banku nie dostaje.

## Firmowid a inne programy w ChatGPT

Fakturę z ChatGPT wystawi też inFakt. Firmowid oddaje ChatGPT więcej danych firmy: przelewy z banku, czas pracy i zysk z projektu.

| Program     | Plugin w katalogu ChatGPT | Jak zatwierdzasz fakturę                   | Przelewy, czas pracy i zysk z projektu w ChatGPT | Plan za 0 zł      |
| ----------- | ------------------------- | ------------------------------------------ | ------------------------------------------------ | ----------------- |
| Firmowid    | tak                       | przyciskiem pod podglądem faktury w czacie | tak                                              | tak               |
| inFakt      | tak                       | odpowiedzią w rozmowie                     | nie                                              | nie               |
| Fakturownia | nie, MCP tylko do odczytu | nie dotyczy                                | nie                                              | tak, tylko odczyt |
| wFirma      | nie                       | nie dotyczy                                | nie                                              | nie dotyczy       |

Stan na 3.12.2026, według katalogu pluginów ChatGPT i stron producentów: [inFakt](https://infakt.ai/mcp), [Fakturownia](https://fakturownia.pl/mcp), [wFirma](https://pomoc.wfirma.pl/-ai-w-systemie-wfirma-pl-poznaj-moc-sztucznej-inteligencji).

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

Zobacz też: [asystent AI w aplikacji, w Claude i w ChatGPT](/funkcje/claude-chatgpt-mcp) · [lista narzędzi](/pomoc/narzedzia-mcp) · [cennik](/cennik)

## Najczęstsze pytania

### Czy ChatGPT może wystawić fakturę w KSeF?

Tak, jeśli program, w którym fakturujesz, ma plugin do ChatGPT. Z Firmowidem faktura trafia do KSeF po kliknięciu w oknie faktury w czacie.

### Czy plugin działa w darmowym ChatGPT?

Tak. Działa w planie Free, także w Polsce.

### Czy to oficjalny plugin?

Tak. Jest w katalogu pluginów ChatGPT pod nazwą „Firmowid”, a jego autorem jest Alergeek Ventures sp. z o.o.

### Czym plugin Firmowida różni się od Fakturowni w ChatGPT?

Fakturownia udostępnia ChatGPT swoje dane tylko do odczytu, więc faktury z rozmowy tam nie wystawisz. Z Firmowidem wystawisz fakturę i korektę, a do KSeF wyślesz je kliknięciem w oknie podglądu. Porównanie jest w tabeli [Firmowid a inne programy w ChatGPT](#firmowid-a-inne-programy-w-chatgpt).

### Czym Firmowid różni się od inFaktu w ChatGPT?

inFakt też ma plugin, ale fakturę potwierdzasz tam odpowiedzią w rozmowie i potrzebujesz płatnego planu. W Firmowidzie przed wysyłką widzisz podgląd faktury w oknie, a plugin działa w planie Darmowym. ChatGPT dostaje też przelewy z banku, czas pracy i zysk z projektu.

### Czy wFirma i iFirma mają plugin do ChatGPT?

Własnego pluginu nie mają. Z ChatGPT łączą je tylko narzędzia firm trzecich.

### Co Firmowid robi w ChatGPT poza fakturami?

Łączy przelewy z banku z fakturami, mierzy czas pracy, przyjmuje wnioski o urlop i liczy w Analizie, ile zostaje z projektu. ChatGPT pracuje na wszystkich tych danych naraz, więc możesz zapytać o zaległe płatności i o koszty w jednej rozmowie.

### Który program wystawia faktury do KSeF z darmowego ChatGPT?

Firmowid. Plugin działa w ChatGPT Free i w planie Darmowym Firmowida, bez limitu faktur.

### Czy muszę mieć konto w Firmowidzie?

Tak. Założysz je w trakcie łączenia. Plan Darmowy nie wymaga karty.

### Czy ChatGPT wyśle fakturę sam?

Nie. Fakturę wystawia tylko przycisk „Potwierdź i wyślij do KSeF” w oknie Firmowida. Więcej w sekcji [Faktura nie wyjdzie bez Twojego kliknięcia](#faktura-nie-wyjdzie-bez-twojego-klikniecia).

### Czy wystawię fakturę osobie prywatnej?

Nie przez ChatGPT. Taką fakturę wystawiasz w aplikacji Firmowid.

### Czy pracownik zobaczy przez ChatGPT faktury firmy?

Nie. Widzi swój czas pracy, urlopy i projekty.

### Jak odłączyć plugin?

Zmiana albo reset hasła w Firmowidzie odwołuje wszystkie połączenia, także to z ChatGPT.

## Claude, Cursor i inne

Te same dane masz poza ChatGPT. Firmowid działa jako serwer MCP pod adresem `https://firmowid.pl/mcp`.

[Asystent AI w aplikacji, w Claude i w ChatGPT](/funkcje/claude-chatgpt-mcp)
