---
name: faktury-kosztowe
description: "Faktury kosztowe z KSeF i z pliku, odczyt OCR i limity, duplikaty, statusy płatności, dopasowanie przelewów, pomijanie, dane do przelewu, PDF i paczka dla biura."
sources:
  - lib/firmowid/invoicing/cost_invoice.ex
  - lib/firmowid/invoicing/invoicing.ex
  - lib/firmowid/invoicing/history_reconciliation.ex
  - lib/firmowid/invoicing/invoice_matching.ex
  - lib/firmowid/invoicing/matching/windowing.ex
  - lib/firmowid/blobs/utils/process_cost_invoice_blob.ex
  - lib/firmowid/blobs/changes/process_document_blob.ex
  - lib/firmowid/blobs/changes/enforce_ocr_limit.ex
  - lib/firmowid/billing/plan_catalog.ex
  - lib/firmowid/invoicing/ksef_invoice_digest.ex
  - lib/firmowid/invoicing/actions/create_scheduled_ksef_invoice_digests.ex
  - lib/firmowid_web/invoicing/components/cost_invoice_details.ex
  - lib/firmowid_web/invoicing/components/cost_invoice_upload.ex
  - lib/firmowid_web/invoicing/components/download_modal.ex
  - lib/firmowid/invoicing/services/month_download_entries.ex
  - lib/firmowid/blobs/blobs.ex
  - lib/firmowid/assistant/invoice_card.ex
  - lib/firmowid/assistant/attachment.ex
  - lib/firmowid/invoicing/actions/wait_for_cost_invoice_files.ex
  - lib/firmowid/invoicing/actions/prepare_transfers.ex
---

## Gdzie to jest

- Lista faktur kosztowych jest na stronie „Fakturowanie” (/fakturowanie?filtr=faktury&podfiltr=zakupowe).
- Filtr „Zakupowe” pokazuje stronę zakupową faktur, a „Wszystkie” pokazuje obie strony razem.
- Filtr „Niedopasowane” pokazuje oczekujące faktury kosztowe razem z oczekującymi fakturami sprzedażowymi.
- Przycisk „Faktura spoza KSeF” wczytuje plik kosztowy i jest widoczny tylko dla roli z prawem tworzenia faktur kosztowych.
- Wczytanie przyjmuje naraz najwyżej 50 plików PDF, PNG, JPG, JPEG, WEBP albo GIF.
- Kliknięcie faktury kosztowej otwiera jej stronę /kosztowe/... po identyfikatorze z wiersza listy.
- Strona faktury pokazuje kwotę efektywną, termin płatności albo termin zwrotu, kategorię, projekt i status.
- Panel szczegółów pokazuje sprzedawcę wraz z NIP, gdy NIP jest znany, numer faktury i datę wystawienia.
- Panel szczegółów pokazuje netto tylko dla kwoty w PLN z obecną wartością VAT-u. Faktura stwierdzająca zwrot netto nie pokazuje. VAT, formę płatności i pozycje pokazuje tylko, gdy są znane, a przycisk „Pokaż fakturę” przełącza na podgląd dokumentu.
- Rola „wystawianie faktur” nie widzi listy zakupowej ani przycisku wczytania pliku.

## Statusy i co znaczą

- Odznaka na stronie faktury ma kolejność: najpierw pominięcie, potem „Zapłacono”, potem „Oczekiwany zwrot”, potem „Korekta”, potem „Po terminie”, a na końcu „Czeka na płatność”. Bez podłączonego banku pominięta faktura pokazuje odznakę „Opłacona poza bankiem”.
- **„Pominięta”** pokazuje fakturę z wyłączonym wyszukiwaniem płatności, rozliczoną poza Firmowidem. Automat jej nie dopasuje do przelewu, a bez podłączonego banku przycisk pominięcia nazywa się „Oznacz jako opłaconą”.
- Pominięcie cofasz tym samym przyciskiem na stronie faktury, a cofać je może rola „księgowość” albo „admin”.
- Korekta powiązana z fakturą pierwotną nie ma własnego pominięcia i nie przełączysz jej osobno.
- **„Zapłacono”** pokazuje fakturę z podpiętym przelewem.
- **„Oczekiwany zwrot”** pokazuje fakturę, której własna kwota jest dodatnia, a dokument stwierdza zwrot należny od sprzedawcy. **„Korekta”** pokazuje pozostałą fakturę z dodatnią kwotą efektywną.
- Automat nie podpina przelewu wychodzącego do faktury z dodatnią kwotą efektywną. Asystent połączy przelew zwrotu z fakturą pierwotną, a z samą korektą tylko, gdy Firmowid nie ma pierwotnej (plik szukanie-platnosci).
- **„Po terminie”** pokazuje otwartą fakturę, której termin płatności minął przed dzisiejszą datą w Polsce.
- **„Czeka na płatność”** pokazuje otwartą fakturę przed terminem płatności albo bez daty terminu.
- Etykieta kwoty „Do zapłaty” pokazuje fakturę bez podpiętego przelewu, która nie jest korektą zwrotu.
- Etykieta kwoty „Razem do zwrotu” oznacza dodatnią kwotę efektywną po korektach.

