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
  - lib/firmowid_web/invoicing/components/invoice_download_modal.ex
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

- Lista faktur kosztowych jest na stronie „Fakturowanie” (/fakturowanie?filtr=faktury&podfiltr=zakupowe). W globalnym wyszukiwaniu zakładka wyników faktur kosztowych nazywa się „Koszty”.
- Filtr „Kosztowe” pokazuje faktury kosztowe, a „Wszystkie” pokazuje obie strony razem.
- Filtr „Niedopasowane” pokazuje oczekujące faktury kosztowe razem z oczekującymi fakturami sprzedażowymi.
- Wczytanie faktury spoza KSeF przyjmuje naraz najwyżej 50 plików PDF, PNG, JPG, JPEG, WEBP albo GIF.
- Kliknięcie faktury kosztowej otwiera jej stronę /kosztowe/... po identyfikatorze z wiersza listy.
- Strona faktury pokazuje kwotę rozliczenia — z etykietą „Do zapłaty”, „Zapłacono”, „Zwrócono” albo „Razem do zwrotu” — termin płatności albo termin zwrotu, kategorię, projekt i status.
- Panel szczegółów pokazuje sprzedawcę wraz z NIP, gdy NIP jest znany, numer faktury i datę wystawienia.
- Panel szczegółów pokazuje netto tylko dla kwoty w PLN z obecną wartością VAT-u. Faktura stwierdzająca zwrot netto nie pokazuje. VAT, formę płatności i pozycje pokazuje tylko, gdy są znane.
- Rola „wystawianie faktur” nie widzi listy faktur kosztowych ani przycisku wczytania pliku.

## Statusy i co znaczą

- Odznaka na stronie faktury ma kolejność: najpierw pominięcie, potem „Częściowo”, „Oczekiwany zwrot”, przy podpiętych przelewach „Zwrócono”, „Czeka na płatność” albo „Zapłacono”, potem „Korekta”, potem „Po terminie”, a na końcu „Czeka na płatność”. Gdy bank nie jest podłączony, pominięta faktura ze zwrotem do rozliczenia pokazuje odznakę „Zwrot rozliczony”, a zwykła faktura — „Opłacona poza bankiem”.
- **„Pominięta”** pokazuje fakturę z wyłączonym wyszukiwaniem płatności, rozliczoną poza Firmowidem. Automat jej nie dopasuje do przelewu, a bez podłączonego banku zwykłą fakturę oznacza przycisk „Oznacz jako opłaconą”, zwrot potwierdza „Potwierdź zwrot”, a cofnięcie rozliczenia zwrotu to „Cofnij rozliczenie zwrotu”.
- Pominięcie cofa tym samym przyciskiem na stronie faktury rola „księgowość” albo „admin”.
- Korekta powiązana z fakturą pierwotną nie ma własnego pominięcia.
- **„Częściowo”** pokazuje fakturę, której część pokryły przelewy albo, według dokumentu, zapłata przed wystawieniem. Czeka ona na resztę: na liście ma etykietę „Zostało …”. Przelew w innej walucie rozlicza fakturę w całości.
- **„Zapłacono”** pokazuje pozostałą fakturę z podpiętym przelewem albo, według dokumentu, zapłaconą w całości przed wystawieniem. **„Zwrócono”** pokazuje fakturę z dodatnią kwotą po korektach, której dopasowane wpływy rozliczają cały zwrot.
- **„Oczekiwany zwrot”** pokazuje fakturę, której własna kwota jest dodatnia, a dokument stwierdza zwrot, albo dopasowaną, gdy sprzedawca jeszcze oddaje pieniądze. **„Korekta”** pokazuje pozostałą fakturę z dodatnią kwotą efektywną.
- Zwrot od sprzedawcy Firmowid proponuje do faktury pierwotnej, także zapłaconej, a bez niej do korekty (plik szukanie-platnosci).
- **„Po terminie”** pokazuje otwartą fakturę, której termin płatności minął przed dzisiejszą datą w Polsce.
- **„Czeka na płatność”** pokazuje otwartą fakturę przed terminem płatności albo bez daty terminu, a także obniżoną korektą fakturę z samym zwrotem sprzedawcy przy niedodatniej kwocie po korektach.
- Etykieta „Do zapłaty” pokazuje, ile zostało do zapłaty. Bez podłączonego banku pominięta faktura ma etykietę „Zapłacono”, a pominięty zwrot „Zwrócono”. „Razem do zwrotu” oznacza, ile sprzedawca ma jeszcze oddać.

## Co dzieje się samo

