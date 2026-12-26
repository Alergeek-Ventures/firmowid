---
name: analiza-i-podatki
description: "Podsumowanie i Trendy analizy: które wpisy liczą się do sum, miesiące domknięte, kategorie i przypisania, waluty, projekty, pensje oraz prognozy VAT, CIT, PIT i ZUS."
sources:
  - lib/firmowid/analysis/analysis.ex
  - lib/firmowid/analysis/category_review.ex
  - lib/firmowid/analysis/category_totals.ex
  - lib/firmowid/analysis/actions/list_entries.ex
  - lib/firmowid/analysis/actions/list_months.ex
  - lib/firmowid/analysis/industry_template.ex
  - lib/firmowid/analysis/project_profitability.ex
  - lib/firmowid/analysis/own_accounts.ex
  - lib/firmowid_web/analysis/views/dashboard.ex
  - lib/firmowid_web/analysis/components/project_switcher.ex
  - lib/firmowid_web/analysis/components/entry_categories.ex
  - lib/firmowid_web/analysis/components/period_details.ex
  - lib/firmowid/taxes/taxes.ex
  - lib/firmowid/taxes/tax_year/actions/forecast.ex
  - lib/firmowid/taxes/tax_year/actions/payments_of_month.ex
  - lib/firmowid/taxes/forecast/period.ex
  - lib/firmowid/ai_tools.ex
  - config/config.exs
---

## Gdzie to jest

- Ekran „Analiza” jest pod adresem /analiza i bez parametru trybu trendów otwiera widok „Podsumowanie”.
- Wybierak „Okres” ustawia pierwszy i ostatni miesiąc; zakres dłuższy niż 36 miesięcy jest obcinany od najstarszych. „Ten rok” wraca do bieżącego roku.
- Podsumowanie pokazuje zdanie i pasek ze 100 zł oraz kolumny „Koszty” i „Przychody” według kategorii i kontrahentów.
- Przycisk „Sprawdź kategorie” otwiera przegląd kategorii kontrahentów w Podsumowaniu.
- Trendy pokazują wykres wyniku miesięcznego i tabelę „Miesiąc po miesiącu”, której wiersz „Razem” sumuje wyłącznie miesiące domknięte okresu.
- Przełącznik przy „Podsumowanie” i „Trendy” zawęża oba widoki naraz do projektu, własnej kategorii, „Firma” albo „Podatki”; funkcje firmy liczą się w „Firma”. „Cała firma” usuwa zawężenie.
- Kliknięcie domkniętego miesiąca w Trendach całej firmy (nie po zawężeniu) otwiera Podsumowanie zawężone do tego miesiąca.
- Przy przelewie z przypisaniem do projektu, firmy albo podatków odnośnik „Zobacz w analizie” otwiera Podsumowanie miesiąca księgowania zawężone do tych przypisań jego faktur albo przelewu; bez takiego przypisania odnośnika nie ma.
- Dla ról „księgowość” i „admin” menu kontrahenta przy kategorii w Podsumowaniu pokazuje sekcję „Dokumenty”: do trzech największych dokumentów z pokazanych miesięcy, a przycisk „Pokaż wszystkie (liczba)” rozwija pozostałe. Każdy dokument otwiera swoją fakturę albo przelew, a powrót prowadzi do analizy.
- Gdy adres określa kilka zawężeń naraz, przycisk przełącznika pokazuje pierwsze z nich i liczbę pozostałych.
- Po zawężeniu bez wpisów ani nieopłaconych faktur objętych zawężeniem w pokazanych miesiącach aplikacja zamiast liczb pokazuje informację o ich braku.
- Ustawienia podatkowe są w ustawieniach firmy pod adresem /ustawienia, w karcie „Podatki i ZUS”, osobno dla każdego roku.

## Statusy i co znaczą

