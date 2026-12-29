---
name: faktury-sprzedazowe
description: "Faktury sprzedażowe, pro formy i prognozy faktur: lista i filtry, szkic, wystawienie, numeracja, rodzaje, korekty, anulowanie, kopiowanie, PDF, link dla klienta, e-maile i przypomnienia, waluty, VAT, status płatności."
sources:
  - lib/firmowid/invoicing/sales_invoice.ex
  - lib/firmowid/invoicing/invoicing.ex
  - lib/firmowid/invoicing/types/invoice_input.ex
  - lib/firmowid/invoicing/sales_invoice/numbering.ex
  - lib/firmowid/invoicing/actions/payment_reminder.ex
  - lib/firmowid/invoicing/sales_invoice/scanners/overdue_reminders.ex
  - lib/firmowid/invoicing/sales_invoice/dispatchers/email.ex
  - lib/firmowid/invoicing/sales_invoice/email_request_limits.ex
  - lib/firmowid/invoicing/currency_rates.ex
  - lib/firmowid/invoicing/late_payment.ex
  - lib/firmowid/invoicing/vat_exemption.ex
  - lib/firmowid/invoicing/changes/save_typed_buyer.ex
  - lib/firmowid/ksef/vat_rate.ex
  - lib/firmowid/currencies/currencies.ex
  - lib/firmowid_web/invoicing/components/sales_invoice_details.ex
  - lib/firmowid_web/invoicing/sales_invoices/views/creator.ex
  - lib/firmowid_web/invoicing/views/index.ex
  - lib/firmowid/invoicing/pro_forma_invoice.ex
  - lib/firmowid_web/invoicing/pro_formas/views/show.ex
  - lib/firmowid/invoicing/expected_invoice.ex
  - lib/firmowid_web/invoicing/expected_invoices/views/show.ex
  - lib/firmowid/invoicing/recurring_invoice.ex
  - lib/firmowid_web/invoicing/recurring_invoices/views/settings.ex
  - lib/firmowid/ai_tools.ex
  - lib/firmowid/assistant/invoice_card.ex
---

## Gdzie to jest

- Lista jest na stronie „Fakturowanie” (/fakturowanie) po wybraniu filtra „Faktury” i zawężenia „Sprzedażowe” (/fakturowanie?filtr=faktury&podfiltr=sprzedazowe).
- Przycisk „Wystaw fakturę” otwiera kreator pod adresem /sprzedazowe.
- Kreator ma kroki: „Wybierz kontrahenta”, „Sprzedawane towary/usługi”, „Termin i forma płatności” i „Podgląd faktury”.
- Strona faktury jest pod adresem /sprzedazowe/<id>; identyfikator bierzesz z narzędzia listy, a do strony prowadzi link z komórki kontrahenta w wierszu listy.
- Menu „Więcej akcji” może zawierać „Pokaż w” z oznaczeniem KSeF, „Wystaw podobną” i „Link dla klienta…”, a zależnie od stanu faktury i roli także „Edytuj fakturę”, „Wystaw korektę”, „Anuluj fakturę…” i „Usuń”.

## Statusy i co znaczą

