---
title: "Faktury ze Stripe w KSeF: płatności, zwroty i korekty automatycznie"
description: "Stripe nie wysyła faktur do KSeF. Jak wystawiać faktury do płatności Stripe, co ze zwrotami, osobami prywatnymi i kasą fiskalną. Porównanie integracji, stan na 1.12.2026."
published: 2026-12-03
updated: 2026-12-03
category: bank-i-platnosci
---

Stripe nie wysyła faktur do KSeF. Integrację Firmowida ze Stripe zrobiliśmy, bo pomysł wyszedł od naszych użytkowników, którzy po prostu poprosili. Uznaliśmy, że to brakująca rzecz na rynku, bo inne oprogramowanie nie ma tego tak dobrze zintegrowanego. To jest integracja dla wszystkich, którzy chcieliby wystawiać faktury w KSeF i mieć podpiętego równocześnie Stripe'a, czyli sprzedawać przez Stripe'a i mieć od razu wystawione faktury w KSeF.

Faktury i paragony ze Stripe to pliki PDF, a polska firma, która sprzedaje innej firmie, od 2026 r. wystawia fakturę ustrukturyzowaną w Krajowym Systemie e-Faktur. Do każdej płatności Stripe od firmy z NIP potrzebny jest więc dokument w KSeF, wystawiony przez program z dostępem do systemu.

Większość polskich tekstów o Stripe dotyczy czego innego: faktury, którą Stripe wystawia Tobie za prowizję. Tu chodzi o sprzedaż, czyli faktury dla Twoich klientów.

## Czy każda płatność w Stripe wymaga faktury w KSeF?

Zależy od nabywcy.

| Kto płaci przez Stripe              | Faktura                               | KSeF                                      |
| ----------------------------------- | ------------------------------------- | ----------------------------------------- |
| Polska firma z NIP                  | zawsze, art. 106b ust. 1 ustawy o VAT | obowiązkowo                               |
| Firma z UE lub spoza UE             | tak                                   | obowiązkowo, ale klient dostaje ją mailem |
| Osoba prywatna z Polski             | na jej żądanie, w 3 miesiące          | dobrowolnie                               |
| Osoba prywatna z UE, sprzedaż w OSS | według zasad OSS                      | poza KSeF                                 |

Obowiązek KSeF działa od 1 lutego 2026 r. dla największych firm i od 1 kwietnia 2026 r. dla pozostałych. Firma z fakturami do 10 000 zł brutto miesięcznie może wystawiać je poza systemem do 31 grudnia 2026 r. Szczegóły w tekście o [limicie 10 000 zł](/poradnik/limit-10000-ksef). Od stycznia 2027 r. każda płatność Stripe od polskiej firmy oznacza fakturę w KSeF.

## Czy Stripe Invoicing wystarczy do KSeF?

Nie. Stripe Invoicing tworzy fakturę jako PDF i wysyła klientowi link do zapłaty. Fakturą w rozumieniu KSeF jest dopiero plik FA(3) przyjęty przez system i oznaczony numerem KSeF. Do KSeF Twojej firmy wysyła ten, kogo firma do tego uprawniła, a Stripe takiej funkcji nie oferuje (stan na 1 grudnia 2026 r.).

Gdy firma wystawia fakturę w KSeF, PDF ze Stripe najlepiej wyłączyć. Inaczej klient dostanie dwa dokumenty za tę samą płatność i nie będzie wiedział, który zaksięgować.

## Co ze zwrotem pieniędzy w Stripe?

Zwrot nie anuluje faktury. W KSeF wystawionej faktury nie da się zmienić ani usunąć, więc zwrot całości albo części zapłaty dokumentuje faktura korygująca z numerem KSeF faktury pierwotnej. Przy pełnym zwrocie to korekta do zera.

Stripe przy zwrocie zmienia tylko stan płatności u siebie. Korekty do KSeF nie wyśle. Jeśli program jej nie wystawi, ktoś musi pamiętać o każdym zwrocie ręcznie.

## Czy przy płatnościach Stripe potrzebna jest kasa fiskalna?

Przy sprzedaży usług osobom prywatnym może nie być. Rozporządzenie o zwolnieniach z kas (Dz.U. 2024 poz. 1902, poz. 42 załącznika) zwalnia do 31 grudnia 2027 r. usługi dla osób fizycznych, jeśli sprzedawca „otrzyma w całości zapłatę za wykonaną czynność za pośrednictwem poczty, banku lub spółdzielczej kasy oszczędnościowo-kredytowej”, a z ewidencji jednoznacznie wynika, czego zapłata dotyczy.

Przepis nie wymienia instytucji płatniczych. Czy płatność kartą przez Stripe spełnia ten warunek, ustal z biurem księgowym. § 4 rozporządzenia wyłącza ze zwolnień część usług, między innymi prawnicze, doradztwa podatkowego i opiekę medyczną lekarzy.

## Jakie programy wystawiają faktury z płatności Stripe?

Porównanie zrobiliśmy 1 grudnia 2026 r. na podstawie stron producentów i Zapiera:

