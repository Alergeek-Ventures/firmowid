---
name: kontrahenci-i-projekty
description: "Kontrahenci i klienci projektów, faktury kontrahenta, statusy VAT i sprawdzenia w rejestrach, osoby trzecie na fakturach, projekty czasu pracy, członkowie i koszt projektu."
sources:
  - lib/firmowid/invoicing/counterparty.ex
  - lib/firmowid/invoicing/counterparty/vat_id_check.ex
  - lib/firmowid/invoicing/nip_registration.ex
  - lib/firmowid/invoicing/eu_vat_review.ex
  - lib/firmowid/invoicing/calculations/cooperation_value.ex
  - lib/firmowid/invoicing/changes/merge_duplicate.ex
  - lib/firmowid/invoicing/counterparty/removal.ex
  - lib/firmowid_web/management/views/counterparty_merge.ex
  - lib/firmowid/invoicing/counterparty_third_party.ex
  - lib/firmowid/invoicing/services/counterparty_detection.ex
  - lib/firmowid/invoicing/services/nip_api_client.ex
  - lib/firmowid/core/services/register_cache.ex
  - lib/firmowid/timetracker/project.ex
  - lib/firmowid_web/management/views/counterparty.ex
  - lib/firmowid_web/management/views/counterparty_form.ex
  - lib/firmowid_web/invoicing/components/register_lookup.ex
  - lib/firmowid_web/management/views/counterparties.ex
  - lib/firmowid_web/search/utilities/search_index.ex
  - lib/firmowid/invoicing/workers/counterparty_website_worker.ex
  - lib/firmowid_web/management/views/project.ex
  - lib/firmowid/ai_tools.ex
  - config/config.exs
---

## Gdzie to jest

- Lista kontrahentów jest pod adresem `/zarzadzanie/kontrahenci`, a archiwum pod adresem `/zarzadzanie/kontrahenci/archiwum`. Gdy aplikacja wykryje, że ten sam klient może być zapisany dwukrotnie, lista pokazuje te pary z przyciskiem „Porównaj i połącz”.
- Na liście kontrahentów działa wyszukiwanie parametrem `szukaj` po nazwie, identyfikatorze i adresie e-mail: wymaga każdego wpisanego słowa, bez względu na wielkość liter i polskie znaki. Działa też filtr „Firmy i organizacje” i „Osoby prywatne”.
- Dodawanie kontrahenta jest pod adresem `/zarzadzanie/kontrahenci/dodaj`, a karta kontrahenta działa pod adresem `/zarzadzanie/kontrahenci/<id>`.
- Edycja kontrahenta jest pod adresem `/zarzadzanie/kontrahenci/<id>/edycja`, a przycisk „Edytuj” jest też na karcie kontrahenta.
- Karta kontrahenta pokazuje identyfikator, pełną nazwę, adres, kraj i kontakt; KRS i REGON tylko, gdy są podane, a „Adres korespondencyjny” tylko przy zaznaczonej osobnej korespondencji.
- Karta kontrahenta pokazuje „Statystyki” oraz jego faktury sprzedaży i zakupu.
- Rola „wystawianie faktur” nie widzi na karcie kontrahenta sekcji „Statystyki”, faktur zakupu ani statusów płatności faktur.
- Filtry płatności faktur na karcie kontrahenta to „Wszystkie”, „Nieopłacone” i „Opłacone”.
- Lista grup bez kontrahenta jest pod adresem `/zarzadzanie/kontrahenci/do-przejrzenia` i nazywa się „Kontrahenci do przejrzenia”.
- Lista projektów jest pod adresem `/zarzadzanie/projekty`, a archiwum projektów pod adresem `/zarzadzanie/projekty/archiwum`.
- Dodawanie projektu jest pod adresem `/zarzadzanie/projekty/dodaj`, a karta projektu działa pod adresem `/zarzadzanie/projekty/<id>`.
- Edycja projektu jest pod adresem `/zarzadzanie/projekty/<id>/edycja`, a przy aktywnym projekcie przycisk „Edytuj” jest też na jego karcie.
- Karta projektu pokazuje klienta projektu, pracowników oraz godziny i koszt projektu. Pokazuje też podgląd raportu dla klienta i pozwala pobrać go jako PDF.

## Statusy i co znaczą

