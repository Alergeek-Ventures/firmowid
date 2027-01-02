---
name: ustawienia-i-abonament
description: "Ustawienia firmy i konta, hasło, język, powiadomienia, klucze API, połączone aplikacje AI, integracja Stripe, plany, ceny, limity, okres powitalny, płatność, anulowanie i usuwanie konta."
sources:
  - lib/firmowid/billing/plan_catalog.ex
  - lib/firmowid/billing/plan_limits.ex
  - lib/firmowid/billing/plan_usage.ex
  - lib/firmowid/billing/subscription.ex
  - lib/firmowid/billing/subscription/actions/checkout.ex
  - lib/firmowid/billing/stripe_terms.ex
  - lib/firmowid/billing/billing.ex
  - lib/firmowid/core/organization.ex
  - lib/firmowid/core/organization/nip_check.ex
  - lib/firmowid_web/settings/components/company_tab.ex
  - lib/firmowid/core/user.ex
  - lib/firmowid/core/api_key.ex
  - lib/firmowid_web/settings/components/api_keys_section.ex
  - lib/firmowid/core/oauth_consent.ex
  - lib/firmowid/invoicing/stripe_connection.ex
  - lib/firmowid/invoicing/stripe_payment.ex
  - lib/firmowid/invoicing/stripe_refund.ex
  - lib/firmowid/ai_tools.ex
---

## Gdzie to jest

- Strona główna ustawień to `/ustawienia/konto`.
- Sekcja „Dane dostępowe” jest na stronie `/ustawienia/konto`.
- Sekcja „Zaloguj się przez Google” jest na stronie `/ustawienia/konto`. Sekcja „Inne sposoby logowania” pokazuje tam dostawców poza Google, gdy aplikacja ma ich włączonych.
- Osoba logująca się może wybrać Google, a gdy aplikacja ma je włączonych, także Facebooka, Microsoft albo Apple. Połączenie dostawcy innego niż Google wymaga świeżego zalogowania.
- Sekcja „Powiadomienia i prywatność” jest na stronie `/ustawienia/konto`. Przełącznik „Maile z poradnikami” dotyczy porad o korzystaniu z Firmowida, a „Nowości” maila o zmianach w Firmowidzie, najwyżej raz w miesiącu. Każdy wyłącza je tylko sobie. Maile z nowościami wyłączysz też linkiem na dole takiego maila, bez logowania.
- Sekcja „Zamykanie konta” jest na stronie `/ustawienia/konto`.
- Własne dokumenty masz na stronie `/ustawienia/dokumenty`.
- Dane firmy masz na stronie `/ustawienia/firma`.
- Abonament masz na stronie `/ustawienia/abonament`.
- Integracje masz na stronie `/ustawienia/integracje`.
- Podstrona „Asystenci AI (MCP)” ma adres `/ustawienia/integracje/asystenci-ai`.
- Podstrona „REST API” ma adres `/ustawienia/integracje/api`.
- Podstrona Stripe ma adres `/ustawienia/integracje/stripe`.
- Filtr „Do sprawdzenia” historii Stripe działa przez parametr `filtr=do-sprawdzenia`.
- Przełączenie organizacji robi formularz pod adresem `/organizacja/przelacz`.
- Sekcja „Numery faktur” jest na stronie `/ustawienia/firma`. Administrator wpisuje tam przykładowy numer, a nowe faktury kontynuują jego format.
- Przełącznik „Osobna numeracja dla osób prywatnych” włącza osobny format numerów faktur dla osób prywatnych.
- Przełącznik „Maile o nowych fakturach kosztowych w KSeF” jest na stronie `/ustawienia/firma`, gdy firma ma połączone KSeF i plan z tymi mailami. Administratorzy dostają te maile od poniedziałku do piątku, co najwyżej dwa razy dziennie.
- Pole „Nazwa na fakturach” trafia na faktury jako pełna nazwa firmy.
- Pole „Nazwa w aplikacji” jest krótką nazwą pokazywaną w aplikacji.
- Pole „NIP” podajesz jako numer identyfikacji podatkowej firmy, a aplikacja sprawdza go w rejestrach publicznych.
- Pole „Branża” wybiera szablon analizy finansowej firmy.
- Pole „Adres” podajesz jako adres firmy.
- Pole „Adres korespondencyjny” podajesz tylko wtedy, gdy adres do korespondencji różni się od adresu firmy.
- Pole „E-mail do odpowiedzi na faktury” odbiera odpowiedzi klientów na maile z fakturami.
- Puste pole „E-mail do odpowiedzi na faktury” kieruje odpowiedzi do właściciela organizacji.
- Rola „admin” widzi stronę `/ustawienia/firma`.
- Rola „admin” niebędąca właścicielem nie widzi strony `/ustawienia/abonament`.
- Właściciel organizacji widzi stronę `/ustawienia/abonament`.
- Rola „pracownik” widzi podstrony MCP i REST API.
- Rola „admin” widzi dodatkowo podstronę Stripe.

