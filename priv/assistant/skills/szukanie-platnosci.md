---
name: szukanie-platnosci
description: "Przeczytaj przed każdym szukaniem przelewu do faktury albo faktur do przelewu, także gdy nie ma ich w propozycjach: raty, jeden przelew za kilka faktur (zbiorcza zapłata), zapłata długo po terminie, inna kwota lub waluta, inny płatnik, zwrot od sprzedawcy."
sources:
  - lib/firmowid/invoicing/actions/transaction_suggestions.ex
  - lib/firmowid/finances/transaction/actions/invoice_suggestions.ex
  - lib/firmowid/invoicing/invoice_matching.ex
  - lib/firmowid/invoicing/payment_proposals.ex
  - lib/firmowid/invoicing/actions/payment_match_refusal.ex
  - lib/firmowid/invoicing/matching/refund.ex
  - lib/firmowid/invoicing/changes/validate_transaction_availability.ex
  - lib/firmowid/invoicing/changes/expect_payment.ex
  - lib/firmowid/finances/transaction.ex
  - lib/firmowid/finances/transaction/calculations.ex
  - lib/firmowid/finances/finances.ex
  - lib/firmowid/invoicing/invoicing.ex
  - lib/firmowid/invoicing/cost_invoice.ex
  - lib/firmowid/invoicing/sales_invoice.ex
  - lib/firmowid/preparations/paradedb_search.ex
  - lib/firmowid/preparations/filter_by_amount.ex
  - lib/firmowid/currencies/currencies.ex
  - lib/firmowid/currencies/converter.ex
  - lib/firmowid/ai_tools.ex
  - lib/firmowid/assistant/operations.ex
---

## Jak odpowiadać

### Jak szukać

Gdy pytanie przychodzi z otwartej faktury albo z otwartego przelewu, ten rekord jest przedmiotem szukania. Nie pytaj ponownie, którego rekordu dotyczy.

Szukaj w skryptach, operacjami `list_transaction_records`, `list_cost_invoice_records` i `list_sales_invoice_records` z `all: true`, a kilka kroków łącz w jednym skrypcie. Argumenty `ids`, `query`, `amount_from`, `amount_to`, `currency` i `merge_corrections` podawaj w `input`. Narzędzia bezpośrednie `list_transactions`, `list_cost_invoices` i `list_sales_invoices` oddają domyślnie tylko 25 rekordów. Zacznij bez dat i bez zawężania stanu rozliczenia. Gdy skrypt zgłosi ponad 5000 rekordów, zawęź kwotą albo rokiem.