- **Niedomknięty** oznacza miesiąc niezakończony albo z więcej niż dwiema fakturami czekającymi na zapłatę.
- Miesiąc staje się domknięty po zakończeniu, gdy zostanie co najwyżej dwie jego nieopłacone faktury.
- **Brak wpisów** oznacza domknięty miesiąc bez przychodów i kosztów oraz bez nieopłaconych faktur; po zawężeniu liczą się tylko wybrane kategorie.
- Komunikat „Poza sumą: nieopłacone faktury …” oznacza kwotę faktur czekających na zapłatę, która nie weszła do wyniku.
- **Do przypisania** oznacza grupę bez kategorii branżowej pokazaną osobie, która może edytować kategorie.
- **Bez kategorii** oznacza grupę bez kategorii branżowej pokazaną osobie bez prawa edycji i w legendzie paska.
- **Zatwierdzone** oznacza regułę właściciela, która decyduje o wpisach kontrahenta po tej samej stronie, także przyszłych.
- Powód „Twój wybór” oznacza kategorię wybraną przez właściciela.
- Powód „Wynagrodzenie, ZUS lub podatek” oznacza pewny sygnał przelewu wynagrodzenia, składek ZUS albo podatku.
- Powód „Z dokumentu: …” albo „Na podstawie nazwy kontrahenta” oznacza propozycję klasyfikatora.
- Powód „Brak propozycji; wybierz kategorię” oznacza grupę czekającą na wybór.
- Kategorie kosztów to „Towary i surowce”, „Podwykonawcy”, „Wynagrodzenia i ZUS”, „Lokal i media”, „Oprogramowanie i IT”, „Marketing”, „Usługi zewnętrzne”, „Opłaty i prowizje”, „Transport i paliwo”, „Wyposażenie i materiały biurowe”, „Podatki” oraz „Pozostałe koszty”.
- Kategorie przychodów zależą od branży i obejmują „Sprzedaż”, „Sprzedaż na miejscu”, „Platformy dostaw”, „Catering i eventy”, „Sprzedaż w sklepie”, „Sprzedaż online” oraz „Pozostałe przychody”.
- **Firma** oznacza udział ogólny firmy.
- Funkcja firmy ma osobny udział kosztu wspólnego, ale liczy się razem z firmą w sumach tylko firmy.
- **Podatki** oznacza udział osobny od firmy i projektów.
- **Pominięte** oznacza wpis wyłączony z sum, ale widoczny na listach.
- **Bez przypisania** oznacza wpis liczony tylko w całej firmie, bez firmy, podatków, pominięcia i projektu.

## Co dzieje się samo

