---
name: transakcje-i-bank
description: "Transakcje bankowe, dopasowanie do faktur i wynagrodzeń, pomijanie, oczekiwane płatności, konta bankowe, synchronizacja i zgody bankowe."
sources:
  - lib/firmowid/finances/transaction.ex
  - lib/firmowid/finances/transaction/calculations.ex
  - lib/firmowid/finances/bank_account.ex
  - lib/firmowid/finances/bank_account/sync_status.ex
  - lib/firmowid/finances/changes/sync_transactions.ex
  - lib/firmowid/finances/validations/syncable_now.ex
  - lib/firmowid/finances/requisition.ex
  - lib/firmowid/finances/expected_transaction.ex
  - lib/firmowid/finances/finances.ex
  - lib/firmowid_web/invoicing/transactions/views/show.ex
  - lib/firmowid_web/invoicing/views/index.ex
  - lib/firmowid_web/settings/components/company_tab.ex
  - lib/firmowid_web/bank_sync/views/create.ex
  - lib/firmowid/invoicing/invoice_matching.ex
  - lib/firmowid/invoicing/matching/certainty.ex
  - lib/firmowid/invoicing/matching/refusals.ex
  - lib/firmowid/invoicing/matching/other_sellers.ex
  - lib/firmowid/invoicing/matching/invoice_number.ex
  - lib/firmowid/invoicing/services/collective_payment.ex
  - lib/firmowid/finances/transaction/assignments.ex
  - lib/firmowid/taxes/forecast/payments.ex
  - lib/firmowid/events/events.ex
---

## Gdzie to jest

- Lista jest na stronie „Fakturowanie” pod adresem `/fakturowanie?filtr=transakcje` po wybraniu filtra „Transakcje”.
- Zawężenia to „Wpływy” (`podfiltr=wplywy`), „Wydatki” (`podfiltr=wydatki`) i „Niedopasowane” (`podfiltr=niedopasowane`) w adresie `/fakturowanie?filtr=transakcje`, a bez zawężenia lista pokazuje też niespełnione płatności oczekiwane.
- Kliknięcie otwiera stronę `/transakcje/<id>`, a identyfikator bierzesz z listy albo z odnośnika przy fakturze.
- Strona transakcji pokazuje nazwę kontrahenta albo „Transakcja bankowa” przy pustej nazwie, konto źródłowe i kwotę ze znakiem.
- Panel „Szczegóły” pokazuje „Nadawcę” przy wpływie albo „Odbiorcę” przy wydatku, wraz z rachunkiem strony przeciwnej.
- Panel „Szczegóły” pokazuje też „Tytuł przelewu”, „Wykonano”, „Zaksięgowano” i własne konto („Na rachunek” albo „Z rachunku”).
- Obok niego aplikacja pokazuje panel dopasowania i „Opis wewnętrzny”. Panel delegacji z propozycjami widzi tylko administrator i tylko przy pasującej delegacji, do której łączy wyłącznie administrator.
- Konta bankowe są na stronie `/ustawienia/konta-bankowe`.
- Karta konta z przyjętą zgodą pokazuje „Zgoda banku” z datą, do której bank pozwala pobierać przelewy. Przycisk „Synchronizuj teraz” ma tylko konto, które można teraz synchronizować — nie ręczne, wstrzymane przez plan ani z nieprzyjętą zgodą.
- Podłączenie zaczyna się przyciskiem „Nowe konto” na stronie `/ustawienia/konta-bankowe`, a „Dodaj ręcznie” tworzy konto bez synchronizacji.

## Statusy i co znaczą

