---
title: "Faktury ze Stripe w KSeF: płatności, zwroty i korekty automatycznie"
meta_title: "Faktury ze Stripe w KSeF: płatności, zwroty i korekty"
description: "Stripe nie wysyła faktur do KSeF. Jak wystawiać faktury do płatności Stripe i co ze zwrotami, osobami prywatnymi i kasą fiskalną. Porównanie integracji."
published: 2026-12-05
updated: 2026-12-05
category: bank-i-platnosci
---

Stripe nie wysyła faktur do KSeF. Integrację Firmowida ze Stripe zbudowaliśmy na prośbę naszych użytkowników. Uznaliśmy, że tego brakuje na rynku, bo inne programy nie łączą się ze Stripe tak dobrze. Integracja jest dla firm, które sprzedają przez Stripe i chcą, żeby faktura w KSeF powstawała od razu po płatności.

Stripe daje PDF-y. W KSeF liczy się tylko faktura z numerem KSeF. Każda płatność od firmy z NIP potrzebuje więc faktury z programu połączonego z KSeF.

Żeby nie pomylić tematów: nie chodzi tu o fakturę od Stripe za prowizję. Chodzi o faktury dla Twoich klientów.

## Czy każda płatność w Stripe wymaga faktury w KSeF?

Zależy od nabywcy.

| Kto płaci przez Stripe    | Faktura                | KSeF                       |
| ------------------------- | ---------------------- | -------------------------- |
| Polska firma z NIP        | zawsze                 | obowiązkowo                |
| Firma z UE lub spoza UE   | tak                    | tak, klient dostaje mailem |
| Osoba prywatna z Polski   | na żądanie, do 3 mies. | dobrowolnie                |
| Osoba prywatna z UE (OSS) | według OSS             | nie                        |

Fakturę dla firmy wystawiasz zawsze, tak mówi art. 106b ust. 1 ustawy o VAT. Największe firmy wystawiają w KSeF od 1 lutego 2026 r., pozostałe od 1 kwietnia. Kto ma faktury do 10 000 zł brutto miesięcznie, może do końca 2026 r. zostać poza systemem. Więcej w tekście o [limicie 10 000 zł](/poradnik/limit-10000-ksef). Od stycznia 2027 r. ten wyjątek znika.

## Czy Stripe Invoicing wystarczy do KSeF?

Nie. Stripe Invoicing robi PDF i wysyła klientowi link do zapłaty. A fakturą w KSeF jest dopiero plik FA(3), który system przyjął i oznaczył numerem. Wysłać go może tylko ktoś, komu firma dała uprawnienia. Stripe tego nie robi (stan na 1 grudnia 2026 r.).

PDF ze Stripe lepiej wtedy wyłączyć. Inaczej klient dostanie dwa dokumenty za jedną płatność.

## Co ze zwrotem pieniędzy w Stripe?

Zwrot nie kasuje faktury. W KSeF faktury nie zmienisz ani nie usuniesz. Potrzebna jest korekta z numerem KSeF pierwotnej faktury. Przy pełnym zwrocie korekta jest do zera.

Stripe oddaje pieniądze i zmienia status płatności. Na tym koniec. Korektę musi wystawić program albo ktoś ręcznie.

## Czy przy płatnościach Stripe potrzebna jest kasa fiskalna?

Przy usługach dla osób prywatnych może nie być. Zwolnienie z poz. 42 załącznika do rozporządzenia o kasach (Dz.U. 2024 poz. 1902) działa do 31 grudnia 2027 r. Warunek: sprzedawca „otrzyma w całości zapłatę za wykonaną czynność za pośrednictwem poczty, banku lub spółdzielczej kasy oszczędnościowo-kredytowej”, a z ewidencji wynika, czego zapłata dotyczy.

Instytucji płatniczych przepis nie wymienia. Czy Stripe się łapie, zapytaj biuro księgowe. Niektóre usługi zwolnienia nie mają, np. prawnicze, doradztwo podatkowe i opieka medyczna lekarzy (§ 4).

## Jakie programy wystawiają faktury z płatności Stripe?

Stan na 1 grudnia 2026 r., ze stron producentów i Zapiera:

|                      | Firmowid           | Fakturownia     | inFakt         | iFirma, wFirma |
| -------------------- | ------------------ | --------------- | -------------- | -------------- |
| Połączenie           | aplikacja w Stripe | klucz API       | Zapier         | brak           |
| Faktura do płatności | sama               | sama            | przez Zapier   | nie            |
| Do KSeF              | tak                | według ustawień | brak danych    | nie            |
| Zwrot jako korekta   | sama               | nie opisano     | nie            | nie            |
| Paragon              | nie                | tak             | nie            | nie            |
| Starsze płatności    | nie                | import          | brak danych    | nie            |
| Plan                 | także Darmowy      | nie podano      | według Zapiera | nie dotyczy    |

Najbliżej jest Fakturownia. Ma paragony i import starszych płatności, czego my nie mamy. O korekcie po zwrocie jej strona nic nie mówi.

## Jak działa integracja Firmowida ze Stripe?

Administrator klika „Połącz ze Stripe” w Ustawieniach, w Integracjach. Wcześniej firma musi mieć połączony KSeF. Stripe instaluje wtedy aplikację Firmowid, która tylko czyta dane. Kluczy nie trzeba kopiować. Kto woli, może połączyć się ograniczonym kluczem z prawem odczytu, także produktów.

Dalej każda płatność idzie tak samo:

1. Klient płaci w Stripe: przez fakturę Stripe, Checkout albo Payment Intent.
2. Firmowid co 5 minut pobiera nowe udane płatności.
3. Wystawia jedną fakturę do jednej płatności, oznaczoną jako opłacona kartą.
4. Wysyła ją do KSeF.
5. Polska firma odbiera fakturę z KSeF. Osoba prywatna i klient z zagranicy dostają ją mailem, na adres zapisany w Stripe.

Faktura od razu ma status opłaconej, więc nie czeka na przelew. Płatność w euro? Faktura też jest w euro, a VAT w złotych po kursie średnim NBP.

## Skąd Firmowid bierze stawkę VAT?

Ze Stripe. Firmowid bierze stawkę, którą Stripe naliczył. Niczego nie zgaduje. Firma zwolniona z VAT dostaje „zw”.

Jesteś czynnym podatnikiem VAT, a Stripe przy jakiejś pozycji nie naliczył podatku? Wtedy faktura sama się nie wystawi. Tak będzie przy 0%, zwolnieniu, odwrotnym obciążeniu i usługach dla firm z zagranicy. Na ekranie płatności zobaczysz, że trzeba ją wystawić ręcznie. Firmowid sprawdza też, czy suma faktury zgadza się z kwotą ze Stripe.

## Co Firmowid robi ze zwrotem w Stripe?

Wystawia korektę i wysyła ją do KSeF.

| Zwrot w Stripe                                | Co się dzieje                       |
| --------------------------------------------- | ----------------------------------- |
| pełny                                         | korekta do zera, automatycznie      |
| częściowy z notą kredytową wskazującą pozycje | korekta tych pozycji, automatycznie |
| częściowy bez noty kredytowej                 | do korekty ręcznej                  |
| do płatności bez faktury                      | bez korekty                         |

Korekty z ostatnich 7 dni widać w Skrzynce. Tam lądują też płatności bez faktury i zwroty bez korekty. Jeśli plan ma powiadomienia e-mail, administrator dostaje zbiorczego maila.

Po połączeniu strona Stripe w Firmowidzie pokazuje historię płatności i zwrotów: fakturę, stan w KSeF, wysłany mail i powód błędu. Nieudaną płatność wystawisz ponownie, gdy poprawisz jej dane w Stripe.

## Klient bez NIP: faktura czy nie?

Z numerem podatkowym, polskim albo zagranicznym, faktura jest zawsze. Bez numeru decyduje ustawienie: „Wystaw fakturę” albo „Nie wystawiaj faktury”.

Dla jednej płatności albo produktu można to zmienić. W Stripe dodajesz metadane `firmowid_invoice` z wartością `issue` albo `skip`. Działa to w Payment Intent, Checkout Session, fakturze Stripe i na produkcie. Metadane płatności wygrywają z produktem, a wśród nich pierwszeństwo ma Payment Intent. Gdy produkty w jednej płatności mają różne ustawienia, płatność zatrzymuje się z błędem. Pominiętą płatność zafakturujesz później przyciskiem.

## Czego integracja nie zrobi?

Płatności sprzed połączenia zostają bez faktur. Paragonów nie ma. Zerowy VAT u czynnego podatnika i częściowy zwrot bez noty kredytowej trzeba obsłużyć ręcznie.

Po odłączeniu Stripe faktury zostają, a aplikacja w Stripe się odinstalowuje. Działa to też w drugą stronę: odinstalujesz ją w Stripe, a połączenie w Firmowidzie znika.

## Firmowid ze Stripe

Firmowid robimy dla małych firm usługowych. Pokazuje, ile zostaje z projektu i klienta. Faktury z KSeF, przelewy z banku i czas pracy są w jednym miejscu. Integracja ze Stripe działa w każdym planie, także w Darmowym za 0 zł. Sprzedajesz bez Stripe, przez własny sklep? Faktury do KSeF wystawi [publiczne API](/funkcje/api).

![Faktury ze Stripe w KSeF: klient płaci w Stripe, Firmowid co 5 minut pobiera płatność, wystawia opłaconą fakturę i wysyła ją do KSeF. Pełny zwrot w Stripe daje automatyczną korektę do zera w KSeF. Integracja działa w każdym planie, także Darmowym.](/images/guides/faktury-ze-stripe-ksef-przeplyw.webp)

## Źródła

- Ustawa z 11 marca 2004 r. o podatku od towarów i usług, art. 106b ust. 1 i 3, art. 106j.
- [Rozporządzenie w sprawie zwolnień z obowiązku prowadzenia ewidencji przy zastosowaniu kas rejestrujących, Dz.U. 2024 poz. 1902](https://eli.gov.pl/api/acts/DU/2024/1902/text.html), § 2, § 4 i poz. 42 załącznika, dostęp 1.12.2026.
- [MF: Podręcznik KSeF 2.0, cz. I](https://ksef.podatki.gov.pl/media/dmrfdixs/podrecznik-ksef-20-cz-i-rozpoczecie-korzystania-z-ksef-06082026.pdf) (wersja z sierpnia 2026 r., harmonogram i wyłączenia), dostęp 1.12.2026.
- [MF: Konsumenci i osoby fizyczne w KSeF](https://ksef.podatki.gov.pl/konsumenci-i-osoby-fizyczne), dostęp 1.12.2026.
- [Fakturownia: integracja ze Stripe](https://fakturownia.pl/apps/stripe-app) i [import płatności](https://fakturownia.pl/apps/stripe-import-app), dostęp 1.12.2026.
- [Zapier: inFakt i Stripe](https://zapier.com/apps/infakt/integrations/stripe), dostęp 1.12.2026.
- [Firmowid: cennik](/cennik), dostęp 1.12.2026.

_To informacja ogólna, nie porada podatkowa._
