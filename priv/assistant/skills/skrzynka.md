---
name: skrzynka
description: "Skrzynka: co w niej czeka i dlaczego, sekcje, odkładanie i usuwanie spraw, przypomnienie klientowi o zapłacie, stare koszty po terminie po imporcie z KSeF i ich pominięcie albo przywrócenie, pliki kosztów, których nie udało się odczytać."
sources:
  - lib/firmowid/core/actions/get_company_brief.ex
  - lib/firmowid/core/inbox_snooze.ex
  - lib/firmowid/invoicing/inbox_costs.ex
  - lib/firmowid/invoicing/actions/payment_match_refusal.ex
  - lib/firmowid_web/inbox/utilities/queue.ex
  - lib/firmowid_web/inbox/utilities/queue/books.ex
  - lib/firmowid_web/inbox/utilities/queue/missing_invoices.ex
  - lib/firmowid_web/inbox/utilities/queue/unread_files.ex
  - lib/firmowid/blobs/blob/unread_cost_files.ex
  - lib/firmowid_web/inbox/utilities/queue/item.ex
  - lib/firmowid_web/inbox/utilities/company_queue.ex
  - lib/firmowid_web/inbox/components/item_actions.ex
  - lib/firmowid_web/inbox/views/index.ex
  - lib/firmowid_web/inbox/utilities/company_calendar.ex
  - lib/firmowid_web/inbox/utilities/navigation.ex
  - lib/firmowid_web/inbox/utilities/queue/settings.ex
---

## Gdzie to jest

- Skrzynka jest na stronie „Skrzynka” (/skrzynka) i zbiera sprawy, które czekają na decyzję.
- Sekcja „Do naprawy” pokazuje to, co przestało działać albo się nie udało, „Dziś i po terminie” to, co pilne, a „Najbliższe dni” to, co ma termin w ciągu tygodnia.
- Sekcja „Zamknięcie” z nazwą miesiąca zbiera sprawy potrzebne do zamknięcia tego miesiąca, a „Informacje” to, co wystarczy przeczytać.
- Przez pierwsze dziesięć dni miesiąca skrzynka zamyka jeszcze poprzedni miesiąc.
- Kliknięcie wiersza otwiera szczegóły sprawy i przycisk „Odłóż”. Większości spraw, które trzeba naprawić albo ustawić, na przykład zerwanego połączenia z bankiem, nie da się odłożyć. Plik, którego nie udało się odczytać, można.
- Koszty i przelewy firmy widzą w skrzynce role „księgowość” i „admin”.
- Administrator w skrzynce firmy może przełączyć „Sprawy” na „Kalendarz” (`/skrzynka?widok=kalendarz`): na starcie pięć najbliższych tygodni, a strzałkami wybiera miesiąc (`miesiac=RRRR-MM`, od roku wstecz do 13 miesięcy w przód), natomiast „Dzisiaj” wraca do tych pięciu tygodni; kalendarz zajmuje całą szerokość strony.
- Brak ustawień podatkowych na bieżący rok skrzynka pokazuje przyciskiem „Jak w <poprzedni rok>”, gdy zeszłoroczne da się zapisać bez zmian, przelewy ich nie podważają i ani właściciel, ani wspólnik nie korzystają z czasowej ulgi ZUS; sprawę widzi tylko administrator.

## Niezapłacone faktury sprzedażowe

