---
name: faktury-sprzedazowe
description: "Faktury sprzedażowe: lista i filtry, szkic, wystawienie, numeracja, rodzaje, korekty, anulowanie, kopiowanie, PDF, link dla klienta, e-maile i przypomnienia, waluty, VAT, status płatności."
sources:
  - lib/firmowid/invoicing/sales_invoice.ex
  - lib/firmowid/invoicing/invoicing.ex
  - lib/firmowid/invoicing/types/invoice_input.ex
  - lib/firmowid/invoicing/sales_invoice/numbering.ex
  - lib/firmowid/invoicing/sales_invoice/scanners/overdue_reminders.ex
  - lib/firmowid/invoicing/sales_invoice/dispatchers/email.ex
  - lib/firmowid/invoicing/currency_rates.ex
  - lib/firmowid/invoicing/vat_exemption.ex
  - lib/firmowid/invoicing/changes/save_typed_buyer.ex
  - lib/firmowid/ksef/vat_rate.ex
  - lib/firmowid/currencies/currencies.ex
  - lib/firmowid_web/invoicing/components/sales_invoice_details.ex
  - lib/firmowid_web/invoicing/sales_invoices/views/creator.ex
  - lib/firmowid_web/invoicing/views/index.ex
  - lib/firmowid/ai_tools.ex
  - lib/firmowid/assistant/invoice_card.ex
---

## Gdzie to jest

- Lista jest na stronie „Fakturowanie” (/fakturowanie) po wybraniu filtra „Faktury” i zawężenia „Sprzedażowe” (/fakturowanie?filtr=faktury&podfiltr=sprzedazowe).
- Przycisk „Wystaw fakturę” otwiera kreator pod adresem /sprzedazowe.
- Kreator ma kroki: „Wybierz kontrahenta”, „Sprzedawane towary/usługi”, „Termin i forma płatności” i „Podgląd faktury”.
- Strona faktury jest pod adresem /sprzedazowe/<id>; identyfikator bierzesz z narzędzia listy, a do strony prowadzi link z komórki kontrahenta w wierszu listy.
- Przycisk „Pobierz” stoi osobno przy nagłówku strony faktury, przed menu „Więcej akcji”.
- Menu „Więcej akcji” może zawierać „Pokaż w” z oznaczeniem KSeF, „Wystaw podobną” i „Link dla klienta…”.
- Menu może też zawierać „Edytuj fakturę”, „Wystaw korektę”, „Anuluj fakturę…” i „Usuń”, zależnie od stanu faktury i roli.
- Strona pokazuje kwotę, „Termin płatności” albo „Datę zapłaty”, „Status” i panel „Opis wewnętrzny”.
- „Kategoria” i „Projekt” są w podsumowaniu strony faktury.

## Statusy i co znaczą

- **Szkic** znaczy, że faktura nie ma jeszcze numeru faktury, a szkic edytujesz w widoku edycji szkicu.
- **Anulowana** znaczy, że najnowsza korekta albo udziały korekty zbiorczej sprowadzają kwotę efektywną do zera.
- Anulowanie w KSeF nie istnieje, bo anulowanie to korekta zerująca pozycje.
- Dwa różne stany noszą etykietę „Zapłacono”.
- Pierwszy stan „Zapłacono” to zapłata przy wystawieniu: faktura zaliczkowa, faktura VAT zapłacona nie później niż w dniu wystawienia albo samodzielna korekta zaliczkowej, która nic nie jest winna nabywcy.
- **Pominięta** znaczy, że pomijanie w dopasowaniach jest włączone.
- Pominięcie oznacza rozliczenie poza systemem, np. gotówką.
- Drugi stan „Zapłacono” oznacza połączoną transakcję bankową.
- Statusu „częściowo opłacona” nie ma.
- **Wysyłanie do KSeF**, **Błąd wysyłki** i **Czeka na KSeF** opisują tylko drogę dokumentu do KSeF.
- Szczegóły KSeF są w pliku ksef.
- **Po terminie** znaczy, że efektywny termin płatności po korekcie jest wcześniejszy niż dziś.
- **Czeka na wpłatę** znaczy, że faktura jest wystawiona oraz nie jest opłacona, pominięta, zaległa ani w drodze do KSeF.
- **Korekta** z kwotą „Razem do zwrotu” znaczy, że samodzielna korekta ma ujemną kwotę do zapłaty i organizacja oddaje pieniądze nabywcy.
- Kolejność strony: zwrot, szkic, anulowana, zapłacona przy wystawieniu, pominięta, dopasowana, wysyłka do KSeF, po terminie, czeka na wpłatę.

## Co dzieje się samo