- Faktura kosztowa z KSeF powstaje przy pobraniu; zasady są w pliku ksef.
- Faktura z pliku powstaje po zakończeniu odczytu dokumentu w tle i wtedy pojawia się na liście.
- Automatyczne dopasowanie działa przy utworzeniu faktury, po synchronizacji banku i co godzinę o 15. minucie czasu polskiego.
- Kandydatem zapłaty jest wydatek bankowy zaksięgowany od 30 dni przed wystawieniem do 60 dni po terminie płatności. Przelew, którego tytuł wymienia tę fakturę, jest kandydatem także później, do 180 dni po terminie płatności, ale automat go nie łączy — tylko go proponuje.
- Kwotę kandydata porównuje się z kwotą faktury w tej samej walucie bez przeliczania, a w różnych walutach po przeliczeniu obu kwot na PLN; kandydat musi mieścić się w przedziale 90%–110%.
- Automat podpina parę przy wyniku modelu co najmniej 0,9989 bez równie pewnego rywala, a wyjątkowo także parę o niższym wyniku, gdy jest jedyną możliwością dla obu stron (przelewy od 29 grudnia 2026). Automat nie ponawia pary, którą człowiek odpiął albo odrzucił, a skrzynka już jej nie proponuje. Przelewu na konto innego sprzedawcy ani pary, której tytuł nazywa inną fakturę, automat nie podpina, tylko je proponuje.
- Odczyt szuka danych faktury potrzebnych do zapłaty, także konta firmy faktoringowej, gdy dokument ją wskazuje.
- Brak daty sprzedaży albo terminu cofa się do daty wystawienia, a brak daty wystawienia unieważnia odczyt.
- Kwota z pliku to kwota „do zapłaty”, z opłatami poza nią i po potrąceniach, jako koszt ujemny.
- VAT-em z odczytu jest polski VAT z dokumentu w PLN, zero przy jego braku i brak wartości, gdy nie da się go odczytać.
- Dokument bez danych faktury, paragonu ani rachunku kończy się błędem „Nieprawidłowy dokument”.
- Plik, którego nie udało się odczytać, czeka 14 dni w skrzynce z nazwą i powodem; można go odczytać ponownie albo zastąpić lepszym.
- Ten sam plik w organizacji zgłasza „Ta faktura jest już w systemie”.
- Plik z numerem KSeF faktury już pobranej zgłasza „Ta faktura z KSeF jest już w systemie” i nie tworzy drugiej faktury.
- Limit odczytu liczy dokumenty wysłane do odczytu w bieżącym miesiącu w Polsce; nieudany plik nie liczy się do limitu, a ponowne przetworzenie liczy się na nowo. Faktury z KSeF limitu nie zużywają. Plan „Darmowy” pozwala na 10 odczytów miesięcznie, „Mini” na 25, „Przedsiębiorca” na 50, „Firma” bez limitu; odmowa pokazuje komunikat „Miesięczny limit dokumentów do OCR w Twoim planie został wykorzystany”.
- Faktura z KSeF pobrana ponad 2 miesiące po wystawieniu czeka na rozliczenie historii; wgranej z pliku to nie dotyczy.
- Rozliczenie historii podpina tylko pewną parę bez równie pewnego rywala; z rywalem zostawia fakturę do decyzji człowieka.

## Czego aplikacja nie robi

- Aplikacja nie przyjmuje faktur kosztowych pocztą elektroniczną do odczytu.
- Aplikacja nie pozwala ręcznie poprawić pól odczytanych z pliku.
- Błędnie odczytaną fakturę usuwa „admin”; jej plik wgrywa ponownie „księgowość” albo „admin”.
- Aplikacja nie wysyła przelewu sama: przygotowuje plik paczki przelewów do wgrania w banku albo pokazuje dane do przelewu.
- Aplikacja nie usuwa faktury pobranej z KSeF.
- Aplikacja nie wystawia faktury kosztowej ręcznie poza wgraniem pliku i pobraniem z KSeF.
- Aplikacja nie pokazuje netto faktury w walucie obcej, przy nieodczytanym VAT-cie ani przy kwocie stwierdzającej zwrot.

## Jak odpowiadać