- Znaczek „zarchiwizowany” na karcie kontrahenta oznacza tylko ustawioną datę archiwizacji.
- **Połączony** oznacza kontrahenta, którego dane przejęła inna karta. Przywrócić go nie można.
- Na karcie zarchiwizowanego kontrahenta aplikacja nie pokazuje wyniku sprawdzenia numeru podatkowego.
- **Czynny podatnik VAT** oznacza polski NIP potwierdzony jako czynny przez białą listę VAT.
- **Zwolniony z VAT** oznacza polski NIP, który biała lista VAT zna jako zwolniony z VAT.
- **Poza rejestrem VAT** oznacza NIP znaleziony w KRS, CEIDG albo REGON, albo znany białej liście VAT jako niezarejestrowany dla VAT.
- **Wykreślona z KRS** oznacza zamknięcie ustalone z rejestru KRS przy numerze KRS kontrahenta.
- **Działalność zakończona** oznacza zamknięcie ustalone z rejestru CEIDG albo REGON.
- **Niepotwierdzony w rejestrach** oznacza brak kontrahenta w żadnym dostępnym rejestrze, a nie dowód jego nieistnienia.
- **Sprawdzamy w rejestrach** oznacza brak zapisanego wyniku dla NIP, na przykład oczekiwanie na pierwsze sprawdzenie albo niedostępność rejestru.
- **Aktywny w VIES** oznacza zagraniczny numer VAT potwierdzony jako aktywny w systemie VIES.
- **Nieaktywny w VIES** oznacza zagraniczny numer VAT, który system VIES podaje jako nieaktywny.
- Przy numerze „Nieaktywny w VIES” karta prosi o poproszenie kontrahenta o aktualny numer przed kolejną fakturą.
- **Sprawdzamy w VIES** oznacza brak zapisanego wyniku VIES dla kontrahenta.
- **Błędny format** oznacza zagraniczny numer niespełniający wzoru kraju kontrahenta.
- **Błędny numer** oznacza zagraniczny numer z błędną cyfrą kontrolną.
- Pojedyncza faktura na karcie kontrahenta ma znaczek „opłacona” przy dopasowanej płatności, „nieopłacona” przy braku dopasowanej płatności i statusie oczekującym albo „pominięta”. Bez podłączonego banku znaczek pominiętej faktury brzmi „opłacona poza bankiem”. Faktura zakupu z dodatnią kwotą po korektach, czyli ze zwrotem od sprzedawcy, ma zamiast „nieopłacona” znaczek „oczekiwany zwrot”, a pominięta bez podłączonego banku „zwrot rozliczony”.
- Archiwalny projekt jest na liście archiwum i nie jest oferowany do nowej pracy.
- Zarchiwizowany projekt pokazuje sumy z całego życia zamiast jednego miesiąca.
- Projekt zawieszony limitem planu wraca sam po podniesieniu planu.
- Tag analizy oznaczony jako funkcja firmy liczy się jako narzut firmy, a nie jako projekt klienta.

## Co dzieje się samo

- Utworzenie kontrahenta z numerem NIP albo numerem VAT UE od razu kolejkuje sprawdzenie tego numeru.
- Zmiana numeru podatkowego, kraju albo numeru KRS kontrahenta kasuje poprzedni wynik sprawdzenia, datę sprawdzenia i odpowiedzi rejestrów.
- Codzienny przebieg o 07:30 czasu polskiego bierze kontrahentów nigdy niesprawdzonych albo niesprawdzonych od ponad siedmiu dni. Gdy rejestr nie odpowiada, aplikacja ponawia próbę o 08:30 i 09:30 tego samego dnia.
- Dla NIP pierwszym źródłem jest biała lista VAT. Gdy biała lista nie potwierdza podatnika VAT, aplikacja sprawdza KRS, a gdy KRS nie potwierdza firmy, kolejno CEIDG i REGON.
- Wyszukiwanie strony kontrahenta firmy startuje po zapisaniu firmy albo po zmianie jej typu, nazwy, nazwy wyświetlanej, numeru podatkowego, kraju lub adresu e-mail, tylko gdy właściciel zaakceptował wiążące firmę warunki.
- Przebieg o 04:00 dokańcza wyszukiwanie bez wyniku, a bez akceptacji warunków zaczyna je w pierwszym przebiegu po akceptacji.
- Zapisanie kontrahenta automatycznie łączy faktury o pasujących identyfikatorach.
- Utworzenie projektu automatycznie tworzy powiązany tag analizy o tej nazwie.
- Zmiana nazwy projektu automatycznie zmienia nazwę powiązanego tagu analizy.
- Usunięcie projektu bez zarejestrowanych sesji usuwa też jego tag analizy, gdy nie używa go inny projekt, razem z przypisaniami faktur i przelewów. Tego nie da się cofnąć.
- Codzienny przebieg o 09:00 czasu polskiego sprawdza limity planu. Nadwyżkę, także projekty, aplikacja wyłącza siedem dni po dniu decyzji.
- Grupy w „Kontrahentach do przejrzenia” powstają z faktur bez kontrahenta.
- Grupa do przejrzenia łączy nabywcę i sprzedawcę o tych samych identyfikatorach albo o tej samej nazwie po usunięciu form prawnych.
- Propozycja kontrahenta w grupie do przejrzenia jest wstępnie wypełniona z faktur i rejestrów publicznych; brakujące uzupełnienie aplikacja generuje dopiero po akceptacji wiążących firmę warunków przez właściciela.
- Człowiek może połączyć kontrahentów zapisanych dwukrotnie tego samego typu, gdy obaj są aktywni i co najwyżej jeden ma własny numer. Dane karty duplikatu przechodzą na kartę, która zostaje.
- Pominięta grupa do przejrzenia zostaje w osobnej sekcji pominiętych.

