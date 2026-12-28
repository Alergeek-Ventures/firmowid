---
title: "Program do faktur z KSeF z publicznym API"
description: "Firmowid ma publiczne API z kluczami: sklep albo skrypt wystawia fakturę do KSeF, czyta przelewy i czas pracy. 69 operacji, OpenAPI, każdy plan."
published: 2026-12-01
updated: 2026-12-28
landing:
  kicker: "Funkcje · API"
  note: "klucz zamiast logowania"
  facts:
    - label: "Cena"
      value: "w każdym planie, także za 0 zł"
    - label: "Operacje"
      value: "69, opisane w OpenAPI"
    - label: "Faktura z zamówienia"
      value: "jedna, także gdy sklep ponowi żądanie"
---

![Ustawienia Firmowida: REST API z przykładowym wywołaniem, kluczem firmy „Sklep internetowy” i Twoim kluczem](/images/guides/funkcje/api-klucze.webp)

## Jak to działa

Firmowid ma publiczne API. Twój sklep internetowy, skrypt albo inny program wysyła żądanie z kluczem i dostaje odpowiedź w JSON, bez logowania i bez klikania w aplikacji.

| Krok           | Gdzie                              | Co                                                                |
| -------------- | ---------------------------------- | ----------------------------------------------------------------- |
| Utwórz klucz   | Ustawienia → Integracje → REST API | nazwa, rola i ważność; klucz widzisz raz                          |
| Wyślij żądanie | adres operacji w API               | metoda `POST`, klucz w nagłówku `Authorization`, argumenty w JSON |
| Odbierz wynik  | odpowiedź JSON                     | faktura z numerem i stanem w KSeF albo lista, o którą pytasz      |

Klucz utworzysz według instrukcji [Klucze API w Firmowidzie](/pomoc/klucze-api), która wyjaśnia też kody błędów.

Pierwsze wywołanie, które możesz skopiować. Zwraca pięć ostatnich faktur sprzedażowych:

```bash
curl -X POST https://firmowid.pl/api/v1/list_sales_invoices \
  -H "Authorization: Bearer firmowid_…" \
  -H "Content-Type: application/json" \
  -d '{"limit": 5}'
```

## Faktura z zamówienia sklepu

Operacja `issue_sales_invoice_from_api` wystawia fakturę do zamówienia z innego systemu i wysyła ją do KSeF. Nikt nie musi jej potwierdzać w aplikacji.

**Jedno zamówienie, jedna faktura.** Sklep podaje własny numer zamówienia w polu `external_id`. Gdy to samo żądanie przyjdzie drugi raz, na przykład po zerwanym połączeniu, Firmowid odda fakturę wystawioną za pierwszym razem i nie wystawi kolejnej.

**Firma albo osoba prywatna.** Pole `buyer_type` przyjmuje `company` i `individual`, więc ta sama operacja obsłuży klienta z NIP-em i klienta bez firmy. Gdy osoba prywatna nie ma polskiego NIP-u, pole `outside_ksef` pozwala wystawić jej fakturę poza KSeF.

**Zapłacone z góry.** Pole `paid_on` oznacza fakturę jako opłaconą w dniu płatności, bez terminu zapłaty.

**E-mail do klienta.** Z `should_send_emails` klient dostaje fakturę e-mailem, gdy KSeF ją przyjmie.

**Własna seria numerów.** Faktury ze sklepu mogą mieć osobną serię, na przykład `SKLEP`, w numeracji miesięcznej albo rocznej.

Przykład dla zamówienia nr 1042 w wymyślonym sklepie:

```bash
curl -X POST https://firmowid.pl/api/v1/issue_sales_invoice_from_api \
  -H "Authorization: Bearer firmowid_org_…" \
  -H "Content-Type: application/json" \
  -d '{"input": {
    "external_id": "zamowienie-1042",
    "buyer_type": "individual",
    "buyer_given_name": "Anna",
    "buyer_surname": "Przykładowa",
    "buyer_address": "ul. Lipowa 3, 30-001 Kraków",
    "buyer_email": "anna@example.com",
    "paid_on": "2026-12-01",
    "numbering_series": "SKLEP",
    "should_send_emails": true,
    "items": [
      {"name": "Kurs online", "quantity": "1", "unit": "szt.",
       "unit_price": "200.00", "vat_rate": "23"}
    ]
  }}'
```

Żeby faktura trafiła do KSeF, firma musi mieć w Firmowidzie połączenie z KSeF.

## Twój klucz i klucz firmy

Klucz działa tylko w firmie, w której powstał, i może tyle, na ile pozwala jego rola.