- **Szkic** znaczy, że faktura nie ma jeszcze numeru faktury.
- **Anulowana** znaczy, że korekta sprowadziła kwotę faktury do zera; osobnego anulowania w KSeF nie ma.
- **Pro forma** to prośba o zapłatę, nie faktura: nie trafia do KSeF i nie liczy się do sprzedaży ani podatków. Wystawionej nie da się zmienić.
- **Prognoza** to faktura, którą firma dopiero wystawi w planowanym dniu. Nie ma numeru, nie trafia do KSeF ani do sprzedaży i podatków. Pominięta znika z listy, ale znajdzie ją wyszukiwarka.
- **Opłacona zaliczkami** znaczy, że faktura jest rozliczona zaliczkami i nie czeka na wpłatę.
- **Cykl** (faktura cykliczna) to faktura powtarzana co miesiąc, kwartał albo rok. Kolejne wystąpienia to zwykłe prognozy widoczne około trzech miesięcy naprzód (status „Cykliczna”); pojedyncza prognoza ma status „Prognoza”, a ręcznie zmieniona — także pojedyncza — „Zmieniona”. W dniu wystawienia status zastępuje przycisk „Wystaw”.
- **Zapłacono** znaczy, że połączone transakcje bankowe pokrywają całą kwotę do zapłaty albo faktura była zapłacona przy wystawieniu: zaliczkowa, VAT zapłacona nie później niż w dniu wystawienia albo samodzielna korekta zaliczkowej, która nic nie jest winna nabywcy.
- **Pominięta** znaczy, że faktura jest pominięta w dopasowaniach, bo rozliczono ją poza systemem, np. gotówką. Gdy konto bankowe nie jest podłączone, przycisk nazywa się „Oznacz jako opłaconą”, a faktura pokazuje status „Opłacona poza bankiem”.
- **Częściowo** znaczy, że połączone wpłaty pokrywają tylko część kwoty. Faktura czeka na resztę: na liście ma etykietę „Zostało …”, a na stronie widać wpłaty i kwotę, która została. Po terminie nadal jest na liście zaległych.
- **Wysyłanie do KSeF**, **Błąd wysyłki** i **Czeka na KSeF** opisują tylko drogę dokumentu do KSeF.
- **Po terminie** znaczy, że efektywny termin płatności po korekcie jest wcześniejszy niż dziś.
- **Czeka na wpłatę** znaczy, że faktura jest wystawiona oraz nie jest opłacona, pominięta, zaległa ani w drodze do KSeF.
- **Korekta** z kwotą „Razem do zwrotu” znaczy, że samodzielna korekta ma ujemną kwotę do zapłaty i organizacja oddaje pieniądze nabywcy.

## Co dzieje się samo

- Firmowid proponuje numer w kolejności: przykład dla tego rodzaju faktur, format ostatniej faktury dla tego rodzaju nabywcy, przykład ogólny, format ostatniej faktury firmy, a na końcu `NN/MM/YYYY`. Osobną numerację osób prywatnych można wyłączyć w ustawieniach, a faktury ze Stripe mają osobny format, gdy firma go ustawi.
- Standardowa propozycja miesięczna to `NN/MM/YYYY` z opcjonalną serią, a roczna to `N/YYYY` albo `PREFIKS/N/YYYY`; prefiks to wielkie litery ASCII. Aplikacja przyjmuje inne separatory, rok na początku oraz własne prefiksy i przyrostki.
- Faktura zaliczkowa dokumentuje wpłatę otrzymaną przed sprzedażą i używa daty sprzedaży jako daty zapłaty. Faktura rozliczeniowa powstaje tylko przez import z KSeF, bo w kreatorze wybiera się wyłącznie rodzaj VAT albo zaliczkową.
- Opłaty rozliczenia podnoszą kwotę do zapłaty, a potrącenia obniżają.
- Nowa faktura w walucie obcej przelicza VAT po każdej pozycji kursem średnim NBP z tabeli A z ostatniego dnia roboczego przed wcześniejszą z dat wystawienia i sprzedaży. Korekta z jednym numerem korygowanej używa kursów faktury korygowanej, a korekty zbiorcza i samodzielna używają świeżych kursów NBP.
- E-mail z fakturą lub korektą idzie po przyjęciu przez KSeF online, od razu przy wystawieniu offline albo od razu przy wystawieniu poza KSeF dla osoby prywatnej.
- Automatycznie nabywca dostaje e-mail tylko przy zaznaczonej wysyłce do nabywcy, a osoba trzecia według własnego oznaczenia wysyłki.
- Przypomnienie o zaległości automat wysyła codziennie o 07:15 czasu polskiego tylko przy włączonych przypomnieniach w planie. Dokument musi mieć numer faktury oraz numer KSeF albo pole `ksef_exemption`, termin wcześniejszy niż dziś i kwotę brutto różną od zera, bez pominięcia, oczekiwania na uzgodnienie historii, połączonej transakcji i oczekiwanej płatności. Faktura zapłacona częściowo ma połączoną transakcję, więc automat o resztę nie przypomina.
- Ten sam odbiorca dostaje kolejne przypomnienie najwcześniej po siedmiu dniach od ostatniego wysłanego. Gdy ostatnia dostawa do tego odbiorcy się nie powiodła, przypomnień do niego nie ma.

