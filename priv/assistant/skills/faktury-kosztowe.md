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
- Filtr „Kosztowe” pokazuje faktury kosztowe, a „Wszystkie” pokazuje obie strony razem.
- Filtr „Niedopasowane” pokazuje oczekujące faktury kosztowe razem z oczekującymi fakturami sprzedażowymi.
- Plik kosztowy wczytuje na komputerze pozycja „Dodaj fakturę spoza KSeF” w menu z trzema kropkami nad listą, a na telefonie przycisk „Faktura spoza KSeF” pod „+”. Widzi je tylko rola z prawem tworzenia faktur kosztowych.
- Wczytanie przyjmuje naraz najwyżej 50 plików PDF, PNG, JPG, JPEG, WEBP albo GIF.
- Kliknięcie faktury kosztowej otwiera jej stronę /kosztowe/... po identyfikatorze z wiersza listy.
- Strona faktury pokazuje kwotę efektywną, termin płatności albo termin zwrotu, kategorię, projekt i status.
- Panel szczegółów pokazuje sprzedawcę wraz z NIP, gdy NIP jest znany, numer faktury i datę wystawienia.
- Panel szczegółów pokazuje netto tylko dla kwoty w PLN z obecną wartością VAT-u. Faktura stwierdzająca zwrot netto nie pokazuje. VAT, formę płatności i pozycje pokazuje tylko, gdy są znane, a przycisk „Pokaż fakturę” przełącza na podgląd dokumentu.
- Rola „wystawianie faktur” nie widzi listy faktur kosztowych ani przycisku wczytania pliku.

## Statusy i co znaczą

- Odznaka na stronie faktury ma kolejność: najpierw pominięcie, potem „Oczekiwany zwrot”, przy podpiętych przelewach „Zwrócono”, „Czeka na płatność” albo „Zapłacono”, potem „Korekta”, potem „Po terminie”, a na końcu „Czeka na płatność”. Bez podłączonego banku pominięta faktura pokazuje odznakę „Opłacona poza bankiem”.
- **„Pominięta”** pokazuje fakturę z wyłączonym wyszukiwaniem płatności, rozliczoną poza Firmowidem. Automat jej nie dopasuje do przelewu, a bez podłączonego banku przycisk pominięcia nazywa się „Oznacz jako opłaconą”.
- Pominięcie cofasz tym samym przyciskiem na stronie faktury, a cofać je może rola „księgowość” albo „admin”.
- Korekta powiązana z fakturą pierwotną nie ma własnego pominięcia i nie przełączysz jej osobno.
- **„Zapłacono”** pokazuje pozostałą fakturę z podpiętym przelewem, także przelew na część kwoty. **„Zwrócono”** pokazuje fakturę z dodatnią kwotą po korektach, której dopasowane wpływy rozliczają cały zwrot.
- **„Oczekiwany zwrot”** pokazuje fakturę, której własna kwota jest dodatnia, a dokument stwierdza zwrot, albo dopasowaną, gdy sprzedawca jeszcze oddaje pieniądze. **„Korekta”** pokazuje pozostałą fakturę z dodatnią kwotą efektywną.
- Zwrot od sprzedawcy Firmowid proponuje do faktury pierwotnej, także zapłaconej, a bez niej do korekty (plik szukanie-platnosci).
- **„Po terminie”** pokazuje otwartą fakturę, której termin płatności minął przed dzisiejszą datą w Polsce.
- **„Czeka na płatność”** pokazuje otwartą fakturę przed terminem płatności albo bez daty terminu, a także obniżoną korektą fakturę z samym zwrotem sprzedawcy przy niedodatniej kwocie po korektach.
- Etykieta kwoty „Do zapłaty” pokazuje fakturę bez podpiętej zapłaty, która nie jest korektą zwrotu.
- Etykieta kwoty „Razem do zwrotu” oznacza, ile sprzedawca ma jeszcze oddać.

## Co dzieje się samo