## Statusy i co znaczą

- **„Sprawdzamy w rejestrach”** pokazuje NIP jeszcze niesprawdzony w rejestrach publicznych.
- **„Niepotwierdzony w rejestrach”** pokazuje brak potwierdzenia NIP w rejestrach.
- **„Działalność zakończona”** pokazuje zamkniętą albo wykreśloną działalność pod tym NIP.
- **„aktywny”** pokazuje organizację z dowolnym planem, także z planem Darmowy.
- **„brak planu”** pokazuje zablokowany dostęp organizacji bez żadnego planu.
- Plan Darmowy: 0 zł netto, 2 użytkowników z właścicielem, 1 bank, 3 projekty, 10 dokumentów OCR i 5 pytań do asystenta miesięcznie (10 w okresie powitalnym).
- Plan Mini: 9 zł netto miesięcznie albo 84 zł netto rocznie, 3 użytkowników, 2 banki, 10 projektów, 25 dokumentów OCR i 25 pytań do asystenta miesięcznie.
- Plan Przedsiębiorca: 29 zł netto miesięcznie albo 276 zł netto rocznie, 5 użytkowników, 3 banki, projekty bez limitu, 50 dokumentów OCR i pytania do asystenta bez limitu.
- Plan Firma: 149 zł netto miesięcznie albo 1428 zł netto rocznie, użytkownicy, banki, projekty, dokumenty OCR i pytania do asystenta bez limitu.
- Limit OCR liczy wyłącznie dokumenty wysłane do odczytu automatycznego w bieżącym miesiącu.
- Limit użytkowników nie liczy dwóch najdłużej obecnych osób o roli „księgowość”. Kolejna osoba z tą rolą zajmuje miejsce w limicie.
- Funkcja faktur oczekiwanych, czyli planowanych na późniejszy dzień, jest dostępna od planu Mini. Faktury oczekiwane dodane wcześniej działają także w planie Darmowy.
- **„Limit przekroczony”** pokazuje bieżące użycie ponad limit planu.
- **„bez limitu”** pokazuje pozycję bez limitu w danym planie.
- **„Połączono ze Stripe”** pokazuje połączone konto Stripe firmy.
- **„Problem z odczytem płatności”** pokazuje połączenie Stripe z nieudanym pobraniem płatności.
- **„Nie można odczytać płatności ze Stripe”** pokazuje powód i datę pierwszego nieudanego pobrania.
- **„Wystawiamy fakturę”** pokazuje płatność Stripe w trakcie wystawiania faktury.
- **„Bez faktury”** pokazuje płatność Stripe pominiętą przez ustawienie firmy albo przez dane płatności.
- **„Do wystawienia ręcznie”** pokazuje płatność Stripe bez naliczonego podatku do ręcznego wystawienia.
- **„Nie udało się wystawić faktury”** pokazuje płatność Stripe po trzech nieudanych próbach.
- **„Czeka na KSeF”** pokazuje zwrot Stripe czekający na przyjęcie faktury płatności przez KSeF.
- **„Bez korekty”** pokazuje zwrot Stripe bez wystawionej korekty.
- **„Do korekty ręcznie”** pokazuje zwrot Stripe pozostawiony firmie do ręcznej korekty albo zwrot, którego korekty aplikacja nie wystawiła po trzech próbach.

## Co dzieje się samo

