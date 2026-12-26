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
  - lib/firmowid/taxes/forecast/payments.ex
  - lib/firmowid/events/events.ex
---

## Gdzie to jest

- Lista jest na stronie „Fakturowanie” pod adresem `/fakturowanie?filtr=transakcje` po wybraniu filtra „Transakcje”.
- Zawężenia to „Wpływy” (`podfiltr=wplywy`), „Wydatki” (`podfiltr=wydatki`) i „Niedopasowane” (`podfiltr=niedopasowane`) w adresie `/fakturowanie?filtr=transakcje`, a bez zawężenia lista pokazuje też niespełnione płatności oczekiwane.
- Wiersze grupują się miesiącami. Nierozliczone transakcje tego samego kontrahenta, kierunku i waluty zwijają się w grupę z sumą dopiero od dwóch sztuk i tylko przy użytecznej nazwie kontrahenta (niepustej, różnej od „N/A”).
- Kliknięcie otwiera stronę `/transakcje/<id>`, a identyfikator bierzesz z listy albo z odnośnika przy fakturze.
- Strona transakcji pokazuje nazwę kontrahenta albo „Transakcja bankowa” przy pustej nazwie, konto źródłowe i kwotę ze znakiem.
- Panel „Szczegóły” pokazuje „Kategorię” tylko przy transakcji dopasowanej albo pominiętej bez wynagrodzenia.
- Panel „Szczegóły” pokazuje „Nadawcę” przy wpływie albo „Odbiorcę” przy wydatku, wraz z rachunkiem strony przeciwnej.
- Panel „Szczegóły” pokazuje też „Tytuł przelewu”, „Wykonano”, „Zaksięgowano” i własne konto („Na rachunek” albo „Z rachunku”).
- Obok niego aplikacja pokazuje panel dopasowania i „Opis wewnętrzny”.
- Konta bankowe są na stronie `/ustawienia/konta-bankowe`.
- Karta konta z przyjętą zgodą pokazuje wiersz „Zgoda banku” z datą, do której bank pozwala pobierać przelewy. Przycisk „Synchronizuj teraz” ma tylko konto, które można teraz synchronizować: nie ma go konto ręczne, wstrzymane przez plan ani takie, którego zgoda w banku nie jest przyjęta.
- Podłączenie zaczyna się przyciskiem „Nowe konto” na stronie `/ustawienia/konta-bankowe`, a „Dodaj ręcznie” tworzy konto bez synchronizacji.

## Statusy i co znaczą

- Stan rozliczenia transakcji aplikacja wylicza i nie zapisuje go w rekordzie.
- **Dopasowana** oznacza transakcję połączoną z fakturą kosztową, fakturą sprzedażową, wynagrodzeniem albo transakcją oczekiwaną, a sama flaga pominięcia bez połączenia oznacza **Pominięta**.
- Połączenie z dowolnym ze wskazanych rekordów wygrywa ze flagą pominięcia.
- Brak połączenia i brak flagi pominięcia oznaczają transakcję **Nierozliczona**, którą pokazuje filtr „Niedopasowane”.
- Aplikacja nie ma statusu częściowego, a częściowość widać po połączonych fakturach, oczekiwanych i ich kwotach.
- **Dopasowana faktura** albo **Dopasowane faktury** oznacza stronę transakcji z połączonymi fakturami.
- Oznaczenie „Dopasowano ręcznie” albo „dopasowano automatycznie” określa sposób połączenia faktury z tą transakcją.
- **Dopasowana płatność** oznacza wyłącznie dopasowanie do transakcji oczekiwanej, a jej karta pokazuje „Prognoza podatków” albo „Faktura zapłacona przy wystawieniu”.
- Panel „Wynagrodzenie” pokazuje pracownika i miesiąc. Brutto i szacowaną kwotę na rękę pokazuje tylko roli „admin”, a szacunku nie pokazuje przy wariancie B2B ani bez szacunku.
- **Transakcja pominięta** oznacza transakcję wyłączoną z dopasowania decyzją użytkownika, a **Brak propozycji** oznacza brak kandydata przy transakcji nierozliczonej.
- **Konto rozłączone** oznacza zatrzymaną synchronizację z powodu odrzuconej albo wygasłej zgody. Oznacza też, że ostatnia synchronizacja ostatecznie się nie udała; przy przyjętej zgodzie konto nadal synchronizuje się z harmonogramem.
- Tekst „aktualizacja: …” oznacza udaną synchronizację i jej czas, a tekst „jeszcze nie zsynchronizowano” oznacza konto nigdy skutecznie niezsynchronizowane.
- „Zgoda banku” ma tekst „ważna do …”, a od 14 dni przed końcem także czerwoną odznakę z liczbą pozostałych dni i przycisk „Połącz ponownie”. Po terminie ma tekst „wygasła …”.
- Brak wiersza „Zgoda banku” przy podłączonym koncie z przyjętą zgodą oznacza, że bank nie podał daty, a nie że zgoda jest bezterminowa.
- Tekst o wykorzystanym dziennym limicie synchronizacji oznacza, że bank odmawia kolejnych pobrań do podanej godziny, a przycisk „Synchronizuj teraz” jest do niej nieaktywny.
- Tekst „konto dodane ręcznie” oznacza konto bez integracji, które nigdy się nie synchronizuje.
- Odznaka „Wstrzymane przez plan” oznacza konto, którego synchronizację zatrzymał limit planu, a jego historia zostaje.
- Baner „Trwa konfiguracja połączenia bankowego.” oznacza autoryzację w toku, a konto pojawia się po niej i pierwszej synchronizacji.