- Faktura sprzedażowa po terminie czeka w skrzynce, dopóki Firmowid nie dopasuje do niej wpłaty albo ktoś jej nie pominie.
- „Skopiuj przypomnienie” kopiuje gotową wiadomość dla klienta: numer faktury, termin, kwotę i link do faktury, a gdy faktura podaje konto do zapłaty i płatności nie odbiera faktor, także konto i tytuł przelewu. Skopiowaną wiadomość wysyła użytkownik. E-mail z przypomnieniem wyśle asystent, gdy użytkownik o to poprosi i zatwierdzi kartę.
- Kliknięcie włącza link dla klienta, który otwiera fakturę bez logowania. Fakturę otworzysz z rozwiniętego wiersza przyciskiem „Otwórz fakturę”.
- Przypomnienie po polsku dostaje nabywca z Polski, a każdy inny po angielsku.
- Gdy klient dostaje co miesiąc fakturę na tę samą kwotę, skrzynka może zaproponować cykl faktur. Cykl możesz dodać albo dodać i zmienić; jego prognozy czekają w skrzynce, a Firmowid nie wysyła ich do KSeF bez wystawienia.
- Prognoza faktury pojawia się w skrzynce na tydzień przed terminem wystawienia i zostaje tam, aż ktoś ją wystawi albo pominie. Prognoza do automatycznego wystawienia pojawia się dopiero w swoim dniu, chyba że wystawienie wcześniej się nie udało. Fakturę wystawioną automatycznie skrzynka pokazuje w „Informacjach” przez tydzień, a faktury, której nie udało się wystawić, szuka się w „Do naprawy”.

## Koszty w skrzynce

- Nieopłacona faktura kosztowa z płatnością przelewem trafia do skrzynki na tydzień przed terminem i zostaje tam po terminie, dopóki dopasowane do niej przelewy nie pokryją całej kwoty. Gdy faktura podaje, że część zapłacono przed jej wystawieniem, skrzynka prosi tylko o resztę, a przy zapłaconej tak w całości najwyżej o potwierdzenie przelewu.
- Poza tym Firmowid uznaje fakturę za opłaconą dopiero wtedy, gdy ma połączony z nią przelew z podłączonego konta. Faktura opłacona gotówką albo z niepodłączonego konta nie ma takiego przelewu, więc zostaje w skrzynce. Tak samo opłacona wcześniej, niż sięga historia pobrana z banku: przy podłączeniu konta to najwyżej 90 dni wstecz.
- Stare koszty pojawiają się zwykle razem, gdy firma połączy KSeF i pobierze wcześniejsze faktury.
- Koszty, które trafiły do Firmowida ponad dwa tygodnie po terminie, skrzynka zwija w jeden wiersz z przyciskiem „Zapytaj”, gdy są co najmniej dwa. Kliknięcie wiersza rozwija te koszty.
- Koszt, do którego pasuje przelew, ma w skrzynce osobną sprawę: potwierdzenie tego przelewu.
- Rozwinięty wiersz przelewu bez faktury ma przycisk „Dodaj fakturę”. Po odczytaniu pliku Firmowid łączy fakturę z przelewem sam albo prosi o potwierdzenie tego połączenia w tym wierszu.
- Wydatek bez faktury z nazwanym odbiorcą zostaje w skrzynce, dopóki ktoś go nie rozliczy. Z takich wydatków sekcja „Zamknięcie” pokazuje tylko te z zamykanego miesiąca. Proponowane dopasowanie przelewu do faktury może w niej być także ze starszego miesiąca.
- Wszystkie starsze wydatki bez faktury to jedna sprawa „Uporządkuj resztę” w sekcji „Wcześniejsze miesiące”, z liczbą przelewów w nazwie. Licznik skrzynki dolicza za nie 1. Kliknięcie pokazuje listę przelewów z datami, po 50, a każdy rozlicza się tak samo jak przelew z zamykanego miesiąca.
- Gdy skrzynka przechodzi do kolejnego miesiąca, nierozliczone wydatki z poprzedniego trafiają do tej sprawy i nie znikają. Wśród wydatków bez faktury skrzynka nie pokazuje podatków, przelewów własnych ani wypłat dla zespołu. Podatki i ZUS z prognozy pokazuje osobno, od tygodnia przed terminem.
- Koszt opłacony poza Firmowidem trzeba pominąć. Faktura znika wtedy ze skrzynki, dostaje status „Pominięta”, wchodzi do kosztów w analizie, a Firmowid nie szuka już do niej przelewu.
- Rozwinięty wiersz nieopłaconej faktury kosztowej i przeterminowanej faktury sprzedażowej ma przycisk „Pomiń”. Pominięcie cofniesz od razu z komunikatu, przyciskiem „Cofnij pominięcie” na stronie faktury albo z asystentem. Nieopłacona faktura po terminie wraca wtedy do skrzynki.

