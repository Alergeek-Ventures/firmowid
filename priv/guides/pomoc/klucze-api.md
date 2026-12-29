---
title: "Klucze API w Firmowidzie: utworzenie i pierwsze żądanie"
description: "Klucz API tworzysz na stronie Integracje → REST API. Wybierasz właściciela, uprawnienia i ważność, a potem sprawdzasz klucz jednym poleceniem curl."
published: 2026-12-09
updated: 2026-12-29
category: claude-i-chatgpt
---

Klucz API pozwala sklepowi internetowemu, skryptowi albo innemu programowi korzystać z Firmowida bez logowania. Tworzysz go na stronie „Integracje”, kopiujesz raz i wklejasz do programu, który ma się łączyć z Firmowidem.

**Co trzeba mieć:** konto w Firmowidzie z dostępem do firmy. Klucze działają w każdym planie, także Darmowym.

## Krok 1. Otwórz ustawienia API

W menu, w części „Firma”, otwórz **Integracje** i na karcie **REST API** kliknij „Zarządzaj kluczami”. Na górze strony jest przykładowe żądanie i przycisk „Dokumentacja API”, pod spodem lista kluczy.

![Ustawienia Firmowida, strona REST API: przykładowe żądanie, przyciski „Nowy klucz” i „Dokumentacja API” oraz lista kluczy](/images/guides/pomoc/klucze-api-1-lista.webp)

## Krok 2. Utwórz klucz

Kliknij **Nowy klucz**. Formularz ma cztery pola.

| Pole                 | Co wybierasz                                                                                         |
| -------------------- | ---------------------------------------------------------------------------------------------------- |
| Do kogo należy klucz | „Do mnie” albo „Do firmy”. Wybór widzi tylko administrator, pozostali tworzą klucze tylko dla siebie |
| Nazwa                | to, po czym rozpoznasz klucz na liście, na przykład „Sklep internetowy”                              |
| Ważny do             | dowolna data po dzisiejszej, skróty 30 dni, 90 dni i 1 rok albo „Bezterminowo”. Domyślnie 90 dni     |
| Uprawnienia          | przy Twoim kluczu takie jak Twoje w firmie, przy kluczu firmy rola wybrana z listy                   |

Klucz działa do końca wybranego dnia według czasu polskiego. Kliknij **Utwórz klucz**.

![Formularz „Nowy klucz”: klucz należy do firmy, nazwa „Sklep internetowy”, ważny rok, rola fakturowanie](/images/guides/pomoc/klucze-api-2-formularz.webp)

### Twój klucz czy klucz firmy

| Sprawa                                                                          | Twój klucz (`firmowid_…`)                                  | Klucz firmy (`firmowid_org_…`)                                    |
| ------------------------------------------------------------------------------- | ---------------------------------------------------------- | ----------------------------------------------------------------- |
| Kto tworzy                                                                      | każdy członek firmy                                        | administrator                                                     |
| Jako kto działa                                                                 | jako Ty, z Twoją aktualną rolą                             | jako osobne konto firmy, z rolą wybraną przy tworzeniu            |
| Kiedy przestaje działać                                                         | gdy odejdziesz z firmy, zmienisz hasło albo usuniesz konto | tylko po unieważnieniu albo po dacie ważności                     |
| Czas pracy, urlopy, profil i sprawy ze Skrzynki                                 | tak, Twoje                                                 | nie, bo klucz firmy nie jest osobą                                |
| Wynagrodzenia: lista z miesiąca, podpowiedzi do przelewu i łączenie z przelewem | tak, gdy masz rolę administratora                          | nie                                                               |
| Do czego się nadaje                                                             | Twój skrypt albo arkusz                                    | sklep internetowy i inne programy, które mają działać bez przerwy |

Przy kluczu firmy wybierasz jedną z ról: „Pracownik”, „Fakturowanie”, „Księgowość” albo „Admin”. Pod wybraną rolą widać, na co pozwala. Roli „wystawianie faktur” klucz firmy nie dostaje. Wybierz najniższą rolę, z którą program zadziała. Do samego czytania faktur wystarczy „Fakturowanie”, bo ta rola daje tylko podgląd.

