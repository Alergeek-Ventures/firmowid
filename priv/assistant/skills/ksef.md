---
name: ksef
description: "Połączenie z KSeF, token, certyfikat, Profil Zaufany, status wysyłki faktury, numer KSeF, odrzucenie, tryb offline24, awaria KSeF i termin dosłania faktury, kody QR, pobieranie faktur z KSeF, pominięte faktury, powiadomienia o fakturach kosztowych i UPO."
sources:
  - lib/firmowid/ksef/ksef.ex
  - lib/firmowid/ksef/credential.ex
  - lib/firmowid/ksef/credential_metadata.ex
  - lib/firmowid/ksef/offline_certificate.ex
  - lib/firmowid/ksef/submission_info.ex
  - lib/firmowid/ksef/submission_failure.ex
  - lib/firmowid/ksef/workers/submission_worker.ex
  - lib/firmowid/ksef/workers/fetch_worker.ex
  - lib/firmowid/ksef/actions/connection_status.ex
  - lib/firmowid/ksef/actions/outage_status.ex
  - lib/firmowid/invoicing/actions/wait_for_ksef_submissions.ex
  - lib/firmowid/invoicing/sales_invoice_ksef_submission.ex
  - lib/firmowid/invoicing/skipped_ksef_sales_invoice.ex
  - lib/firmowid/invoicing/ksef_invoice_digest.ex
  - lib/firmowid_ui/components/ksef_connection.ex
  - lib/firmowid/ai_tools.ex
  - lib/firmowid/ksef/services/sales_invoice_parser.ex
# The codes and rules in "Powody odrzucenia faktury" come from KSeF's documentation:
# https://github.com/CIRFMF/ksef-docs/blob/ac7de0f7e8322fb832c75b37db33003a0e7843d2/open-api.json
# https://github.com/CIRFMF/ksef-docs/blob/ac7de0f7e8322fb832c75b37db33003a0e7843d2/faktury/weryfikacja-faktury.md
---

## Gdzie to jest

- Stronę `/ustawienia/ksef` otwiera tylko administrator organizacji i tam ustawia połączenie z KSeF.
- Gdy organizacja jest połączona, strona pokazuje status połączenia, typ autoryzacji, datę wygaśnięcia, wiersz „Tryb offline24” i przycisk pobrania faktur.
- Podłączenie jest dostępne trzema metodami: „Profil Zaufany”, „Certyfikat KSeF” i „Token”.
- Metoda „Profil Zaufany” oznacza, że najpierw pobierasz wniosek, potem podpisujesz go Profilem Zaufanym albo podpisem kwalifikowanym, a na końcu wgrywasz podpisany plik.
- Metoda „Certyfikat KSeF” oznacza, że wgrywasz certyfikat i klucz prywatny (pliki `.crt` i `.key`) oraz wpisujesz hasło klucza prywatnego.
- Faktury sprzedażowe masz na stronie `/fakturowanie`.
- Fakturę kosztową pobraną z KSeF otwierasz na `/kosztowe/<id>`; identyfikator bierzesz z listy faktur.
- Powiadomienie o pominiętej fakturze sprzedażowej pojawia się w skrzynce na stronie `/skrzynka`.

## Statusy i co znaczą