## Czego aplikacja nie robi

- Interfejs usuwa na stałe kontrahenta, którego nie nazywa żadna faktura, pro forma, prognoza faktury ani projekt i który nie występuje jako osoba trzecia. Pozostałych kontrahentów archiwizuje, przywraca albo łączy z duplikatem.
- Kontrahent nie ma własnych domyślnych wartości terminu płatności ani metody płatności ani konta.
- Projekt nie ma własnego budżetu.
- Projekt nie ma własnej stawki godzinowej.
- Aplikacja nie poprawia sama zapisanej nazwy ani adresu kontrahenta z rejestru.
- Pobranie danych po NIP tylko wstępnie wypełnia formularz przed zapisem.
- Usunięcie osoby trzeciej nie zmienia faktur już wystawionych, bo faktura trzyma własną kopię osoby trzeciej.
- Osoba trzecia oznaczona jako domyślna jest tylko proponowana przy nowej fakturze.
- Ten sam kontrahent trzeci nie może wystąpić dwa razy u tego samego nabywcy w tej samej roli.
- Kontrahent nie może być osobą trzecią własnych faktur.
- Nazwa projektu musi być unikalna w organizacji.

## Jak odpowiadać

- Pytanie o status numeru kontrahenta: w skrypcie użyj `list_counterparty_records` (`vat_id_status`, `vat_id_checked_at`, `nip_registers`, `tax_id_type`), nie `list_counterparties`, które nie jest skryptowe i statusu nie zwraca.
- Pułapka statusu: pole `vat_id_status` puste oznacza oczekiwanie albo niedostępność rejestru, a nie błąd kontrahenta.
- Pułapka statusu: wartość `unconfirmed` oznacza brak potwierdzenia w rejestrach, a nie potwierdzenie nieistnienia kontrahenta.
- Pułapka numeru zagranicznego: wynik formatu w karcie wynika ze sprawdzenia na żywo, a wynik VIES wynika z zapisanego sprawdzenia.
- Pytanie o pełną kartę kontrahenta: w skrypcie użyj narzędzia `list_counterparty_records` z argumentem `status` ustawionym na `archived` albo `all` dla archiwalnych.
- Pułapka pełnej karty: numer PESEL osoby nigdy nie jest zwracany przez narzędzie `list_counterparty_records`.
- Pytanie o połączenie duplikatów: asystent nie łączy dwóch kart sam. Człowiek robi to przyciskiem „Połącz” na karcie aktywnego kontrahenta albo przyciskiem „Porównaj i połącz” przy wykrytym duplikacie.
- Pytanie o powiązanie faktury z kontrahentem: użyj bezpośredniego narzędzia `link_sales_invoice_counterparty` dopiero po zgodzie użytkownika na tę konkretną parę.
- Pułapka powiązania: narzędzie `link_sales_invoice_counterparty` zmienia tylko fakturę sprzedaży bez kontrahenta, także jej szkic, i nie zmienia danych nabywcy wypisanych na fakturze.
- Pytanie o to, ile kontrahent zapłacił: w skrypcie weź pole `cooperation_value` z narzędzia `list_counterparty_records`.
- Pułapka wartości współpracy: pole `cooperation_value` liczy tylko opłacone faktury sprzedaży po korektach i według skutecznego nabywcy po korektach. Faktury sprzedaży rozliczonej w całości zaliczkami pole nie liczy, bo jej zaliczki już policzyły tę kwotę.
- Pułapka wartości współpracy: puste pole `cooperation_value` oznacza brak opłaconych faktur sprzedaży, a nie kwotę zero.
- Pułapka wartości współpracy: przy wielu walutach narzędzie `list_counterparty_records` zwraca sumę przeliczoną na PLN po dacie sprzedaży każdej faktury.
- Pułapka roli: rola „wystawianie faktur” nie widzi wartości współpracy kontrahenta.
- Pytanie o faktury kontrahenta: w skrypcie najpierw znajdź rekord w `list_counterparty_records`, a potem filtruj faktury sprzedaży po polu `effective_counterparty_id` z narzędzia `list_sales_invoice_records`.
- Pułapka faktur kontrahenta: pole `effective_counterparty_id` uwzględnia korektę, która zmieniła nabywcę, a pole `counterparty_id` pokazuje nabywcę bez korekty.
- Pytanie o faktury kosztowe kontrahenta: w skrypcie filtruj narzędzie `list_cost_invoice_records` po polu `counterparty_id`.
- Pytanie o osoby trzecie nabywcy: w skrypcie użyj narzędzia `list_counterparty_third_parties` z argumentem `buyer_id`.
- Pułapka osób trzecich: relacja z narzędzia `list_counterparty_third_parties` jest tylko propozycją dla nowych faktur i nie opisuje osób na fakturach już wystawionych.
- Prośba o dodanie kontrahenta: najpierw w skrypcie poszukaj podobnych w `list_counterparty_records` ze `status` ustawionym na `all`, po numerze i po nazwie, i powiedz o możliwym duplikacie. Zarchiwizowanego zaproponuj przywrócić zamiast dodawać drugi raz.
- Dane polskiej firmy pobierz po NIP narzędziem `look_up_company`, a potem użyj `create_counterparty`. Pole `entries` pokazuje, co podaje każdy rejestr.
- Ostrzeż użytkownika, gdy rejestry podają różne dane, gdy różnią się od jego słów albo od zapisanego kontrahenta, gdy rejestr nie odpowiedział (`unavailable`) i gdy `vat_id_checked_at` jest puste albo starsze niż osiem dni.
- Prośba o zmianę danych kontrahenta: użyj `edit_counterparty` i podaj tylko zmieniane pola; pusta wartość czyści pole. Archiwum obsługują `archive_counterparty` i `unarchive_counterparty`.
- Prośba o osobę trzecią nabywcy: dodaje ją `create_counterparty_third_party`, zmienia `edit_counterparty_third_party`, a usuwa `delete_counterparty_third_party`. Pole `id` relacji zwraca `list_counterparty_third_parties`.
- Pytanie o projekty firmy: bezpośrednie narzędzie `list_projects` pokazuje tylko projekty zalogowanej osoby.
- Pytanie o projekty firmy: w skrypcie użyj narzędzia `list_company_projects` z argumentami `member_id`, `status` i `tag_definition_id`.
- Pułapka projektów: pola `archived_at` i `suspended_by_plan_at` z narzędzia `list_company_projects` rozróżniają ręczne archiwum od zawieszenia planem.
- Pytanie o członków projektu: wpisy `members_join_assoc` z narzędzia `list_company_projects` wskazują zalogowanych członków przypisanych do projektu.
- Pytanie o godziny projektu: w skrypcie sumuj sesje z narzędzia `list_team_sessions` po polu `project_id`, bo `list_sessions` obejmuje tylko zalogowaną osobę.
- Prośba o projekt: `create_project` dodaje, `edit_project` zmienia nazwę lub klienta, `add_project_members` i `remove_project_members` przypisują i wypisują osoby z `list_members`, a `archive_project` i `unarchive_project` obsługują archiwum. Projektu asystent nie usuwa.
- Pytanie o przypisanie wpisu analizy do projektu: użyj bezpośredniego narzędzia `set_analysis_entry_project_tags`. Podaj `entity_type` i `resource_id` wpisu z narzędzia `list_analysis_entries` oraz identyfikatory tagów z narzędzia `list_analysis_tags`.
- Pułapka przypisania: narzędzie `set_analysis_entry_project_tags` zastępuje wszystkie dotychczasowe kategorie wpisu wybranymi tagami projektu i dzieli jego kwotę po równo albo w proporcji `weights`.
- Pytanie o rentowność projektu: zasady i obliczenia różnią się od kosztu karty projektu, więc odsyłaj do pliku `analiza-i-podatki`.
- Pułapka kosztu projektu: narzędzie `list_company_projects` nie zwraca kosztu projektu. Karta projektu liczy pracownikowi godziny z wybranego miesiąca według jego stawki wynagrodzenia z końca tego miesiąca.