- Numeracja miesięczna ma format NN/MM/YYYY z opcjonalną serią na końcu, na przykład 01/10/2026/A.
- Numeracja roczna ma format N/YYYY albo PREFIKS/N/YYYY, gdzie prefiks to wielkie litery ASCII, zwykle inicjały organizacji bez form prawnych.
- Numer faktury wystawionej w Firmowidzie musi być wolny w całej organizacji, niezależnie od rodzaju dokumentu.
- Faktura zaliczkowa dokumentuje wpłatę otrzymaną przed sprzedażą i używa daty sprzedaży jako daty zapłaty.
- Faktura rozliczeniowa powstaje tylko przez import z KSeF, bo w kreatorze wybiera się wyłącznie rodzaj VAT albo zaliczkową.
- Opłaty rozliczenia podnoszą kwotę do zapłaty, a potrącenia obniżają.
- Kwota do zapłaty po korekcie to zaokrąglone brutto najnowszej korekty powiększone o rozliczenie oryginału i udziały korekty zbiorczej.
- Anulowana faktura ma kwotę do zapłaty zero, także z rozliczeniem.
- Nowa faktura w walucie obcej przelicza VAT po każdej pozycji kursem średnim NBP z tabeli A z ostatniego dnia roboczego przed wcześniejszą z dat wystawienia i sprzedaży.
- Szkic w walucie obcej może nie mieć kursu po nieudanym pobraniu, a faktura numerowana wymaga kursu.
- Korekta z jednym numerem korygowanej używa kursów faktury korygowanej.
- Korekty zbiorcza i samodzielna używają świeżych kursów NBP.
- Dokument z KSeF używa kursów z dokumentu tylko, gdy wszystkie pozycje je podają.
- E-mail z fakturą lub korektą idzie po przyjęciu przez KSeF online albo od razu przy wystawieniu offline.
- Automatycznie nabywca dostaje e-mail tylko przy zaznaczonej wysyłce do nabywcy, a osoba trzecia według własnego oznaczenia wysyłki.
- Przypomnienie o zaległości automat wysyła codziennie o 07:15 czasu polskiego.
- Automat wymaga numeru faktury, numeru KSeF i terminu płatności wcześniejszego niż dziś przy kwocie brutto różnej od zera.
- Automat wymaga też braku pominięcia, braku oczekiwania na uzgodnienie historii, braku połączonej transakcji i oczekiwanej płatności.
- Przypomnienie dostaje tylko dokument bieżącego stanu łańcucha, gdy korzeń nie jest anulowany i żaden dokument łańcucha nie ma dopasowania.
- Ten sam odbiorca dostaje kolejne przypomnienie najwcześniej po siedmiu dniach od ostatniego wysłanego.
- Gdy ostatnia dostawa do tego odbiorcy się nie powiodła, przypomnień do niego nie ma.
- Automat działa tylko, gdy plan zawiera przypomnienia o płatnościach i organizacja ich nie wyłączyła.

## Czego aplikacja nie robi

- Aplikacja nie wystawia faktury pro forma, bo takiego rodzaju dokumentu nie ma.
- Aplikacja nie wystawia faktury rozliczeniowej z kreatora ani z czatu, bo ten rodzaj przychodzi wyłącznie importem z KSeF.
- Aplikacja nie wystawia w Firmowidzie korekty faktury zaliczkowej, bo korygowalna jest wyłącznie numerowana faktura VAT bez udziałów korekty zbiorczej.
- Faktura z udziałem korekty zbiorczej wymaga korekty z KSeF, bo tu podałaby złą kwotę przed korektą.
- Aplikacja nie usuwa faktury z numerem KSeF, faktury zablokowanej ani faktury wystawionej offline.
- Korekta w Firmowidzie zachowuje podatkową tożsamość nabywcy, ale importowana z KSeF może zmienić numer VAT.
- Błędny numer VAT UE naprawia się najpierw poprawą kontrahenta; potwierdzenie przy korekcie powtarzającej numer zaznaczasz ręcznie.
- Faktury offline bez numeru KSeF nie da się anulować ani skorygować. Zrobisz to dopiero, gdy KSeF ją przyjmie; do tego czasu nie wystawiaj drugiej za tę samą sprzedaż.
- Asystent nie czyta treści PDF i nie podaje adresu pliku, a tylko pokazuje kartę z podglądem i pobraniem.
- PDF z karty w rozmowie nie zawiera komentarza wewnętrznego; wersję z komentarzem pobiera się na stronie faktury.
- Asystent wysyła e-mailem tylko fakturę przyjętą przez KSeF albo wystawioną offline i tylko do nabywcy. Nie wyśle przypomnienia, własnej treści ani wiadomości pod inny adres.
- Asystent podaje link dla klienta tylko z wyniku `create_sales_invoice_client_link`. Operacje czytające go nie zwracają.