- Zmiana NIP kasuje poprzedni wynik sprawdzenia w rejestrach i od razu kolejkuje nowe sprawdzenie.
- Ustawienie płatnika VAT kasuje typ i podstawę zwolnienia z VAT.
- Nowa krajowa faktura płatnika VAT bez wyboru metody kasowej zaczyna się od ostatnio użytej metody kasowej.
- Wystawienie krajowej faktury przez płatnika VAT nadpisuje zapamiętaną metodę kasową.
- Ukrycie logo Firmowida działa tylko w planach z funkcją faktur bez brandingiem.
- Przypomnienia dla kontrahentów działają tylko w planach z tą funkcją i przy włączonym przełączniku firmy.
- Przypomnienie trafia do odbiorcy faktury nie częściej niż co siedem dni, gdy termin płatności minął, a faktura nie ma dopasowanej płatności ani płatności oczekiwanej.
- Firmowid sam wystawia fakturę za każdą udaną płatność przyjętą od czasu połączenia konta Stripe i wysyła ją do KSeF.
- Zwrot Stripe dostaje korektę faktury płatności po przyjęciu jej przez KSeF.
- Problemy integracji Stripe trafiają mailem do adminów nie częściej niż raz na godzinę.
- Ponowne wystawienie faktury płatności Stripe i korekta zwrotu próbują się co najwyżej trzy razy.
- Kontrola limitów planu działa codziennie o 9:00 czasu polskiego.
- Pierwsze przekroczenie limitu odkłada decyzję o wyłączaniu nadmiaru do pierwszego dnia następnego miesiąca, a kolejne daje decyzję tego samego dnia.
- Brak decyzji wyłącza nadmiar po siedmiu dniach od dnia decyzji.
- Nadmiar wyłącza się przez archiwizację albo zawieszenie bez kasowania danych.
- Przy planie nadanym ręcznie (`plan_granted?` z `get_organization`) aplikacja nie wyłącza nadmiaru użytkowników, banków ani projektów. Limit OCR nadal obowiązuje.
- Przy wyłączaniu nadmiaru właściciel organizacji i dwaj księgowi bez miejsca w limicie zawsze zostają włączeni.
- Przejście na droższy plan przywraca wyłącznie to, co wyłączył limit planu.
- Okres powitalny trwa sześćdziesiąt dni od utworzenia organizacji.
- Pierwszy zakup planu płatnego zaczyna się od sześćdziesięciu darmowych dni okresu próbnego.
- Anulowanie subskrypcji w portalu Stripe utrzymuje plan do końca bieżącego okresu rozliczeniowego.
- Nieudana płatność za subskrypcję utrzymuje plan do czasu zakończenia subskrypcji przez Stripe, a potem organizacja wraca na plan Darmowy.
- Przypomnienie o końcu okresu próbnego planu wysyła się siedem dni przed końcem okresu próbnego o 9:00 czasu polskiego.

## Czego aplikacja nie robi

- Aplikacja nie pokazuje listy żądań wysłanych kluczem API ani adresu, z którego przyszły.
- Aplikacja nie usuwa sama nieużywanych kluczy API.
- Aplikacja nie pokazuje sekretu klucza API ponownie po jego utworzeniu.
- Aplikacja nie rozłącza połączonej aplikacji AI przez czat asystenta.
- Aplikacja nie zmienia danych firmy przez czat asystenta.
- Aplikacja nie zmienia planu ani nie kupuje planu przez czat asystenta.
- Aplikacja nie pokazuje historii faktur za abonament Firmowida w ustawieniach ani w portalu Stripe.
- Aplikacja nie wystawia faktur za płatności Stripe sprzed połączenia integracji.
- Aplikacja nie wystawia sama faktury płatności Stripe płatnika VAT, przy której linia nie ma naliczonego podatku.
- Aplikacja nie wystawia korekty faktury zaliczkowej za zwrot Stripe.
- Aplikacja nie koryguje sama zwrotu częściowego Stripe bez noty kredytowej.
- Aplikacja nie koryguje sama zwrotu, którego linie różnią się od linii faktury płatności.
- Aplikacja nie ogranicza liczby wystawionych ani odebranych faktur w żadnym planie.
- Aplikacja nie liczy ręcznie dodanych kont bankowych do limitu banków.
- Aplikacja nie liczy faktur z KSeF ani faktur wpisanych ręcznie do limitu OCR.
- Aplikacja nie kasuje członka ani projektu przy przekroczeniu limitu planu.
- Aplikacja nie wyłącza dostępu od razu przy pierwszej nieudanej płatności za abonament.
- Aplikacja nie daje okresu próbnego przy kolejnym zakupie planu.
- Aplikacja nie pozwala kupić planu organizacji z planem nadanym ręcznie.