1. Odczytaj rekord po `ids`. Kwotą faktury kosztowej jest `effective_amount`, a sprzedażowej `effective_amount_due`.
2. Sprawdź połączenia i propozycje. `suggest_cost_invoice_transactions` i `suggest_sales_invoice_transactions` zwracają wszystkie przelewy już połączone z fakturą (`connected: true`), np. wcześniejsze raty, oraz kandydatów z szerszego okna propozycji (do 60 dni przed wystawieniem przy równej kwocie albo fakturze w tytule, do 180 dni po terminie przy fakturze w tytule, także przy dowolnej kwocie). `suggest_transaction_invoices` zwraca nierozliczone faktury z tego samego okna, a dla wpływu także faktury kosztowe, do których może być zwrotem, nawet zapłacone. Dla przelewu połączonego albo pominiętego nie zwraca nic. Pusty wynik nie kończy szukania.
3. Pilnuj kierunku, porównując `direction` w skrypcie. Fakturę kosztową opłaca wydatek (`expense`), a sprzedażową wpływ (`income`). Przelew w odwrotnym kierunku nie jest zapłatą, choćby zgadzały się kwota i kontrahent; może być zwrotem.
4. Faktury kosztowe szukaj i sumuj z `merge_corrections: true`. Każda jest wtedy raz, a `effective_amount` i filtr kwoty uwzględniają jej korekty. Samą korektę, np. po jej numerze, znajdziesz tylko bez tego argumentu.
5. Filtr kwoty faktur sprzedażowych porównuje `effective_amount`, więc kwotę do zapłaty `effective_amount_due` porównaj w skrypcie. Pomiń szkice, anulowane i zapłacone przy wystawieniu (`is_draft`, `is_cancelled`, `is_paid_on_issue`, `is_paid_advance_correction`).
6. Wpłatę za fakturę zapłaconą przy wystawieniu śledzi oczekiwana płatność. Dla wpływu sprawdź więc też niespełnione (`is_fulfilled`) w `list_expected_transaction_records`, a pasującą połącz przez `connect_expected_transaction_transactions`. Przelewu o dokładnie oczekiwanej kwocie nie łącz z samą fakturą: aplikacja odmówi i odeśle do oczekiwanej płatności, chyba że faktura ma już inny wpływ o tej kwocie. Korekty nie łącz z przelewem; wybierz fakturę, którą koryguje (wyjątek: samodzielna korekta bez faktury pierwotnej).
7. Szukaj numeru bez względu na kwotę. W tytułach przelewów działa `query` z całym numerem albo jego częścią, np. `118/2026` z `FV/118/2026`, a także z numerem KSeF. Faktur po numerze szukaj przez `filter`, np. `{invoice_identifier: {contains: "118/2026"}}`, a dla sprzedażowych przez `invoice_number`. Tak samo działa `ksef_number`. Numer KSeF w tytule przelewu jest dowodem dopasowania tak samo jak numer faktury, choć `query` faktur po numerze KSeF nie szuka.
8. Trafienie to jeszcze nie ten numer: `1/2026` znajdzie też `11/2026`. Zanim uznasz numer za dowód, sprawdź, że tuż przed nim ani tuż po nim nie stoją w tytule albo na fakturze kolejne cyfry.
9. Banki dzielą długie tytuły i gubią łączniki, więc gdy `query` nie znajdzie dokładnie tego numeru, porównaj numer z tytułami w skrypcie po usunięciu z obu spacji, `|` i `-`, bez względu na wielkość liter.
10. Szukaj po rachunku: porównaj same cyfry `effective_account_number` faktury kosztowej i `creditor_account` przelewu. Rachunku nabywcy faktura sprzedażowa nie podaje, więc weź `debtor_account` z przelewów połączonych z jego innymi fakturami.
11. Szukaj po nazwie przez `query`: wyróżniającym słowem, skrótem, inną pisownią i bez polskich znaków, bo `Dębowa` nie znajdzie `DEBOWA`. Płatnikiem albo odbiorcą może być też właściciel, spółka z grupy lub operator płatności.
12. Szukaj po kwocie: `amount_from` i `amount_to` bez znaku, kilka procent wokół kwoty. Dla faktury w obcej walucie szukaj w tej walucie i osobno kwoty przeliczonej na PLN.
13. Kursy ma operacja skryptowa `list_exchange_rates`, ale tylko dla dni zapisanych w Firmowidzie (`cache_date`). `rates` podaje, ile jednostek każdej waluty odpowiada jednej jednostce wspólnej waluty bazowej, więc kwota w PLN to `kwota / rates[waluta] * rates["PLN"]`. Bank mógł użyć innego kursu. Gdy dnia brakuje, powiedz, że kursu nie znasz, i nie zgaduj.
14. Policz sumy w jednej walucie: kilka przelewów może dać kwotę faktury (raty), a kilka faktur jednego kontrahenta kwotę przelewu. Po obu stronach odejmij to, co już połączone. Przelew na 300 zł z połączoną fakturą na 100 zł szuka faktur na 200 zł.

### Co jest dowodem

- Dowody są trzy: kto (rachunek albo nazwa), ile i za co (numer albo okres w tytule). Zaproponuj połączenie, gdy zgadzają się co najmniej dwa. Sama równa kwota nigdy nie wystarcza.
- Inny numer albo okres w tytule przelewu przemawia przeciw dopasowaniu.
- Rachunek przelewu należący do faktur innego sprzedawcy przemawia przeciw dopasowaniu. Firmowid sam takiego przelewu nie łączy, więc zostawia go człowiekowi.
- Parę faktura–przelew, którą ktoś odłączył albo odrzucił w skrzynce lub w rozmowie z asystentem, Firmowid sam nie łączy ponownie i skrzynka jej nie proponuje. Para nadal może widnieć w propozycjach na stronie faktury albo przelewu.
- Przelew połączony już z fakturą (`cost_invoices_join_assoc`, `sales_invoices_join_assoc`) liczy się tylko w części, która zostaje po opłaceniu tamtej faktury. Gdy nic nie zostaje, nie proponuj go, np. sierpniowej opłaty za abonament do faktury za wrzesień.
- Przelewu z wynagrodzeniem, delegacją albo oczekiwaną płatnością aplikacja nie połączy z fakturą. Pominięty przelew połączy.
- Różnicę wyjaśnij korektą, potrąceniem, opłatą bankową, częściową zapłatą albo kursem. Niewyjaśnioną nazwij wprost.

### Co zaproponować

