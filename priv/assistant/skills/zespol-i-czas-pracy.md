---
name: zespol-i-czas-pracy
description: "Zespół, role i uprawnienia, zaproszenia, czas pracy, sesje, ewidencja godzin, urlopy, umowy, wynagrodzenia, delegacje, obecność i urodziny."
sources:
  - lib/firmowid/core/member.ex
  - lib/firmowid/core/organization_invite.ex
  - lib/firmowid/core/user_role.ex
  - lib/firmowid/timetracker/session.ex
  - lib/firmowid/timetracker/hours_record.ex
  - lib/firmowid/timetracker/leave_request.ex
  - lib/firmowid/timetracker/timetracker.ex
  - lib/firmowid/payroll/user_employment_contract.ex
  - lib/firmowid/payroll/member_tax_declaration.ex
  - lib/firmowid/payroll/payroll.ex
  - lib/firmowid/payroll/user_salary/calculations/monthly_payout.ex
  - lib/firmowid/delegations/delegation.ex
  - lib/firmowid/delegations/delegations.ex
  - lib/firmowid_web/inbox/utilities/navigation.ex
  - lib/firmowid/ai_tools.ex
---

## Gdzie to jest

- Zarządzanie pracownikami jest na stronie „Zespół” pod adresem `/zarzadzanie/pracownicy` i widzi je wyłącznie rola „admin”.
- Lista ma zakładki „Aktywni” i „Zarchiwizowani”. Zakładka „Zarchiwizowani” ma osobny adres `/zarzadzanie/pracownicy/archiwum`.
- Z listy pracowników można przygotować paczkę przelewów wypłat: pozycja „Paczka przelewów” prowadzi na stronę `/zarzadzanie/pracownicy/przelewy` z jednym plikiem wypłat za wybrany miesiąc. Do pliku trafiają tylko wypłaty w pełni wyliczone, a braki danych pokazuje sekcja „Do uzupełnienia”.
- Pole „Szukaj pracownika” szuka na bieżąco po części imienia albo po części adresu e-mail konta pracownika. Miesiąc listy wybierasz parametrem `miesiac`.
- Strona pracownika jest pod adresem `/zarzadzanie/pracownicy/<id>`. Identyfikator bierzesz z odnośnika wiersza pracownika na liście.
- Zakładka „Projekty i ewidencja” ma główny adres strony pracownika i może mieć parametry `miesiac` oraz `widok`.
- Pozostałe zakładki to „Profil pracownika” (`/profil`), „Dokumenty” (`/dokumenty`) i „Urlopy” (`/urlopy`). Zakładkę „Delegacje” (`/delegacje`) widać tylko przy delegacjach pracownika.
- Własny czas pracy jest na stronie „Czasośledź” pod adresem `/czasosledz`. Miesiąc zawężasz parametrem `miesiac`, a projekt parametrem `projekt`.
- Własna ewidencja godzin jest na stronie „Ewidencja godzin” pod adresem `/czasosledz/ewidencja`. Miesiąc wybierasz parametrem `miesiac`.
- Własne delegacje pokazuje lista na stronie `/ustawienia/delegacje`, nową tworzysz na `/delegacje/dodaj`, a szczegóły odczytujesz z `/delegacje/<odwołanie>`.
- Administrator rozpatruje delegację pracownika na stronie `/zarzadzanie/pracownicy/<id>/delegacje/<odwołanie>`.

## Statusy i co znaczą