- Do sum wchodzą faktury z dopasowanym przelewem spoza własnych kont firmy.
- Do sum wchodzi też faktura z oczekiwaną płatnością albo oznaczeniem pomijającym fakturowanie.
- Do sum wchodzą przelewy pominięte i niedopasowane spoza własnych kont oraz przelewy przypięte do wynagrodzeń, a faktura bez tych warunków nie wchodzi do wyniku.
- Samodzielny przelew między własnymi kontami nie wchodzi do przychodów ani kosztów, także gdy własne konto jest rozpoznane tylko po nazwie firmy.
- Faktura liczy się w miesiącu sprzedaży, samotny przelew w miesiącu księgowania, a wynagrodzenie w miesiącu wynagrodzenia.
- Kwoty obce są przeliczane kursem z dnia wpisu, nie późniejszym niż dzisiaj, a brak kursu przerywa liczenie.
- Kilka projektów wpisu dzieli jego kwotę po równo albo według ustalonych procentów; resztowe grosze trafiają do największych reszt.
- Pensja dzieli się według sekund czasu pracy z miesiąca wynagrodzenia, a bez takiego czasu trafia w całości do firmy.
- Wynagrodzenie, przelew na konto ZUS płatnika i przelew na mikrorachunek podatkowy dostają kategorię pewną bez klasyfikatora.
- Kategorię kontrahenta ustala kolejno reguła właściciela, sygnał pewny, klasyfikator albo brak kategorii.
- Kontrahentów łączą wspólny numer z faktur, nazwy z dopasowanych przelewów i konta tylko z jego faktur.
- Klasyfikator działa co godzinę o minucie 45 czasu polskiego dla bieżącego i poprzedniego roku w firmach używających analizy.
- Klasyfikator widzi branżę, opis do 500 znaków, kwotę, nazwę kontrahenta i jego działalność z rejestrów przy numerze z faktury.
- Pewność co najmniej 0,85 jest prawie pewna, od 0,6 dość pewna, a poniżej 0,6 to zgadywanie.
- Co godzinę aplikacja nadaje projekt klienta wydanym fakturom sprzedaży bez przypisania.
- Nadanie działa w firmach używających analizy, gdy co najmniej dwie faktury klienta oznaczył ręcznie człowiek i każda ma wyłącznie ten sam projekt.
- Otwarcie Podsumowania przez osobę z rolą „księgowość” albo „admin” kolejkuje klasyfikację wpisów bez kategorii.
- Poprawienie propozycji regułą właściciela odświeża propozycje w tle.
- Jeden miesiąc porównuje się z miesiącem poprzednim, a wiele miesięcy z tymi samymi miesiącami rok wcześniej.
- Porównanie znika bez dodatniego przychodu w okresie porównawczym.
- Okres co najmniej czterech domkniętych miesięcy pokazuje także ostatnie trzy miesiące.
- Przy jednym wybranym miesiącu dopisek „zwykle” oznacza średnią pozostałych domkniętych miesięcy.
- Zmiana poniżej 10 procent albo różnica poniżej 2 procent sumy kolumny jest traktowana jak szum.
- Przy dodatnim przychodzie i wyniku kwoty kosztów i reszty ze 100 zł sumują się do 100.
- Przy wyniku zerowym albo ujemnym każda pozycja jest zaokrąglana osobno.
- Prognoza podatków zapisuje oczekiwane płatności codziennie o 5:10 czasu polskiego.
- Około minutę po zmianie danych aplikacja przelicza prognozę, a po zapisaniu roku podatkowego zaraz.
- Horyzont sięga końca drugiego miesiąca po dzisiejszym.
- Okresy po horyzoncie liczą tylko istniejące dokumenty.
- Bieżący miesiąc dostaje typową resztę miesiąca, a kolejne miesiące typowy miesiąc.
- Obie wartości są medianą z trzech poprzednich miesięcy dla każdej strony.
- Gdy prognozy z trzech ostatnich okresów objętych historią banku rozmijają się z wpłatami bardziej niż 1,5 raza, dokumenty nie oddają wpłat.
- Okres jeszcze przed terminem, w horyzoncie prognozy i z kwotą rozmijającą się z medianą wpłat bardziej niż 1,5 raza dostaje tę medianę zamiast kwoty z dokumentów.
- Rok bez ustawień używa ostatniego zapisanego wcześniejszego roku.
- Bez żadnego roku CIT, PIT i ZUS pochodzą z wpłat, a VAT z dokumentów według podpowiedzianego okresu, z taką samą korektą wpłatami. Bez podpowiedzi VAT też pochodzi z wpłat.
- Nadwyżka VAT przechodzi dalej po odjęciu zwrotu z urzędu.
- Rok zaczyna bez nadwyżki z poprzedniego roku.
- CIT i PIT liczy się narastająco od 1 stycznia: podatek do końca okresu minus wcześniejsze zaliczki, nie poniżej 0 zł.
- Strata obniża późniejsze zaliczki.

## Czego aplikacja nie robi

- Ekran „Analiza” nie ma eksportu podsumowania ani trendów do pliku.
- Analiza nie wlicza nieopłaconych faktur do wyniku. Kwoty niedomkniętego miesiąca pokazuje tylko jego Podsumowanie, otwierane osobnym odnośnikiem.
- Po zawężeniu kwoty nieopłaconych faktur nie pokazują udziałów spoza zawężenia ani wpisów bez przypisania.
- Trendy jednego projektu nie doliczają kosztów firmy ani podatków według godzin pracy.
- Funkcje firmy nie mają osobnego wyniku projektu w Trendach.
- Prognoza podatków nie jest deklaracją ani księgowym wyliczeniem zobowiązania.
- Prognoza nie przelicza scenariusza ze zmienionymi ustawieniami, dopóki admin nie zapisze roku podatkowego, i nie liczy CIT z dokumentów przy zaliczkach uproszczonych.
- Prognoza CIT i PIT nie uwzględnia amortyzacji, ulg ani strat lat ubiegłych.
- Prognoza nie wyłącza kosztów niestanowiących kosztów uzyskania przychodu.
- W VAT prognoza nie uwzględnia sprzedaży bez faktur, zakupów z odwrotnym obciążeniem ani ulgi na złe długi.
- Faktura kosztowa bez kwoty VAT nie daje naliczonego VAT i w CIT liczy się brutto.
- Przychód z przelewu bez faktury prognoza liczy brutto tylko wtedy, gdy przelew jest pominięty, a jego kategoria przychodów jest inna niż „Pozostałe przychody”, więc zawyża przychód podatnika VAT.
- Własnej kategorii nie usuniesz ani nie zmienisz jej koloru.
- Asystent nie uruchamia klasyfikatora.