- Jedną fakturę otwórz przez `get_cost_invoice`; wiele pełnych rekordów czytaj w `run_script` przez `list_cost_invoice_records`.
- Pytanie o pozycje i VAT wielu faktur: czytaj `items_list` oraz `vat_amount` z `list_cost_invoice_records`.
- Pytanie o netto: netto licz tylko dla PLN i wyłącznie przy obecnym `vat_amount`.
- Pytanie o dane do przelewu: używaj `effective_account_number`, `effective_account_swift`, `effective_seller`, `effective_seller_nip` oraz `effective_seller_address`.
- Dane do przelewu z dokumentu (`invoice_source` równe `document`): ostrzeż, by sprawdzić je z fakturą.
- Prośba o tytuł przelewu: w `prepare_transfers` podaj `effective_seller_nip` jako `seller_nip`, `invoice_identifier` jako `invoice_number` oraz `ksef_number`. Przekaż tytuł, `notes` i `payer_note`.
- Źródło faktury: `invoice_source` i `is_ksef_imported` z `list_cost_invoice_records`.
- Pytanie o sumę kosztów: sumuj `effective_amount` przy argumencie `merge_corrections`, a nie `amount`.
- Korekta w innej walucie: `effective_amount` spada do `amount`, gdy najnowsza korekta ma inną walutę.
- Status rozliczenia: `reconciliation_status` to `matched` z przelewem i zerowym `outstanding_amount` (reszta po przelewach i przedpłacie); inaczej `skipped` albo `pending`. Stawia dopasowanie przed pominięciem, kolejność odznaki — `skip_invoicing` przed podpiętymi transakcjami.
- Przeterminowanie z filtra: węższy warunek `overdue_on` wymaga przelewu bankowego, reszty do zapłaty, braku transakcji na korektach, braku pominięcia i oczekiwania na historię.
- Pytanie o kandydatów przelewu: propozycje dla człowieka biorą szersze okno wyszukiwania niż automatyczne dopasowanie, także przelew, którego tytuł wymienia fakturę. Kwotę porównuje się w walucie faktury, a przy różnych walutach po przeliczeniu na PLN.
- Przelew: `suggest_cost_invoice_transactions` z id faktury pierwotnej zwraca połączone przelewy i kandydatów z okna; resztę opisuje plik szukanie-platnosci.
- Pytanie o odpięcie przelewu: narzędzie bezpośrednie `disconnect_cost_invoice_transactions` odpina przelewy z `transaction_ids`; asystent nie ma narzędzia do usunięcia wszystkich połączeń naraz.
- Pytanie, co zapłacić dostawcom: użyj `list_payables`, tytuły przelewów są w wyniku. Zwraca też `transfers_url` — adres strony „Paczka przelewów”, na której z wybranych faktur kosztowych powstaje jeden plik przelewów w złotych do banków krajowych (tylko przelewy zwykłe, bez podatków i składek). Po terminie mów „niepotwierdzone”, nie „zaległe”.
- Pytanie o plik nadal przetwarzany: w skrypcie użyj `list_processing_files` z `processing_target` równym `cost_invoice`.
- Pytanie o nieodczytany plik: w skrypcie użyj `list_unread_cost_invoice_files`. Ponowne odczytanie wykonaj narzędziem bezpośrednim `read_cost_invoice_file_again`, a lepszy plik dodaj z `replaces_file_id`.
- Stan pliku: w skrypcie `list_files` z `processing_target` równym `cost_invoice`; plik łączysz z fakturą przez `blob_id`.
- Pytanie o zużycie limitu OCR: w skrypcie użyj `get_plan_usage` i pól `ocr_documents` oraz `limits`. Operacja wymaga roli „admin”.
- Pytanie o to, czy faktura była w zestawieniu: łącz `is_in_ksef_digest` oraz `ksef_invoice_digest_item` z `list_ksef_invoice_digests`.
- Usunięcie faktury: narzędzie bezpośrednie `delete_cost_invoice` raz dla każdej, po zatwierdzeniu, tylko rola „admin”, tylko fakturę z `is_deletable` (z pliku). Plik i połączenia znikają bezpowrotnie; przy fakturze z KSeF zaproponuj pominięcie.
- Pominięcie faktury: narzędzia bezpośrednie `skip_cost_invoice` i `restore_cost_invoice` osobno dla każdej; kilka wywołań w jednej turze trafia na jedną kartę. Fakturę opłaconą przelewem w całości najpierw odepnij, poczekaj na zatwierdzenie i dopiero potem zaproponuj pominięcie, bo na wspólnej karcie dostanie odmowę. Zamiast korekty wybierz fakturę pierwotną.
- Załączony plik: dodaj go narzędziem `add_cost_invoice_from_attachment` z `attachment_id` z wiadomości, osobno dla każdego pliku. Dodanie czeka na zatwierdzenie użytkownika.
- Plik do wskazanego przelewu: znajdź przelew i przekaż jego identyfikator w `transaction_id`. Faktura połączy się z nim przy wyniku powyżej 0,9. Gdy przelewu nie ma, powiedz to i zapytaj, czy dodać fakturę bez niego.
- Po zatwierdzeniu wywołaj raz `wait_for_cost_invoice_files` z `file_id` plików `reading` (`already_added` ma puste `file_id` i nie wymaga czekania). `added` podaje fakturę i połączone przelewy, `failed` powód w `error`.
- Wynik `reading` po zakończeniu czekania nie jest błędem: faktura pojawi się w „Fakturowaniu” po odczytaniu pliku.
- Wynik `already_added` oznacza, że plik jest już fakturą. Połączone z nią przelewy podaje `transaction_ids`.
- Faktura bez wskazanego przelewu w `transaction_ids`: powiedz to i zaproponuj `connect_cost_invoice_transactions`, które ma osobne zatwierdzenie.
- Treści załączonego pliku nie widzisz przed odczytem, więc nie zgaduj z nazwy pliku kwoty ani sprzedawcy.
- Załączony plik wygasa po 7 dniach. O starszy poproś ponownie.
- Kontrahenta kosztowego asystent nie podpina.
- Kategoria albo projekt: w skrypcie znajdź w `list_analysis_entries` wpis `entity_type` równym `cost_invoice` i `id` faktury; zapis narzędziami bezpośrednimi `set_analysis_entry_category` albo `set_analysis_entry_project_tags`.
- Pytanie o notatkę wewnętrzną: narzędzie bezpośrednie `update_cost_invoice_internal_note` zastępuje wyłącznie `internal_note` i wymaga zatwierdzenia użytkownika.
- Prośba o pokazanie, otwarcie albo pobranie faktury lub jej PDF: znajdź fakturę i wywołaj `show_invoice` z `kind` równym `cost` i jej `id`.