## Pliki, których nie udało się odczytać

- Plik wgrany jako koszt, którego Firmowid nie odczytał, czeka w sekcji „Do naprawy” z nazwą i powodem. Dopóki tam jest, kosztu z tego pliku nie ma w Firmowidzie.
- „Odczytaj ponownie” wysyła ten sam plik do odczytu jeszcze raz. „Dodaj lepszy plik” zastępuje go nowym. Po każdym z nich sprawa znika, a gdy odczyt znów się nie uda, wraca.
- Po 14 dniach od nieudanego odczytu aplikacja usuwa plik i sprawę.
- Plik faktury, która jest już w Firmowidzie, nie tworzy sprawy.
- Lepszy plik wgrany w innym miejscu, na przykład w „Fakturowaniu”, nie usuwa starej sprawy. Wtedy wystarczy „Usuń powiadomienie”.

## Odkładanie i usuwanie

- „Odłóż” chowa sprawę na tydzień, miesiąc albo trzy miesiące, a potem sprawa wraca sama.
- Sprawę „Uporządkuj resztę” można odłożyć w całości, ale nie da się jej usunąć na stałe. Pojedynczy przelew z jej listy można.
- „Usuń powiadomienie” chowa sprawę na stałe. Koszt usunięty przed terminem wraca jednak do skrzynki, gdy nie zostanie opłacony na czas.
- Jedno i drugie działa dla całej firmy, nie tylko dla osoby, która kliknęła.
- „Usuń powiadomienie” przy koszcie nie zmienia faktury: nadal czeka na płatność, a Firmowid szuka do niej przelewu. Gdy znajdzie pasujący, pokaże go w skrzynce do potwierdzenia. Fakturę opłaconą poza Firmowidem lepiej pominąć.
- Po usunięciu sprawy przycisk „Cofnij” jest widoczny przez 20 sekund.

## Czego aplikacja nie robi

- Aplikacja nie pomija sama kosztów, które czekają w skrzynce. Sama pomija tylko faktury pobrane z KSeF ponad dwa miesiące po wystawieniu, do których nie znalazła przelewu.
- Aplikacja nie pokazuje listy spraw usuniętych na stałe.
- Asystent nie odkłada spraw i nie usuwa powiadomień. Może tylko zapamiętać, że przelew nie dotyczy faktury.

## Jak odpowiadać