## Jak odpowiadać

- Pytanie o dane firmy i ustawienia firmy: w skrypcie `run_script` użyj operacji `get_organization` i oprzyj odpowiedź na polach `name`, `display_name`, `nip` oraz `is_vat_payer`.
- Pytanie o status VAT firmy: decyduje pole `is_vat_payer` operacji `get_organization`.
- Pytanie o metodę kasową następnej faktury: decyduje pole `is_cash_account` operacji `get_organization` dla nowej krajowej faktury płatnika VAT.
- Pytanie o ukrywanie logo Firmowida: decyduje pole `hide_firmowid_branding` razem z funkcją planu `unbranded_invoices`.
- Pytanie o włączone przypomnienia: decyduje pole `payment_reminders_enabled` razem z funkcją planu `payment_reminders`.
- Pytanie o wynik rejestru NIP: decyduje pole `nip_status` operacji `get_organization`.
- Pole `nip_status` ma wartości `active`, `exempt`, `no_vat`, `closed` oraz `unconfirmed`.
- Wartość `unconfirmed` przy firmie niebędącej płatnikiem VAT nie jest sprzecznością.
- Pytanie o plan i limity: w skrypcie `run_script` użyj operacji `get_plan_usage` i oprzyj odpowiedź na polach `plan`, `usage`, `limits` oraz `over_limit`.
- Pytanie o datę następnej płatności abonamentu: żadna operacja asystenta nie zwraca tej daty.
- Pytanie o cenę planu: operacja `get_plan_usage` zwraca ceny netto w polach `monthly_price_net_pln` oraz `yearly_price_net_pln` elementów `plans`.
- Cena brutto planu wynika z ceny netto powiększonej o 23 procent VAT i zaokrąglonej do grosza.
- Pytanie komu wolno czytać plan i limity: operacja `get_plan_usage` wymaga roli admin.
- Pytanie o miesięczne zużycie z przeszłości: w skrypcie `run_script` użyj `list_billing_snapshots` i pól `month`, `billing_plan`, `active_non_owner_users_count`, `active_accountants_count`, `synced_bank_institutions_count`, `synced_bank_accounts_count`, `active_projects_count` oraz `frozen_at`. Pole `active_accountants_count` jest puste dla miesięcy zamrożonych, zanim aplikacja zaczęła je liczyć.
- Pułapka: najnowsza migawka z `list_billing_snapshots` dotyczy miesiąca już zamkniętego, nigdy bieżącego miesiąca.
- Pytanie o powód wyłączenia osoby przez limit planu: pole `suspended_by_plan_at` zwraca operacja `list_members` w skrypcie `run_script`.
- Pytanie o powód wyłączenia projektu przez limit planu: pole `suspended_by_plan_at` zwraca operacja `list_company_projects` w skrypcie `run_script`.
- Pytanie o dzień decyzji w sprawie limitu planu: decyduje pole `plan_limit_decision_on` operacji `get_organization`.
- Pytanie o własny profil: narzędzie bezpośrednie `update_profile` zmienia tylko profil zalogowanej osoby i aplikacja pokazuje je na karcie do zatwierdzenia.
- Pytanie o klucze API: w skrypcie `run_script` użyj operacji `list_api_keys` i oprzyj odpowiedź na polach `name`, `expires_at` oraz `valid`. `valid` mówi o wygaśnięciu. Bez zaakceptowanych wiążących warunków ani w firmie bez planu klucz nie działa.
- Pytanie, czy klucz API jest jeszcze używany: decyduje pole `last_used_at` operacji `list_api_keys`, zapisywane najwyżej raz na godzinę.
- Pułapka: puste `last_used_at` przy wypełnionym `usage_recorded_since` znaczy tylko, że klucza nie użyto od tej daty. Wcześniej aplikacja nie zapisywała użyć.
- Pytanie o połączone aplikacje AI: w skrypcie `run_script` użyj operacji `list_oauth_consents` i oprzyj odpowiedź na polach `client_id`, `scope`, `organization_id` oraz `granted_at`.
- Pułapka: operacja `list_oauth_consents` nie zwraca nazwy aplikacji ani ustawienia „Tylko odczyt”.
- Klucz firmowy nie wykonuje operacji o stawkach wynagrodzeń, także gdy ma rolę „admin”.
- Pytanie o połączenie Stripe firmy: w skrypcie `run_script` użyj operacji `get_stripe_connection`.
- Pytanie o płatności Stripe: w skrypcie `run_script` użyj operacji `list_stripe_payments` i dopasuj płatność po polu `payment_intent_id`.
- Pytanie, które płatności Stripe nie mają faktury: operacja `list_stripe_payments` zwraca statusy `pending`, `skipped`, `untaxed` oraz `failed` bez faktury i status `invoiced` z fakturą w polu `sales_invoice`.
- Pytanie o zwroty Stripe: w skrypcie `run_script` użyj operacji `list_stripe_refunds`.
- Prośba administratora o wystawienie faktury płatności Stripe o statusie `skipped` albo `failed`: użyj narzędzia bezpośredniego `request_stripe_invoice` z `id` z `list_stripe_payments`. Faktura trafia do KSeF i nie da się tego cofnąć. Przy `failed` najpierw podaj przyczynę z pola `error`, bo bez jej usunięcia próba znów się nie uda.
- Pytanie o powód ręcznej korekty zwrotu: decyduje pole `manual_reason` operacji `list_stripe_refunds`.
- Pytanie o lata podatkowe: pola roku podatkowego pokazuje plik `analiza-i-podatki`.
- Pytanie o zespół i role członków: szczegóły pokazuje plik `zespol-i-czas-pracy`.
- Pytanie o konta bankowe: szczegóły pokazuje plik `transakcje-i-bank`.
- Pytanie o połączenie KSeF: szczegóły pokazuje plik `ksef`.