## Jak odpowiadać

- Pytanie o status w aplikacji: odtwórz kolejność ze sekcji „Statusy i co znaczą”.
- Dwa stany „Zapłacono” rozróżniaj opisem, bo jeden to zapłata przy wystawieniu, a drugi połączona transakcja bankowa.
- Pytanie o status w skrypcie: czytaj `list_sales_invoice_records` i policz stan z `is_draft`, `is_cancelled`, `is_paid_on_issue`, `is_paid_advance_correction`, `skip_invoicing`, `reconciliation_status`, `ksef_submission_status` oraz `effective_due_date`.
- Rola „wystawianie faktur” nie widzi `reconciliation_status` ani `skip_invoicing`, więc skrypt dla tej roli nie opiera się na tych polach.
- Pytanie o opłacenie: `reconciliation_status` to `matched` przy korekcie zaliczkowej zapłaconej przy wystawieniu albo przy połączeniu z transakcją lub oczekiwaną płatnością.
- Wartość `skipped` występuje tylko przy włączonym `skip_invoicing` bez połączenia i bez takiej korekty.
- Pytanie o rolę „wystawianie faktur”: rola wystawia faktury, ale nie widzi dopasowań, korekt, anulowania ani pomijania.
- Filtry listy o dopasowaniu i zaległości, na przykład `reconciliation` i `overdue_on`, są dla niej niedostępne.
- Pytanie o kwotę do zapłaty: użyj `effective_amount_due` zamiast `amount` albo `effective_amount`, bo anulowana faktura ma tu zero także z rozliczeniem.
- Pytanie o sumę po korektach: użyj `effective_amount`, bo `amount` jest kwotą brutto samego dokumentu.
- Lista bez `documents` składa korekty w pierwotną, z wyjątkiem samodzielnej korekty zaliczkowej spoza KSeF i przy `ids`/rodzaju.
- Pytanie o korektę jako osobny dokument: użyj `documents` ustawionego na prawdę albo rodzaju `kor`, `kor_advance` lub `kor_settlement`.
- Pytanie o termin po korekcie: `effective_due_date` pochodzi z najnowszej korekty nawet wtedy, gdy korekta terminu nie ma.
- Pytanie o nabywcę po korekcie: `effective_counterparty_id` pochodzi z najnowszej korekty, a bez niej wraca do faktury pierwotnej.
- Pytanie o odczyt w skrypcie: używaj `list_sales_invoice_records`, `list_sales_invoice_items`, `list_sales_invoice_third_parties`, `list_sales_invoice_settlement_entries`, `list_sales_invoice_email_deliveries` oraz `list_sales_invoice_ksef_submissions` z identyfikatorami faktur w `ids`.
- Narzędzia części zwracają własny dokument o `ids`, nie najnowszą korektę.
- Kursy walut do skryptu czyta `list_exchange_rates`, które jest narzędziem skryptowym zwracającym dla `cache_date` słownik `rates` oraz pola `retrieved_at` i `expires_at`.
- Pytanie o wystawienie albo korektę wprost: `preview_sales_invoice` i `preview_sales_invoice_correction` są narzędziami bezpośrednimi poza skryptami, a korektę poprzedza `get_sales_invoice`, który nie zwraca `is_correctable`.
- Pytanie o szkic: pusty `invoice_number` oznacza szkic, `create_sales_invoice_draft` zapisuje kompletny szkic tylko na wyraźną prośbę, a `update_sales_invoice_draft` go nie wystawia.
- Pytanie o wystawienie szkicu: przekaż jego `invoice_id` do `preview_sales_invoice` razem z pełnymi danymi faktury w argumencie `invoice`.
- Pytanie o korektę: otwórz `preview_sales_invoice_correction` z `original_invoice_id` oraz pełnymi danymi po korekcie w argumencie `invoice`.
- Pytanie o anulowanie: wymagane jest `is_cancellable`, czyli przyjęta przez KSeF numerowana faktura VAT bez udziałów zbiorczych i jeszcze nieanulowana.
- Asystent przygotowuje korektę zerującą z przyczyną do 256 znaków zamiast narzędzia anulowania, a wystawienie czeka na zatwierdzenie użytkownika na karcie.
- Pytanie o następny numer: użyj `get_next_sales_invoice_number` z datą wystawienia, formatem `format` i serią organizacji, bo narzędzie niczego nie zapisuje.
- Pytanie o wynik KSeF po wystawieniu w czacie: wywołaj raz bezpośrednie `wait_for_ksef_submissions` ze wszystkimi fakturami rozmowy dopiero po ostatniej.
- Pytanie o wysłane e-maile: `list_sales_invoice_email_deliveries` podaje typ `basic`, `reminder`/`invoice_correction`, status `sent`/`failed` oraz adres i błąd, gdy występują.
- Pytanie o brak przypomnienia: sprawdź warunki automatu, kadencję siedmiu dni, ostatnią dostawę do odbiorcy oraz włączone przypomnienia w planie.
- Prośba o pokazanie, otwarcie albo pobranie faktury lub jej PDF: znajdź fakturę i wywołaj `show_invoice` z `kind` równym `sales` i jej `id`.
- Karta ma „Podgląd” i „Pobierz”, a przy kilku fakturach wywołaj narzędzie osobno dla każdej.
- Pytanie o automatyczną wysyłkę: nabywca wymaga `should_send_emails`, a osoba trzecia własnego oznaczenia wysyłki.
- Prośba o wysłanie faktury e-mailem: użyj narzędzia bezpośredniego `send_sales_invoice_email`. Adres to e-mail kontrahenta faktury, a gdy go nie ma, `buyer_email` z faktury; na inny adres najpierw trzeba zmienić dane kontrahenta. Wynik znaczy, że wiadomość czeka na wysłanie; dostawę pokazuje `list_sales_invoice_email_deliveries`.
- Prośba o link dla klienta: użyj narzędzia bezpośredniego `create_sales_invoice_client_link`, a po zatwierdzeniu podaj adres `url` z wyniku. Gdy link już jest, narzędzie zwraca ten sam. Szkic linku nie ma, a korekta ma wspólny z fakturą pierwotną.
- Prośba o wyłączenie linku: użyj narzędzia bezpośredniego `revoke_sales_invoice_client_link`. Link przestaje działać także w korektach i w wysłanych już e-mailach, a utworzony później ma inny adres.
- Prośba o pominięcie faktury: użyj narzędzia bezpośredniego `skip_sales_invoice`, a do cofnięcia `restore_sales_invoice`, osobno dla każdej faktury. Kilka wywołań w jednej turze trafia na jedną kartę. Wymagają roli „księgowość” albo „admin”. Szkicu nie da się pominąć, a zamiast korekty wybierz fakturę pierwotną. Fakturę dopasowaną do płatności najpierw odepnij od tej płatności i poczekaj na zatwierdzenie, a pominięcie zaproponuj dopiero potem, bo na wspólnej karcie dostanie odmowę.
- Prośba o podobną fakturę do wystawienia później: użyj narzędzia bezpośredniego `copy_sales_invoice_to_draft`, a wcześniej dopytaj o datę sprzedaży i termin płatności (kopia zaliczkowej bez korekt terminu nie ma). Kopia bierze stan po korektach, bez zbiorczych, a z anulowanej stan sprzed anulowania, oraz aktualny adres kontrahenta. Numeru ani zapłaty nie przenosi. Korekta nie ma opłat, potrąceń ani rodzaju „zaliczkowa”, więc szkic po niej to faktura VAT bez nich. Inne pola zmień potem przez `update_sales_invoice_draft`. Gdy podobna faktura ma być wystawiona od razu, odczytaj ją `get_sales_invoice` i użyj `preview_sales_invoice`.
- Prośba o usunięcie szkicu: użyj narzędzia bezpośredniego `delete_sales_invoice_draft`, raz dla każdego szkicu. Nie da się tego cofnąć. Wystawionej faktury asystent nie usuwa: zaproponuj korektę albo anulowanie, a fakturę bez numeru KSeF, bez blokady i bez wersji offline użytkownik z rolą „księgowość” albo „admin” może usunąć na stronie faktury.
- Pytanie o notatki: `internal_note` ma limit 10000 znaków, jest tylko w Firmowidzie i nie idzie do KSeF ani nabywcy.
- `invoice_note` jest częścią dokumentu u nabywcy.
- Pytanie o notatkę w czacie: `update_sales_invoice_internal_note` jest narzędziem bezpośrednim, zastępuje notatkę po zatwierdzeniu na karcie i przyjmuje `null`, żeby ją wyczyścić.
- Zwraca `id` z `internal_note`; wymaga roli „wystawianie faktur”, „księgowość” albo „admin”.
- Pytanie o kontrahenta faktury: `link_sales_invoice_counterparty` jest narzędziem bezpośrednim łączącym wystawioną fakturę bez kontrahenta z istniejącym kontrahentem po zatwierdzeniu pary na karcie.
- Zwraca `id`, `invoice_number`, `counterparty_id`; nie zmienia nabywcy na fakturze ani faktury z kontrahentem.
- Pytanie o VAT: krajowy nabywca ma wybór „23”, „8”, „5” i „zw” z domyślną stawką „23”, a cena pozycji przy „zw” jest ceną brutto.
- Pytanie o zwolnienie VAT: podstawa to art. 113, art. 43, art. 82 ust. 3 albo dyrektywa 2006/112/WE, a „inna podstawa” wymaga własnego tekstu do 256 znaków.
- Pytanie o walutę: pozycja trzyma przeliczenie w `currency_rate` (puste w PLN), a faktura nazywa źródło i tabelę NBP w `currency_rate_source`, `nbp_table` i `nbp_table_date`.
- Pytanie o dopasowanie wpłaty: `suggest_sales_invoice_transactions` zwraca już połączone transakcje oraz ranking kandydatów.
- Połączenie konkretnej pary wymaga akceptacji użytkownika i roli „księgowość” albo „admin”.
- Pytanie o zapłatę przy wystawieniu: decydują `paid_on` faktury VAT i rodzaj `advance`; nie dopisuj dopasowania bankowego.