- Faktura kosztowa z KSeF powstaje przy pobraniu; zasady są w pliku ksef.
- Faktura z pliku powstaje po zakończeniu odczytu dokumentu w tle i wtedy pojawia się na liście.
- Automatyczne dopasowanie działa przy utworzeniu faktury, po synchronizacji banku i co godzinę o 15. minucie czasu polskiego.
- Kandydatem zapłaty jest wydatek bankowy zaksięgowany od 30 dni przed wystawieniem do 60 dni po terminie płatności. Przelew, którego tytuł wymienia tę fakturę, jest kandydatem także później, do 180 dni po terminie płatności, ale automat go nie łączy — tylko go proponuje.
- Kwotę kandydata porównuje się z kwotą faktury w tej samej walucie bez przeliczania, a w różnych walutach po przeliczeniu obu kwot na PLN; kandydat musi mieścić się w przedziale 90%–110%.
- Kandydat nie powstaje bez daty wystawienia albo daty terminu płatności.
- Automat podpina parę przy wyniku modelu co najmniej 0,9989 bez równie pewnego rywala, a wyjątkowo także parę o niższym wyniku, gdy jest jedyną możliwością dla obu stron (przelewy od 29 grudnia 2026). Automat nie ponawia pary, którą człowiek odpiął albo odrzucił, a skrzynka już jej nie proponuje. Przelewu na konto innego sprzedawcy ani pary, której tytuł nazywa inną fakturę, automat nie podpina, tylko je proponuje.
- Plik wgrany na stronie transakcji podpina się przy wyniku powyżej 0,9.
- Rekomendacja skrzynki wymaga wyniku co najmniej 0,92 i jest najlepszym wolnym kandydatem faktury.
- Odczyt pliku szuka sprzedawcy, numeru, dat wystawienia i sprzedaży, terminu, kwoty brutto, waluty, pozycji, konta do zapłaty, mechanizmu podzielonej płatności i wzmianki, że dokument jest już zapłacony. Gdy dokument każe płacić firmie faktoringowej, zapisuje jej konto.
- Brak daty sprzedaży albo terminu cofa się do daty wystawienia, a brak daty wystawienia unieważnia odczyt.
- Kwota z pliku to kwota „do zapłaty”, z opłatami poza nią i po potrąceniach, jako koszt ujemny.
- VAT-em z odczytu jest polski VAT z dokumentu w PLN, zero przy jego braku i brak wartości, gdy nie da się go odczytać.
- Numer konta (polski albo IBAN) i polski NIP sprzedawcy aplikacja sprawdza sumą kontrolną; błędną wartość odczytuje ponownie przed użyciem.
- Dokument bez danych faktury, paragonu ani rachunku kończy się błędem „Nieprawidłowy dokument”.
- Plik, którego nie udało się odczytać, czeka 14 dni w skrzynce z nazwą i powodem; można go odczytać ponownie albo zastąpić lepszym.
- Ten sam plik rozpoznaje suma kontrolna SHA-256 w organizacji; istniejącą fakturę zgłasza komunikat „Ta faktura jest już w systemie”.
- Plik nieudany wraca do kolejki komunikatem „Plik został dodany ponownie do kolejki przetwarzania”, a plik z numerem KSeF faktury już pobranej zgłasza „Ta faktura z KSeF jest już w systemie” i nie tworzy drugiej faktury.
- Limit odczytu liczy dokumenty wysłane do odczytu w bieżącym miesiącu w Polsce; nieudany plik nie liczy się do limitu, a ponowne przetworzenie liczy się na nowo. Faktury z KSeF limitu nie zużywają. Plan „Darmowy” pozwala na 10 odczytów miesięcznie, „Mini” na 25, „Przedsiębiorca” na 50, „Firma” bez limitu; odmowa pokazuje komunikat „Miesięczny limit dokumentów do OCR w Twoim planie został wykorzystany”.
- Zestawienia nowych faktur kosztowych z KSeF opisuje plik ksef.
- Faktura z KSeF pobrana ponad 2 miesiące po wystawieniu czeka na rozliczenie historii; wgranej z pliku to nie dotyczy.
- Rozliczenie historii podpina przelew tylko wtedy, gdy para ma wynik modelu co najmniej 0,9989 i nie ma równie pewnego rywala. Fakturę z rywalem zostawia do decyzji człowieka, a fakturę bez pewnego przelewu pomija.

## Czego aplikacja nie robi

- Aplikacja nie przyjmuje faktur kosztowych pocztą elektroniczną do odczytu.
- Aplikacja nie pozwala ręcznie poprawić pól odczytanych z pliku.
- Błędnie odczytaną fakturę usuwa „admin”; jej plik wgrywa ponownie „księgowość” albo „admin”.
- Aplikacja nie wykonuje przelewu za fakturę, a jedynie pokazuje dane do przelewu.
- Aplikacja nie usuwa faktury pobranej z KSeF.
- Aplikacja nie wystawia faktury kosztowej ręcznie poza wgraniem pliku i pobraniem z KSeF.
- Aplikacja nie łączy przelewu z wynagrodzeniem do faktury kosztowej.
- Aplikacja nie pokazuje netto faktury w walucie obcej, przy nieodczytanym VAT-cie ani przy kwocie stwierdzającej zwrot.