## Jak to zrobić

- Przy ostrzeżeniu o innym numerze konta przed zapłatą należy zadzwonić do sprzedawcy i zapytać o zmianę numeru konta. Nie należy dzwonić na numer z tej faktury ani z maila, w którym przyszła.
- Dodanie faktury spoza KSeF: na stronie /fakturowanie kliknij na komputerze trzy kropki nad listą i „Dodaj fakturę spoza KSeF” (na telefonie „+” i „Faktura spoza KSeF”), potem wybierz plik, a rolę z prawem tworzenia faktur kosztowych ma „księgowość” albo „admin”.
- Dodanie faktury w rozmowie z asystentem: kliknij spinacz przy polu wiadomości albo upuść na nie plik, wyślij wiadomość i zatwierdź kartę.
- Do jednej wiadomości załączysz najwyżej 10 plików PDF, PNG, JPG, JPEG, WEBP albo GIF, każdy do 8 MB. Spinacz widzi rola „księgowość” i „admin”.
- Dodanie faktury do przelewu: na stronie transakcji wydatku wgrywasz plik w sekcji faktury, a dopasowanie następuje przy wyniku powyżej 0,9.
- Podgląd dokumentu: na stronie faktury kliknij „Pokaż fakturę”, a szczegóły wracają przyciskiem „Pokaż szczegóły”.
- Pobranie pojedynczej faktury: na stronie faktury kliknij „Pobierz”, a przy rodzinie korekt przycisk „Pobierz ZIP” pobiera wszystkie dokumenty.
- XML z KSeF: w oknie pobierania faktury z numerem KSeF wybierz „XML z KSeF”, żeby dostać oryginalny dokument dla biura księgowego. Przy korektach okno pyta, który dokument pobrać.
- Dane do przelewu: przy fakturze z kwotą do zapłaty kliknij na jej stronie „Dane do przelewu” i kopiuj pola osobno. Pole kwoty ma wartość bezwzględną.
- Dopasowanie przelewu: na stronie faktury wybierz propozycję albo, przy podłączonym koncie bankowym, kliknij „Zapytaj Firmowida”.
- Odpięcie przelewu: przy karcie podpiętego przelewu kliknij „Cofnij dopasowanie”, przy kilku osobno na każdej.
- Pominięcie faktury: poproś asystenta albo na stronie faktury kliknij „Pomiń” jako rola „księgowość” albo „admin”. Cofnięcie jest tym samym przyciskiem przy panelu pominiętym.
- Notatka wewnętrzna: w panelu „Opis wewnętrzny” zapisz tekst, a pusty zapis przywraca opis wygenerowany przez Firmowid przyciskiem „Przywróć opis Firmowida”.
- Kategoria: w podsumowaniu strony faktury wybierz kategorię jako rola „księgowość” albo „admin”.
- Projekt: wybierz go w podsumowaniu strony jako „księgowość” albo „admin”. Kilka projektów dzieli kwotę równo; procenty ustalisz z asystentem.
- Usunięcie faktury z pliku: poproś asystenta albo w menu „Więcej akcji” wybierz „Usuń” jako rola „admin”. Dokument znika wraz z fakturą bez możliwości cofnięcia. Faktury z KSeF pozycji „Usuń” nie mają.
- Paczka miesięczna: na komputerze na stronie /fakturowanie kliknij trzy kropki nad listą i „Pobierz faktury za…” z nazwą miesiąca, potem zaznacz rodzaje dokumentów oraz komentarze wewnętrzne.
- Paczka obejmuje dokumenty miesiąca według daty wystawienia albo sprzedaży i kosztowe tylko z załączonym plikiem źródłowym.
- Rola „fakturowanie” widzi faktury kosztowe, ale ich nie zmienia.
