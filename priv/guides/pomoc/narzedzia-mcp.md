---
title: "Narzędzia MCP Firmowida: pełna lista"
description: "85 narzędzi serwera MCP Firmowida: faktury i KSeF, przelewy, wynagrodzenia, delegacje, podatki, czas pracy, urlopy i Analiza. Co czyta, co zapisuje i jaka rola jest potrzebna."
published: 2026-11-18
updated: 2026-12-28
category: claude-i-chatgpt
---

Serwer MCP Firmowida udostępnia 85 narzędzi: 43 czytają dane, 42 je zapisują. Trzy z czytających otwierają widżet, w którym potwierdzasz fakturę, korektę albo pro formę. Poniżej każde narzędzie z opisem i najniższą rolą, która może go użyć. Te same narzędzia, poza listą kosztów po terminie, pomijaniem faktur i przelewów, przywracaniem pominiętych faktur, zapamiętywaniem, że przelew nie dotyczy faktury, i cofaniem takiego odrzucenia, wskazywaniem delegacji, którą opłaca przelew, przypisywaniem go do niej i cofaniem przypisania, poprawianiem spodziewanych płatności i cofaniem poprawek, synchronizacją banków i sprawdzaniem jej stanu, `add_cost_invoice_from_file` i `send_feedback`, ma [publiczne API dla sklepów i skryptów](/funkcje/api), a do tego trzy operacje tylko dla programów: fakturę z zamówienia sklepu, wystawienie pro formy i odczyt płatności ze Stripe.

## Podstawowe dane serwera