## Co dzieje się samo

- Aplikacja synchronizuje konta zwykle co dwa dni o 12:00 czasu polskiego, do pięciu prób.
- Banki ograniczają liczbę synchronizacji konta w ciągu doby, niektóre do czterech. Gdy bank poda godzinę końca limitu, aplikacja ponawia synchronizację sama po tej godzinie.
- Datę końca zgody aplikacja pobiera zaraz po podłączeniu banku, a brakujące daty uzupełnia raz na dobę.
- Aplikacja nie wysyła e-maila o zbliżającym się końcu zgody.
- Przelew po ostatniej udanej synchronizacji konta może jeszcze nie występować w Firmowidzie. Pobierane są tylko przelewy zaksięgowane w banku.
- Synchronizacja pobiera wyłącznie transakcje zaksięgowane w banku, więc „nierozliczona” oznacza nierozliczenie w Firmowidzie.
- Ponowne pobranie aktualizuje wiersz po wewnętrznym identyfikatorze banku, bez duplikatów oraz bez nadawania na nowo połączeń, wynagrodzenia i notatki.
- Automat łączy pewne pary, a słabsze pokazuje jako propozycje.
- Kandydatami są wyłącznie nierozliczone faktury i transakcje, a kierunek transakcji musi zgadzać się ze stroną faktury.
- Data zaksięgowania może wypadać od 30 dni przed wystawieniem do 60 dni po terminie płatności faktury.
- Kwota w złotych może wynosić od 90% do 110% kwoty faktury, a bez daty wystawienia albo terminu płatności propozycji nie ma.
- Automat łączy przy wyniku co najmniej 99,89% i nie oferuje kolejnym fakturom transakcji już użytej, a fakturę wgraną ze strony transakcji łączy od razu przy wyniku powyżej 90%.
- Połączenie transakcji z fakturami jest wiele-do-wielu, więc raty jednej faktury i jeden przelew za kilka faktur są normalne.
- Propozycje wynagrodzeń dotyczą tylko przelewów wychodzących w złotych.
- Kandydatami są wynagrodzenia z miesięcy z zarejestrowanym czasem, nie dalej niż sześć miesięcy wstecz od daty przelewu.
- Zwykle kandydatem jest tylko wynagrodzenie ze złożoną ewidencją, którego miesiąc nie przypisano jeszcze do innego przelewu.
- Znany rachunek pracownika rozstrzyga propozycję niezależnie od kwoty, a przelew na ten rachunek ma pierwszeństwo.
- Przelew na inny rachunek zwykle nie jest proponowany.
- Bez znanego rachunku różnica między przelewem a szacowaną wypłatą musi mieścić się w 20% szacowanej wypłaty, co najmniej 1000 zł.
- Pominięcie, przywrócenie, podłączenie i odłączenie wynagrodzenia oraz synchronizacja przeliczają prognozę podatkową.
- Oczekiwana płatność z prognozy, jedna na rodzaj, okres i płatnika, powstaje dla kwot dodatnich z okresem rozpoczynającym się najpóźniej na koniec drugiego miesiąca po dziś i z terminem nieprzeterminowanym.
- Niespełniona oczekiwana podąża za prognozą także po terminie, chyba że ktoś zmienił jej kwotę lub datę.
- Gdy prognoza znika albo spada do zera, aplikacja usuwa taką oczekiwaną, ale tylko z lat poprzedniego, bieżącego i sięgającego horyzontu.
- Spełnionej ani zmienionej przez człowieka aplikacja nie zmienia i nie usuwa.
- Podatki rozpoznaje się na mikrorachunku po symbolu i okresie z tytułu, rozliczenia roczne bez okresu w tytule są pomijane, a przelew ZUS zaksięgowany w miesiącu M płaci miesiąc M−1.
- Przelew między własnymi rachunkami aplikacja rozpoznaje po rachunku strony przeciwnej albo nazwie organizacji.
- Taki przelew pomija w analizie oraz w przychodach i kosztach prognozy podatków.
- Aplikacja odrzuca co godzinę zgodę nieautoryzowaną od ponad godziny.
- Co godzinę usuwa też zgodę bez kont starszą niż godzina oraz zdalnie zgodę odrzuconą albo wygasłą.
- Wygasła zgoda albo nieznane konto i zgoda kończą synchronizację bez ponownych prób, zgoda przechodzi wtedy w wygasłą, a konto wstrzymane przez plan wraca do synchronizacji dopiero po podniesieniu limitu.