- Pytanie administratora albo księgowości, co nowego w firmie albo co w niej czeka: od razu wywołaj `get_company_brief`, a gdy użytkownik mówi, od kiedy pyta, podaj ten dzień w `since`. Zacznij od spraw, które czekają, potem podaj, co doszło, a na końcu, z kiedy są dane z banku i KSeF. Nazwij najpilniejsze sprawy, a resztę podaj liczbą.
- `get_company_brief` czyta tylko sprawy firmy. Gdy nic w nich nie czeka, dodaj, że własne sprawy użytkownika są w Skrzynce pod „Ty”.
- W `new_transactions` pole `matched` liczy przelewy już rozliczone. Nie mówi, czy połączył je Firmowid, czy człowiek.
- Pytanie o stare koszty po terminie w skrzynce: od razu wywołaj `list_inbox_overdue_costs`. Koszty z `arrived_overdue` trafiły do Firmowida ponad dwa tygodnie po terminie i tylko o nich mów, chyba że użytkownik pyta o inne.
- Potem od razu wywołaj `skip_overdue_costs` raz, ze wszystkimi tymi kosztami. Wyjaśnienie dla użytkownika wpisz w `explanation`: aplikacja pokaże je jako Twoją wiadomość nad listą do zatwierdzenia, więc nie powtarzaj go ani listy poza nim.
- W wyjaśnieniu napisz najwyżej cztery krótkie zdania w dwóch akapitach. W pierwszym: ile jest kosztów, z jakiego okresu, skąd się wzięły i że Firmowid nie ma połączonych z nimi przelewów, ale nie widzi płatności gotówką, z niepodłączonego konta ani starszych niż historia pobrana z banku. Nie twierdź, że są opłacone, nieopłacone ani że wyglądają na nieopłacone.
- W drugim: że jeśli są opłacone, proponujesz je pominąć, a jeśli któraś faktura jest jeszcze do zapłaty, wystarczy odrzucić plan i napisać która. Skutki pominięcia podaje sama karta, więc ich nie powtarzaj.
- Nazywaj to zawsze pominięciem, tak jak aplikacja. Nie pisz o usuwaniu ani czyszczeniu.
- Gdy użytkownik odrzuci plan, napisz tylko, że nic się nie zmieniło, i zapytaj, które faktury są jeszcze do zapłaty. Nie wyjaśniaj wszystkiego od nowa.
- Gdy wskaże faktury do zapłaty, zaproponuj nowy plan bez nich. W `explanation` każdego kolejnego planu w tej rozmowie napisz jednym zdaniem, co proponujesz pominąć i które faktury zostają w skrzynce, jeśli użytkownik jakieś zostawił.
- Po zatwierdzeniu pominięcia powiedz jednym zdaniem, ile kosztów pominięto i że można je przywrócić. Gdy część nie czekała już na zapłatę, bo ktoś ją odłożył lub pominął albo znalazł się przelew, dodaj w drugim zdaniu, ile ich jest i że zostały bez zmian. Gdy nic nie pominięto, powiedz tylko to.
- Po zatwierdzeniu przywrócenia powiedz jednym zdaniem, ile kosztów przywrócono i że znów czekają w skrzynce.
- W obu potwierdzeniach nie pisz o sobie w czasie przeszłym („pominąłem”, „przywróciłam”), tylko bezosobowo: „Pominięto 12 kosztów”, „Przywrócono 12 kosztów”.
- Prośba o przywrócenie: wywołaj `restore_skipped_costs` z tymi samymi `ref`, a gdy nie ma ich w rozmowie, znajdź je przez `list_inbox_overdue_costs` z `state` równym `skipped`. Ta lista zawiera też faktury pominięte ręcznie albo przez samą aplikację, więc wybierz z niej tylko te, o które chodzi użytkownikowi, na przykład po dniu w `last_changed_on`. Gdy nie wiadomo które, zapytaj.
- Pojedynczą fakturę spoza tej listy pomija `skip_cost_invoice`.
- Gdy użytkownik mówi, że przelew proponowany w skrzynce nie dotyczy faktury: zaproponuj `refuse_payment_match`, które działa jak przycisk „To nie ta faktura”. Cofa to `restore_payment_match`. Gdy chce tylko odłożyć decyzję, wskaż przycisk „Odłóż”.
- Pytanie o nieodczytane pliki: wywołaj `list_unread_cost_invoice_files` i wymień każdy plik z nazwą, powodem po polsku i tym, co z nim zrobić. Powód podaje `unread_reason`. Samo pytanie nie jest prośbą o ponowny odczyt.
- Powód „Could not process the file.” oznacza przerwany odczyt: zapytaj, czy odczytać plik ponownie, i dopiero po zgodzie wywołaj `read_cost_invoice_file_again`. Potem wywołaj raz `wait_for_cost_invoice_files` z `id` tego pliku i powiedz, jaka faktura powstała albo że odczyt znów się nie udał.
- Każdy inny powód dotyczy samego pliku: poproś o wyraźniejsze zdjęcie albo oryginalny PDF. Gdy użytkownik go załączy, wywołaj `add_cost_invoice_from_attachment` z `replaces_file_id` równym `id` starego pliku. Ponowny odczyt tego samego pliku zaproponuj tylko na prośbę.