## Czego aplikacja nie robi

- Aplikacja nie wystawia w Firmowidzie korekty faktury zaliczkowej, bo korygowalna jest wyłącznie numerowana faktura VAT bez udziałów korekty zbiorczej.
- Faktura z udziałem korekty zbiorczej wymaga korekty z KSeF, bo tu podałaby złą kwotę przed korektą.
- Korekta w Firmowidzie zachowuje podatkową tożsamość nabywcy, ale importowana z KSeF może zmienić numer VAT.
- Błędny numer VAT UE naprawia się najpierw poprawą kontrahenta; potwierdzenie przy korekcie powtarzającej numer zaznaczasz ręcznie.
- Faktury offline bez numeru KSeF nie da się anulować ani skorygować. Zrobisz to dopiero, gdy KSeF ją przyjmie; do tego czasu nie wystawiaj drugiej za tę samą sprzedaż.
- Asystent nie czyta treści PDF, tylko pokazuje kartę z podglądem i pobraniem; wersję z komentarzem wewnętrznym pobiera się na stronie faktury.
- Asystent wysyła e-mailem tylko fakturę przyjętą przez KSeF albo wystawioną offline lub poza KSeF i tylko do nabywcy. Przypomnienie o zaległej fakturze, także o reszcie po częściowej wpłacie, wysyła `send_sales_invoice_payment_reminder` po zatwierdzeniu karty. Nie wyśle własnej treści ani wiadomości pod inny adres.
- Wysyłka na prośbę ma limity, żeby nikt nie użył Firmowida do spamu: jedna faktura raz na 24 godziny i 3 razy łącznie, a cała firma 20 na 24 godziny.
- Firma przez pierwsze 30 dni w Firmowidzie wysyła na prośbę najwyżej 3 faktury na 24 godziny i tylko przyjęte przez KSeF; fakturę wystawioną poza KSeF wyśle po upływie tego czasu. E-maili automatycznych limity nie dotyczą.

## Jak odpowiadać