## Co dzieje się samo

- Faktura kosztowa z KSeF powstaje przy pobraniu z KSeF, a szczegóły zasad pobierania są w pliku ksef.
- Faktura z pliku powstaje po zakończeniu odczytu dokumentu w tle i wtedy pojawia się na liście.
- Automatyczne dopasowanie działa przy utworzeniu faktury kosztowej, po synchronizacji konta bankowego i co godzinę o 15. minucie czasu polskiego.
- Kandydatem jest wyłącznie wydatek bankowy zaksięgowany od 30 dni przed wystawieniem do 60 dni po terminie płatności.
- Kandydat musi mieć kwotę w PLN w przedziale od 90% do 110% kwoty faktury przeliczonej na PLN.
- Kandydat nie powstaje, gdy faktura nie ma daty wystawienia albo daty terminu płatności.
- Automat podpina parę dopiero przy wyniku modelu co najmniej 0,9989. Automat nie ponawia pary, którą człowiek odpiął albo odrzucił, a przelewu na konto innego sprzedawcy sam nie podpina, tylko go proponuje.
- Plik wgrany na stronie transakcji podpina się do tej transakcji przy wyniku powyżej 0,9.
- Rekomendacja skrzynki wymaga wyniku co najmniej 0,92 i dotyczy tylko najlepszego kandydata faktury.
- Odczyt pliku szuka sprzedawcy, numeru, dat wystawienia i sprzedaży, terminu, kwoty brutto, waluty i pozycji.
- Odczyt szuka też konta do zapłaty, mechanizmu podzielonej płatności i wzmianki, że dokument jest już zapłacony. Gdy dokument każe płacić firmie faktoringowej, odczyt zapisuje jej konto.
- Brak daty sprzedaży albo terminu cofa się do daty wystawienia, a brak daty wystawienia unieważnia odczyt.
- Kwota z pliku jest kwotą „do zapłaty” z opłatami poza nią i po potrąceniach, zapisywaną jako koszt ujemny.
- VAT z odczytu jest polskim VAT-em z dokumentu w PLN, zerem przy braku polskiego VAT-u i brakiem wartości, gdy nie da się go odczytać.
- Numer konta w kształcie polskiego numeru albo IBAN oraz polski NIP sprzedawcy aplikacja sprawdza sumą kontrolną. Wartość z błędną sumą aplikacja odczytuje ponownie przed użyciem.
- Dokument niemający danych faktury, paragonu albo rachunku kończy się błędem „Nieprawidłowy dokument”.
- Plik, którego nie udało się odczytać, czeka 14 dni w skrzynce z nazwą i powodem niepowodzenia. Można go odczytać ponownie albo zastąpić lepszym plikiem.
- Ten sam plik rozpoznawany jest po sumie kontrolnej SHA-256 w obrębie organizacji i zgłasza istniejącą fakturę komunikatem „Ta faktura jest już w systemie”.
- Plik nieudany wraca do kolejki przetwarzania komunikatem „Plik został dodany ponownie do kolejki przetwarzania”.
- Plik z numerem KSeF faktury już pobranej nie tworzy drugiej faktury i zgłasza „Ta faktura z KSeF jest już w systemie”.
- Limit odczytu z pliku liczy dokumenty wysłane do odczytu w bieżącym miesiącu kalendarzowym w Polsce.
- Nieudany plik nie liczy się do limitu, a ponowne przetworzenie liczy się na nowo.
- Plan „Darmowy” pozwala na 10 odczytów miesięcznie, plan „Mini” na 25, plan „Przedsiębiorca” na 50, a plan „Firma” bez limitu.
- Faktury z KSeF nie zużywają miesięcznego limitu odczytu z pliku.
- Odmowa z powodu limitu pokazuje komunikat „Miesięczny limit dokumentów do OCR w Twoim planie został wykorzystany”.
- Zasady zestawień nowych faktur kosztowych z KSeF opisuje plik ksef.
- Faktura pobrana z KSeF ponad 2 miesiące po dacie wystawienia czeka na rozliczenie historii. Wgranej z pliku to nie dotyczy.
- Rozliczenie historii podpina przelew tylko wtedy, gdy kandydat spełnia warunek automatycznego dopasowania. Każdą inną fakturę oczekującą rozliczenie historii pomija, także gdy kandydatów nie ma.

