---
name: skrzynka
description: "Skrzynka: co w niej czeka i dlaczego, sekcje, odkładanie i usuwanie spraw, stare koszty po terminie po imporcie z KSeF i ich usunięcie albo przywrócenie."
sources:
  - lib/firmowid/core/inbox_snooze.ex
  - lib/firmowid/core/inbox_costs.ex
  - lib/firmowid_web/inbox/utilities/queue.ex
  - lib/firmowid_web/inbox/utilities/queue/books.ex
  - lib/firmowid_web/inbox/utilities/queue/item.ex
  - lib/firmowid_web/inbox/utilities/company_queue.ex
  - lib/firmowid_web/inbox/components/item_actions.ex
  - lib/firmowid_web/inbox/views/index.ex
---

## Gdzie to jest

- Skrzynka jest na stronie „Skrzynka” (/skrzynka) i zbiera sprawy, które czekają na decyzję.
- Sekcja „Do naprawy” pokazuje to, co przestało działać, „Dziś i po terminie” to, co pilne, a „Najbliższe dni” to, co ma termin w ciągu tygodnia.
- Sekcja „Zamknięcie” z nazwą miesiąca zbiera sprawy potrzebne do zamknięcia tego miesiąca, a „Informacje” to, co wystarczy przeczytać.
- Kliknięcie wiersza otwiera szczegóły sprawy i przycisk „Odłóż”. Nie da się odłożyć spraw, które trzeba naprawić albo ustawić, na przykład zerwanego połączenia z bankiem.
- Koszty i przelewy firmy widzą w skrzynce role „księgowość” i „admin”.

## Koszty w skrzynce

- Nieopłacona faktura kosztowa z płatnością przelewem trafia do skrzynki na tydzień przed terminem i zostaje tam po terminie, dopóki Firmowid nie dopasuje do niej przelewu.
- Firmowid uznaje fakturę za opłaconą dopiero wtedy, gdy ma połączony z nią przelew z podłączonego konta. Faktura opłacona gotówką albo z niepodłączonego konta nie ma takiego przelewu, więc zostaje w skrzynce. Tak samo opłacona wcześniej, niż sięga historia pobrana z banku: przy podłączeniu konta to najwyżej 90 dni wstecz.
- Stare koszty pojawiają się zwykle razem, gdy firma połączy KSeF i pobierze wcześniejsze faktury.
- Gdy co najmniej pięć kosztów trafiło do Firmowida już po terminie i minęły od niego ponad dwa tygodnie, skrzynka pokazuje sprawę z przyciskiem „Zapytaj”.
- Koszt, do którego pasuje przelew, ma w skrzynce osobną sprawę: potwierdzenie tego przelewu.

## Odkładanie i usuwanie

- „Odłóż” chowa sprawę na tydzień, miesiąc albo trzy miesiące, a potem sprawa wraca sama.
- „Usuń powiadomienie” chowa sprawę na stałe. Koszt usunięty przed terminem wraca jednak do skrzynki, gdy nie zostanie opłacony na czas.
- Jedno i drugie działa dla całej firmy, nie tylko dla osoby, która kliknęła.
- Usunięcie kosztu ze skrzynki nie zmienia faktury: zostaje na liście w „Fakturowaniu”, w kosztach i w analizie, z tym samym statusem.
- Firmowid nadal szuka przelewu do usuniętego kosztu. Gdy znajdzie pasujący, pokaże go w skrzynce do potwierdzenia.
- Po usunięciu sprawy przycisk „Cofnij” jest widoczny przez 10 sekund. Koszt po terminie może potem przywrócić asystent.

## Czego aplikacja nie robi

- Aplikacja nie usuwa sama starych kosztów ze skrzynki.
- Aplikacja nie pokazuje listy spraw usuniętych na stałe.
- Asystent nie odkłada spraw na wybrany czas i nie usuwa ze skrzynki innych spraw niż koszty po terminie.

## Jak odpowiadać

- Pytanie o stare koszty po terminie w skrzynce: od razu wywołaj `list_inbox_overdue_costs`. Koszty z `arrived_overdue` trafiły do Firmowida już po terminie i tylko o nich mów, chyba że użytkownik pyta o inne.
- Potem od razu wywołaj `remove_costs_from_inbox` raz, ze wszystkimi tymi kosztami. Wyjaśnienie dla użytkownika wpisz w `explanation`: aplikacja pokaże je jako Twoją wiadomość nad listą do zatwierdzenia, więc nie powtarzaj go ani listy poza nim.
- W wyjaśnieniu napisz najwyżej cztery krótkie zdania w dwóch akapitach. W pierwszym: ile jest kosztów, z jakiego okresu, skąd się wzięły i że Firmowid nie ma połączonych z nimi przelewów, ale nie widzi płatności gotówką, z niepodłączonego konta ani starszych niż historia pobrana z banku. Nie twierdź, że są opłacone, nieopłacone ani że wyglądają na nieopłacone.
- W drugim: że proponujesz usunąć je ze skrzynki, a jeśli któraś faktura jest jeszcze do zapłaty, wystarczy odrzucić plan i napisać która. Skutki usunięcia podaje sama karta, więc ich nie powtarzaj.
- Gdy użytkownik odrzuci plan, napisz tylko, że nic się nie zmieniło, i zapytaj, które faktury są jeszcze do zapłaty. Nie wyjaśniaj wszystkiego od nowa.
- Gdy wskaże faktury do zapłaty, zaproponuj nowy plan bez nich. W `explanation` każdego kolejnego planu w tej rozmowie napisz jednym zdaniem, co proponujesz usunąć i które faktury zostają w skrzynce, jeśli użytkownik jakieś zostawił.
- Po zatwierdzeniu usunięcia powiedz jednym zdaniem, ile kosztów zniknęło ze skrzynki i że możesz je przywrócić. Gdy część nie czekała już na zapłatę, bo ktoś ją odłożył lub usunął albo znalazł się przelew, dodaj w drugim zdaniu, ile ich jest i że zostały bez zmian. Gdy nic nie usunięto, powiedz tylko to.
- Po zatwierdzeniu przywrócenia powiedz jednym zdaniem, ile kosztów wróciło do skrzynki.
- W obu potwierdzeniach nie pisz o sobie w czasie przeszłym („usunąłem”, „przywróciłam”), tylko o kosztach: „12 kosztów wróciło do skrzynki”.
- Prośba o przywrócenie: znajdź koszty przez `list_inbox_overdue_costs` z `state` równym `removed` i wywołaj `restore_costs_to_inbox`. Gdy użytkownik nie wskazał których, zapytaj.
- Nie proponuj zamiast tego `skip_cost_invoice`: pominięcie zmienia status faktury i wyłącza szukanie przelewu. Użyj go tylko na wyraźną prośbę.