|                             | Firmowid                           | Fakturownia          | inFakt                    | iFirma, wFirma           |
| --------------------------- | ---------------------------------- | -------------------- | ------------------------- | ------------------------ |
| Połączenie                  | aplikacja w Stripe, jeden przycisk | klucz API Stripe     | przez Zapier              | brak natywnej integracji |
| Faktura do płatności        | automatycznie                      | automatycznie        | według scenariusza Zapier | nie                      |
| Wysyłka do KSeF             | tak                                | według ustawień KSeF | brak danych               | nie                      |
| Zwrot jako korekta w KSeF   | automatycznie                      | strona nie opisuje   | nie                       | nie                      |
| Paragon dla osoby prywatnej | nie                                | tak                  | nie                       | nie                      |
| Płatności sprzed połączenia | nie                                | import               | brak danych               | nie                      |
| Plan                        | każdy, także Darmowy               | strona nie podaje    | według Zapiera            | nie dotyczy              |

Fakturownia jest tu najbliżej. Ma paragony i import starszych płatności, których Firmowid nie ma. Automatycznej korekty po zwrocie nie opisuje.

## Jak działa integracja Firmowida ze Stripe?

Administrator firmy klika „Połącz ze Stripe” w Ustawieniach, w Integracjach. Stripe instaluje aplikację Firmowid z dostępem tylko do odczytu. Klucza nie trzeba kopiować, choć połączenie ograniczonym kluczem też jest do wyboru. Wymaga to wcześniej połączenia firmy z KSeF.

Dalej dzieje się to samo przy każdej płatności:

1. Klient płaci w Stripe: przez fakturę Stripe, Checkout albo Payment Intent.
2. Firmowid co 5 minut pobiera nowe udane płatności.
3. Wystawia jedną fakturę do jednej płatności, oznaczoną jako opłacona kartą.
4. Wysyła ją do KSeF.
5. Polska firma odbiera fakturę z KSeF. Osoba prywatna i klient z zagranicy dostają ją mailem, na adres zapisany w Stripe.

Faktura jest od razu opłacona, więc nie czeka na przelew w banku. Płatność w euro daje fakturę w euro z VAT przeliczonym na złote po kursie średnim NBP.

## Skąd Firmowid bierze stawkę VAT?

Ze Stripe. Stawka to ta, którą Stripe naliczył klientowi. Firmowid jej nie zgaduje. Firma zwolniona z VAT dostaje pozycje ze stawką „zw”.

Czynny podatnik VAT, któremu Stripe nie naliczył podatku przy choćby jednej pozycji, faktury automatycznej nie dostanie. Dotyczy to stawki 0%, zwolnienia, odwrotnego obciążenia i usług dla firm spoza Polski. Ekran płatności pokazuje wtedy, że fakturę trzeba wystawić ręcznie, a Firmowid sprawdza też, czy suma faktury zgadza się z kwotą pobraną przez Stripe.

## Co Firmowid robi ze zwrotem w Stripe?

Wystawia korektę i wysyła ją do KSeF.

| Zwrot w Stripe                                | Co się dzieje                       |
| --------------------------------------------- | ----------------------------------- |
| pełny                                         | korekta do zera, automatycznie      |
| częściowy z notą kredytową wskazującą pozycje | korekta tych pozycji, automatycznie |
| częściowy bez noty kredytowej                 | do korekty ręcznej                  |
| do płatności bez faktury                      | bez korekty                         |

Automatyczne korekty z ostatnich 7 dni widać w Skrzynce, żeby je przejrzeć. Tam trafiają też płatności bez faktury i zwroty bez korekty. Administratorzy planów z powiadomieniami e-mail dostają zbiorczą wiadomość o sprawach do ręcznej obsługi.

## Klient bez NIP: faktura czy nie?

Nabywca z polskim albo zagranicznym numerem podatkowym zawsze dostaje fakturę. Dla nabywców bez numeru administrator wybiera jedno z dwóch ustawień: „Wystaw fakturę” albo „Nie wystawiaj faktury”.

Pojedyncza płatność może zmienić to ustawienie. Wystarczy dodać w Stripe metadane `firmowid_invoice` z wartością `issue` albo `skip`, w Payment Intent, Checkout Session albo fakturze Stripe. Pierwszeństwo ma Payment Intent. Pominiętą płatność można zafakturować później przyciskiem, a faktura idzie wtedy do KSeF.

## Czego integracja nie zrobi?

Nie wystawi faktur do płatności sprzed połączenia. Nie wystawi paragonu. Nie rozliczy sama płatności z zerowym VAT u czynnego podatnika VAT ani częściowego zwrotu bez noty kredytowej. Odłączenie Stripe zostawia wystawione faktury i odinstalowuje aplikację w Stripe, a odinstalowanie jej po stronie Stripe od razu usuwa połączenie w Firmowidzie.

## Firmowid ze Stripe

Firmowid budujemy dla małych firm usługowych. Pokazuje, ile zostaje z każdego projektu i klienta, a faktury z KSeF, przelewy z banku i czas pracy są w nim w jednym miejscu. Integracja ze Stripe jest w każdym planie, także w Darmowym za 0 zł. Gdy sprzedajesz przez własny sklep albo system, który nie używa Stripe, faktury do KSeF wystawi [publiczne API](/funkcje/api).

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