- Status połączenia **„Połączono z KSeF”** oznacza, że zapisane dane logowania działają, a data wygaśnięcia połączenia jeszcze nie minęła.
- Status połączenia **„Trwa odnawianie certyfikatu KSeF”** oznacza, że aplikacja odnawia certyfikat logowania w tle, a połączenie nadal działa.
- Status połączenia **„Niepołączono z KSeF”** oznacza, że strona ustawień nie widzi aktywnego połączenia. Organizacja nie ma działających i niewygasłych danych logowania do KSeF.
- Komunikat błędu **„Uwierzytelnienie w KSeF nie powiodło się”** oznacza, że KSeF odrzucił próbę zalogowania podczas podłączania. Popraw wtedy dane logowania i połącz organizację ponownie ze strony `/ustawienia/ksef`.
- Komunikat błędu **„Osiągnięto limit certyfikatów KSeF”** oznacza, że KSeF odmówił wydania kolejnego certyfikatu, bo limit certyfikatów po jego stronie się wyczerpał. Zwolnij wtedy limit po stronie KSeF i połącz organizację ponownie.
- Status faktury **„Faktura wysłana do KSeF”** oznacza, że KSeF przyjął fakturę i nadał jej numer KSeF.
- Status faktury **„Faktura w trakcie wysyłania”** oznacza, że wysyłka faktury trwa, a KSeF jeszcze nie potwierdził jej numerem. Poczekaj na zakończenie wysyłki: fakturę przyjętą zmienisz już tylko korektą.
- Status faktury **„Wysyłka do KSeF nie powiodła się”** oznacza, że próba wysyłki się nie powiodła. Otwórz wtedy „Szczegóły techniczne” na stronie podsumowania i sprawdź powód.
- Zwykła faktura wystawiona online wraca po niepowodzeniu do wersji roboczej bez numeru. Popraw wtedy jej dane przyciskiem „Popraw i wystaw ponownie” i wystaw ją jeszcze raz.
- Korekta wystawiona online, także anulująca fakturę, jest po nieudanej wysyłce usuwana. Faktura korygowana zostaje bez zmian, więc nadal obowiązuje, a korektę wystawiasz od nowa.
- Status faktury **„Faktura wystawiona offline”** oznacza, że faktura offline24 zachowuje własny numer do czasu, aż KSeF ją przyjmie.
- Gdy wysyłka faktury offline24 się nie powiodła, wyślij ją ponownie przyciskiem „Wyślij ponownie do KSeF”. Kody, które nabywca już dostał, nadal działają.
- Komunikat **„Faktura jest zablokowana. Edycja będzie dostępna po zakończeniu wysyłki do KSeF.”** dotyczy faktury w trakcie wysyłki. Poczekaj na zakończenie wysyłki.
- Komunikat **„Faktura wystawiona poza KSeF — nie można jej edytować ani korygować.”** dotyczy numerowanej faktury bez numeru KSeF i bez trybu offline. Takiej faktury nie edytuj i nie koryguj w Firmowidzie.
- Komunikat **„Faktura została wystawiona offline. Skorygujesz ją, gdy KSeF ją przyjmie.”** dotyczy faktury offline24, która czeka na numer KSeF. Poczekaj na przyjęcie faktury przez KSeF przed tworzeniem korekty.
- **„Pobierz faktury z KSeF”** to przycisk ręcznego pobrania na stronie `/ustawienia/ksef`.
- **„Trwa pobieranie faktur”** to ten sam przycisk, zablokowany na czas trwającego pobrania. Poczekaj na koniec pobierania.

## Powody odrzucenia faktury

Kod z pola `error_code`, co znaczy i co zrobić. Dokładną przyczynę podają `error_details`, a gdy są puste, `error_description`. Przy kodach 440 i 550 oba pola są puste.

Jak ponowić wysyłkę, zależy od faktury:

- **Zwykła faktura online** wróciła do szkicu: popraw ją i wystaw przyciskiem „Popraw i wystaw ponownie”.
- **Korekta online** została usunięta: wystaw ją od nowa.
- **Faktura albo korekta offline24** zachowuje numer i treść: użyj przycisku „Wyślij ponownie do KSeF”, chyba że powodem jest kod 21166 albo 21167. Ponowna wysyłka nie zmienia danych, więc nie naprawi błędu w samych danych, na przykład złego NIP-u.

Co znaczą kody:

- **450, błąd weryfikacji semantyki dokumentu:** KSeF sprawdził treść faktury i znalazł w niej błąd. Dane do poprawienia wskazują szczegóły. KSeF odrzuca między innymi NIP sprzedawcy, nabywcy albo podmiotu trzeciego z błędną sumą kontrolną oraz datę wystawienia późniejszą niż dzień przyjęcia faktury.
- **440, duplikat faktury:** KSeF ma już fakturę z tym samym NIP-em sprzedawcy, rodzajem i numerem. Tę kombinację pamięta przez 10 pełnych lat od końca roku wystawienia. Istniejący dokument wskazuje `duplicate_of_ksef_number`. Zwykłą fakturę wystaw pod innym, wolnym numerem. Faktura offline24 zachowuje numer, więc najpierw sprawdź w KSeF wskazany dokument.
- **410, nieprawidłowy zakres uprawnień:** token albo certyfikat, którym połączono firmę, nie ma prawa wystawiać faktur. Dane faktury są w porządku. Administrator nadaje to uprawnienie w KSeF, łączy firmę ponownie na `/ustawienia/ksef`, a potem wysyłasz fakturę jeszcze raz.
- **415, brak możliwości wysyłania faktury z załącznikiem:** Firmowid wysyła faktury bez załącznika, więc taka próba nie powinna się zdarzyć. Zgłoś błąd Firmowidowi z numerem faktury.
- **430 i 435, błąd weryfikacji albo odszyfrowania pliku, 405, błąd sesji, oraz 500, nieznany błąd:** to problem techniczny, a nie błąd w danych faktury. Wyślij fakturę ponownie, a gdy błąd wraca, zgłoś go Firmowidowi z numerem sesji z pola `session_reference`.
- **550, przetwarzanie anulowane przez KSeF:** to problem po stronie KSeF. Przy `will_retry` równym prawda aplikacja wyśle fakturę sama. Gdy żadna z trzech ponownych wysyłek się nie uda, wyślij ją ponownie później.
- **21166 i 21167, odmowa korekty technicznej faktury offline24:** faktura ma już korektę techniczną albo KSeF jednak przyjął jej pierwotną wersję. Nie wysyłaj jej kolejny raz, tylko sprawdź w KSeF, czy tam jest.
- **Brak kodu i wynik `failed`:** KSeF nie ocenił faktury, na przykład nie odpowiadał albo połączenie wygasło. Sprawdź połączenie z KSeF i wyślij fakturę ponownie. Gdy przy działającym połączeniu błąd wraca, zgłoś go Firmowidowi z numerem faktury.

## Co dzieje się samo

- Aplikacja zapisuje zakończone próby wysyłki faktury do KSeF: kiedy ją wysłano, z jakim wynikiem i z jakim błędem. Historia zostaje też po udanej ponownej wysyłce.
- Aplikacja pobiera faktury z KSeF co dwie godziny, o pełnych godzinach czasu polskiego, dla każdej połączonej organizacji.
- Pierwsze pobranie importuje historię od 1 lutego 2026 roku.
- Pobranie idzie dalej oknami co najwyżej 90-dniowymi, bo KSeF odmawia eksportu dłuższego niż 100 dni.
- Faktury kosztowe pobierają się jako dokumenty, w których organizacja jest nabywcą, a faktury sprzedażowe jako dokumenty organizacji jako sprzedawcy.
- Podmiot trzeci z Polski bez identyfikatora na fakturze z KSeF aplikacja zapisuje jako osobę tylko wtedy, gdy jego rola może należeć do osoby; w pozostałych rolach podmiot zachowuje całą nazwę jako jednostka.
- Wysyłka faktury online próbuje się co najwyżej trzy razy.
- Wysyłka faktury offline24 próbuje się co najwyżej 200 razy, a przerwy między próbami rosną aż do godziny.
- Aplikacja sprawdza oczekującą fakturę co 10 sekund przez pierwsze 360 sprawdzeń, a potem sprawdza ją raz na godzinę.
- Gdy KSeF anuluje przetwarzanie po swojej stronie, aplikacja wysyła fakturę ponownie, co najwyżej trzy razy po minucie.
- Certyfikat logowania, wgrany albo wygenerowany przez Firmowid, odnawia się sam w tle, gdy do jego wygaśnięcia zostaje co najwyżej 30 dni.
- Połączenie tokenem nie odnawia się samo. Token wytworzony przed 1 stycznia 2027 roku jest ważny do 30 listopada 2027 roku, a wytworzony od 1 stycznia do 30 września 2027 roku przez 90 dni (Dz.U. z 2026 r. poz. 1771).
- Token wytworzony między 8 listopada a 31 grudnia 2026 roku KSeF może odrzucić już po 90 dniach, bo tak podaje specyfikacja jego API.
- Certyfikat Offline odnawia się sam, gdy do jego wygaśnięcia zostaje co najwyżej 30 dni i połączenie logowania jeszcze nie wygasło.
- Po włączeniu trybu offline24 aplikacja pobiera certyfikat Offline w tle i pokazuje tekst „Firmowid pobiera certyfikat Offline z KSeF”.
- Powiadomienia o fakturach kosztowych z KSeF budują się w dni robocze o 09:00 i o 15:00 czasu polskiego.
- Powiadomienie obejmuje faktury kosztowe zapisane w KSeF w ostatnich siedmiu dniach i jeszcze nieobjęte żadnym powiadomieniem.
- E-mail z powiadomieniem trafia do aktywnych administratorów, gdy plan zawiera tę funkcję, a przez pierwsze 60 dni organizacji na każdym planie.
- Po tych 60 dniach organizacja bez tej funkcji dostaje jeszcze jeden, ostatni e-mail. Kolejne powiadomienia zapisują się i nie zostaną wysłane.
- Faktura sprzedażowa z KSeF, której aplikacja nie potrafi zapisać, nie wstrzymuje zapisu pozostałych faktur.
- Następne pobranie zaczyna się od daty najstarszej pominiętej faktury, więc naprawiona faktura zapisuje się przy kolejnym pobraniu.
- Gdy ponowna wysyłka trafia w KSeF na duplikat, KSeF przyjmuje istniejący dokument jako tę samą fakturę, gdy dokumenty różnią się wyłącznie danymi wytworzenia.
- Kody QR faktury offline24 przy ponownej wysyłce po odrzuceniu technicznym prowadzą do dokumentu korygującego, a kody przekazane nabywcy nadal działają.