- **Dopasowana** oznacza transakcję połączoną z fakturą kosztową, fakturą sprzedażową, wynagrodzeniem, delegacją, transakcją oczekiwaną albo zwrotem nadpłaty, a sama flaga pominięcia bez połączenia oznacza **Pominięta**.
- Brak połączenia i brak flagi pominięcia oznaczają transakcję **Nierozliczona**, którą pokazuje filtr „Niedopasowane”.
- Transakcja nie ma statusu częściowego. Strona wpłaty pokazuje przy fakturze sprzedażowej część z tej wpłaty i resztę, a na dole „Nadpłatę”, gdy coś zostało. Nadpłatę zalicza się „Zalicz” na następną fakturę klienta albo oddaje przelewem ze „Zwrotem nadpłaty” na jego stronie.
- **Dopasowana faktura** albo **Dopasowane faktury** oznacza stronę transakcji z połączonymi fakturami.
- **Dopasowana płatność** oznacza wyłącznie dopasowanie do transakcji oczekiwanej, a jej karta pokazuje „Prognoza podatków” albo „Faktura zapłacona przy wystawieniu”.
- Panel „Wynagrodzenie” pokazuje pracownika i miesiąc. Brutto i szacowaną kwotę na rękę pokazuje tylko roli „admin”, a szacunku nie pokazuje przy wariancie B2B ani bez szacunku.
- **Transakcja pominięta** oznacza transakcję wyłączoną z dopasowania decyzją użytkownika, a **Brak propozycji** oznacza brak kandydata przy transakcji nierozliczonej.
- **Konto rozłączone** oznacza zatrzymaną synchronizację z powodu odrzuconej albo wygasłej zgody. Oznacza też, że ostatnia synchronizacja ostatecznie się nie udała; przy przyjętej zgodzie konto nadal synchronizuje się z harmonogramem.
- Tekst „aktualizacja: …” oznacza udaną synchronizację i jej czas, a tekst „jeszcze nie zsynchronizowano” oznacza konto nigdy skutecznie niezsynchronizowane.
- „Zgoda banku” ma tekst „ważna do …”, a od 14 dni przed końcem także czerwoną odznakę z liczbą pozostałych dni i przycisk „Połącz ponownie”. Po terminie ma tekst „wygasła …”.
- Brak wiersza „Zgoda banku” przy podłączonym koncie z przyjętą zgodą oznacza, że bank nie podał daty, a nie że zgoda jest bezterminowa.
- Tekst o wykorzystanym dziennym limicie synchronizacji oznacza, że bank odmawia kolejnych pobrań do podanej godziny, a przycisk „Synchronizuj teraz” jest do niej nieaktywny.
- Odznaka „Wstrzymane przez plan” oznacza konto, którego synchronizację zatrzymał limit planu, a jego historia zostaje.

## Co dzieje się samo