## Czego aplikacja nie robi

- Aplikacja nie przyjmuje faktur kosztowych pocztą elektroniczną do automatycznego odczytu.
- Aplikacja nie pozwala ręcznie poprawić pól odczytanych z pliku.
- Błędnie odczytaną fakturę usuwa rola „admin”. Plik tej faktury wgrywa ponownie rola „księgowość” albo „admin”.
- Aplikacja nie wykonuje przelewu za fakturę, a jedynie pokazuje dane do przelewu.
- Aplikacja nie usuwa faktury pobranej z KSeF.
- Aplikacja nie wystawia faktury kosztowej ręcznie poza wgraniem pliku albo pobraniem z KSeF.
- Aplikacja nie łączy przelewu z wynagrodzeniem do faktury kosztowej.
- Aplikacja nie pokazuje netto faktury w walucie obcej, przy nieodczytanym VAT-cie ani przy kwocie stwierdzającej zwrot.

## Jak odpowiadać

- Pytanie o jedną fakturę kosztową (co kupiono, pozycje, VAT, konto do przelewu, korekty): znajdź ją przez `list_cost_invoices` i otwórz narzędziem bezpośrednim `get_cost_invoice`.
- Pytanie o pełne rekordy wielu faktur: w skrypcie `run_script` użyj `list_cost_invoice_records`, a nie narzędzia bezpośredniego `list_cost_invoices`.
- Pytanie o pozycje i VAT wielu faktur: czytaj `items_list` oraz `vat_amount` z `list_cost_invoice_records`.
- Pytanie o netto: netto licz tylko dla PLN i wyłącznie przy obecnym `vat_amount`.
- Pytanie o dane do przelewu: używaj `effective_account_number`, `effective_account_swift`, `effective_seller`, `effective_seller_nip` oraz `effective_seller_address`.
- Pytanie o dane do przelewu z dokumentu: gdy `invoice_source` ma wartość `document`, ostrzeż, by sprawdzić je z fakturą.
- Prośba o tytuł przelewu: w `prepare_transfers` podaj `effective_seller_nip` jako `seller_nip`, `invoice_identifier` jako `invoice_number` oraz `ksef_number`. Przekaż tytuł, `notes` i `payer_note`.
- Pytanie o źródło faktury: rozstrzyga `invoice_source` oraz `is_ksef_imported` z `list_cost_invoice_records`.
- Pytanie o sumę kosztów: sumuj `effective_amount` przy argumencie `merge_corrections`, a nie `amount`.
- Pytanie o korektę w innej walucie: `effective_amount` spada do `amount`, gdy najnowsza korekta ma inną walutę niż oryginał.
- Pytanie o status rozliczenia: `reconciliation_status` stawia dopasowanie przed pominięciem, a kolejność odznaki na stronie stawia `skip_invoicing` przed podpiętymi transakcjami.
- Pytanie o przeterminowanie z filtra: węższy warunek z `overdue_on` wymaga kwoty ujemnej, przelewu bankowego, braku transakcji także na korektach, braku pominięcia oraz braku oczekiwania na historię.
- Pytanie o kandydatów przelewu: okno rozstrzygają `issue_date` oraz `due_date`, a kwotę porównuje się po przeliczeniu na PLN.
- Pytanie o przelew: `suggest_cost_invoice_transactions` z id faktury pierwotnej zwraca połączone przelewy i kandydatów z okna. Dalsze szukanie i łączenie opisuje plik szukanie-platnosci.
- Pytanie o odpięcie przelewu: narzędzie bezpośrednie `disconnect_cost_invoice_transactions` odpina przelewy z `transaction_ids`.
- Pytanie o odpięcie wszystkich przelewów: asystent nie ma narzędzia do usunięcia wszystkich połączeń naraz.
- Pytanie, co zapłacić dostawcom: użyj `list_payables`, tytuły przelewów są w wyniku. Po terminie mów „niepotwierdzone”, nie „zaległe”.
- Pytanie o plik nadal przetwarzany: w skrypcie użyj `list_processing_files` z `processing_target` równym `cost_invoice`.
- Pytanie o nieodczytany plik: w skrypcie użyj `list_unread_cost_invoice_files`. Ponowne odczytanie wykonaj narzędziem bezpośrednim `read_cost_invoice_file_again`, a lepszy plik dodaj z `replaces_file_id`.
- Pytanie o stan pliku: w skrypcie użyj `list_files` z `processing_target` równym `cost_invoice`. Pole `processing_state` mówi, czy plik oczekuje, jest przetwarzany, zakończył przetwarzanie albo nie powiódł się. Połącz plik z fakturą przez `blob_id` faktury.
- Członek organizacji widzi w `list_files` głównie własne pliki umów, więc brak pliku kosztowego na liście nie dowodzi, że plik nie istnieje.
- Pytanie o zużycie limitu OCR: w skrypcie użyj `get_plan_usage` i pól `ocr_documents` oraz `limits`. Operacja wymaga roli „admin”.
- Pytanie o to, czy faktura była w zestawieniu: łącz `is_in_ksef_digest` oraz `ksef_invoice_digest_item` z `list_ksef_invoice_digests`.
- Prośba o usunięcie faktury: użyj narzędzia bezpośredniego `delete_cost_invoice`, raz dla każdej faktury. Czeka na zatwierdzenie i wymaga roli „admin”. Usuniesz tylko fakturę z `is_deletable`, czyli z pliku. Plik i połączenia z przelewami znikają razem z nią i nie da się tego cofnąć. Przy fakturze z KSeF zaproponuj pominięcie.
- Prośba o pominięcie faktury: użyj narzędzia bezpośredniego `skip_cost_invoice`, a do cofnięcia `restore_cost_invoice`, osobno dla każdej faktury. Kilka wywołań w jednej turze trafia na jedną kartę. Fakturę z podpiętym przelewem najpierw odepnij i poczekaj na zatwierdzenie, a pominięcie zaproponuj dopiero potem, bo na wspólnej karcie dostanie odmowę. Zamiast korekty wybierz fakturę pierwotną.
- Załączony plik: dodaj go narzędziem `add_cost_invoice_from_attachment` z `attachment_id` z wiadomości, osobno dla każdego pliku. Dodanie czeka na zatwierdzenie użytkownika.
- Plik do wskazanego przelewu: znajdź przelew i przekaż jego identyfikator w `transaction_id`. Faktura połączy się z nim przy wyniku powyżej 0,9. Gdy przelewu nie ma, powiedz to i zapytaj, czy dodać fakturę bez niego.
- Po zatwierdzeniu wywołaj raz `wait_for_cost_invoice_files` z `file_id` plików o statusie `reading`. Wynik `already_added` ma puste `file_id` i nie wymaga czekania. Wynik `added` podaje utworzoną fakturę i połączone przelewy, a `failed` powód w `error`.
- Wynik `reading` po zakończeniu czekania nie jest błędem: faktura pojawi się w „Fakturowaniu” po odczytaniu pliku.
- Wynik `already_added` oznacza, że plik jest już fakturą. Połączone z nią przelewy podaje `transaction_ids`.
- Faktura bez wskazanego przelewu w `transaction_ids`: powiedz to i zaproponuj `connect_cost_invoice_transactions`, które ma osobne zatwierdzenie.
- Treści załączonego pliku nie widzisz przed odczytem, więc nie zgaduj z nazwy pliku kwoty ani sprzedawcy.
- Załączony plik wygasa po 7 dniach. O starszy poproś ponownie.
- Pytanie o podpięcie kontrahenta kosztowego: asystent nie ma do tego narzędzia, a aplikacja podpina kontrahenta tylko do faktury z pustym `counterparty_id`.
- Pytanie o kategorię albo projekt: w skrypcie znajdź w wynikach `list_analysis_entries` wpis o `entity_type` równym `cost_invoice` i o `id` faktury. Zapis wykonaj narzędziem bezpośrednim `set_analysis_entry_category` albo `set_analysis_entry_project_tags`.
- Pytanie o notatkę wewnętrzną: narzędzie bezpośrednie `update_cost_invoice_internal_note` zastępuje wyłącznie `internal_note` i wymaga zatwierdzenia użytkownika.
- Prośba o pokazanie, otwarcie albo pobranie faktury lub jej PDF: znajdź fakturę i wywołaj `show_invoice` z `kind` równym `cost` i jej `id`.
- Karta faktury z dokumentem ma „Podgląd” i „Pobierz” dla jednego dokumentu, a faktura wgrana jako zdjęcie pokazuje i pobiera to zdjęcie.
- Żadne narzędzie asystenta nie zwraca adresu pliku ani jego treści.