## Czego aplikacja nie robi

- Aplikacja nie pobiera urzędowego poświadczenia odbioru (UPO) i nie przechowuje takiego pliku, a obecność numeru KSeF przy fakturze potwierdza przyjęcie jej przez KSeF.
- Przez czat asystenta nie połączysz organizacji z KSeF ani nie wprowadzisz tokenu czy plików certyfikatu.
- Aplikacja nie pokazuje, czy połączenie prowadzi do środowiska testowego, czy produkcyjnego KSeF.
- Po rozłączeniu aplikacja nie wystawi nowej faktury. Wystawienie faktury wymaga aktywnego połączenia z KSeF.
- Faktury z numerem KSeF aplikacja nie pozwala edytować ani usuwać.
- Aplikacja nie usuwa faktury wystawionej w trybie offline24.
- Aplikacja nie pobiera faktur z KSeF na żądanie z czatu asystenta. Ręczne pobranie zaczyna się przyciskiem „Pobierz faktury z KSeF” na stronie `/ustawienia/ksef` i może je wykonać tylko administrator.

## Jak odpowiadać

- Pytanie o aktualność danych z KSeF: wywołaj narzędzie `get_ksef_connection_status` i oprzyj odpowiedź na polu `status`, polu `auth_method` i polu `expires_on`. Bez zapisanych danych logowania wynik nie zawiera tych dwóch ostatnich. Narzędzie działa bezpośrednio i w skrypcie `run_script`.
- Pole `data_freshness` narzędzia `get_ksef_connection_status` ma zawsze wartość `unknown`, więc nie dowodzi świeżości pobranych faktur. Kiedy ostatnio pobrano faktury kosztowe, mówi księgowości i administratorowi pole `ksef` narzędzia `get_company_brief`.
- Pytanie o świeżo wystawioną fakturę: wywołaj narzędzie bezpośrednie `wait_for_ksef_submissions` z identyfikatorami faktur, a odpowiedź oprzyj na polach `status`, `ksef_number` i `error`.
- Narzędzie `wait_for_ksef_submissions` czeka co najwyżej trzy minuty, a status `submitting` po tym czasie nie jest błędem.
- Narzędzia `wait_for_ksef_submissions` nie wywołuj wewnątrz skryptu.
- Pytanie o powód odrzucenia albo historię wysyłki: w skrypcie `run_script` użyj operacji `list_sales_invoice_ksef_submissions` z identyfikatorem faktury w `ids`. Podaj powód z ostatniej próby w `ksef_submissions`, wyjaśnij go według kodu z części „Powody odrzucenia faktury” i powiedz, co zrobić. Gdy ostatnia próba ma `will_retry` prawdziwe, aplikacja ponowi wysyłkę sama, więc powiedz to zamiast zachęcać do ręcznej ponownej wysyłki.
- Odrzucona faktura online jest szkicem bez numeru. Gdy użytkownik podaje jej dawny numer, wywołaj tę operację bez `ids`, z `all: true`, i znajdź w skrypcie próbę z tym numerem w polu `invoice_number`.
- Pytanie o odrzuconą korektę: gdy aplikacja ją usunęła, jej próby są przy fakturze korygowanej, w polu `deleted_correction_ksef_submissions`. Korekta offline24 zostaje, więc jej próby są przy niej samej: podaj w `ids` identyfikator korekty, a nie faktury korygowanej.
- Pusta historia nie znaczy, że faktury nie wysyłano. Prób sprzed 23 grudnia 2026 może w niej nie być: sprawdź wtedy pole `error` z narzędzia bezpośredniego `wait_for_ksef_submissions`.
- Pułapka: pole `error` zwraca komunikat po polsku dla walidacji, duplikatu, braku połączenia i braku potwierdzenia, a szczegóły KSeF mogą zostać po angielsku.
- Pytanie o listę odrzuconych albo wysyłanych faktur: w skrypcie `run_script` użyj operacji `list_sales_invoice_records` i odfiltruj wyniki po polu `ksef_submission_status`.
- Pułapka: argument `submission` operacji `list_sales_invoices` przyjmuje tylko `draft` i `confirmed` po numerze faktury, więc nie filtruje po statusie KSeF.
- Operacji `list_sales_invoices`, `get_sales_invoice` i `list_cost_invoices` nie wywołuj w skrypcie; używaj wersji `list_sales_invoice_records` i `list_cost_invoice_records`.
- Pytanie o numer KSeF: decyduje obecność pola `ksef_number`, a nie sam numer faktury nadawany przez Firmowid.
- Pytanie o możliwość edycji: decyduje powód niedostępności edycji, a szczególnie `locked_at` przy wysyłanej fakturze oraz brak numeru KSeF przy fakturze numerowanej.
- Pytanie o pobraną fakturę kosztową: w skrypcie `run_script` użyj operacji `list_cost_invoice_records` i sprawdź pola `ksef_number`, `ksef_permanent_storage_date` oraz `ksef_downloaded_at`.
- Pytanie o fakturę z KSeF niewidoczną na liście: w skrypcie `run_script` użyj operacji `list_skipped_ksef_sales_invoices` i dopasuj wpis po polu `ksef_number`.
- Pułapka: pole `reason` wpisu pominiętej faktury jest techniczne i służy inżynierom, więc wyjaśnij użytkownikowi skutek, a nie cytuj go jako instrukcji.
- Pominięta faktura nie jest fakturą sprzedaży w Firmowid, dopóki kolejne pobranie jej nie zapisze.
- Pytanie o tryb offline24: w skrypcie `run_script` użyj operacji `get_ksef_offline_certificate` i oprzyj odpowiedź na polach `enabled`, `expires_on` oraz `requested_at`.
- Operacja `get_ksef_offline_certificate` wymaga roli administratora organizacji, a pusty wynik oznacza, że aplikacja nigdy nie zamawiała certyfikatu Offline.
- Tryb offline24 działa tylko wtedy, gdy pole `enabled` ma wartość prawdziwą, a data `expires_on` nie jest wcześniejsza niż dziś.
- Ustawione pole `requested_at` oznacza wystawianie albo odnawianie certyfikatu Offline w tle.
- Pytanie o awarię KSeF albo termin dosłania faktury: wywołaj narzędzie `get_ksef_outage_status` z datą wystawienia w `issue_date` i podaj dzień z `last_day_to_send`, a gdy jest `other_case`, oba dni z warunkiem. `no_outage_now` nie dowodzi, że KSeF działa.
- Pytanie o kody QR faktury offline: kod nabywcy niesie skrót zamrożonego dokumentu, a kod wystawcy niesie podpis certyfikatem Offline.
- Pytanie o powiadomienia o fakturach kosztowych: w skrypcie `run_script` użyj operacji `list_ksef_invoice_digests` i sprawdź pola `delivered_at` oraz `invoice_count`.
- Pole `delivered_at` puste oznacza powiadomienie zapisane, ale niewysłane, a nie błąd pobierania faktur. Bez tej funkcji w planie nie obiecuj wysyłki.
- Pytanie o przyczynę braku korekty: wylistuj wcześniejsze korekty jako osobne dokumenty. Kolejna korekta jest możliwa dopiero, gdy wcześniejsza korekta ma pole `ksef_number`.
- Pytanie o lukę w numeracji po odrzuceniu: zwykła faktura wraca do szkicu bez numeru, więc jej numer może zostać użyty ponownie. Luka powstaje tylko wtedy, gdy w międzyczasie wystawiono fakturę z wyższym numerem.
- Pytanie o to, komu wolno połączyć KSeF: decyduje rola administratora organizacji, a nie rola fakturowanie, księgowość ani wystawianie faktur.
- Pytanie o to, co widzi rola fakturowanie: może ona przez asystenta sprawdzić status połączenia i widzi pominięte faktury w skrzynce, ale nie zmienia połączenia ani trybu offline24.
- Rola księgowość może przez asystenta sprawdzić powiadomienia o fakturach kosztowych z KSeF, ale połączenie zmienia wyłącznie administrator.
- Pytanie o rozłączenie: rozłączenie unieważnia bieżącą sesję, usuwa zapisane dane logowania i odwołuje oczekujące zadania sesji, certyfikatu i pobierania faktur.
- Fakturę, którą KSeF już przetwarza, aplikacja potwierdzi dopiero po ponownym połączeniu. Niewysłana faktura online wraca po rozłączeniu do szkicu, a niewysłana korekta jest usuwana.
- Pytanie o środowisko KSeF: żadne narzędzie asystenta nie zwraca środowiska, więc nie rozróżniaj faktury testowej od produkcyjnej.