## Jak to zrobić

- Dodaj kontrahenta przez listę kontrahentów przyciskiem „Dodaj kontrahenta” i wypełnij formularz pod adresem `/zarzadzanie/kontrahenci/dodaj`.
- W formularzu nowej polskiej firmy lub organizacji wpisanie całego numeru NIP samo pobiera dane z KRS, CEIDG i GUS, a wynik z każdego rejestru widać pod polem.
- Przy edycji zapisanej firmy lub organizacji dane zmienia dopiero ikona „Pobierz dane” obok numeru NIP.
- Formularz nowego kontrahenta ma trzeci typ „Oddział lub jednostka”. Taka jednostka należy do wybranego kontrahenta i nie potrzebuje NIP ani identyfikatora wewnętrznego.
- Nazwę i adres aplikacja bierze z pierwszego rejestru, który je zna: KRS, CEIDG, GUS, na końcu biała lista VAT. Znalezione dane pamięta 12 godzin.
- Edytuj kontrahenta przyciskiem „Edytuj” na jego karcie albo pod adresem `/zarzadzanie/kontrahenci/<id>/edycja`.
- Zarchiwizuj kontrahenta przyciskiem „Archiwizuj” na jego karcie.
- Przywróć kontrahenta przyciskiem „Przywróć kontrahenta” na jego karcie albo przyciskiem „Przywróć” na liście archiwum.
- Asystent sam doda, zmieni, zarchiwizuje i przywróci kontrahenta oraz ustawi osoby trzecie nabywcy, gdy użytkownik zatwierdzi kartę ze zmianą.
- NIP-u i kraju kontrahenta z fakturami nie można zmienić. Zarchiwizuj go i dodaj nowego z poprawnymi danymi.
- Rola „wystawianie faktur” dodaje i edytuje kontrahentów, ale nie archiwizuje ich. Przez asystenta archiwizuje i przywraca rola „admin” albo „księgowość”.
- Listę, kartę i formularz kontrahenta w sekcji zarządzania otworzą tylko rola „admin” i rola „wystawianie faktur”.
- Przejrzyj grupy bez kontrahenta pod adresem `/zarzadzanie/kontrahenci/do-przejrzenia` i połącz grupę z istniejącym kontrahentem albo utwórz nowego.
- Stronę „Kontrahenci do przejrzenia” widzi tylko rola „admin”.
- Dodaj osobę trzecią nabywcy przyciskiem „Dodaj podmiot” w sekcji „Podmioty na fakturach” na karcie nabywcy.
- Osoby trzecie na karcie kontrahenta dodają, zmieniają i usuwają rola „admin” oraz rola „wystawianie faktur”.
- Dodaj projekt przez listę projektów przyciskiem „Dodaj projekt” i wypełnij formularz pod adresem `/zarzadzanie/projekty/dodaj`.
- Asystent sam doda, zmieni, zarchiwizuje i przywróci projekt oraz zmieni jego pracowników, gdy rola „admin” zatwierdzi kartę ze zmianą. Klienta projektu ustawisz tylko przez asystenta.
- Edytuj projekt pod adresem `/zarzadzanie/projekty/<id>/edycja`.
- Zarchiwizuj i przywróć projekt z jego karty albo z listy archiwum projektów.
- Usunąć można tylko zarchiwizowany projekt bez zarejestrowanych sesji. Przy takim projekcie karta pokazuje przycisk „Usuń projekt”.
- Dodawanie i edycję i archiwizację i usuwanie projektu robi tylko rola „admin”.
- Zwykły członek projektu rejestruje na nim czas pracy w obszarze czasu pracy, a nie na liście zarządzania projektami.