## Jak to zrobić

- Nowa faktura: /fakturowanie → „Wystaw fakturę” → „Wybierz kontrahenta” → „Sprzedawane towary/usługi” → „Termin i forma płatności” → „Podgląd faktury”.
- Nabywca wpisany ręcznie w kreatorze zapisuje się jako kontrahent, jeśli twoja rola może zarządzać kontrahentami. Gdy taki kontrahent już jest, szkic tylko się z nim łączy, a karta kontrahenta się nie zmienia.
- Wyjątek: firma z UE z numerem innym niż VAT UE zostaje tylko na fakturze.
- Wystawienie wymaga roli „wystawianie faktur”, „księgowość” albo „admin” oraz połączenia z KSeF.
- Szkic zapisujesz w kroku „Podgląd faktury” przyciskiem „Zapisz wersję roboczą”, a zapisany szkic otwierasz w widoku edycji szkicu.
- Edycja: szkic edytujesz z „Edytuj fakturę”, a wystawioną fakturę zmieniasz wyłącznie korektą.
- Usunięcie: szkic usunie asystent, a poza czatem strona faktury → „Więcej akcji” → „Usuń” działa tylko dla dokumentu bez numeru KSeF, bez blokady i bez wersji offline i wymaga roli „księgowość” albo „admin”.
- Korekta: strona faktury → „Więcej akcji” → „Wystaw korektę” → dane po korekcie z przyczyną, a wystawienie wymaga roli „księgowość” albo „admin”.
- Anulowanie: strona faktury → „Więcej akcji” → „Anuluj fakturę…” → „Tylko anuluj” albo „Anuluj i wystaw nową” → przyczyna i przycisk potwierdzenia w tym oknie, a wymaga roli „księgowość” albo „admin”.
- Kopiowanie: poproś asystenta o szkic podobnej faktury albo strona faktury → „Więcej akcji” → „Wystaw podobną” → kreator na kroku kontrahenta.
- Kopia zaliczkowej zostaje zaliczkową, chyba że jej stan pochodzi z korekty; każda inna staje się VAT.
- Pominięcie: poproś asystenta albo użyj panelu płatności strony faktury → „Pomiń”, co wymaga roli „księgowość” albo „admin”.
- Dopasowanie: panel płatności → propozycja → „Dopasuj” (łączy od razu) wymaga roli „księgowość” albo „admin”.
- Link dla klienta: poproś asystenta albo strona faktury → „Więcej akcji” → „Link dla klienta…” → „Utwórz link”.
- Link tworzą role „wystawianie faktur”, „księgowość”, „admin”; istniejący może skopiować każdy widzący menu.
- PDF w rozmowie: poproś asystenta o pokazanie faktury, a na karcie kliknij „Podgląd” albo „Pobierz”.
- E-mail z fakturą do nabywcy: poproś asystenta; w samej aplikacji nie ma przycisku ponownego wysłania.
- Odwołanie linku: poproś asystenta albo „Link dla klienta…” → „Wyłącz go” → „Wyłącz link” wyłącza link także w korektach i w już wysłanych wiadomościach.
- PDF: strona faktury → „Pobierz” → opcje, a „Dołącz komentarz wewnętrzny” jest domyślnie włączone (współdzielony PDF notatki nie ma).
- Notatka wewnętrzna: panel „Opis wewnętrzny” zapisuje tekst do 10000 znaków (role: „wystawianie faktur”, „księgowość”, „admin”).