| Cecha               | Wartość                                                                                    |
| ------------------- | ------------------------------------------------------------------------------------------ |
| Adres               | `https://firmowid.pl/mcp`                                                                  |
| Transport           | Streamable HTTP                                                                            |
| Logowanie           | OAuth 2.1, kod autoryzacyjny z PKCE (S256), zakres `mcp`                                   |
| Rejestracja klienta | Client ID Metadata Document albo Dynamic Client Registration (`POST /oauth/register`)      |
| Typ klienta         | publiczny, bez `client_secret`                                                             |
| Token dostępu       | ważny 1 godzinę                                                                            |
| Token odświeżania   | ważny 30 dni, wymieniany przy każdym użyciu                                                |
| Zakres danych       | jedna firma, wybrana na ekranie zgody                                                      |
| Karta serwera       | `/.well-known/mcp/server-card.json`                                                        |
| Opis dla agentów    | `/.well-known/agent-skills/firmowid-mcp/SKILL.md`                                          |
| Profil w Glamie     | [Firmowid w katalogu konektorów MCP](https://glama.ai/mcp/connectors/pl.firmowid/firmowid) |

Adres zwrotny klienta musi być w HTTPS. Wyjątkiem jest adres lokalny (`localhost`, `127.0.0.1`), więc Cursor i inne narzędzia uruchamiane na komputerze łączą się bez dodatkowej konfiguracji.

## Jak czytać tabele

- **Odczyt** niczego nie zmienia w firmie.
- **Zapis** wykonuje się od razu po wywołaniu. Serwer nie pokazuje przy nim własnego okna potwierdzenia. Czy przed wywołaniem zobaczysz pytanie o zgodę, zależy od Twojego klienta (Claude, ChatGPT, Cursor) i jego ustawień, więc zapis może się wykonać bez dodatkowego potwierdzenia.
- **Odczyt + widżet** otwiera podgląd dokumentu. Fakturę, korektę albo pro formę wystawia dopiero kliknięcie w tym podglądzie.
- **Rola** to najniższa rola w Firmowidzie, która może użyć narzędzia. Kolejność ról: pracownik, fakturowanie, księgowość, admin.

## Czas pracy, urlopy, profil (13)

| Narzędzie              | Typ    | Co robi                                                                                                                                                        | Rola      |
| ---------------------- | ------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------- |
| `list_sessions`        | odczyt | pokazuje Twoje sesje pracy od najnowszych; zawsze tylko własne, także na koncie admina                                                                         | pracownik |
| `get_current_session`  | odczyt | zwraca trwającą sesję, jeśli jakaś jest                                                                                                                        | pracownik |
| `start_session`        | zapis  | zaczyna sesję teraz, z opisem i projektem; trwająca sesja zostaje zatrzymana                                                                                   | pracownik |
| `stop_current_session` | zapis  | kończy trwającą sesję                                                                                                                                          | pracownik |
| `edit_session`         | zapis  | zmienia Twoją sesję: opis, czas, projekt, pracę zdalną; sesji z miesiąca ze złożoną ewidencją nie da się zmienić                                               | pracownik |
| `add_sessions`         | zapis  | dodaje zakończone sesje z przeszłości, wszystkie naraz albo żadną; jedna sesja ma najwyżej 24 godziny i nie może nachodzić na inną                             | pracownik |
| `mark_workplace`       | zapis  | oznacza, czy danego dnia pracujesz w biurze, czy zdalnie, bez mierzenia czasu; dzień można oznaczyć z wyprzedzeniem, a ponowne oznaczenie zastępuje poprzednie | pracownik |
| `get_team_presence`    | odczyt | pokazuje, kto z firmy dziś pracuje i gdzie: w biurze, zdalnie, na urlopie albo wcale; tylko imiona i stany, tylko na dziś                                      | pracownik |
| `list_leave_requests`  | odczyt | pokazuje Twoje wnioski o nieobecność                                                                                                                           | pracownik |
| `create_leave_request` | zapis  | składa wniosek o nieobecność z powodem: niedyspozycja, wypoczynek albo inne; data początku nie może być przeszła                                               | pracownik |
| `list_projects`        | odczyt | pokazuje projekty, do których jesteś przypisany, aktywne albo zarchiwizowane                                                                                   | pracownik |
| `update_profile`       | zapis  | zmienia Twój profil: imię i nazwisko, telefon, adresy, numer konta do wypłaty, widoczność daty urodzin                                                         | pracownik |
| `get_shared_birthday`  | odczyt | zwraca Twoją datę urodzin, jeśli ją udostępniasz                                                                                                               | pracownik |

Przez MCP nie ma narzędzi do akceptowania wniosków ani do przeglądania godzin innych osób. `get_team_presence` pokazuje tylko dzisiejszy stan zespołu, bez godzin i powodów nieobecności.

`create_leave_request` działa w planach Przedsiębiorca i Firma, w tańszych zwraca odmowę, a własne wnioski można przeglądać w każdym planie.

## Co nowego i co czeka (1)

| Narzędzie           | Typ    | Co robi                                                                                                                                                                                                                     | Rola       |
| ------------------- | ------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- |
| `get_company_brief` | odczyt | podaje sprawy, które czekają w Skrzynce, faktury kosztowe i przelewy zapisane od wybranego dnia oraz godzinę ostatniego pobrania z banku i KSeF; bez spraw odłożonych i bez numerów kont; klucz firmy do API go nie dostaje | księgowość |

Sprawy zespołu, ustawień i połączeń widzi w nim tylko administrator, tak jak w Skrzynce.

## Faktury, pro formy i kontrahenci (40)

| Narzędzie                               | Typ             | Co robi                                                                                                                                                                                        | Rola         |
| --------------------------------------- | --------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ |
| `list_sales_invoices`                   | odczyt          | wyszukuje faktury sprzedażowe po datach, kwocie, walucie, rodzaju, stanie rozliczenia i terminie; kwota uwzględnia korekty                                                                     | fakturowanie |
| `list_cost_invoices`                    | odczyt          | wyszukuje faktury kosztowe, także po źródle: z KSeF albo wgrane ręcznie                                                                                                                        | fakturowanie |
| `list_payables`                         | odczyt          | pokazuje, co zapłacić dostawcom w najbliższych dniach: konto, kwotę, tytuł i termin, z ostrzeżeniem o zmienionym koncie                                                                        | fakturowanie |
| `get_sales_invoice`                     | odczyt          | otwiera jedną fakturę: pozycje, stan po korektach, status w KSeF, lista korekt                                                                                                                 | fakturowanie |
| `get_cost_invoice`                      | odczyt          | otwiera jedną fakturę kosztową: co kupiono, pozycje, VAT, sprzedawca i jego konto, termin i sposób płatności, stan rozliczenia, korekty                                                        | fakturowanie |
| `calculate_late_payment_interest`       | odczyt          | liczy ustawowe odsetki i rekompensatę od firmy, która nie zapłaciła faktury sprzedażowej w terminie                                                                                            | fakturowanie |
| `list_counterparties`                   | odczyt          | wyszukuje kontrahentów, aktywnych albo zarchiwizowanych                                                                                                                                        | fakturowanie |
| `suggest_sales_invoice_transactions`    | odczyt          | układa ranking przelewów, które mogły opłacić fakturę sprzedażową                                                                                                                              | fakturowanie |
| `suggest_cost_invoice_transactions`     | odczyt          | to samo dla faktury kosztowej                                                                                                                                                                  | fakturowanie |
| `list_payment_proposals`                | odczyt          | pokazuje naraz wszystkie pary faktura i przelew, które Skrzynka prosi potwierdzić, z tym, co się zgadza: numer, nazwa, kwota; niczego nie łączy                                                | księgowość   |
| `refuse_payment_match`                  | zapis           | zapamiętuje, że przelew nie dotyczy faktury: Firmowid nie łączy już tej pary i nie proponuje jej w Skrzynce; faktura i przelew nadal czekają na dopasowanie                                    | księgowość   |
| `restore_payment_match`                 | zapis           | cofa takie odrzucenie; parę, którą ktoś wcześniej odłączył, można potem połączyć tylko ręcznie albo narzędziem łączenia                                                                        | księgowość   |
| `prepare_transfers`                     | odczyt          | układa tytuły przelewów za faktury z numerem KSeF, najwyżej 10 naraz, sprawdza ten numer i status VAT sprzedawcy; nie sprawdza numeru konta i niczego nie płaci                                | pracownik    |
| `preview_sales_invoice`                 | odczyt + widżet | sprawdza dane faktury i otwiera podgląd z potwierdzeniem; służy też do wystawienia zapisanego szkicu                                                                                           | księgowość   |
| `preview_sales_invoice_correction`      | odczyt + widżet | pokazuje korektę z wartościami przed i po, wymaga potwierdzenia                                                                                                                                | księgowość   |
| `get_next_sales_invoice_number`         | odczyt          | podaje następny wolny numer dla daty w formacie, którego używa firma, a na życzenie miesięczny albo roczny z opcjonalną serią                                                                  | księgowość   |
| `add_cost_invoice_from_file`            | zapis           | dodaje fakturę, paragon albo rachunek spoza KSeF z pliku udostępnionego w rozmowie; ten sam plik wgrany drugi raz nie tworzy duplikatu                                                         | księgowość   |
| `list_unread_cost_invoice_files`        | odczyt          | pokazuje pliki kosztów, których nie udało się odczytać w ostatnich 14 dniach, z powodem                                                                                                        | fakturowanie |
| `read_cost_invoice_file_again`          | zapis           | odczytuje taki plik jeszcze raz                                                                                                                                                                | księgowość   |
| `create_sales_invoice_draft`            | zapis           | zapisuje kompletny szkic bez numeru; działa także bez połączenia z KSeF                                                                                                                        | księgowość   |
| `update_sales_invoice_draft`            | zapis           | zmienia zapisany szkic                                                                                                                                                                         | księgowość   |
| `update_sales_invoice_internal_note`    | zapis           | podmienia notatkę wewnętrzną faktury sprzedażowej; notatka nie trafia do KSeF ani do nabywcy                                                                                                   | księgowość   |
| `update_cost_invoice_internal_note`     | zapis           | podmienia notatkę wewnętrzną faktury kosztowej                                                                                                                                                 | księgowość   |
| `link_sales_invoice_counterparty`       | zapis           | podpina wystawioną fakturę bez kontrahenta do kontrahenta z bazy; dane nabywcy na fakturze zostają                                                                                             | księgowość   |
| `connect_sales_invoice_transactions`    | zapis           | oznacza fakturę sprzedażową jako opłaconą przez powiązanie z przelewami; można łączyć kilka przelewów i kilka faktur albo podać, jaka część przelewu przypada na fakturę                       | księgowość   |
| `connect_cost_invoice_transactions`     | zapis           | to samo dla faktury kosztowej                                                                                                                                                                  | księgowość   |
| `disconnect_sales_invoice_transactions` | zapis           | usuwa błędne powiązanie; faktura i przelew zostają                                                                                                                                             | księgowość   |
| `disconnect_cost_invoice_transactions`  | zapis           | to samo dla faktury kosztowej                                                                                                                                                                  | księgowość   |
| `list_inbox_overdue_costs`              | odczyt          | pokazuje koszty po terminie, które czekają w Skrzynce na zapłatę, albo koszty już pominięte                                                                                                    | księgowość   |
| `skip_overdue_costs`                    | zapis           | pomija koszty zapłacone gotówką, kartą albo z niepodłączonego konta: znikają ze Skrzynki i nie czekają na przelew                                                                              | księgowość   |
| `restore_skipped_costs`                 | zapis           | przywraca pominięte koszty; nieopłacone po terminie wracają do Skrzynki                                                                                                                        | księgowość   |
| `skip_cost_invoice`                     | zapis           | pomija jedną fakturę kosztową, także przed terminem; fakturę połączoną z przelewem trzeba najpierw odłączyć                                                                                    | księgowość   |
| `restore_cost_invoice`                  | zapis           | przywraca jedną pominiętą fakturę kosztową                                                                                                                                                     | księgowość   |
| `skip_sales_invoice`                    | zapis           | pomija wystawioną fakturę sprzedażową rozliczoną poza podłączonymi kontami: Firmowid nie szuka do niej wpłaty i nie wysyła przypomnień; fakturę połączoną z przelewem trzeba najpierw odłączyć | księgowość   |
| `restore_sales_invoice`                 | zapis           | przywraca pominiętą fakturę sprzedażową do dopasowań                                                                                                                                           | księgowość   |
| `list_pro_formas`                       | odczyt          | wyszukuje wystawione pro formy po numerze i dacie; pokazuje, czy z pro formy powstała już faktura                                                                                              | fakturowanie |
| `get_pro_forma`                         | odczyt          | otwiera jedną pro formę: pozycje, nabywca, termin, sumy                                                                                                                                        | fakturowanie |
| `preview_pro_forma`                     | odczyt + widżet | sprawdza dane pro formy i otwiera podgląd z potwierdzeniem; działa bez połączenia z KSeF                                                                                                       | księgowość   |
| `create_invoice_draft_from_pro_forma`   | zapis           | zapisuje szkic faktury VAT z danymi pro formy; z jednej pro formy powstaje jedna faktura                                                                                                       | księgowość   |
| `list_expected_invoices`                | odczyt          | pokazuje faktury sprzedażowe, które firma dopiero wystawi: planowany dzień, nabywcę, pozycje i kwotę; można wybrać tylko te, które czekają na wystawienie                                      | fakturowanie |

Najważniejsze zasady przy fakturach:

- Pro forma to prośba o zapłatę, a nie faktura: nie trafia do KSeF i nie liczy się do sprzedaży ani podatków. E-mailem wysyła się ją i usuwa w aplikacji.
- `add_cost_invoice_from_file` działa w programach, które przekazują plik z rozmowy, na przykład w ChatGPT. Plik może mieć najwyżej 8 MB: PDF, PNG, JPG, WEBP albo GIF. Odczyt trwa zwykle do minuty i liczy się do miesięcznego limitu dokumentów w planie.
- Nabywcą musi być firma z NIP albo jego zagranicznym odpowiednikiem. Faktury i pro formy dla osób prywatnych wystawia się w aplikacji, a istniejące można przez MCP czytać.
- Narzędzia faktur nie przyjmują numeru PESEL nabywcy i go nie zwracają. Na fakturach kosztowych ukrywają też PESEL rozpoznany w miejscu NIP-u sprzedawcy, w jego danych, w opisie, pozycjach i notatce.
- Do podglądu potrzebne są: nabywca z adresem, data sprzedaży, termin płatności i pozycje z nazwą, ilością, jednostką, ceną netto i stawką VAT. Sprzedawca, data wystawienia, PLN i przelew na domyślne konto uzupełniają się same.
- Rodzaje faktur dostępne w danych: zwykła i zaliczkowa, krajowa i zagraniczna.
- Faktura odrzucona przez KSeF wraca do szkicu bez numeru. Odrzucona korekta jest usuwana.

## Bank, wynagrodzenia i delegacje (20)

| Narzędzie                                      | Typ    | Co robi                                                                                                                                                                                                                                               | Rola         |
| ---------------------------------------------- | ------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ |
| `list_transactions`                            | odczyt | wyszukuje przelewy z podłączonych kont po dacie, kwocie, walucie, tekście i stanie: oczekujące, dopasowane, pominięte                                                                                                                                 | fakturowanie |
| `sync_bank_accounts`                           | zapis  | prosi banki o nowe przelewy ze wszystkich podłączonych kont; odpowiada od razu, które konta ruszyły, a których bank albo plan teraz nie pozwala pobrać; konta pobranego w ostatniej godzinie nie pyta ponownie, żeby nie zużyć dziennego limitu banku | admin        |
| `get_bank_sync_status`                         | odczyt | mówi, czy synchronizacja jeszcze trwa, kiedy ostatnio się udała i od której godziny możliwa jest następna                                                                                                                                             | admin        |
| `suggest_transaction_invoices`                 | odczyt | układa ranking nierozliczonych faktur, które może opłacać oczekujący przelew                                                                                                                                                                          | fakturowanie |
| `list_missing_invoices`                        | odczyt | pokazuje, jakich faktur kosztowych brakuje: wydatki bez faktury liczone tak jak w Skrzynce, zsumowane według odbiorcy i waluty, od największej kwoty; osobno wydatki bez nazwy odbiorcy, np. opłaty bankowe                                           | księgowość   |
| `update_transaction_internal_note`             | zapis  | podmienia notatkę wewnętrzną przelewu; danych bankowych nie zmienia                                                                                                                                                                                   | księgowość   |
| `skip_transaction_for_matching`                | zapis  | pomija przelew, który nie będzie miał faktury, np. opłatę bankową; dopasowany przelew trzeba najpierw odłączyć                                                                                                                                        | księgowość   |
| `restore_transaction_for_matching`             | zapis  | przywraca pominięty przelew do oczekujących                                                                                                                                                                                                           | księgowość   |
| `list_expected_transactions`                   | odczyt | pokazuje spodziewane płatności na koncie, np. zapłatę faktury opłaconej przy wystawieniu; wpływy na plus, wydatki na minus; można wybrać tylko te, które czekają na przelew                                                                           | fakturowanie |
| `update_expected_transaction`                  | zapis  | zmienia kwotę lub termin spodziewanej płatności, np. na kwotę PIT, VAT albo ZUS od księgowej; Firmowid nie przelicza jej już sam i pamięta swoją poprzednią kwotę                                                                                     | księgowość   |
| `restore_expected_transaction`                 | zapis  | cofa taką zmianę: wraca kwota i termin wyliczone przez Firmowid                                                                                                                                                                                       | księgowość   |
| `connect_expected_transaction_transactions`    | zapis  | łączy spodziewaną płatność z przelewami, które ją przyniosły; zbiorczą wypłatę bramki płatniczej łączy się z każdą pokrytą pozycją osobno, więc kwoty nie muszą być równe                                                                             | księgowość   |
| `disconnect_expected_transaction_transactions` | zapis  | usuwa błędne powiązanie; przelewy wracają do oczekujących                                                                                                                                                                                             | księgowość   |
| `list_monthly_salaries`                        | odczyt | pokazuje wynagrodzenia miesiąca dla całego zespołu; kwota oczekiwana to stawka razy godziny zaokrąglone w górę                                                                                                                                        | admin        |
| `suggest_transaction_salaries`                 | odczyt | wskazuje, czyje wynagrodzenie opłaca wychodzący przelew w PLN; sprawdza do 6 miesięcy wstecz                                                                                                                                                          | admin        |
| `connect_transaction_salary`                   | zapis  | rozlicza wynagrodzenie danej osoby za dany miesiąc przelewem                                                                                                                                                                                          | admin        |
| `disconnect_transaction_salary`                | zapis  | zdejmuje przypisanie przelewu do wynagrodzenia                                                                                                                                                                                                        | admin        |
| `suggest_transaction_delegations`              | odczyt | wskazuje, zaliczkę albo rozliczenie której delegacji może opłacać przelew w PLN, z różnicą kwot                                                                                                                                                       | admin        |
| `connect_transaction_delegation`               | zapis  | przypisuje przelew do zaliczki albo rozliczenia delegacji; każdą z nich opłaca jeden przelew                                                                                                                                                          | admin        |
| `disconnect_transaction_delegation`            | zapis  | zdejmuje przypisanie przelewu do delegacji                                                                                                                                                                                                            | admin        |

Pewne dopasowania Firmowid robi sam po każdej synchronizacji banku. „Oczekujące” to więc pozycje, które wymagają decyzji człowieka. Przelew przypięty do wynagrodzenia nie może jednocześnie opłacać faktury, a przelewu opłacającego fakturę albo wynagrodzenie nie połączysz ze spodziewaną płatnością.

Gdy Firmowid nie ma najnowszych przelewów, bo żaden bank nie jest podłączony, zgoda w banku wygasła albo ostatnie pobranie było ponad 3 dni temu, odpowiedź o przelewach i zaległych fakturach mówi o tym jednym zdaniem z linkiem do ustawień. Dzięki temu AI nie uzna opłaconej faktury za zaległą.

## KSeF i Analiza (6)

| Narzędzie                         | Typ    | Co robi                                                                                                                                                                                            | Rola         |
| --------------------------------- | ------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ |
| `get_ksef_connection_status`      | odczyt | podaje stan połączenia firmy z KSeF: rozłączone, w trakcie łączenia, połączone, wygasłe, oraz metodę: token, certyfikat, certyfikat wygenerowany przez Firmowid; nigdy nie zwraca danych logowania | fakturowanie |
| `get_ksef_outage_status`          | odczyt | podaje, czy Ministerstwo Finansów ogłosiło awarię albo przerwę w KSeF, i ostatni dzień na wysłanie faktury z podanej daty; brak ogłoszenia nie dowodzi, że KSeF działa                             | pracownik    |
| `list_analysis_entries`           | odczyt | zwraca wpisy, z których liczona jest Analiza, za pełne miesiące, najwyżej 12: kontrahent, kwota w PLN, kategoria i przypisania                                                                     | fakturowanie |
| `list_analysis_tags`              | odczyt | pokazuje projekty i własne kategorie dostępne do przypisań                                                                                                                                         | pracownik    |
| `set_analysis_entry_category`     | zapis  | przypisuje wpis do jednej z kategorii: Firma, Podatki albo pominięte w Analizie; zastępuje wcześniejsze przypisania                                                                                | księgowość   |
| `set_analysis_entry_project_tags` | zapis  | przypisuje wpis do wybranych projektów i dzieli kwotę po równo albo według podanych proporcji; pusta lista usuwa przypisania                                                                       | księgowość   |

KSeF łączy administrator w aplikacji. Serwer nie ma narzędzia do łączenia i nie przyjmuje tokenów, certyfikatów ani haseł. Stan „połączone” nie mówi, kiedy ostatnio pobrano faktury; podaje to `get_company_brief`.

## Podatki (4)

| Narzędzie              | Typ    | Co robi                                                                                                                                                                                    | Rola  |
| ---------------------- | ------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----- |
| `list_tax_years`       | odczyt | pokazuje zapisane ustawienia podatkowe na każdy rok: formę prawną, okres rozliczania VAT, stawkę i zaliczki CIT, stawkę składki wypadkowej oraz wspólników z formą opodatkowania i ZUS     | admin |
| `suggest_tax_settings` | odczyt | proponuje ustawienia roku na podstawie przelewów na mikrorachunek podatkowy, a w jednoosobowej działalności także do ZUS; podaje, z którego roku i ilu przelewów pochodzi propozycja       | admin |
| `forecast_taxes`       | odczyt | szacuje płatności VAT, CIT, PIT i ZUS w danym roku z zapisanych ustawień, faktur i przelewów, z terminem i wyliczeniem każdej kwoty; to prognoza do planowania pieniędzy, nie deklaracja   | admin |
| `list_tax_payments`    | odczyt | podaje, ile firma ma w danym miesiącu zapłacić do urzędu skarbowego i ZUS i do kiedy, oraz czy przelew już widać w banku i na jaką kwotę; kwoty są szacunkiem, chyba że ktoś wpisał własną | admin |

Ustawienia podatkowe zapisuje administrator w ustawieniach firmy. Przez MCP może je czytać tylko administrator, a propozycje z `suggest_tax_settings` niczego nie zmieniają, dopóki administrator nie zapisze roku.

## Zgłoszenia do zespołu Firmowida (1)

| Narzędzie       | Typ   | Co robi                                                                                                        | Rola      |
| --------------- | ----- | -------------------------------------------------------------------------------------------------------------- | --------- |
| `send_feedback` | zapis | przekazuje zespołowi Firmowida opis problemu z narzędziami, bez danych firmy; na zgłoszenie nikt nie odpowiada | pracownik |

## Widżety potwierdzenia

| Widżet                  | Otwiera go                         | Co pokazuje                                                                                      |
| ----------------------- | ---------------------------------- | ------------------------------------------------------------------------------------------------ |
| potwierdzenie faktury   | `preview_sales_invoice`            | podgląd faktury, wybór numeru lub serii, uwagi, notatka wewnętrzna, potem postęp wysyłki do KSeF |
| potwierdzenie korekty   | `preview_sales_invoice_correction` | wartości przed korektą i po niej, wybór numeru, obowiązkowe potwierdzenie                        |
| potwierdzenie pro formy | `preview_pro_forma`                | podgląd pro formy, wybór numeru, uwagi, notatka wewnętrzna                                       |

Widżet jest ważny 15 minut albo krócej, jeśli wcześniej wygaśnie token. Przy każdym kliknięciu Firmowid sprawdza ponownie, czy połączenie nie zostało unieważnione i czy nadal należysz do firmy. Po każdej zmianie widżet przekazuje do rozmowy stan dokumentu, numer faktury i numer KSeF.

## Co może która rola

| Rola         | Zakres                                                                                                                                                                                                                                                                                                                                                          |
| ------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| pracownik    | 13 narzędzi czasu pracy, obecności, urlopów i profilu, lista projektów i kategorii dostępnych w Analizie (`list_analysis_tags`), ogłoszenia o awariach KSeF (`get_ksef_outage_status`), tytuły przelewów (`prepare_transfers`) oraz zgłoszenie problemu (`send_feedback`)                                                                                       |
| fakturowanie | dodatkowo odczyt faktur, pro form, kontrahentów, przelewów, spodziewanych płatności, stanu KSeF, wpisów Analizy i propozycji dopasowań                                                                                                                                                                                                                          |
| księgowość   | dodatkowo przegląd spraw ze Skrzynki i nowości, pary faktur i przelewów do potwierdzenia, lista brakujących faktur, podglądy i szkice faktur, pro formy, faktury kosztowe z pliku, notatki, łączenie i rozłączanie płatności, odrzucanie błędnych par, pomijanie i przywracanie faktur i przelewów, poprawianie spodziewanych płatności, przypisania w Analizie |
| admin        | dodatkowo cztery narzędzia podatków, cztery narzędzia wynagrodzeń, trzy narzędzia delegacji i dwa narzędzia synchronizacji banków                                                                                                                                                                                                                               |

Narzędzia, których Twoja rola nie może użyć, zwracają odmowę. Uprawnienia sprawdzane są przy każdym wywołaniu.

## Czego na liście nie ma

- Wystawiania faktur i pro form dla osób prywatnych.
- Wysyłania pro form e-mailem i ich usuwania.
- Tworzenia i edycji kontrahentów oraz projektów.
- Akceptowania wniosków o nieobecność i ewidencji godzin.
- Tworzenia i zatwierdzania delegacji.
- Umów i dokumentów pracowniczych.
- Łączenia banku i KSeF.
- Zatwierdzania kategorii kosztów kontrahenta i tworzenia nowych kategorii w Analizie.

Te rzeczy robi się w aplikacji.

## Zobacz też

- [Firmowid w Claude i ChatGPT](/funkcje/claude-chatgpt-mcp)