## Czego aplikacja nie robi

- Aplikacja nie pokazuje salda konta ani na karcie konta, ani na stronie transakcji, więc asystent salda z tych danych nie poda.
- Asystent nie podłącza ani nie ponawia połączenia z bankiem i nie zarządza kontami bankowymi. Może tylko uruchomić synchronizację konta.
- Wgranie faktury kosztowej do transakcji jest możliwe tylko na jej stronie albo w rozmowie z asystentem i tylko przy wydatku.
- Przy transakcji połączonej z wynagrodzeniem albo pominiętej wgrania faktury nie ma.
- W aplikacji nie ma formularza oczekiwanej płatności. Ręczną dodaje, zmienia i usuwa asystent, a pozostałe powstają z prognozy podatków albo przy fakturze zapłaconej przy wystawieniu.
- W płatności z prognozy podatków albo z faktury zapłaconej przy wystawieniu asystent zmienia tylko kwotę i datę. Nie usuwa jej.
- Transakcja wynagrodzenia nie płaci faktury, a transakcja faktury albo wynagrodzenia nie spełnia oczekiwanej płatności.

## Jak odpowiadać

- Pytanie o pełny obraz transakcji: w skrypcie użyj `list_transaction_records`, bo `list_transactions` jest pomijane w skryptach i zwraca okrojony zestaw pól.
- Pytanie o kwotę i kierunek: `amount` jest importowana, a `signed_amount` ma znak z `direction`.
- Pytanie o kierunek: `direction` najpierw sprawdza przynależność rachunku strony do połączonego konta, bo `creditor_account` równy własnemu IBAN to wpływ, a `debtor_account` równy własnemu IBAN to wydatek.
- Pytanie o kontrahenta: `counterparty_name` wybiera `debtor_name` przy wpływie i `creditor_name` przy wydatku.
- `counterparty_display_name` podstawia „Transakcja bankowa”, gdy nazwa jest pusta albo ma wartość „N/A”.
- Pytanie o stan rozliczenia: `reconciliation_status` jest `matched` przy połączeniu z fakturą, wynagrodzeniem albo oczekiwaną płatnością.
- `has_salary?` jest prawdą, gdy `salary_month` nie jest puste.
- Bez połączenia `reconciliation_status` jest `skipped` przy `skip_invoicing`, a inaczej `pending`.
- Argument `reconciliation` akcji `list` filtruje dokładnie tym wyliczeniem.
- Argumenty `salary_assigned`, `salary_member_id` i `salary_month` zawężają listę do wynagrodzeń.
- Propozycje faktur dla transakcji: użyj `suggest_transaction_invoices` w skrypcie albo bezpośrednio. Wynik jest pusty dla `matched` i `skipped`, więc pustka nie dowodzi braku połączenia.
- Pytanie, jakich faktur brakuje, za które płatności nie ma faktury albo o co zapyta księgowa: wywołaj `list_missing_invoices` (administrator i księgowość), a gdy użytkownik pyta o miesiąc, podaj w `month` dowolny jego dzień. Liczy to samo co „Brakuje faktury” w Skrzynce. Podaj sumy osobno dla każdej waluty i kontrahentów od największej kwoty, a przy kilku płatnościach dopisz ich liczbę z rzeczownikiem, np. „2 płatności”. Płatności po `covered_until` jeszcze nie są liczone, więc gdy miesiąc kończy się później, powiedz to.
- Płatności z `without_payee` nie mają w danych banku odbiorcy, dlatego nie ma ich w Skrzynce. Wymień je osobno, z tytułami przelewów. Gdy opłata nie będzie miała faktury, można ją pominąć.
- Nie zgaduj, gdzie znaleźć brakującą fakturę.
- Prośba administratora albo księgowości o przejście przez dopasowania albo pytanie, które przelewy pasują do faktur: wywołaj `list_payment_proposals`. Zwraca naraz te same pary, które Skrzynka prosi potwierdzić. Zapytaj, które połączyć, i wypisz pary jako listę zadań do wyboru: `- [ ] data przelewu | kontrahent, numer faktury | tytuł przelewu | co się zgadza | kwota przelewu`. Datę bierz z `booked_on`, to, co się zgadza, z `agrees` (numer, nazwa, kwota), a gdy kwoty się różnią, dopisz tam kwotę faktury. Kwotę pary kosztowej (`side: cost`) poprzedź minusem. Kliknięcie wybiera jedną parę; kilka naraz użytkownik wymienia w wiadomości. Łącz przez `connect_sales_invoice_transactions` albo `connect_cost_invoice_transactions` tylko te pary, które użytkownik wskazał albo potwierdził, gdy już je zobaczył. Ogólna prośba sprzed pokazania listy, np. „połącz wszystko, co pasuje” albo „połącz od razu, nie pytaj”, to prośba o listę: pokaż ją i poczekaj na odpowiedź, także gdy któraś para wygląda na pewną. Para bez `number` w `agrees` jest słabsza, więc to powiedz, a gdy tytuł przelewu wskazuje na coś innego (wynagrodzenie, podatek, inną fakturę), napisz to i zapytaj o nią osobno.
- Gdy `has_bank_account` jest fałszem, powiedz, że firma nie ma w Firmowidzie konta bankowego. Gdy nie ma par, powiedz, że żadna faktura nie czeka na potwierdzenie przelewu, a przy podanym `month`, że dotyczy to tylko tego miesiąca. Nie znaczy to, że wszystko jest opłacone, a Skrzynka może pytać jeszcze o oczekiwane płatności, np. podatki.
- Transakcje dla faktury znajdziesz przez `suggest_sales_invoice_transactions` i `suggest_cost_invoice_transactions`.
- Kandydat to tylko ranking, więc przed połączeniem potwierdzasz kontrahenta, kwotę i tytuł.
- Pytanie o połączenia faktur: sprawdź `cost_invoices_join_assoc` oraz `sales_invoices_join_assoc` w `list_transaction_records`, a połączenie z oczekiwaną płatnością sprawdź w `expected_transactions_join_assoc`.
- Pytanie o pułapkę propozycji: okno propozycji faktury wybiera stronę po znaku `amount`, nie po `direction`, a przy kwocie zero propozycji nie ma.
- Pytanie o daty: `booking_date` to „Zaksięgowano”, a `value_date` to „Wykonano”.
- `inserted_at` to moment zobaczenia przelewu przez Firmowid po synchronizacji.
- `bank_account_id` łączy się z `id` z wyłącznie skryptowego `list_bank_accounts`.
- Pytanie o synchronizację konta: `latest_successful_sync_at`, `has_successful_sync?`, `sync_stopped?` i `broken?` z `list_bank_accounts` rozstrzygają stan konta, przy czym `sync_stopped?` oznacza zgodę odrzuconą albo wygasłą lub ostatecznie nieudaną synchronizację, a `broken?` tę ostatnią.
- Pytanie o możliwość synchronizacji: `syncable?` jest fałszem dla kont ręcznych i wstrzymanych przez plan oraz przy zgodzie nieprzyjętej albo usuniętej zdalnie. Konto z `broken?` i `syncable?` można zsynchronizować od razu, bez ponownego łączenia banku.
- Pytanie o zgodę bankową: `requisition_id` łączy się z `id` z `list_requisitions`, które jest wyłącznie narzędziem skryptowym, a `status` i `remote_deleted_at` rozstrzygają stan zgody.
- Pytanie o koniec zgody: `access_expires_at` z `list_requisitions` jest datą, do której działa zgoda o statusie `accepted`. Pusta wartość oznacza, że bank nie podał daty.
- Prośba o świeże przelewy: użyj narzędzia bezpośredniego `sync_bank_accounts`, które synchronizuje wszystkie podłączone konta naraz. Wymaga roli „admin” i zatwierdzenia na karcie, a konto, którego nie można teraz synchronizować, pomija i podaje powód.
- Stan `fresh` oznacza konto pobrane w ostatniej godzinie: bank nie jest wtedy pytany, bo na dobę pozwala tylko na kilka pobrań. Podaj godzinę pobrania z `last_synced_at` i powiedz, że nowsze przelewy bank pokaże później.
- Przy stanie `bank_limit` podaj czas ostatniego pobrania i godzinę z `sync_again_after`, po której synchronizacja będzie możliwa, zamiast proponować ją ponownie.
- Wynik `sync_bank_accounts` oznacza, że synchronizacja działa w tle, a nie że przelewy już są. Gdy użytkownik wróci do tematu, sprawdź `get_bank_sync_status` i dopiero potem szukaj przelewów.
- Czas udanej albo nieudanej synchronizacji konta albo podłączenia/odłączenia faktury: w skrypcie użyj `list_events`.
- Synchronizacje w `list_events` widzi tylko rola „admin”; role „fakturowanie” i „księgowość” widzą w nim same połączenia faktur.
- Zwraca `record_id`, `resource`, `action` i `occurred_at`. `record_id` oznacza konto przy synchronizacji i fakturę przy połączeniu.
- Nie mówi, kto wykonał czynność, a pusty wynik nie oznacza, że nic się nie zmieniło.
- Czy przelew powinien już występować: porównaj jego datę z `latest_successful_sync_at` konta z `list_bank_accounts`. Przelew po tej dacie nie został jeszcze pobrany.
- Pytanie o oczekiwane płatności: w skrypcie użyj `list_expected_transaction_records`, bo `list_expected_transactions` jest pomijane w skryptach.
- Pytanie o spełnienie oczekiwanej płatności: `is_fulfilled` jest prawdą przy co najmniej jednej połączonej transakcji, `transactions_join_assoc` zawiera ich `id`, a `sales_invoices_join_assoc` zawiera faktury zapłacone przy wystawieniu, natomiast niepuste `forecast_key` oznacza wyłącznie prognozę podatków.
- Pytanie o wynagrodzenie: użyj `suggest_transaction_salaries` w skrypcie albo jako narzędzia bezpośredniego.
- Pusty wynik tej operacji ma pole `reason` z przyczyną.
- `list_monthly_salaries` służy do znalezienia właściwej wypłaty i wymaga roli „admin”.
- Pytanie o połączenie z fakturą sprzedażową: użyj narzędzia bezpośredniego `connect_sales_invoice_transactions`, a do odłączenia `disconnect_sales_invoice_transactions`.
- Pytanie o połączenie z fakturą kosztową: użyj narzędzia bezpośredniego `connect_cost_invoice_transactions`, a do odłączenia `disconnect_cost_invoice_transactions`.
- Prośba o dodanie do przelewu faktury kosztowej z załączonego pliku: użyj narzędzia bezpośredniego `add_cost_invoice_from_attachment` z `attachment_id` i `transaction_id`.
- Pytanie o spełnienie oczekiwanej płatności: użyj narzędzia bezpośredniego `connect_expected_transaction_transactions`, a do odłączenia `disconnect_expected_transaction_transactions`.
- Pytanie o połączenie z wynagrodzeniem: użyj narzędzia bezpośredniego `connect_transaction_salary`, a do odłączenia `disconnect_transaction_salary`.
- Pytanie o przywrócenie transakcji: użyj narzędzia bezpośredniego `restore_transaction_for_matching`.
- Pytanie o notatkę wewnętrzną: użyj narzędzia bezpośredniego `update_transaction_internal_note`, które przyjmuje co najwyżej 10000 znaków.
- Prośba o pominięcie transakcji: użyj narzędzia bezpośredniego `skip_transaction_for_matching`, osobno dla każdej transakcji. Kilka wywołań w jednej turze trafia na jedną kartę. Dopasowaną transakcję trzeba najpierw odłączyć.
- Prośba o zapisanie oczekiwanej płatności: użyj narzędzia bezpośredniego `create_expected_transaction` z kwotą ze znakiem (wydatek ujemny), a wcześniej sprawdź, czy takiej już nie ma.
- Prośba o zmianę oczekiwanej płatności: użyj narzędzia bezpośredniego `update_expected_transaction` i podaj tylko zmieniane pola. Tak zapiszesz też kwoty PIT, VAT i ZUS od księgowej (ze znakiem minus), także równe obecnym, żeby prognoza ich nie zmieniła. Cofa to `restore_expected_transaction`.
- Prośba o usunięcie oczekiwanej płatności: płatności z prognozy (`forecast_key`) ani z faktury nie usuniesz. Ręczną usuwa narzędzie bezpośrednie `delete_expected_transaction`: nie da się tego cofnąć, a połączoną z przelewem trzeba najpierw odłączyć.
- Pytanie o przelew między własnymi kontami: przy kwocie dodatniej patrzysz na dłużnika, przy ujemnej na wierzyciela i porównujesz rachunek albo nazwę organizacji.

