---
title: "Pierwsza faktura w KSeF krok po kroku"
description: "Jak wystawić pierwszą fakturę w KSeF, sprawdzić status, numer KSeF i UPO, i nie wysłać testu na produkcję."
published: 2026-10-29
updated: 2027-01-02
category: ksef-w-praktyce
read_next:
  - jak-bezpiecznie-przetestowac-ksef
  - numeracja-faktur-ksef
  - odrzucona-faktura-ksef
---

Pierwszą fakturę wystawisz w bezpłatnej Aplikacji Podatnika KSeF 2.0 albo w programie zintegrowanym z KSeF. Faktura jest przyjęta dopiero wtedy, gdy KSeF nada jej numer. Potwierdza to UPO (Urzędowe Poświadczenie Odbioru).

Ćwicz w środowisku testowym albo Demo, a nie na produkcji. Faktura wysłana na produkcję trafia do obiegu prawnego. Jak przygotować próbę, opisuje poradnik [jak przetestować KSeF](/poradnik/jak-bezpiecznie-przetestowac-ksef).

![Pierwsza faktura w KSeF w 6 krokach. 1: sprawdź, czy obowiązek już Cię obejmuje, wyjątek do 10 000 zł miesięcznie trwa do końca 2026 r. 2: wybierz narzędzie, bezpłatną Aplikację Podatnika KSeF 2.0 albo program zintegrowany z KSeF. 3: przygotuj dostęp i nadaj innym osobom uprawnienia zamiast podawać swoje dane logowania. 4: zbierz dane stron, daty, pozycje i ceny, stawkę VAT i płatność. 5: wystaw fakturę i sprawdź NIP nabywcy, daty, kwoty, walutę i środowisko. 6: wyślij, sprawdź status i zapisz numer KSeF, bo bez numeru faktura nie jest przyjęta.](/images/guides/pierwsza-faktura-ksef-6-krokow.webp)

## 1. Sprawdź, czy obowiązek już Cię obejmuje