## Jak to zrobić

- Podłączyć KSeF tokenem: wejdź na `/ustawienia/ksef`, wybierz „Token”, wklej token i kliknij „Połącz z KSeF” jako administrator.
- Podłączyć KSeF Profilem Zaufanym: wejdź na `/ustawienia/ksef`, kliknij „Pobierz wniosek”, podpisz go Profilem Zaufanym albo podpisem kwalifikowanym, wgraj podpisany plik i kliknij „Wyślij plik” jako administrator.
- Podłączyć KSeF certyfikatem: wejdź na `/ustawienia/ksef`, wgraj certyfikat i klucz prywatny wraz z hasłem klucza i kliknij „Wyślij certyfikat” jako administrator.
- Rozłączyć KSeF: wejdź na `/ustawienia/ksef`, kliknij „Rozłącz”, a potem w oknie „Potwierdź rozłączenie” kliknij ponownie „Rozłącz” jako administrator.
- Włączyć tryb offline24: wejdź na `/ustawienia/ksef` i kliknij „Włącz” przy „Trybie offline24” jako administrator połączony certyfikatem. Wyłączysz go przyciskiem „Wyłącz”.
- Pobrać faktury ręcznie: wejdź na `/ustawienia/ksef` i kliknij „Pobierz faktury z KSeF” jako administrator.
- Wysłać fakturę offline ponownie: otwórz stronę podsumowania faktury i kliknij „Wyślij ponownie do KSeF” (po niepowodzeniu wysyłki).
- Poprawić odrzuconą fakturę online: otwórz stronę podsumowania i kliknij „Popraw i wystaw ponownie” (gdy faktura wróciła do szkicu bez numeru).
- Sprawdzić pominiętą fakturę: wejdź na `/skrzynka` i otwórz pozycję z numerem i kupującym pominiętej faktury. Pozycję widzą osoby z rolą fakturowanie, księgowość i administrator.