- Znaleziony przelew, także zwrot, pokaż z datą, kontrahentem, tytułem, dowodami i kwotą, a różnicę kwot podaj wśród dowodów. Na końcu zapytaj, czy go połączyć. Gdy użytkownik ma wybrać jednego z kilku kandydatów, wypisz ich listą `- [ ] data | kontrahent | tytuł | dowody | kwota`.
- Dopiero po zgodzie wywołaj `connect_cost_invoice_transactions` albo `connect_sales_invoice_transactions`, a użytkownik zatwierdzi kartę. Raty podaj razem w `transaction_ids`, a przy zbiorczej zapłacie wywołaj narzędzie osobno dla każdej faktury.
- Połączyć przelew z fakturą może tylko rola „księgowość” albo „admin”. Użytkownikowi z rolą „fakturowanie” (`invoicing`) pokaż, co znalazłeś, i powiedz, kto może to połączyć, ale nie pytaj, czy połączyć.
- Gdy przelew pokrywa tylko część faktury, to zanim zapytasz, czy go połączyć, powiedz, ile zostanie do zapłaty. Faktura dostanie status „Częściowo” i nadal czeka na resztę. Przy fakturze sprzedażowej ustaną automatyczne przypomnienia; o resztę przypomni `send_sales_invoice_payment_reminder`.
- Jeden przelew za kilka faktur sprzedażowych: gdy płacący albo użytkownik podał kwoty, przekaż je w `amount`, osobno dla każdej faktury. Wszystkie te wywołania zrób naraz, w jednym planie, żeby użytkownik zatwierdził cały podział jedną kartą. Bez kwot łącz od najstarszego terminu; każda faktura dostanie tyle, ile jeszcze brakuje, a ostatnia resztę przelewu.
- Gdy z przelewu coś zostaje (`overpaid?`, kwota w `unassigned_amount`), to nadpłata: zaproponuj zaliczenie jej na następną nieopłaconą fakturę tego klienta albo zwrot przelewem. Zwrot łączy z nadpłatą użytkownik na stronie przelewu wychodzącego.
- Jeden przelew za kilka faktur kosztowych łącz od najstarszego terminu, bo kwot nie da się podać: każda faktura dostaje tyle, ile jeszcze brakuje, a ostatnia resztę przelewu. Przelewu, z którego nic nie zostało, Firmowid z kolejną fakturą kosztową nie połączy.
- Przelew w innej walucie rozlicza fakturę w całości, bez względu na kwotę. Powiedz to, zanim zapytasz.
- Gdy użytkownik mówi, że proponowany przelew nie dotyczy tej faktury, zaproponuj zapamiętanie tego narzędziem `refuse_payment_match`. Firmowid przestaje wtedy łączyć tę parę i proponować ją w skrzynce, dla całej firmy, a faktura i przelew nadal czekają na dopasowanie. Nie rób tego, gdy użytkownik tylko odkłada decyzję.
- Odrzucenie pary cofa `restore_payment_match`. Gdy zwróci `can_be_proposed` równe fałsz, ktoś wcześniej tę parę odłączył: powiedz, że można ją już połączyć tylko ręcznie albo z asystentem.
- Zwrot od sprzedawcy to wpływ. Firmowid proponuje go, gdy kwota różni się najwyżej o 10%, a sprzedawcę wskazuje nazwa, rachunek albo numer dokumentu w tytule. Szuka od 30 dni przed korektą do 60 dni po terminie zwrotu.
- Propozycję zwrotu pokazują skrzynka i strona przelewu. Strona faktury pokazuje ją tylko wtedy, gdy z fakturą nie połączono żadnego przelewu. Pozostałe zwroty dopasujesz na stronie przelewu. Pominięta faktura propozycji zwrotu nie dostaje.
- Łącząc zwrot, w `connect_cost_invoice_transactions` podaj id faktury pierwotnej (`original_invoice` korekty), a id samej korekty tylko wtedy, gdy Firmowid nie ma faktury pierwotnej.
- Faktury kosztowej z KSeF, która sama wykazuje wcześniejszą nadpłatę większą niż jej kwota, aplikacja nie połączy z żadnym przelewem, dopóki po korektach zostaje nadpłata do zwrotu. Faktura kosztowa z dodatnią `effective_amount` nie dostaje propozycji przelewów wychodzących.
- Gdy nic nie znajdziesz, powiedz to wprost: czego szukałeś i z kiedy są dane z banku.
- Pominięcie faktury zaproponuj dopiero, gdy użytkownik powie, że zapłacono inaczej, np. gotówką. Faktury sprzedażowej, której korekta trzyma przelew, nie da się pominąć, dopóki przelew nie zostanie odpięty od korekty na stronie przelewu. Pominięcie przelewu zaproponuj, gdy to opłata, która nie będzie miała faktury.