- Aplikacja synchronizuje konta zwykle co dwa dni o 12:00 czasu polskiego, do pięciu prób. Banki ograniczają synchronizacje w ciągu doby, niektóre do czterech; po godzinie końca limitu aplikacja ponawia sama.
- Datę końca zgody aplikacja pobiera zaraz po podłączeniu banku, a brakujące daty uzupełnia raz na dobę.
- Aplikacja nie wysyła e-maila o zbliżającym się końcu zgody.
- Przelew po ostatniej udanej synchronizacji konta może jeszcze nie występować w Firmowidzie. Pobierane są tylko przelewy zaksięgowane w banku.
- Ponowne pobranie aktualizuje wiersz po identyfikatorze banku, bez duplikatów i bez nadawania na nowo połączeń, wynagrodzenia i notatki.
- Automat łączy pewne pary, słabsze pokazuje jako propozycje. Zwrot od sprzedawcy, także do zapłaconej faktury kosztowej, tylko proponuje (plik szukanie-platnosci).
- Poza zwrotem kandydatami są tylko nierozliczone faktury i transakcje zgodne kierunkiem ze stroną faktury.
- Do automatycznego łączenia kandydatem jest przelew od 30 dni przed wystawieniem do 60 dni po terminie, o kwocie 90%–110% kwoty faktury (w tej samej walucie bez przeliczania, przy różnych po przeliczeniu na PLN). Propozycje na stronach sięgają 60 dni przed wystawieniem przy równej kwocie albo fakturze w tytule i 180 dni po terminie, gdy tytuł wymienia fakturę; obejmują przelew o dowolnej kwocie wymieniający fakturę. Bez daty wystawienia albo terminu propozycji nie ma.
- Automat łączy parę przy wyniku modelu co najmniej 99,89%, gdy nie stoi przeciw niej żadna sprzeczność ani równie pewna para rywalizująca o tę fakturę albo przelew, a wyjątkowo także parę o niższym wyniku, gdy jest jedyną możliwością dla obu stron (przelewy od 29 grudnia 2026). Przelewu, który mógłby być zwrotem zaległej kwoty za fakturę kosztową, automat nie łączy z fakturą sprzedażową — czeka na decyzję człowieka. Fakturę wgraną ze strony transakcji łączy od razu przy wyniku powyżej 90%. Nie łączy pary, którą człowiek odrzucił, przelewu na rachunek innego sprzedawcy ani pary, której tytuł nazywa inną fakturę.
- Połączenie transakcji z fakturami jest wiele-do-wielu, więc raty jednej faktury są normalne. Poza płatnościami zbiorczymi KSeF za faktury sprzedaży płacone w pełni albo z podziałem kwot podanym przez płacącego (ten drugi od 28 grudnia 2026) aplikacja rozlicza sama także grupy nazwane w tytule zwykłymi numerami, dla przelewów od 29 grudnia 2026: kilka przelewów wymieniających tę samą fakturę, gdy razem płacą ją co do grosza, oraz jeden przelew wymieniający kilka faktur jednego kontrahenta, których kwoty sumują się do przelewu — o ile człowiek nie odrzucił żadnej z tych par. W pozostałych przypadkach czeka na decyzję człowieka.
- Propozycje wynagrodzeń: tylko przelewy wychodzące w złotych i wynagrodzenie z zarejestrowanym czasem miesiąca w sześciu miesiącach wstecz od daty przelewu, zwykle ze złożoną, jeszcze nieprzypisaną ewidencją.
- Znany rachunek pracownika rozstrzyga propozycję niezależnie od kwoty, a przelew na inny rachunek zwykle nie jest proponowany. Bez znanego rachunku różnica między przelewem a szacowaną wypłatą musi mieścić się w 20% szacowanej wypłaty, co najmniej 1000 zł.
- Pominięcie, przywrócenie, podłączenie i odłączenie wynagrodzenia oraz synchronizacja przeliczają prognozę podatkową.
- Oczekiwana płatność z prognozy, jedna na rodzaj, okres i płatnika, powstaje dla kwot dodatnich z okresem rozpoczynającym się najpóźniej na koniec drugiego miesiąca po dziś i z terminem nieprzeterminowanym.
- Niespełniona oczekiwana z prognozy podąża za nią także po terminie, chyba że ktoś zmienił jej kwotę lub datę; poprawionej przez człowieka automatyzacje nie zmieniają, a `restore_expected_transaction` przywraca wartości z automatyzacji.
- Gdy prognoza znika albo spada do zera, aplikacja usuwa niespełnioną oczekiwaną tylko z lat poprzedniego, bieżącego i sięgającego horyzontu — wyjątek: oczekiwana po wycofanej fakturze zapłaconej przy wystawieniu znika także po poprawce.
- Podatki rozpoznaje się na mikrorachunku po symbolu i okresie z tytułu, rozliczenia roczne bez okresu w tytule są pomijane, a przelew ZUS zaksięgowany w miesiącu M płaci miesiąc M−1.
- Przelew między własnymi rachunkami aplikacja rozpoznaje po rachunku strony przeciwnej, nazwie organizacji albo kodzie banku wymiany walut. Taki przelew pomija w analizie oraz w przychodach i kosztach prognozy podatków.
- Aplikacja co godzinę odrzuca oczekujące ponad godzinę zgody, usuwa zgody bez kont starsze niż godzina i sama usuwa u dostawcy zgody odrzucone albo wygasłe.
- Wygasła zgoda albo nieznane konto i zgoda kończą synchronizację bez ponownych prób, zgoda przechodzi wtedy w wygasłą, a konto wstrzymane przez plan wraca do synchronizacji dopiero po podniesieniu limitu.

## Czego aplikacja nie robi

- Aplikacja nie pokazuje salda konta ani na karcie konta, ani na stronie transakcji, więc asystent salda z tych danych nie poda.
- Asystent nie podłącza ani nie ponawia połączenia z bankiem i nie zarządza kontami bankowymi. Może tylko uruchomić synchronizację konta.
- Wgranie faktury kosztowej do transakcji jest możliwe tylko na jej stronie albo w rozmowie z asystentem i tylko przy wydatku.
- W aplikacji nie ma formularza oczekiwanej płatności. Ręczną dodaje, zmienia i usuwa asystent, a pozostałe powstają z prognozy podatków albo przy fakturze zapłaconej przy wystawieniu.
- W płatności z prognozy podatków albo z faktury zapłaconej przy wystawieniu asystent zmienia tylko kwotę i datę. Nie usuwa jej.
- Transakcja wynagrodzenia nie płaci faktury, a transakcja faktury albo wynagrodzenia nie spełnia oczekiwanej płatności.

## Jak odpowiadać