## Jak odpowiadać

- Jedna faktura kosztowa (pozycje, VAT, konto, korekty): znajdź ją przez `list_cost_invoices`, otwórz narzędziem bezpośrednim `get_cost_invoice`.
- Pełne rekordy wielu faktur: w `run_script` użyj `list_cost_invoice_records`, nie bezpośredniego `list_cost_invoices`.
- Pytanie o pozycje i VAT wielu faktur: czytaj `items_list` oraz `vat_amount` z `list_cost_invoice_records`.
- Pytanie o netto: netto licz tylko dla PLN i wyłącznie przy obecnym `vat_amount`.
- Pytanie o dane do przelewu: używaj `effective_account_number`, `effective_account_swift`, `effective_seller`, `effective_seller_nip` oraz `effective_seller_address`.
- Dane do przelewu z dokumentu (`invoice_source` równe `document`): ostrzeż, by sprawdzić je z fakturą.
- Prośba o tytuł przelewu: w `prepare_transfers` podaj `effective_seller_nip` jako `seller_nip`, `invoice_identifier` jako `invoice_number` oraz `ksef_number`. Przekaż tytuł, `notes` i `payer_note`.
- Źródło faktury: `invoice_source` i `is_ksef_imported` z `list_cost_invoice_records`.
- Pytanie o sumę kosztów: sumuj `effective_amount` przy argumencie `merge_corrections`, a nie `amount`.
- Korekta w innej walucie: `effective_amount` spada do `amount`, gdy najnowsza korekta ma inną walutę.
- Status rozliczenia: `reconciliation_status` stawia dopasowanie przed pominięciem, kolejność odznaki — `skip_invoicing` przed podpiętymi transakcjami.
- Przeterminowanie z filtra: węższy warunek `overdue_on` wymaga kwoty ujemnej, przelewu bankowego, braku transakcji także na korektach, braku pominięcia i oczekiwania na historię.
- Pytanie o kandydatów przelewu: propozycje dla człowieka biorą szersze okno wyszukiwania niż automatyczne dopasowanie, także przelew, którego tytuł wymienia fakturę. Kwotę porównuje się w walucie faktury, a przy różnych walutach po przeliczeniu na PLN.
- Przelew: `suggest_cost_invoice_transactions` z id faktury pierwotnej zwraca połączone przelewy i kandydatów z okna; resztę opisuje plik szukanie-platnosci.
- Pytanie o odpięcie przelewu: narzędzie bezpośrednie `disconnect_cost_invoice_transactions` odpina przelewy z `transaction_ids`; asystent nie ma narzędzia do usunięcia wszystkich połączeń naraz.
- Pytanie, co zapłacić dostawcom: użyj `list_payables`, tytuły przelewów są w wyniku. Po terminie mów „niepotwierdzone”, nie „zaległe”.
- Pytanie o plik nadal przetwarzany: w skrypcie użyj `list_processing_files` z `processing_target` równym `cost_invoice`.
- Pytanie o nieodczytany plik: w skrypcie użyj `list_unread_cost_invoice_files`. Ponowne odczytanie wykonaj narzędziem bezpośrednim `read_cost_invoice_file_again`, a lepszy plik dodaj z `replaces_file_id`.
- Stan pliku: w skrypcie `list_files` z `processing_target` równym `cost_invoice`; `processing_state` mówi, czy plik oczekuje, trwa, zakończył albo się nie powiódł. Plik łączysz z fakturą przez jej `blob_id`.
- Członek widzi w `list_files` głównie własne pliki umów; brak kosztowego na liście nie dowodzi jego nieistnienia.
- Pytanie o zużycie limitu OCR: w skrypcie użyj `get_plan_usage` i pól `ocr_documents` oraz `limits`. Operacja wymaga roli „admin”.
- Pytanie o to, czy faktura była w zestawieniu: łącz `is_in_ksef_digest` oraz `ksef_invoice_digest_item` z `list_ksef_invoice_digests`.
- Usunięcie faktury: narzędzie bezpośrednie `delete_cost_invoice` raz dla każdej, po zatwierdzeniu, tylko rola „admin”, tylko fakturę z `is_deletable` (z pliku). Plik i połączenia znikają bezpowrotnie; przy fakturze z KSeF zaproponuj pominięcie.
- Pominięcie faktury: narzędzia bezpośrednie `skip_cost_invoice` i `restore_cost_invoice` osobno dla każdej; kilka wywołań w jednej turze trafia na jedną kartę. Fakturę z podpiętym przelewem najpierw odepnij, poczekaj na zatwierdzenie i dopiero potem zaproponuj pominięcie, bo na wspólnej karcie dostanie odmowę. Zamiast korekty wybierz fakturę pierwotną.
- Załączony plik: dodaj go narzędziem `add_cost_invoice_from_attachment` z `attachment_id` z wiadomości, osobno dla każdego pliku. Dodanie czeka na zatwierdzenie użytkownika.
- Plik do wskazanego przelewu: znajdź przelew i przekaż jego identyfikator w `transaction_id`. Faktura połączy się z nim przy wyniku powyżej 0,9. Gdy przelewu nie ma, powiedz to i zapytaj, czy dodać fakturę bez niego.
- Po zatwierdzeniu wywołaj raz `wait_for_cost_invoice_files` z `file_id` plików `reading` (`already_added` ma puste `file_id` i nie wymaga czekania). `added` podaje fakturę i połączone przelewy, `failed` powód w `error`.
- Wynik `reading` po zakończeniu czekania nie jest błędem: faktura pojawi się w „Fakturowaniu” po odczytaniu pliku.
- Wynik `already_added` oznacza, że plik jest już fakturą. Połączone z nią przelewy podaje `transaction_ids`.
- Faktura bez wskazanego przelewu w `transaction_ids`: powiedz to i zaproponuj `connect_cost_invoice_transactions`, które ma osobne zatwierdzenie.
- Treści załączonego pliku nie widzisz przed odczytem, więc nie zgaduj z nazwy pliku kwoty ani sprzedawcy.
- Załączony plik wygasa po 7 dniach. O starszy poproś ponownie.
- Pytanie o podpięcie kontrahenta kosztowego: asystent nie ma do tego narzędzia, a aplikacja podpina kontrahenta tylko do faktury z pustym `counterparty_id`.
- Kategoria albo projekt: w skrypcie znajdź w `list_analysis_entries` wpis `entity_type` równym `cost_invoice` i `id` faktury; zapis narzędziami bezpośrednimi `set_analysis_entry_category` albo `set_analysis_entry_project_tags`.
- Pytanie o notatkę wewnętrzną: narzędzie bezpośrednie `update_cost_invoice_internal_note` zastępuje wyłącznie `internal_note` i wymaga zatwierdzenia użytkownika.
- Prośba o pokazanie, otwarcie albo pobranie faktury lub jej PDF: znajdź fakturę i wywołaj `show_invoice` z `kind` równym `cost` i jej `id`.
- Karta faktury z dokumentem ma „Podgląd” i „Pobierz” dla jednego dokumentu, a faktura wgrana jako zdjęcie pokazuje i pobiera to zdjęcie.
- Żadne narzędzie asystenta nie zwraca adresu pliku ani jego treści.