- Role od najniższej to „pracownik”, „fakturowanie”, „księgowość” i „admin”.
- Rola „wystawianie faktur” stoi poza tą hierarchią. Ma ona rangę roli „pracownik”.
- Zakładka „Aktywni” pokazuje członków bez daty zakończenia członkostwa, a „Zarchiwizowani” członków z taką datą.
- Odznaka „Konto zamknięte” oznacza zarchiwizowane członkostwo bez konta. Takiego członkostwa nie da się zalogować ani przywrócić do tej organizacji.
- Członkostwo wstrzymane przez limit planu ma jednocześnie datę archiwizacji i datę wstrzymania przez plan. Podniesienie planu przywraca członka.
- Aktywne zaproszenie to kod niezużyty, którego termin jeszcze nie minął.
- Zużyte zaproszenie to kod, którym osoba dołączyła do organizacji.
- **W biurze** oznacza trwającą sesję w biurze albo oznaczenie tego dnia jako biuro. **Zdalnie** oznacza odpowiednik zdalny.
- **oczekuje** przy wniosku oznacza wniosek po złożeniu i przed decyzją administratora. Wniosek widać na własnej stronie nieobecności.
- **zatwierdzony** oznacza przyjęty wniosek urlopowy. **odrzucony** oznacza odrzucony przez administratora wniosek urlopowy.
- W aplikacji występują rodzaje wniosku „Urlop wypoczynkowy”, „Zwolnienie lekarskie”, „Urlop bezpłatny”, „Niedyspozycja”, „Wypoczynek” i „Inne”.
- **EWIDENCJA** na liście pracowników i **Wysłana** na własnej stronie oznaczają złożoną ewidencję miesiąca. Taka ewidencja blokuje edycję sesji tego miesiąca.
- **Wycofana** oznacza ewidencję cofniętą po przyjętej prośbie o zmianę. Poprzedni dokument złożenia zostaje wtedy jako poprzedni dokument.
- **Zgłoszono prośbę o zmianę** oznacza oczekującą prośbę pracownika. Decyzję podejmuje administrator organizacji.
- **W trakcie** oznacza miesiąc, który jeszcze się nie zakończył i nie ma złożonej ewidencji.
- **Do podpisu** oznacza zakończony miesiąc bez złożonej ewidencji. Sugerowany dokument pobierasz i podpisujesz poza aplikacją.
- **Oczekuje na podpis** przy umowie oznacza umowę bez podpisu pracownika. Podpisany dokument składa pracownik.
- **Podpisana** oznacza umowę z podpisanym dokumentem przed wejściem w życie. **Obowiązująca** oznacza umowę w czasie obowiązywania.
- Typy umów to „Umowa o pracę”, „Umowa zlecenie”, „Umowa o dzieło” oraz „B2B”.
- **Obowiązuje dziś** oznacza deklarację otrzymaną, której data skuteczności nie jest późniejsza niż dziś.
- **Zaplanowane** oznacza deklarację z przyszłą datą skuteczności. **Poprzednia wersja** oznacza zastąpioną deklarację.
- **Do uzupełnienia** oznacza brak daty otrzymania albo daty skuteczności deklaracji.
- **oczekuje** przy delegacji oznacza polecenie przed zatwierdzeniem pracodawcy. Zatwierdza je administrator.
- **w toku** przy delegacji oznacza zatwierdzone polecenie w podróży albo w rozliczeniu.
- **do podpisu** przy delegacji oznacza przygotowane rozliczenie czekające na podpis pracownika.
- **do rozpatrzenia** przy delegacji oznacza rozliczenie złożone u pracodawcy.
- **zatwierdzono** przy delegacji oznacza przyjęte i zamknięte rozliczenie.
- **anulowano** przy delegacji oznacza delegację anulowaną, zanim pracodawca przyjął jej rozliczenie.

## Co dzieje się samo

- Rozpoczęcie nowej sesji zatrzymuje bieżącą sesję tej samej osoby, bo tylko jedna sesja osoby może trwać naraz.
- Aplikacja co pięć minut zatrzymuje sesję trwającą ponad 12 godzin. Jej koniec nie wykracza poza 12 godzin od startu; sesja liczy się w całości do miesiąca startu.
- Złożenie ewidencji blokuje dodawanie, edycję i usuwanie sesji miesiąca.
- Zatrzymanie trwającej sesji działa także w miesiącu ze złożoną ewidencją.
- Przyjęta prośba o korektę albo anulowanie cofa ewidencję do wycofanej. Cofnięcie odblokowuje miesiąc, a odrzucona prośba zostawia blokadę.
- Podpisana umowa z datą wejścia niepóźniejszą niż dziś obowiązuje od razu. Umowa z przyszłą datą obowiązuje od 03:00 czasu polskiego w dniu wejścia.
- Kod zaproszenia działa raz. Wygasa on po jednym tygodniu od utworzenia.
- Aplikacja codziennie o 09:00 czasu polskiego sprawdza limity planu. Nadmiar członków zawiesza siedem dni po dniu decyzji. Przy pierwszym przekroczeniu to pierwszy dzień następnego miesiąca, przy kolejnych dzień przekroczenia.
- Podniesienie planu przywraca członków zawieszonych przez limit planu.

## Czego aplikacja nie robi