## Jak odpowiadać

- Pytanie o przychody, koszty albo wynik całej firmy w miesiącach: tylko w `run_script` użyj `list_analysis_months`. Podaje te same kwoty co Trendy, a `closed` mówi, które miesiące są domknięte.
- Pytanie o sumę za okres: użyj `list_analysis_entries` i zsumuj `amount_pln` wpisów domkniętych miesięcy. Sumę miesiąca niedomkniętego podaj osobno i zaznacz, że może się zmienić.
- Pytanie o zmianę kategorii lub projektu w miesiącach albo o porównanie kategorii lub projektów: zsumuj `amount_pln` w `run_script`, koszty jako liczby dodatnie, i pokaż wykres. Miesiąc niedomknięty zostaje na nim bez słupka, tak jak w Trendach.
- Pytanie o dłuższy okres: `list_analysis_entries` przyjmuje najwyżej 12 całych miesięcy, więc dziel go na kolejne wywołania.
- Pytanie o miesiąc wpisu: rozstrzyga pole `month`.
- Pytanie o walutę oryginalną: sumuj `amount` osobno per `currency`, narzędzia tego nie robią.
- Pytanie o wpis pominięty: `internal` równe prawdzie oznacza puste `amount_pln`.
- Pytanie o niesklasyfikowane: puste `category` to brak kategorii branżowej, co innego niż `allocation` rodzaju `unassigned`.
- Pytanie o kategorię i źródło: rozstrzygają `category` i `category_source` (właściciel, reguła albo klasyfikator).
- Pytanie o alternatywy klasyfikatora: tylko w `run_script` użyj `list_entry_categories` i pola `probabilities` dla `entity_type` i `resource_id`.
- Pytanie o powód klasyfikatora: narzędzia wpisów nie podają powodu z dokumentu; nie wymyślaj go.
- Pytanie o regułę kontrahenta: tylko w `run_script` użyj `list_counterparty_categories`, a `category` działa też dla przyszłych wpisów.
- Pytanie o podział wpisu: `allocation` podaje udziały `amount_pln` rodzajów `project`, `shared_cost`, `company`, `taxes` albo `unassigned`. `shared_cost` to tag z `overhead` równym prawdzie.
- Pytanie o tagi wpisu: tylko w `run_script` użyj `list_entity_tags`, a `assignment_source` rozróżnia tag ręczny i nadany przez Firmowid.
- Pytanie o nieobecny przelew własny albo fakturę spoza sumy: brak wpisu nie dowodzi braku przelewu.
- Faktura bez przelewu spoza własnych kont, bez `expected_transactions` i bez `skip_invoicing` nie występuje w `list_analysis_entries`.
- Pytanie o pensję w projekcie: `allocation` wynika z czasu pracy, a przelewów wynagrodzeń nie tagujesz ręcznie.
- Pytanie o wynik projektu z Trendów: sumuj wyłącznie udziały bezpośrednie projektu, bez kosztów firmy, kosztów wspólnych, podatków i `unassigned`.
- Pytanie o nieopłacone faktury: `list_analysis_entries` nie podaje ich sum; „Nieopłacone przychody” i „Nieopłacone wydatki” pochodzą z ekranu analizy, a dla całej firmy w miesiącach podaje je w `run_script` `list_analysis_months` jako `unpaid_income` i `unpaid_costs`.
- Pytanie o zmianę wpisu na firmę, podatki albo pominięcie: użyj `set_analysis_entry_category` z `entity_type`, `id` jako `resource_id` i `kind` (`company`, `taxes`, `internal`).
- Przypisanie wpisu do projektów: `set_analysis_entry_project_tags` z tagami z `list_analysis_tags` zastępuje wszystkie kategorie wpisu. Kwotę dzieli po równo albo w proporcji `weights`: procentów lub sum brutto pozycji.
- Prośba o podział według pozycji: przeczytaj je z `list_sales_invoice_items` albo z `items_list` w `list_cost_invoice_records`, zaproponuj ich projekty i procenty, a o pozycje wspólne i niejasne zapytaj.
- Prośba o kategorię branżową kontrahentów: użyj raz `confirm_counterparty_categories` dla wszystkich; cofa ją `forget_counterparty_categories`. Działa dla kontrahentów z bieżącego i poprzedniego roku.
- Prośba o własną kategorię: `create_analysis_tag` ją dodaje, `rename_analysis_tag` zmienia nazwę, a `set_analysis_tag_overhead` robi z niej funkcję firmy albo zwykłą kategorię. Nazwę kategorii projektu zmienia tylko zmiana nazwy projektu.
- Zapisy wpisów analizy i jej kategorii wymagają roli „księgowość” albo „admin”.
- Pytanie o wyczyszczenie wpisu: pusta lista `tag_definition_ids` w `set_analysis_entry_project_tags` zostawia wpis jako `unassigned`.
- Ustawienia podatkowe czyta `list_tax_years`. Narzędzia `list_tax_years`, `suggest_tax_settings`, `forecast_taxes` i `list_tax_payments` wymagają roli „admin”.
- Pytanie o podpowiedź ustawień: użyj `suggest_tax_settings`, ale propozycja z przelewów staje się ustawieniem dopiero po zapisaniu roku przez admina.
- Prośba admina o zapis ustawień roku: użyj `create_tax_year` dla nowego roku albo `update_tax_year` dla zapisanego, a o brakujące wartości zapytaj.
- Pytanie o prognozę podatków: użyj `forecast_taxes` i wyjaśnij kwotę polami `details`, na przykład `carried_over`, `projected_revenue` albo `typical_payment` (mediana wpłat, która zastąpiła kwotę z dokumentów `documents_amount`).
- Pytanie, ile zostało w miesiącu do zapłaty urzędowi i ZUS albo czy podatek zapłacono: użyj `list_tax_payments`. Kwotę podaj jako „około” w pełnych złotych (`entered_by_hand` dokładnie), a brak przelewu z dniem pobrania.
- Pytanie o kurs waluty: tylko w `run_script` użyj `list_exchange_rates` (plik „faktury-sprzedazowe”).