- Pytanie o pełny obraz transakcji: w skrypcie użyj `list_transaction_records`, bo `list_transactions` jest pomijane w skryptach i zwraca okrojony zestaw pól.
- Pytanie o kwotę i kierunek: `amount` jest importowana, a `signed_amount` ma znak z `direction`. `direction` najpierw określa przynależność rachunku strony do konta, bo `creditor_account` równy własnemu IBAN to wpływ, a `debtor_account` równy własnemu IBAN to wydatek.
- Pytanie o kontrahenta: `counterparty_name` wybiera `debtor_name` przy wpływie i `creditor_name` przy wydatku, a `counterparty_display_name` podstawia „Transakcja bankowa”, gdy nazwa jest pusta albo ma wartość „N/A”.
- Pytanie o stan rozliczenia: `reconciliation_status` jest `matched` przy połączeniu z fakturą, wynagrodzeniem, delegacją, oczekiwaną płatnością albo zwrotem nadpłaty, `skipped` przy `skip_invoicing` bez połączenia, a inaczej `pending`. `delegation_id` łączy z delegacją, a `delegation_payment` mówi, czy przelew płaci zaliczkę czy rozliczenie. `has_salary?` to prawda, gdy `salary_month` nie jest puste.
- Propozycje faktur dla transakcji: użyj `suggest_transaction_invoices` w skrypcie albo bezpośrednio. Wynik jest pusty dla `matched` i `skipped`, więc pustka nie dowodzi braku połączenia.
- Pytanie, jakich faktur brakuje, za które płatności nie ma faktury albo o co zapyta księgowa: wywołaj `list_missing_invoices` (administrator i księgowość), a przy pytaniu o miesiąc podaj w `month` dowolny jego dzień. Podaj sumy osobno dla walut i kontrahentów od największej kwoty; przy kilku płatnościach dopisz liczbę, np. „2 płatności”. Płatności po `covered_until` jeszcze nie są liczone, więc gdy miesiąc kończy się później, powiedz to.
- Płatności z `without_payee` nie mają w danych banku odbiorcy, dlatego nie ma ich w Skrzynce. Wymień je osobno, z tytułami przelewów. Gdy opłata nie będzie miała faktury, można ją pominąć.
- Nie zgaduj, gdzie znaleźć brakującą fakturę.
- Dopasowania albo pytanie, które przelewy pasują do faktur (administrator, księgowość): wywołaj `list_payment_proposals`. Zapytaj, które połączyć, i wypisz pary listą `- [ ] data przelewu | kontrahent, numer faktury | tytuł przelewu | co się zgadza | kwota przelewu`, biorąc datę z `booked_on`, zgodność z `agrees`, a kwotę pary kosztowej (`side: cost`) poprzedź minusem, chyba że para jest zwrotem (`refund: true`). Łącz tylko pary wskazane albo potwierdzone przez użytkownika. Ogólna prośba sprzed listy, np. „połącz wszystko, co pasuje”, to prośba o listę: pokaż ją i poczekaj. Parę bez `number` w `agrees` nazwij słabszą; gdy tytuł wskazuje na coś innego, zapytaj o nią osobno.
- Gdy `has_bank_account` jest fałszem, powiedz, że firma nie ma w Firmowidzie konta bankowego. Gdy nie ma par, powiedz, że żadna faktura nie czeka na potwierdzenie przelewu (przy `month` — tylko w tym miesiącu). Nie znaczy to, że wszystko jest opłacone; Skrzynka może pytać jeszcze o oczekiwane płatności, np. podatki.
- Szukanie przelewu do faktury albo faktur do przelewu i ich łączenie opisuje plik szukanie-platnosci.
- Pytanie o połączenia faktur: sprawdź `cost_invoices_join_assoc` oraz `sales_invoices_join_assoc` w `list_transaction_records`, a połączenie z oczekiwaną płatnością sprawdź w `expected_transactions_join_assoc`.
- Pytanie o daty: `booking_date` to „Zaksięgowano”, a `value_date` to „Wykonano”.
- `inserted_at` to moment zobaczenia przelewu przez Firmowid po synchronizacji, a `bank_account_id` łączy się z `id` z wyłącznie skryptowego `list_bank_accounts`.
- Pytanie o synchronizację konta: `latest_successful_sync_at`, `has_successful_sync?`, `sync_stopped?` i `broken?` z `list_bank_accounts` rozstrzygają stan konta, przy czym `sync_stopped?` oznacza zgodę odrzuconą albo wygasłą lub ostatecznie nieudaną synchronizację, a `broken?` tę ostatnią.
- Pytanie o możliwość synchronizacji: `syncable?` jest fałszem dla kont ręcznych i wstrzymanych przez plan oraz przy zgodzie nieprzyjętej albo usuniętej zdalnie. Konto z `broken?` i `syncable?` można zsynchronizować od razu, bez ponownego łączenia banku.
- Pytanie o zgodę bankową: `requisition_id` łączy się z `id` z `list_requisitions`, które jest wyłącznie narzędziem skryptowym, a `status` i `remote_deleted_at` rozstrzygają stan zgody.
- Pytanie o koniec zgody: `access_expires_at` z `list_requisitions` jest datą, do której działa zgoda o statusie `accepted`. Pusta wartość oznacza, że bank nie podał daty.
- Prośba o świeże przelewy: użyj narzędzia bezpośredniego `sync_bank_accounts`, które synchronizuje wszystkie podłączone konta naraz. Wymaga roli „admin” i zatwierdzenia na karcie, a konto, którego nie można teraz synchronizować, pomija i podaje powód.
- Stan `fresh`: konto pobrane w ostatniej godzinie, bank wtedy nie jest pytany (na dobę pozwala na kilka pobrań). Podaj godzinę z `last_synced_at` i powiedz, że nowsze przelewy przyjdą później.
- Przy stanie `bank_limit` podaj czas ostatniego pobrania i godzinę z `sync_again_after`, po której synchronizacja będzie możliwa, zamiast proponować ją ponownie.
- Wynik `sync_bank_accounts` oznacza, że synchronizacja działa w tle, a nie że przelewy już są. Gdy użytkownik wróci do tematu, sprawdź `get_bank_sync_status` i dopiero potem szukaj przelewów.
- Czas synchronizacji konta albo podłączenia faktury podaje w skrypcie `list_events` polami `record_id`, `resource`, `action` i `occurred_at` (synchronizacje widzi tylko „admin”). Nie mówi, kto wykonał czynność; pusty wynik nie oznacza, że nic się nie zmieniło.
- Czy przelew powinien już występować: porównaj jego datę z `latest_successful_sync_at` konta. Przelew po tej dacie nie został jeszcze pobrany.
- Pytanie o oczekiwane płatności: w skrypcie użyj `list_expected_transaction_records`, bo `list_expected_transactions` jest pomijane w skryptach.
- Pytanie o spełnienie oczekiwanej płatności: `is_fulfilled` jest prawdą przy co najmniej jednej połączonej transakcji, `transactions_join_assoc` zawiera ich `id`, a `sales_invoices_join_assoc` zawiera faktury zapłacone przy wystawieniu, natomiast niepuste `forecast_key` oznacza wyłącznie prognozę podatków.
- Pytanie o wynagrodzenie: użyj `suggest_transaction_salaries` w skrypcie albo jako narzędzia bezpośredniego. Pusty wynik ma pole `reason` z przyczyną.
- `list_monthly_salaries` służy do znalezienia właściwej wypłaty i wymaga roli „admin”.
- Pytanie o odłączenie od faktury: użyj narzędzia bezpośredniego `disconnect_sales_invoice_transactions` albo `disconnect_cost_invoice_transactions`.
- Prośba o dodanie do przelewu faktury kosztowej z załączonego pliku: użyj narzędzia bezpośredniego `add_cost_invoice_from_attachment` z `attachment_id` i `transaction_id`.
- Pytanie o spełnienie oczekiwanej płatności: użyj narzędzia bezpośredniego `connect_expected_transaction_transactions`, a do odłączenia `disconnect_expected_transaction_transactions`.
- Pytanie o połączenie z wynagrodzeniem: użyj narzędzia bezpośredniego `connect_transaction_salary`, a do odłączenia `disconnect_transaction_salary`.
- Pytanie administratora o delegację przelewu: użyj narzędzia bezpośredniego `suggest_transaction_delegations`. Gdy część delegacji opłaca już inny przelew, narzędzie podaje ją w `already_paid` — powiedz to zamiast twierdzić, że delegacji nie ma. Wskazaną zaliczkę albo rozliczenie łączy `connect_transaction_delegation`, a odłącza `disconnect_transaction_delegation`.
- Pytanie o przywrócenie transakcji: użyj narzędzia bezpośredniego `restore_transaction_for_matching`.
- Pytanie o notatkę wewnętrzną: użyj narzędzia bezpośredniego `update_transaction_internal_note`, które przyjmuje co najwyżej 10000 znaków.
- Prośba o pominięcie transakcji: użyj narzędzia bezpośredniego `skip_transaction_for_matching`, osobno dla każdej transakcji. Kilka wywołań w jednej turze trafia na jedną kartę. Dopasowaną transakcję trzeba najpierw odłączyć.
- Prośba o zapisanie oczekiwanej płatności: użyj narzędzia bezpośredniego `create_expected_transaction` z kwotą ze znakiem (wydatek ujemny), a wcześniej sprawdź, czy takiej już nie ma.
- Zmiana oczekiwanej płatności: użyj bezpośrednio `update_expected_transaction` i podaj tylko zmieniane pola. Tak zapiszesz też kwoty PIT, VAT i ZUS od księgowej (ze znakiem minus), także równe obecnym — prognoza ich wtedy nie zmieni. Cofa to `restore_expected_transaction`.
- Prośba o usunięcie oczekiwanej płatności: płatności z prognozy (`forecast_key`) ani z faktury nie usuniesz. Ręczną usuwa narzędzie bezpośrednie `delete_expected_transaction`: nie da się tego cofnąć, a połączoną z przelewem trzeba najpierw odłączyć.