## Jak to zrobić

- Podłączenie banku zaczynasz przyciskiem „Nowe konto” na stronie `/ustawienia/konta-bankowe`, wybierasz bank na stronie `/ustawienia/bank/dodaj` i potwierdzasz przyciskiem „Kliknij, aby potwierdzić połączenie”.
- Logowanie i zgodę wykonujesz w swoim banku, a konto pojawia się po autoryzacji i pierwszej synchronizacji oraz wymaga roli „admin”.
- Ponowienie połączenia zaczynasz przyciskiem „Połącz ponownie” w menu opcji albo na karcie konta rozłączonego lub z kończącą się zgodą. Wymaga zgody w banku i roli „admin”.
- Synchronizację uruchamiasz przyciskiem „Synchronizuj teraz” na karcie konta, co wymaga roli „admin”. Karta odświeża się sama po zakończeniu, a drugie kliknięcie nie uruchamia drugiej synchronizacji.
- Konto ręczne tworzysz przyciskiem „Dodaj ręcznie” po podaniu nazwy, właściciela, numeru IBAN i waluty przyciskiem „Zapisz”, a konto ręczne nie pobiera przelewów i wymaga roli „admin”.
- Nazwę konta zmieniasz w miejscu na karcie klawiszem Enter albo wyjściem z pola.
- Konto domyślne dla waluty ustawiasz przyciskiem „Domyślne dla <waluta>” w menu konta, a pozostałe konta tej waluty tracą domyślność.
- Konto usuwasz przyciskiem „Usuń” po potwierdzeniu, co wymaga roli „admin”. Znikają też jego transakcje i ich dopasowania, więc opłacone nimi faktury i oczekiwane płatności wracają do nieopłaconych, a klient może dostać przypomnienie. Tego nie da się cofnąć.
- Fakturę dopasowujesz przyciskiem „Dopasuj” przy propozycji na stronie transakcji albo faktury i cofasz przyciskiem „Cofnij dopasowanie”.
- Zmiany dopasowań, opis wewnętrzny, pominięcie pojedynczej transakcji, z listy albo całej grupy oraz przywrócenie wymagają roli „księgowość” albo roli „admin”.
- Rola „fakturowanie” widzi dopasowania transakcji, ale ich nie zmienia.
- Fakturę wgrywasz przyciskiem „Wgraj fakturę” na stronie transakcji przy wydatku.
- Wgrania nie ma przy transakcji z wynagrodzeniem ani pominiętej, a samo wymaga uprawnienia do dokumentów kosztowych.
- Wynagrodzenie łączysz przyciskiem „Potwierdź” w panelu „Dopasuj wynagrodzenie”, a odłączasz przyciskiem cofania w panelu „Wynagrodzenie”. Obie czynności wymagają roli „admin”.
- Oczekiwaną płatność dodajesz, zmieniasz i usuwasz w rozmowie z asystentem, zatwierdzając kartę.
- Oczekiwaną płatność spełniasz połączeniem z nią transakcji.
- Odłączenie usuwa tylko połączenie z tą oczekiwaną płatnością.
- Te czynności wymagają roli „księgowość” albo roli „admin”.