## Krok 3. Skopiuj klucz

Po utworzeniu nad listą pojawia się zielone pole z komunikatem „Skopiuj teraz klucz Sklep internetowy. Nie pokażemy go ponownie.”. Kliknij **Kopiuj** i wklej klucz do programu albo menedżera haseł.

![Nowy klucz w zielonym polu z przyciskami „Kopiuj” i „Zamknij”](/images/guides/pomoc/klucze-api-3-nowy-klucz.webp)

Firmowid przechowuje tylko skrót klucza, więc po zamknięciu pola nikt go już nie odczyta, także my. Zgubiony klucz unieważnij i utwórz nowy.

## Krok 4. Wyślij pierwsze żądanie

Każda operacja API ma własny adres i przyjmuje `POST` z argumentami w JSON. Klucz wysyłasz w nagłówku `Authorization`. Wklej w terminalu, zamieniając `firmowid_…` na swój klucz:

```bash
curl -X POST https://firmowid.pl/api/v1/list_sales_invoices \
  -H "Authorization: Bearer firmowid_…" \
  -H "Content-Type: application/json" \
  -d '{"limit": 5}'
```

W odpowiedzi dostaniesz pięć ostatnich faktur sprzedażowych w JSON. Gdy coś pójdzie nie tak, odpowiedź ma pola `error` i `message`:

| Kod | `error`            | Co znaczy                                                                                                     |
| --- | ------------------ | ------------------------------------------------------------------------------------------------------------- |
| 401 | `unauthorized`     | brak klucza, literówka, klucz unieważniony albo po dacie ważności                                             |
| 403 | `forbidden`        | rola klucza lub plan firmy nie pozwala na tę operację albo działa ona tylko z Twoim kluczem, bez klucza firmy |
| 404 | `not_found`        | nie ma operacji o tej nazwie                                                                                  |
| 422 | `operation_failed` | operacja się nie udała, na przykład przez brakujący argument. Powód podaje `message`                          |

Odpowiedź 403 przy `list_sales_invoices` oznacza zwykle klucz z rolą pracownika, która nie widzi faktur firmy.

Listę wszystkich operacji z argumentami znajdziesz w [dokumentacji API](https://firmowid.pl/api/v1/docs), a opis w formacie OpenAPI pod adresem `https://firmowid.pl/api/v1/openapi.json`. To prawie te same operacje, których używa asystent AI w Claude i ChatGPT. Strona [Narzędzia MCP Firmowida](/pomoc/narzedzia-mcp) opisuje je i wymienia te, których w API nie ma. Trzy są tylko w API: wystawienie faktury z zamówienia sklepu, wystawienie pro formy i odczyt płatności ze Stripe.

## Jak unieważnić klucz

Na liście kluczy kliknij **Unieważnij** przy wybranym kluczu i potwierdź. Programy, które go używają, od razu dostają odpowiedź 401.

| Lista          | Kto ją widzi                                          |
| -------------- | ----------------------------------------------------- |
| „Twoje klucze” | każdy członek firmy, tylko swoje klucze               |
| „Klucze firmy” | administrator, który może też unieważnić każdy z nich |

Przy każdym kluczu jest data utworzenia, ważności i ostatniego użycia, a przy kluczu firmy także rola. Zanim unieważnisz klucz, sprawdź datę ostatniego użycia. Zobaczysz, czy jakiś program jeszcze z niego korzysta. Przy kluczu, który nie wysłał żadnego żądania, jest napis „Jeszcze nieużyty”. Przy starszych kluczach zamiast niego może być napis „Brak zapisanych użyć od…” z datą, od której Firmowid zapisuje użycia. Kluczy innych osób administrator nie widzi. Gdy ktoś odejdzie z firmy, jego klucze przestaną działać same.

Co możesz zbudować na API, na przykład fakturę wystawianą przez sklep po każdym zamówieniu, opisuje strona [Program do faktur z publicznym API](/funkcje/api). Do rozmowy z Firmowidem w ChatGPT albo Claude klucz nie jest potrzebny. Zobacz [podłączenie Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).