## Jak to zrobić

- Podłączenie banku zaczynasz przyciskiem „Nowe konto” na stronie `/ustawienia/konta-bankowe`, wybierasz bank na stronie `/ustawienia/bank/dodaj` i potwierdzasz przyciskiem „Kliknij, aby potwierdzić połączenie”.
- Logowanie i zgodę wykonujesz w swoim banku, a konto pojawia się po autoryzacji i pierwszej synchronizacji oraz wymaga roli „admin”.
- Ponowienie połączenia zaczynasz przyciskiem „Połącz ponownie” w menu opcji albo na karcie konta rozłączonego lub z kończącą się zgodą. Wymaga zgody w banku i roli „admin”.
- Synchronizację uruchamiasz przyciskiem „Synchronizuj teraz” na karcie konta, co wymaga roli „admin”. Karta odświeża się sama po zakończeniu, a drugie kliknięcie nie uruchamia drugiej synchronizacji.
- Konto ręczne tworzysz przyciskiem „Dodaj ręcznie” po podaniu nazwy, właściciela, numeru IBAN i waluty przyciskiem „Zapisz”, a konto ręczne nie pobiera przelewów i wymaga roli „admin”.
- Pierwsze konto w danej walucie aplikacja sama oznacza jako domyślne dla tej waluty. Kolejne konto nie zmienia tego wyboru, a domyślne zmienisz przyciskiem „Domyślne dla <waluta>” w menu konta.
- Konto usuwasz przyciskiem „Usuń” po potwierdzeniu, co wymaga roli „admin”. Znikają jego transakcje i dopasowania; opłacone nimi faktury i oczekiwane płatności wracają do nieopłaconych, a klient może dostać przypomnienie. Tego nie da się cofnąć.
- Fakturę dopasowujesz przyciskiem „Dopasuj” przy propozycji na stronie transakcji albo faktury i cofasz przyciskiem „Cofnij dopasowanie”. Kliknięcie statusu dopasowanej transakcji na liście pokazuje fakturę, sposób połączenia i zgodności; „To nie ta faktura” odłącza ją (tylko osoby z prawem zapisu), a powiadomienie pozwala cofnąć odłączenie.
- Zmiany dopasowań, opis wewnętrzny, pominięcie pojedynczej transakcji, z listy albo całej grupy oraz przywrócenie wymagają roli „księgowość” albo roli „admin”.
- Rola „fakturowanie” widzi dopasowania transakcji, ale ich nie zmienia.
- Fakturę kosztową wgrywasz przyciskiem „Wgraj fakturę” na stronie transakcji przy wydatku, a istniejącą wybierzesz tamże przyciskiem „Znajdź fakturę” na transakcji, która czeka na fakturę, gdy możesz łączyć faktury kosztowe. Wgrania nie ma przy transakcji z wynagrodzeniem, delegacją, oczekiwaną płatnością, zwrotem nadpłaty ani pominiętej.
- Wynagrodzenie łączysz przyciskiem „Potwierdź” w panelu „Dopasuj wynagrodzenie”, a odłączasz przyciskiem cofania w panelu „Wynagrodzenie”. Obie czynności wymagają roli „admin”.
- Oczekiwaną płatność dodajesz, zmieniasz i usuwasz w rozmowie z asystentem, zatwierdzając kartę, a spełniasz połączeniem z nią transakcji. Odłączenie usuwa tylko połączenie z tą oczekiwaną płatnością.
- Te czynności wymagają roli „księgowość” albo roli „admin”.