## Jak to zrobić

- Dodanie faktury spoza KSeF: na stronie /fakturowanie kliknij na komputerze trzy kropki nad listą i „Dodaj fakturę spoza KSeF” (na telefonie „+” i „Faktura spoza KSeF”), potem wybierz plik, a rolę z prawem tworzenia faktur kosztowych ma „księgowość” albo „admin”.
- Dodanie faktury w rozmowie z asystentem: kliknij spinacz przy polu wiadomości albo upuść na nie plik, wyślij wiadomość i zatwierdź kartę.
- Do jednej wiadomości załączysz najwyżej 10 plików PDF, PNG, JPG, JPEG, WEBP albo GIF, każdy do 8 MB. Spinacz widzi rola „księgowość” i „admin”.
- Dodanie faktury do przelewu: na stronie transakcji wydatku wgrywasz plik w sekcji faktury, a dopasowanie następuje przy wyniku powyżej 0,9. Szansę tę dostaje też faktura już wcześniej odczytana z pliku.
- Podgląd dokumentu: na stronie faktury kliknij „Pokaż fakturę”, a szczegóły wracają przyciskiem „Pokaż szczegóły”.
- Pobranie pojedynczej faktury: na stronie faktury kliknij „Pobierz”, a przy rodzinie korekt przycisk „Pobierz ZIP” pobiera wszystkie dokumenty.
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
- Rola „wystawianie faktur” nie widzi faktur kosztowych ani nie wgrywa ich plików.