Od 1 kwietnia 2026 r. KSeF 2.0 obowiązuje przedsiębiorców z drugiego etapu wdrożenia. Od 1 stycznia 2027 r. [obowiązek obejmuje także najmniejsze firmy](/poradnik/ksef-od-1-stycznia-2027-male-firmy). Wcześniej mogły wystawiać faktury poza KSeF, jeśli ich suma nie przekraczała 10 000 zł brutto miesięcznie ([szczegóły limitu](/poradnik/limit-10000-ksef)). Terminy podaje [harmonogram MF](https://ksef.podatki.gov.pl/etapy-wdrozenia-ksef/).

Jednoosobowa działalność gospodarcza nie jest zwolniona z KSeF. Jeśli nie wiesz, czy Twoja sprzedaż podlega obowiązkowi, zajrzyj do [pytań MF dla JDG i MŚP](https://ksef.podatki.gov.pl/jdg-i-msp/) albo zapytaj biuro rachunkowe.

## 2. Wybierz narzędzie

Wystarczy [Aplikacja Podatnika KSeF 2.0](https://ksef.podatki.gov.pl/aplikacja-podatnika-ksef-20/). Wystawisz w niej i odbierzesz faktury, wystawisz fakturę korygującą, nadasz uprawnienia i pobierzesz UPO.

Jeśli wolisz program zintegrowany z KSeF, sprawdź cenę, funkcje, eksport danych i nadawanie dostępu innym osobom. Jak wygląda to w naszym programie, pokazuje instrukcja [połączenia Firmowida z KSeF](/pomoc/polaczenie-z-ksef).

## 3. Przygotuj dostęp

Ustal, kto wystawia faktury: Ty, pracownik czy biuro rachunkowe. Innej osobie nadaj tylko potrzebne uprawnienia w KSeF zamiast podawać jej swoje dane logowania. Przed wystawieniem faktury zaloguj się i sprawdź, czy działasz w imieniu właściwej firmy.

## 4. Zbierz dane

- dane sprzedawcy i nabywcy z identyfikatorami podatkowymi,
- data sprzedaży i data wystawienia,
- towar lub usługa, ilość, jednostka i cena,
- stawka VAT albo podstawa zwolnienia,
- termin i forma płatności,
- inne informacje wymagane przy danej transakcji.

Przy sprzedaży za granicę, zaliczce, zwolnieniu z VAT i innych nietypowych transakcjach upewnij się co do zasad przed wysyłką. Ten poradnik dotyczy obsługi systemu, a opodatkowania nie omawia.

## 5. Wystaw fakturę i sprawdź ją

Aplikacja Podatnika KSeF 2.0 wystawia faktury w aktualnej strukturze FA(3). Przed wysyłką sprawdź:

- NIP i nazwę nabywcy,
- daty,
- pozycje, kwoty i stawki VAT,
- walutę i warunki płatności,
- czy jesteś w środowisku testowym, czy produkcyjnym.

## 6. Wyślij i sprawdź wynik

Po wysyłce sprawdź status. Sam komunikat o wysłaniu nie znaczy, że KSeF przyjął fakturę.

Przy przyjętej fakturze zapisz:

- numer KSeF,
- PDF z kodem QR, jeśli przekazujesz fakturę poza systemem.

UPO możesz pobrać, ale nie musisz go archiwizować. Według MF nadanie numeru KSeF oznacza, że faktura została prawidłowo przetworzona ([więcej o UPO](/poradnik/odrzucona-faktura-ksef)).

Odrzucona faktura nie dostaje numeru KSeF. Przeczytaj komunikat o błędzie, popraw dane albo uprawnienia i wyślij ją ponownie. Faktury korygującej do odrzuconej faktury się nie wystawia. Statusy, odrzucenia i UPO opisuje [Podręcznik KSeF 2.0, część II](https://ksef.podatki.gov.pl/media/1njlqugh/podrecznik-ksef-20_-cz-ii_-wystawianie-i-otrzymywanie-faktur-w-ksef-20251121.pdf), a zasadę, że faktura jest otrzymana dopiero z numerem KSeF, art. 106na ust. 3 [ustawy o VAT](https://eli.gov.pl/eli/DU/2026/1263/ogl).

KSeF sprawdza tylko zgodność techniczną. Za kwoty, stawki i dane nabywcy odpowiadasz Ty.

W Firmowidzie fakturę wystawiasz w kreatorze, który otwiera przycisk „Wystaw fakturę” na stronie „Fakturowanie”. Po wystawieniu strona podsumowania pokazuje „Faktura w trakcie wysyłania”, a po przyjęciu „Faktura wysłana do KSeF” i numer KSeF. E-mail z fakturą wychodzi do klienta sam, gdy KSeF nada numer, a w trybie offline24 od razu po wystawieniu. Gdy wysyłka się nie uda i po 2 godzinach faktury nadal nie ma w KSeF, dostaniesz e-mail z informacją, co zrobić. UPO pobierzesz na stronie faktury: kliknij „Pobierz” i wybierz „UPO”.

## Lista kontrolna

- [ ] Firma podlega już obowiązkowi KSeF.
- [ ] Narzędzie działa z KSeF 2.0.
- [ ] Dostęp i uprawnienia są nadane.
- [ ] Dane sprzedawcy, nabywcy i sprzedaży są kompletne.
- [ ] Kwoty, stawki, daty i waluta są sprawdzone.
- [ ] Wybrane jest właściwe środowisko.
- [ ] Status po wysyłce jest sprawdzony.
- [ ] Numer KSeF jest zapisany.

## Źródła

- [MF: Aplikacja Podatnika KSeF 2.0](https://ksef.podatki.gov.pl/aplikacja-podatnika-ksef-20/), dostęp 16.10.2026.
- [MF: Etapy wdrożenia KSeF 2.0](https://ksef.podatki.gov.pl/etapy-wdrozenia-ksef/), dostęp 16.10.2026.
- [MF: Aplikacja Podatnika KSeF i inne narzędzia](https://ksef.podatki.gov.pl/aplikacja-podatnika-ksef-i-inne-narzedzia/), dostęp 16.10.2026.
- [MF: pytania dla JDG i MŚP](https://ksef.podatki.gov.pl/jdg-i-msp/), dostęp 16.10.2026.
- [ELI: ustawa o VAT, Dz.U. 2026 poz. 1263](https://eli.gov.pl/eli/DU/2026/1263/ogl), art. 106na ust. 3, dostęp 30.12.2026.
- [MF: Podręcznik KSeF 2.0, część II](https://ksef.podatki.gov.pl/media/1njlqugh/podrecznik-ksef-20_-cz-ii_-wystawianie-i-otrzymywanie-faktur-w-ksef-20251121.pdf), dostęp 16.10.2026.

_To informacja ogólna, nie porada podatkowa._