## Jak to zrobić

- Analiza wymaga roli „fakturowanie”, „księgowość” albo „admin”.
- Role „pracownik” i „wystawianie faktur” są przekierowywane z /analiza do strony głównej.
- Szczegóły domkniętego miesiąca otwierasz kliknięciem w Trendach całej firmy; „Pokaż cały okres” przywraca cały okres.
- Kategorię kontrahenta potwierdzasz, wybierając ją przy nim w Podsumowaniu; wymaga roli „księgowość” albo „admin”.
- Cofasz ją przyciskiem „Cofnij” w powiadomieniu w ciągu 10 sekund, a później przez asystenta.
- Przypisanie wpisu zmieniasz selektorem kategorii przy fakturze albo przelewie, na liście albo w szczegółach; wymaga roli „księgowość” albo „admin”.
- Selektor nie zmienia przelewu wynagrodzenia ani faktury bez przelewu i bez oznaczenia pomijającego fakturowanie.
- Nową kategorię tworzysz opcją „Nowa kategoria” po wpisaniu nowej nazwy; przypisuje się do tego wpisu. Jej nazwę i to, czy jest funkcją firmy, zmienisz tylko przez asystenta.
- Przypisanie czyścisz opcją „Wyczyść kategorie”.
- Selektor pokazuje procenty projektów, ale ustala je tylko asystent: odnośnik „Ustal procenty z asystentem” jest na stronie faktury i przelewu. Dodanie projektu w selektorze przywraca równy podział.
- Ustawienia podatkowe roku zapisuje wyłącznie rola „admin”: przez asystenta, po zatwierdzeniu karty, albo w karcie „Podatki i ZUS” w ustawieniach firmy.
- Nieopłacone kwoty widać po najechaniu na słupek miesiąca w Trendach i pod kolumnami w Podsumowaniu, także po zawężeniu.