## Jak to zrobić

- Dodanie faktury spoza KSeF: na stronie /fakturowanie kliknij „Faktura spoza KSeF” i wybierz plik, a rolę z prawem tworzenia faktur kosztowych ma „księgowość” albo „admin”.
- Dodanie faktury w rozmowie z asystentem: kliknij spinacz przy polu wiadomości albo upuść na nie plik, wyślij wiadomość i zatwierdź kartę.
- Do jednej wiadomości załączysz najwyżej 10 plików PDF, PNG, JPG, JPEG, WEBP albo GIF, każdy do 8 MB. Spinacz widzi rola „księgowość” i „admin”.
- Dodanie faktury do przelewu: na stronie transakcji wydatku wgrywasz plik w sekcji faktury, a dopasowanie następuje przy wyniku powyżej 0,9. Szansę tę dostaje też faktura już wcześniej odczytana z pliku.
- Podgląd dokumentu: na stronie faktury kliknij „Pokaż fakturę”, a szczegóły wracają przyciskiem „Pokaż szczegóły”.
- Pobranie pojedynczej faktury: na stronie faktury kliknij „Pobierz”, a przy rodzinie korekt przycisk „Pobierz ZIP” pobiera wszystkie dokumenty.
- Dane do przelewu: przy fakturze z kwotą do zapłaty kliknij na jej stronie „Dane do przelewu” i kopiuj pola osobno. Pole kwoty ma wartość bezwzględną.
- Dopasowanie przelewu: na stronie faktury wybierz propozycję albo, przy podłączonym koncie bankowym, kliknij „Zapytaj Firmowida”.
- Odpięcie jednego przelewu: przy karcie podpiętego przelewu kliknij „Cofnij dopasowanie”.
- Odpięcie wszystkich przelewów: przy nagłówku panelu z więcej niż jednym przelewem kliknij „Cofnij dopasowanie”.
- Pominięcie faktury: poproś asystenta albo na stronie faktury kliknij „Pomiń” jako rola „księgowość” albo „admin”. Cofnięcie jest tym samym przyciskiem przy panelu pominiętym.
- Notatka wewnętrzna: w panelu „Opis wewnętrzny” zapisz tekst, a pusty zapis przywraca opis wygenerowany przez Firmowid przyciskiem „Przywróć opis Firmowida”.
- Kategoria: w podsumowaniu strony faktury wybierz kategorię jako rola „księgowość” albo „admin”.
- Projekt: wybierz go w podsumowaniu strony jako „księgowość” albo „admin”. Kilka projektów dzieli kwotę równo; procenty ustalisz z asystentem.
- Usunięcie faktury z pliku: poproś asystenta albo w menu „Więcej akcji” wybierz „Usuń” jako rola „admin”. Dokument znika wraz z fakturą bez możliwości cofnięcia. Faktury z KSeF pozycji „Usuń” nie mają.
- Paczka miesięczna: na stronie /fakturowanie kliknij ikonę pobierania i zaznacz rodzaje dokumentów oraz komentarze wewnętrzne.
- Paczka obejmuje dokumenty miesiąca według daty wystawienia albo sprzedaży i kosztowe tylko z załączonym plikiem źródłowym.
- Rola „fakturowanie” widzi faktury kosztowe, ale ich nie zmienia.
- Rola „wystawianie faktur” nie widzi faktur kosztowych ani nie wgrywa ich plików.