|                                                                                 | Twój klucz                                                            | Klucz firmy                                                         |
| ------------------------------------------------------------------------------- | --------------------------------------------------------------------- | ------------------------------------------------------------------- |
| Początek klucza                                                                 | `firmowid_`                                                           | `firmowid_org_`                                                     |
| Kto go tworzy                                                                   | każda osoba z kontem w firmie                                         | admin                                                               |
| Uprawnienia                                                                     | Twoja bieżąca rola                                                    | rola wybrana przez admina                                           |
| Co go odwołuje                                                                  | unieważnienie klucza, odejście z firmy, zmiana hasła, usunięcie konta | unieważnienie klucza                                                |
| Operacje osobiste: licznik czasu, urlopy, profil                                | tak                                                                   | nie                                                                 |
| Wynagrodzenia: lista z miesiąca, podpowiedzi do przelewu i łączenie z przelewem | tak, gdy masz rolę admina                                             | nie                                                                 |
| Dla kogo                                                                        | własny skrypt, własne raporty                                         | sklep i integracje, które mają działać bez względu na skład zespołu |

Ważność ustawiasz przy tworzeniu: 30 dni, 90 dni, rok, własna data albo bezterminowo. Firmowid przechowuje tylko skrót klucza, więc pełny klucz widzisz raz, zaraz po utworzeniu.

## Co zrobisz przez API

API ma te same operacje, z których korzystają Claude i ChatGPT podłączone do Firmowida, poza listą kosztów po terminie, pomijaniem faktur i przelewów, przywracaniem pominiętych faktur, zapamiętywaniem, że przelew nie dotyczy faktury, i cofaniem takiego odrzucenia, wskazywaniem delegacji, którą opłaca przelew, przypisywaniem go do niej i cofaniem przypisania, poprawianiem spodziewanych płatności i cofaniem poprawek, synchronizacją banków i sprawdzaniem jej stanu, dodawaniem pliku z rozmowy i zgłaszaniem problemu. Ma za to trzy własne: wystawienie faktury z zamówienia, wystawienie pro formy i odczyt płatności ze Stripe.

| Obszar                     | Przykładowe operacje                                                                                             |
| -------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Faktury sprzedażowe i KSeF | lista faktur, szczegóły faktury, szkic, następny wolny numer, stan połączenia z KSeF, ogłoszenia o awariach KSeF |
| Pro formy                  | lista, szczegóły, wystawienie od razu bez potwierdzania, szkic faktury z pro formy                               |
| Faktury kosztowe           | lista, notatka wewnętrzna dla biura księgowego, tytuły przelewów                                                 |
| Bank                       | lista przelewów, propozycje dopasowania do faktur, łączenie i rozłączanie                                        |
| Czas pracy                 | start i stop licznika, dopisanie godzin, lista sesji, projekty                                                   |
| Zespół                     | wnioski urlopowe (składanie od planu Przedsiębiorca), wynagrodzenia połączone z przelewami                       |
| Analiza                    | wpisy przychodów i kosztów, kategorie, projekty, prognoza podatków                                               |

Dzięki temu jednym kluczem pobierzesz na przykład godziny z projektu i faktury tego samego klienta, żeby policzyć, ile z projektu zostaje.

## Dokumentacja

Dokumentacja jest publiczna i powstaje z tego samego kodu co API, więc zawsze opisuje aktualne operacje.