- Asystent nie edytuje profilu innej osoby. Może on zmienić wyłącznie profil zalogowanej osoby.
- Asystent nie widzi kodu ani linku zaproszenia i nie wysyła go e-mailem. Zaproszenie przekazuje zapraszający.
- Asystent nie tworzy ani nie zmienia umów, stawek, deklaracji podatkowych i faktów płacowych. Ma on do nich wyłącznie odczyt.
- Asystent nie składa ewidencji, nie zgłasza jej zmiany i nie rozpatruje prośby. Czat nie przyjmuje podpisanego dokumentu.
- Asystent nie widzi powodu ani notatki wniosku. Administrator widzi je na karcie zatwierdzenia.
- Asystent nie tworzy delegacji, nie zatwierdza poleceń ani nie przyjmuje rozliczeń — to robi się na stronach delegacji.
- Asystent nie usuwa ani nie dzieli sesji. Ekran „Czasośledź” ma usuwanie i podział sesji w aplikacji.
- Formularz nieobecności oferuje wyłącznie niedyspozycję, wypoczynek i inne, a nie pozwala złożyć urlopu wypoczynkowego, zwolnienia lekarskiego ani urlopu bezpłatnego.
- Ewidencje godzin innych osób widzi administrator organizacji. Role „księgowość” i „fakturowanie” widzą wyłącznie własne ewidencje.
- Szczegóły projektów, kontrahentów i planów opisują pliki kontrahenci-i-projekty oraz ustawienia-i-abonament.

## Jak odpowiadać