- Pytanie o status w skrypcie: czytaj `list_sales_invoice_records` i policz stan z `is_draft`, `is_cancelled`, `is_paid_on_issue`, `is_paid_advance_correction`, `skip_invoicing`, `reconciliation_status`, `ksef_submission_status` oraz `effective_due_date`.
- Pytanie o opłacenie: `reconciliation_status` to `matched` przy korekcie zaliczkowej zapłaconej przy wystawieniu albo gdy połączone transakcje pokrywają całą kwotę lub jest oczekiwana płatność; przy częściowej wpłacie zostaje `pending`. Ile zostało, podaje `outstanding_amount`: mniej niż `effective_amount_due` znaczy wpłatę częściową, a zero opłaconą. `skipped` występuje tylko przy włączonym `skip_invoicing` bez połączenia i bez takiej korekty.
- Rola „wystawianie faktur” wystawia faktury, ale nie widzi dopasowań, korekt, anulowania ani pomijania. Nie ma dla niej pól `reconciliation_status`, `outstanding_amount` i `skip_invoicing` ani filtrów `reconciliation` i `overdue_on`.
- Pytanie o kwotę: użyj `effective_amount_due` zamiast `effective_amount`, bo anulowana faktura ma tu zero także z rozliczeniem. Sumę po korektach podaje `effective_amount`, a `amount` jest kwotą brutto samego dokumentu.
- Lista bez `documents` składa korekty w pierwotną, z wyjątkiem samodzielnej korekty zaliczkowej spoza KSeF i przy `ids`/rodzaju. Korektę jako osobny dokument pokaże `documents` ustawione na prawdę albo rodzaj `kor`, `kor_advance` lub `kor_settlement`.
- Po korekcie `effective_due_date` pochodzi z najnowszej korekty nawet wtedy, gdy korekta terminu nie ma, a `effective_counterparty_id` wraca do faktury pierwotnej, gdy korekty nie ma.
- Pytanie o odczyt w skrypcie: używaj `list_sales_invoice_records`, `list_sales_invoice_items`, `list_sales_invoice_third_parties`, `list_sales_invoice_settlement_entries`, `list_sales_invoice_email_deliveries` oraz `list_sales_invoice_ksef_submissions` z identyfikatorami faktur w `ids`.
- Narzędzia części zwracają własny dokument o `ids`, nie najnowszą korektę.
- Kursy walut do skryptu: `list_exchange_rates` zwraca dla `cache_date` słownik `rates` oraz `retrieved_at` i `expires_at`.
- Pytanie o szkic: pusty `invoice_number` oznacza szkic, `create_sales_invoice_draft` zapisuje kompletny szkic tylko na wyraźną prośbę, a `update_sales_invoice_draft` go nie wystawia.
- Prośba o wystawienie faktury: użyj narzędzia bezpośredniego `preview_sales_invoice` z pełnymi danymi w argumencie `invoice`, a dla szkicu także z jego `invoice_id`.
- Prośba o korektę: odczytaj fakturę `get_sales_invoice` i otwórz `preview_sales_invoice_correction` z `original_invoice_id` i pełnymi danymi po korekcie w `invoice`.
- Prośba o pro formę: użyj narzędzia bezpośredniego `preview_pro_forma` z danymi jak do faktury, ale bez daty sprzedaży. Użytkownik wybiera numer i wystawia ją na karcie.
- Pro formy: `list_pro_formas` podaje kwotę, termin i `sales_invoice_id` faktury, która z niej powstała, a pozycje zwraca `get_pro_forma`. Tego, czy pro forma jest zapłacona, w tych danych nie ma.
- Prośba o fakturę z pro formy: dopytaj o datę sprzedaży i użyj narzędzia bezpośredniego `create_invoice_draft_from_pro_forma`. Zapisany szkic wystawia `preview_sales_invoice`.
- Prośba o wpisanie faktur z góry, np. na cały okres umowy: zbierz dane jak do faktury, planowany dzień i termin płatności w dniach, a potem użyj narzędzia bezpośredniego `create_expected_invoice` osobno dla każdej faktury. Kilka wywołań w jednej turze trafia na jedną kartę.
- Prognozy dodasz od planu Mini; w Darmowym nie ma `create_expected_invoice` — powiedz o tym i nie zapisuj szkiców zamiast prognoz. Dodane wcześniej nadal zmienisz i wystawisz.
- Prognozy faktur: `list_expected_invoices` z `open` równym prawdzie podaje prognozy do wystawienia; ich kwot nie dodawaj do sprzedaży.
- Zmiana jednej prognozy: `update_expected_invoice` nie rusza pozostałych. Gdy zmienia się nabywca, podaj komplet jego danych, bo dane poprzedniego znikają.
- Faktura, której firma nie wystawi: `skip_expected_invoice`. Prognozę dodaną przez pomyłkę usuwa `delete_expected_invoice`, czego nie da się cofnąć.
- Faktury cykliczne ustawia się w aplikacji, narzędzia do nich nie ma. Nowy cykl: w kroku „Termin i forma płatności” kreatora, w części „Powtarzanie”; zmiana wszystkich kolejnych faktur, wstrzymanie i zakończenie: „Ustawienia cyklu” na stronie prognozy. Prośba o stałą fakturę co miesiąc: powiedz o cyklu w kreatorze i nie dodawaj zamiast niego serii pojedynczych prognoz, chyba że użytkownik chce osobnych faktur, na przykład etapów umowy.
- Faktura z prognozy: użyj bezpośrednio `create_invoice_draft_from_expected_invoice`; zapisany szkic wystawia `preview_sales_invoice`. Termin płatności liczy się od wystawienia.
- Pytanie o anulowanie: wymagane jest `is_cancellable`, czyli numerowana faktura VAT przyjęta przez KSeF albo wystawiona poza KSeF, bez udziałów zbiorczych i jeszcze nieanulowana.
- Asystent przygotowuje korektę zerującą z przyczyną do 256 znaków zamiast narzędzia anulowania, a wystawienie czeka na zatwierdzenie użytkownika na karcie.
- Następny numer: `get_next_sales_invoice_number` z datą wystawienia, `format` i serią organizacji niczego nie zapisuje.
- Pytanie o wynik KSeF po wystawieniu w czacie: wywołaj raz bezpośrednie `wait_for_ksef_submissions` ze wszystkimi fakturami rozmowy dopiero po ostatniej.
- Wysłane e-maile: `list_sales_invoice_email_deliveries` podaje typ `basic`, `reminder`/`invoice_correction`, status `sent`/`failed` oraz adres i błąd, gdy występują.
- Pytanie o brak przypomnienia: sprawdź warunki automatu, kadencję siedmiu dni, ostatnią dostawę do odbiorcy oraz włączone przypomnienia w planie.
- Prośba o pokazanie, otwarcie albo pobranie faktury lub jej PDF: znajdź fakturę i wywołaj `show_invoice` z `kind` równym `sales` i jej `id`, osobno dla każdej.
- Prośba o wysłanie faktury e-mailem: użyj narzędzia bezpośredniego `send_sales_invoice_email`. Adres to e-mail kontrahenta, a gdy go nie ma, `buyer_email` z faktury; inny wymaga zmiany danych kontrahenta. Wynik znaczy, że wiadomość czeka na wysłanie; dostawę pokazuje `list_sales_invoice_email_deliveries`.
- Odmowa wysyłki przez limit: wyjaśnij, że limit chroni przed spamem, podaj z odmowy, od kiedy można wysłać znowu i czy w ogóle, i zaproponuj pobranie PDF albo link dla klienta.
- Prośba o przypomnienie klientowi o zapłacie: użyj `send_sales_invoice_payment_reminder`; e-mail wyjdzie po zatwierdzeniu karty.
- Gdy użytkownik chce sam tekst, nabywca nie ma adresu e-mail albo wysyłka jest odrzucona: użyj narzędzia bezpośredniego `create_sales_invoice_payment_reminder` i podaj `text` z wyniku słowo w słowo jako cytat, z twardym końcem każdego wiersza. Ten tekst wysyła użytkownik, nie Firmowid.
- Prośba o link dla klienta: użyj narzędzia bezpośredniego `create_sales_invoice_client_link`, a po zatwierdzeniu podaj adres `url` z wyniku. Gdy link już jest, narzędzie zwraca ten sam. Szkic linku nie ma, a korekta ma wspólny z fakturą pierwotną.
- Prośba o wyłączenie linku: użyj narzędzia bezpośredniego `revoke_sales_invoice_client_link`. Link przestaje działać także w korektach i w wysłanych już e-mailach, a utworzony później ma inny adres.
- Prośba o pominięcie faktury: użyj narzędzia bezpośredniego `skip_sales_invoice`, a do cofnięcia `restore_sales_invoice`, osobno dla każdej faktury. Wymagają roli „księgowość” albo „admin”, a szkicu nie da się pominąć. Fakturę dopasowaną najpierw odepnij i pominięcie zaproponuj dopiero po zatwierdzeniu odepnienia, bo na wspólnej karcie dostanie odmowę.
- Prośba o podobną fakturę do wystawienia później: użyj narzędzia bezpośredniego `copy_sales_invoice_to_draft`, a wcześniej dopytaj o datę sprzedaży i termin płatności (kopia zaliczkowej bez korekt terminu nie ma). Kopia bierze stan po korektach, bez zbiorczych, a z anulowanej stan sprzed anulowania, oraz aktualny adres kontrahenta. Numeru ani zapłaty nie przenosi. Korekta nie ma opłat, potrąceń ani rodzaju „zaliczkowa”, więc szkic po niej to faktura VAT bez nich. Inne pola zmień potem przez `update_sales_invoice_draft`. Gdy podobna faktura ma być wystawiona od razu, odczytaj ją `get_sales_invoice` i użyj `preview_sales_invoice`.
- Prośba o usunięcie szkicu: użyj narzędzia bezpośredniego `delete_sales_invoice_draft`, raz dla każdego szkicu. Nie da się tego cofnąć. Wystawionej faktury asystent nie usuwa: zaproponuj korektę albo anulowanie.
- `internal_note` ma limit 10000 znaków, jest tylko w Firmowidzie i nie idzie do KSeF ani nabywcy, a `invoice_note` jest częścią dokumentu u nabywcy.
- Notatka w czacie: narzędzie bezpośrednie `update_sales_invoice_internal_note` zastępuje ją po zatwierdzeniu na karcie, a `null` ją czyści.
- Pytanie o kontrahenta faktury: narzędzie bezpośrednie `link_sales_invoice_counterparty` łączy wystawioną fakturę bez kontrahenta z istniejącym, nie zmieniając nabywcy na fakturze.
- Pytanie o VAT: krajowy nabywca ma wybór „23”, „8”, „5” i „zw” z domyślną stawką „23”, a cena pozycji przy „zw” jest ceną brutto.
- Zagraniczny nabywca z unijnym numerem VAT dostaje stałą stawkę „np II”, a nabywca spoza Unii stałą stawkę „np I”. Nabywca z Unii bez numeru VAT dostaje polskie stawki.
- Pytanie o zwolnienie VAT: podstawa to art. 113, art. 43, art. 82 ust. 3 albo dyrektywa 2006/112/WE, a „inna podstawa” wymaga własnego tekstu do 256 znaków.
- Pytanie o walutę: pozycja trzyma przeliczenie w `currency_rate` (puste w PLN), a faktura nazywa źródło i tabelę NBP w `currency_rate_source`, `nbp_table` i `nbp_table_date`.
- Odsetki za opóźnienie albo wezwanie do zapłaty: faktury znajdź przez `overdue_on` bez `query`, a kwotę odsetek policz `calculate_late_payment_interest` tylko dla faktury w całości niezapłaconej. Fakturę zapłaconą częściowo to narzędzie odrzuca jako częściowo zapłaconą, więc nie podawaj z niego kwoty odsetek dla reszty. Napisz: „zgodnie z prawem możesz zażądać odsetek”. Przed pismem sprawdź pasujące przelewy i podaj, z kiedy są dane z banku. Treść pisma napisz w rozmowie, bo aplikacja jej nie wysyła.
- Pytanie o zapłatę przy wystawieniu: decydują `paid_on` faktury VAT i rodzaj `advance`; nie dopisuj dopasowania bankowego.