- [Dokumentacja API Firmowida](https://firmowid.pl/api/v1/docs): lista operacji z polami i możliwością wysłania próbnego żądania.
- [Specyfikacja OpenAPI](https://firmowid.pl/api/v1/openapi.json): plik JSON dla generatorów klientów i narzędzi do testów.

| Odpowiedź | Znaczenie                                                                                                          |
| --------- | ------------------------------------------------------------------------------------------------------------------ |
| 200       | wynik operacji                                                                                                     |
| 401       | brak klucza albo klucz nieważny                                                                                    |
| 403       | rola klucza lub plan firmy nie pozwala na tę operację albo działa ona tylko z Twoim kluczem, a nie z kluczem firmy |
| 404       | nie ma takiej operacji                                                                                             |
| 422       | operacja się nie udała; pole `message` podaje powód                                                                |

## Ile to kosztuje

API jest w każdym planie i nie ma osobnej opłaty.

| Plan           | Publiczne API | Cena                     |
| -------------- | ------------- | ------------------------ |
| Darmowy        | tak           | 0 zł                     |
| Mini           | tak           | 9 zł netto miesięcznie   |
| Przedsiębiorca | tak           | 29 zł netto miesięcznie  |
| Firma          | tak           | 149 zł netto miesięcznie |

Pierwsze 60 dni płatnego planu jest bez opłat.

## Porównanie z innymi programami

Fakturownia, inFakt, wFirma i iFirma też mają API i każde z nich wyśle fakturę do KSeF. Firmowid różni się tym, że tym samym kluczem sięgasz do przelewów z banku i do czasu pracy w projektach.

| Program     | Faktura do KSeF przez API                | Przelewy z banku i czas pracy w API | Logowanie                      | Koszt API                                    |
| ----------- | ---------------------------------------- | ----------------------------------- | ------------------------------ | -------------------------------------------- |
| Firmowid    | tak                                      | tak                                 | Twój klucz albo klucz firmy    | w każdym planie, od 0 zł                     |
| Fakturownia | tak                                      | nie                                 | token API                      | w każdym planie, od 0 zł                     |
| inFakt      | tak                                      | nie ma na liście dla programistów   | klucz API z zakresem uprawnień | producent nie podaje planu                   |
| wFirma      | tak, automatycznie po utworzeniu faktury | nie                                 | OAuth 2.0                      | bezpłatnie do 1000 dokumentów miesięcznie    |
| iFirma      | tak                                      | nie                                 | podpis HMAC każdego żądania    | w abonamencie do 1000 dokumentów miesięcznie |

Stan na 1.12.2026, według stron producentów: [Fakturownia](https://github.com/fakturownia/api), [cennik Fakturowni](https://fakturownia.pl/cennik), [inFakt](https://www.infakt.pl/developers), [KSeF w API inFaktu](https://pomoc.infakt.pl/hc/pl/articles/16167062131858), [wFirma](https://doc.wfirma.pl/), [pomoc wFirmy](https://pomoc.wfirma.pl/-api-interfejs-dla-programistow), [iFirma](https://api.ifirma.pl/), [wycena API iFirmy](https://api.ifirma.pl/wycena/).

## Najważniejsze dane

|                      |                                                        |
| -------------------- | ------------------------------------------------------ |
| Adres                | `https://firmowid.pl/api/v1/<operacja>`                |
| Metoda               | `POST`, argumenty w JSON                               |
| Logowanie            | klucz w nagłówku `Authorization: Bearer`               |
| Rodzaje kluczy       | Twój klucz i klucz firmy                               |
| Ważność klucza       | 30 dni, 90 dni, rok, własna data albo bezterminowo     |
| Operacje             | 69                                                     |
| Faktura z zamówienia | `issue_sales_invoice_from_api`, jedna na `external_id` |
| Nabywca              | firma albo osoba prywatna                              |
| Dokumentacja         | `/api/v1/docs` i `/api/v1/openapi.json`                |
| Gdzie w aplikacji    | Ustawienia → Integracje → REST API                     |
| Plan                 | każdy, także Darmowy                                   |

Zobacz też: [Firmowid w Claude i ChatGPT](/funkcje/claude-chatgpt-mcp) · [plugin w ChatGPT](/funkcje/chatgpt) · [lista operacji z opisami](/pomoc/narzedzia-mcp) · [faktura dla osoby prywatnej w KSeF](/poradnik/faktura-dla-osoby-prywatnej-ksef) · [kod źródłowy](/open-source)

## Najczęstsze pytania

### Czy Firmowid ma publiczne API?

Tak. Żądania wysyłasz na `https://firmowid.pl/api/v1/<operacja>` z kluczem w nagłówku. Kroki pokazuje sekcja [Jak to działa](#jak-to-dziala).

### Czy przez API wystawię fakturę do KSeF?

Tak. Operacja z sekcji [Faktura z zamówienia sklepu](#faktura-z-zamowienia-sklepu) wystawia fakturę i wysyła ją do KSeF, a w odpowiedzi podaje jej stan.

### Czy API kosztuje dodatkowo?

Nie. Jest w każdym planie, także w Darmowym. Ceny planów są w sekcji [Ile to kosztuje](#ile-to-kosztuje).

### Co się stanie, gdy sklep wyśle to samo zamówienie dwa razy?

Dostanie tę samą fakturę. Firmowid rozpoznaje zamówienie po polu `external_id` i nie wystawia drugiej.

### Czy przez API wystawię fakturę osobie prywatnej?

Tak. W polu `buyer_type` podajesz `individual`, a zamiast NIP-u imię i nazwisko.

### Czym klucz firmy różni się od mojego?

Klucz firmy ma własną rolę i działa dalej, gdy osoba, która go utworzyła, odejdzie z firmy. Różnice pokazuje tabela w sekcji [Twój klucz i klucz firmy](#twoj-klucz-i-klucz-firmy).

### Co zrobić, gdy klucz wycieknie?

Unieważnij go w ustawieniach. Przestaje działać od razu, a w jego miejsce tworzysz nowy.

### Czy API to to samo co MCP?

Operacje są prawie te same. Przez MCP korzysta z nich asystent AI, na przykład Claude albo ChatGPT, a fakturę zatwierdzasz sam. Przez API korzysta z nich Twój program, bez potwierdzania.

### Czy mogę korzystać z API na własnym serwerze?

Tak. Firmowid ma otwarty kod, a API jest jego częścią, więc na własnej instalacji działa pod Twoim adresem.