- Pytanie o członków zespołu: w skrypcie użyj `list_members`. Administrator widzi wszystkich członków, a pozostałe role widzą wyłącznie własny wiersz.
- Pytanie o status członka: `archived_at` rozstrzyga archiwum. `suspended_by_plan_at` rozstrzyga wstrzymanie przez plan. Puste `user_id` rozstrzyga konto zamknięte.
- Pytanie o rolę: `role` przyjmuje `employee`, `sales_invoicing`, `invoicing`, `accountant` oraz `admin`. Rola `sales_invoicing` ma rangę roli `employee`.
- Pytanie o zaproszenia: w skrypcie użyj `list_organization_invites`, bo zaproszenia odczytuje wyłącznie administrator. `consumed_at` oznacza dołączenie, a przeszłe `expires_at` bez zużycia oznacza wygaśnięcie; kod nigdy nie jest zwracany.
- Zaproszenie osoby: użyj bezpośrednio `create_organization_invite` z rolą; bez roli zapytaj o nią. Po zatwierdzeniu aplikacja pokazuje kod i link pod odpowiedzią.
- Prośba o usunięcie niezużytego zaproszenia: użyj narzędzia bezpośredniego `delete_organization_invite` z `id` z `list_organization_invites`. Usunięcia nie da się cofnąć; zużyte zaproszenie i tak nie daje już dostępu.
- Prośba o zmianę roli: użyj narzędzia bezpośredniego `change_member_role` z `id` członkostwa z `list_members`. Roli właściciela organizacji ani własnej nie zmienisz.
- Prośba o odebranie dostępu: użyj narzędzia bezpośredniego `archive_member`. Archiwizacja usuwa też wszystkie niezużyte zaproszenia firmy. Własnego członkostwa i właściciela organizacji nie zarchiwizujesz. Dostęp przywraca `restore_member`, o ile osoba ma konto.
- Pytanie o własne sesje: użyj `list_sessions` w skrypcie albo bezpośrednio. Domyślny limit wynosi 25, więc kolejne strony pobierasz parametrem `offset`.
- Pytanie o trwającą sesję: użyj `get_current_session` bezpośrednio albo w skrypcie. Pusty wynik oznacza, że żadna sesja zalogowanej osoby nie trwa.
- Pytanie o sesje zespołu: w skrypcie użyj `list_team_sessions` z `member_id`, `month` i `year`. Administrator widzi wszystkich, pozostałe role wyłącznie własne sesje. `month` i `year` to miesiąc startu sesji w Polsce, także przy końcu w następnym miesiącu.
- Pytanie o sesję trwającą: puste `end_datetime` oznacza trwanie sesji. `duration` dla takiej sesji liczy czas do bieżącego momentu.
- Pytanie o start sesji: użyj bezpośrednio `start_session`. Start zatrzymuje bieżącą sesję. `project_id` bierzesz z `list_projects`.
- Pytanie o zatrzymanie sesji: użyj bezpośrednio `stop_current_session`. Zatrzymanie działa także w miesiącu ze złożoną ewidencją.
- Pytanie o pracę wstecz: użyj bezpośrednio `add_sessions`. Sesje trwają najwyżej 24 godziny i nie zachodzą na inne sesje. Sesja przekraczająca północ albo koniec miesiąca liczy się w całości do dnia i miesiąca startu w Polsce.
- Pytanie o edycję sesji: użyj bezpośrednio `edit_session`. Złożona ewidencja miesiąca blokuje zmianę sesji. Wyjątkiem jest wyłącznie zatrzymanie sesji.
- Pytanie o oznaczenie miejsca pracy: użyj bezpośrednio `mark_workplace`. Oznaczenie zastępuje poprzednie oznaczenie z tego dnia i nie tworzy godzin.
- Pytanie o oznaczenia miejsca pracy zespołu: w skrypcie użyj `list_workplaces`. Administrator widzi oznaczenia całego zespołu, a pozostałe role wyłącznie własne. `is_remote` równe prawda oznacza pracę zdalną, a fałsz biuro.
- Pytanie o obecność dziś: użyj `get_team_presence` z datą dzisiejszą. Inny dzień aplikacja przyjmuje wyłącznie w tolerancji jednego dnia na strefę czasu.
- Pytanie o kolejność obecności: trwająca sesja wygrywa z oznaczeniem dnia. Oznaczenie wygrywa z zaakceptowanym wnioskiem.
- Pytanie o ewidencje: w skrypcie użyj `list_hours_records`. Domyślnie zwraca ona wyłącznie `submitted`. Wycofane wymagają `submission_status` równego `withdrawn`.
- Pytanie o prośbę o zmianę ewidencji: ustawione `change_requested_at` przy pustym `change_request_decision` oznacza oczekiwanie. `change_request_kind` rozróżnia korektę od anulowania.
- Pytanie o wnioski własne: użyj `list_leave_requests`. Skryptowe `list_team_leave_requests` celowo pomija powód i notatkę.
- Pytanie o dni wniosku: `days_count` liczy dni powszednie od poniedziałku do piątku między `starts_on` a `ends_on` włącznie.
- Pytanie o złożenie wniosku: użyj bezpośrednio `create_leave_request` wyłącznie z `reason` równym `indisposition`, `rest` albo `other`.
- Prośba administratora o decyzję o oczekującym wniosku: użyj bezpośrednio `accept_leave_request` albo `decline_leave_request` z `id` wniosku `pending` z `list_team_leave_requests`. Odrzucić można tylko `category` równą `leave`. Decyzji nie da się zmienić; druga decyzja, także z nieświeżej strony, kończy się odmową.
- Pytanie o stawki: w skrypcie użyj `list_salaries`. Stawki widzi wyłącznie administrator. Pozostałe role nie widzą nawet własnej stawki. `ends_at` oznacza początek kolejnej stawki.
- Pytanie o wynagrodzenie miesiąca: użyj `list_monthly_salaries` wyłącznie jako administrator. `expected_amount` to stawka z końca miesiąca razy godziny zaokrąglone w górę.
- Pytanie o ewidencję w wynagrodzeniu: `hours_submission_status` przyjmuje `submitted`, `withdrawn` oraz `missing`. `connected_transaction_id` łączy miesiąc z przelewem albo jest puste.
- Pytanie o umowę pracownika: w skrypcie użyj `list_employment_contracts`. Administrator widzi wszystkie umowy. Członek widzi wyłącznie własną umowę.
- Pytanie o umowę bieżącą: najnowsza `starts_at` nieprzewyższająca dziś spośród `pending_signature`, `signed` oraz `active` rozstrzyga bieżącą umowę.
- Pytanie o fakty płacowe: w skrypcie użyj `list_payroll_inputs`. `salary_month` jest pierwszym dniem miesiąca. `payout_date_basis` rozróżnia plan od wykonania. Gdy umowa każe płacić np. 31., a miesiąc nie ma takiego dnia, planowana wypłata z umowy wypada ostatniego dnia miesiąca. Przy umowie o pracę wypłata w dzień wolny wypada w poprzedni dzień roboczy; przy innych umowach zostaje bez zmiany.
- Pytanie o deklarację bieżącą: w skrypcie użyj `list_tax_declarations`. Wybierz najnowszą `applies_from` nieprzewyższającą dziś. Deklaracja musi mieć ustawione `received_on` oraz `applies_from`.
- Własne urodziny: użyj bezpośrednio `get_shared_birthday`; pusta wartość oznacza brak udostępnienia w profilu.
- Pytanie o delegacje: w skrypcie użyj `list_delegations` z `member_id`. Administrator widzi delegacje wszystkich, pozostałe role wyłącznie własne. Na prośbę administratora przelew do zaliczki albo rozliczenia delegacji przypisują narzędzia bezpośrednie `suggest_transaction_delegations`, `connect_transaction_delegation` i `disconnect_transaction_delegation`.
- Pytanie o wydatki delegacji: w skrypcie użyj `list_delegation_expenses`. `expense_amount` pochodzi z dokumentu. `settlement_amount` jest kwotą rozliczoną w złotych.
- Pytanie o krok delegacji: administrator zatwierdza polecenie, a rozliczenie przyjmuje albo zwraca z podaniem powodu. Pracownik przygotowuje rozliczenie, poprawia je i przekazuje do sprawdzenia. Delegację anuluje pracownik, dopóki pracodawca nie podpisał polecenia.
- Pytanie o projekty do sesji: `list_projects` zwraca projekty zalogowanej osoby. Skryptowe `list_company_projects` zwraca projekty firmy dla roli co najmniej `invoicing`.