## Jak to zrobić

- Nabywca wpisany ręcznie w kreatorze zapisuje się jako kontrahent, jeśli twoja rola może zarządzać kontrahentami. Gdy taki kontrahent już jest, szkic tylko się z nim łączy, a karta kontrahenta się nie zmienia.
- Wystawienie w KSeF wymaga roli „wystawianie faktur”, „księgowość” albo „admin” oraz połączenia z KSeF. Fakturę dla osoby prywatnej kupującej na własny użytek możesz wystawić poza KSeF po potwierdzeniu tego zakupu. Jej korektę zwykle wystawisz poza KSeF; w KSeF wystawisz ją, gdy faktura albo jej wcześniejsza korekta jest już w KSeF, gdy korekta zmienia nabywcę na firmę albo gdy dane nabywcy są niejasne.
- Przed wystawieniem kreator pokazuje firmie zwolnionej z VAT na podstawie art. 113 limit 240 000 zł i kwotę sprzedaży po tej fakturze. Po przekroczeniu limitu faktura powinna zawierać VAT, a firma najpierw składa formularz VAT-R i oznacza się jako podatnik VAT w danych firmy.
- Szkic zapisujesz w kroku „Podgląd faktury” przyciskiem „Zapisz wersję roboczą”, a zapisany szkic otwierasz w widoku edycji szkicu.
- Pro forma: asystent ją wystawi i zapisze z niej szkic faktury; PDF, e-mail i usunięcie są na jej stronie (/pro-forma/<id>), a z jednej pro formy powstaje jedna faktura.
- Prognoza faktury: wpisuje ją asystent; na jej stronie (/prognozy-faktur/<id>) „Wystaw fakturę” otwiera wypełniony kreator na podglądzie. „Edytuj” zmienia tylko tę prognozę. W „Więcej akcji” są „Pomiń” i, poza cyklem, „Usuń”. Z jednej prognozy powstaje jedna faktura.
- W dniu wystawienia i tydzień przed nim prognoza jest w Skrzynce jako „Faktura do wystawienia”. „Wystaw” wystawia ją jednym kliknięciem dzisiejszą datą i kolejnym numerem oraz wysyła do KSeF. Bez połączenia z KSeF przycisk prowadzi na stronę prognozy. Tak działa cykl z wyborem „Najpierw mi pokaż”, domyślnym.
- „Wystawiaj automatycznie”, w kreatorze albo w „Ustawieniach cyklu”: Firmowid sam wystawia fakturę w nocy na początku jej dnia i wysyła do KSeF, a Skrzynka o tym informuje. Zaległości sprzed włączenia i faktur spóźnionych o więcej niż trzy dni sam nie wystawi. Gdy się nie uda, prognoza zostaje bez numeru, a w Skrzynce jest „Nie udało się wystawić faktury” z powodem. Przez trzy dni próbuje ponownie każdej nocy; po poprawieniu prognozy można też wystawić ją od razu.
- Klienta, który dostał po jednej fakturze na tę samą dodatnią kwotę w każdym z trzech kolejnych miesięcy i nie płacił przez Stripe, Skrzynka pokazuje jako „Wygląda na stałą fakturę” (od planu Mini, tylko firmy z polskim NIP). „Dodaj” zakłada cykl co miesiąc na wzór ostatniej faktury, bez automatycznego wystawiania. „Dodaj i zmień” od razu otwiera „Ustawienia cyklu”. „To nie jest stała faktura” chowa propozycję na stałe.
- „Ustawienia cyklu” (/faktury-cykliczne/<id>) pokazują obok formularza „Co się zmieni”. „Wstrzymaj cykl” chowa prognozy, a „Wznów cykl” je przywraca; faktur za czas przerwy nikt nie wystawi wstecz. „Przywróć z cyklu” na stronie zmienionej prognozy cofa ręczne zmiany.
- Usunięcie: szkic usunie asystent, a poza czatem strona faktury → „Więcej akcji” → „Usuń” działa tylko dla dokumentu bez numeru KSeF, bez blokady i bez wersji offline i wymaga roli „księgowość” albo „admin”.
- Korekta: strona faktury → „Więcej akcji” → „Wystaw korektę” → dane po korekcie z przyczyną, a wystawienie wymaga roli „księgowość” albo „admin”.
- Anulowanie: strona faktury → „Więcej akcji” → „Anuluj fakturę…” → „Tylko anuluj” albo „Anuluj i wystaw nową” → przyczyna i przycisk potwierdzenia w tym oknie, a wymaga roli „księgowość” albo „admin”.
- Pominięcie: poproś asystenta albo użyj panelu płatności strony faktury → „Pomiń”, co wymaga roli „księgowość” albo „admin”. Bez podłączonego konta bankowego przycisk nazywa się „Oznacz jako opłaconą”.
- Dopasowanie: panel płatności → propozycja → „Dopasuj” (łączy od razu) wymaga roli „księgowość” albo „admin”. Bez propozycji i z podłączonym kontem bankowym kliknij „Zapytaj Firmowida”.
- Link dla klienta: poproś asystenta albo strona faktury → „Więcej akcji” → „Link dla klienta…” → „Utwórz link”. Wyłączysz go tamże: „Wyłącz go” → „Wyłącz link”.
- PDF: strona faktury → „Pobierz” → opcje, a „Dołącz komentarz wewnętrzny” jest domyślnie włączone (współdzielony PDF notatki nie ma).
- Dla firmy z innego kraju Unii Europejskiej okno pobierania oferuje też plik XML e-faktury w standardzie EN 16931 obok PDF. Firmowid dołącza go do zwykłego e-maila z fakturą, ale nie do przypomnienia o płatności.
- Notatka wewnętrzna: panel „Opis wewnętrzny” zapisuje tekst do 10000 znaków (role: „wystawianie faktur”, „księgowość”, „admin”).