## Jak to zrobić

- Zmień dane firmy jako rola „admin” na stronie `/ustawienia/firma` i zapisz przyciskiem „Zapisz zmiany”.
- Ukryj logo Firmowida przełącznikiem „Ukryj logo i link Firmowida na fakturach” jako rola „admin” w planie z tą funkcją.
- Włącz przypomnienia przełącznikiem „Przypomnienia o płatnościach dla kontrahentów” jako rola „admin” w planie z tą funkcją.
- Zamknij własne konto przyciskiem „Zamknij konto” w sekcji „Zamykanie konta”, a potem potwierdź tym samym przyciskiem w oknie.
- Bez świeżego zalogowania okno zamykania konta każe najpierw zalogować się ponownie przyciskiem „Zaloguj się ponownie”.
- Rozłącz aplikację AI przyciskiem „Rozłącz” przy aplikacji na liście „Połączone aplikacje” i potwierdź rozłączenie w oknie. Przy połączonej aplikacji jej właściciel może włączyć przełącznik „Tylko odczyt”, a aplikacja w tym trybie czyta dane, ale nie dodaje ani nie zmienia niczego w Firmowidzie.
- Utwórz klucz firmowy przyciskiem „Nowy klucz” z wyborem „Do firmy” jako rola „admin” na stronie `/ustawienia/integracje/api`.
- Podłącz Stripe przyciskiem „Połącz ze Stripe” jako rola „admin” przy połączonym KSeF na stronie `/ustawienia/integracje/stripe`.
- Płatności Stripe bez faktury zobaczysz na stronie `/ustawienia/integracje/stripe` pod wyborem „Do sprawdzenia”, a pominięte celowo pod wyborem „Wszystkie” ze statusem „Bez faktury”.
- Kup plan przyciskiem z nazwą planu, na przykład „Kup plan Mini”, jako właściciel na stronie `/ustawienia/abonament`.
- Zarządzaj subskrypcją i zmień kartę albo anuluj ją w portalu Stripe przyciskiem „Zarządzaj abonamentem” jako właściciel na stronie `/ustawienia/abonament`.