## Jak to zrobić

- Zaproszenie tworzysz przyciskiem „Dodaj pracownika” na stronie `/zarzadzanie/pracownicy`. Czynność wykonuje administrator i przekazuje on skopiowany kod zapraszanej osobie.
- Zaproszenie, zmianę roli, archiwizację i przywrócenie osoby administrator może też zlecić w rozmowie z asystentem, zatwierdzając kartę.
- Osoba zaproszona najpierw zakłada konto albo loguje się zwykłą drogą, a kod zaproszenia wpisuje dopiero potem na stronie `/rejestracja/zespol`.
- Rolę pracownika zmienia administrator z menu pracownika. Nie zmienisz roli właścicielowi organizacji ani sam sobie.
- Pracownika archiwizuje administrator z karty pracownika. Przywraca go przyciskiem „Przywróć” na zakładce „Zarchiwizowani”, o ile ma on konto.
- Sesję zaczynasz przyciskiem „Start” na stronie `/czasosledz`. W formularzu wpisujesz tytuł i wybierasz projekt. Sesję kończysz przyciskiem „Stop”.
- Pominiętą pracę dopisujesz formularzem ręcznym na stronie `/czasosledz`. Sesję poprawiasz, dzielisz i usuwasz w aplikacji.
- Ewidencję składasz na stronie `/czasosledz/ewidencja`. Pobierasz dokument, podpisujesz go poza aplikacją i wgrywasz podpisany plik.
- Ewidencji nie złożysz bez co najmniej godziny sesji w miesiącu. Potrzebne jest także ustawione imię i bieżąca umowa pracownika.
- Prośbę o korektę albo anulowanie ewidencji składasz z powodem na stronie ewidencji. Wycofasz ją przed decyzją administratora.
- Prośbę o zmianę ewidencji rozpatruje administrator organizacji z karty pracownika. Przyjęcie odblokowuje miesiąc.
- Wniosek o nieobecność składasz przyciskiem „Złóż wniosek” na stronie `/ustawienia/nieobecnosci`. Data początkowa wniosku może być najwcześniej z dziś. Załącznik dodajesz wyłącznie w aplikacji.
- Wniosek zespołu zatwierdza administrator na zakładce urlopów karty pracownika pod adresem `/zarzadzanie/pracownicy/<id>/urlopy`.
- Nową delegację tworzysz na stronie `/delegacje/dodaj`. Dostępna jest ona w planie obejmującym delegacje. Polecenie poprawiasz, dopóki pracodawca go nie podpisał.
- Rozliczenie delegacji przygotowujesz i podpisujesz na stronie własnej delegacji. Administrator przyjmuje je albo zwraca z powodem.
- Stawkę godzinową zapisuje administrator na liście pracowników w widoku płacowym.
- Profil własny zmieniasz w ustawieniach profilu. Profil pracownika zmienia administrator na zakładce profilu karty pracownika.
