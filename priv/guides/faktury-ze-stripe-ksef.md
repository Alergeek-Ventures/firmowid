---
title: "Faktury ze Stripe w KSeF: płatności, zwroty i korekty automatycznie"
meta_title: "Faktury ze Stripe w KSeF: płatności, zwroty i korekty"
description: "Stripe nie wysyła faktur do KSeF. Jak wystawiać faktury do płatności Stripe i co ze zwrotami, osobami prywatnymi i kasą fiskalną. Porównanie integracji."
published: 2026-12-05
updated: 2026-12-30
category: bank-i-platnosci
read_next:
  - revolut-wise-program-do-faktur
  - faktura-w-walucie-ksef
  - dopasowanie-przelewow-do-faktur
---

Stripe nie wysyła faktur do KSeF. Integrację Firmowida ze Stripe zbudowaliśmy na prośbę użytkowników. Jest dla firm, które sprzedają przez Stripe i chcą, żeby faktura w KSeF powstawała zaraz po płatności.

Stripe wystawia dokumenty PDF, a w KSeF liczy się tylko faktura z numerem KSeF. Każda płatność od firmy z NIP wymaga więc faktury z programu połączonego z KSeF.

Tekst dotyczy faktur dla Twoich klientów, a nie faktury od Stripe za prowizję.

## Czy każda płatność w Stripe wymaga faktury w KSeF?

Zależy od nabywcy.

| Kto płaci przez Stripe    | Faktura                | KSeF                            |
| ------------------------- | ---------------------- | ------------------------------- |
| Polska firma z NIP        | zawsze                 | obowiązkowo                     |
| Firma z UE lub spoza UE   | tak                    | tak, klient dostaje ją e-mailem |
| Osoba prywatna z Polski   | na żądanie, do 3 mies. | dobrowolnie                     |
| Osoba prywatna z UE (OSS) | według OSS             | nie                             |

Fakturę dla firmy wystawia się zawsze, zgodnie z art. 106b ust. 1 ustawy o VAT. Największe firmy wystawiają w KSeF od 1 lutego 2026 r., pozostałe od 1 kwietnia. Najmniejsze firmy, które korzystały z [limitu 10 000 zł](/poradnik/limit-10000-ksef) miesięcznie, robią to od 1 stycznia 2027 r.

## Czy Stripe Invoicing wystarczy do KSeF?

Nie. Stripe Invoicing tworzy PDF i wysyła klientowi link do zapłaty. Fakturą w KSeF jest dopiero plik w strukturze FA(3), który system przyjął i oznaczył numerem KSeF. Wysłać go może tylko podmiot, któremu firma nadała uprawnienia w KSeF. Stripe tego nie robi (stan na 1 grudnia 2026 r.).

PDF ze Stripe lepiej wtedy wyłączyć. Inaczej klient dostanie dwa dokumenty za jedną płatność.

## Co ze zwrotem pieniędzy w Stripe?

Zwrot nie anuluje faktury. Faktury przyjętej przez KSeF nie da się zmienić ani usunąć. Potrzebna jest faktura korygująca z numerem KSeF faktury pierwotnej. Przy pełnym zwrocie jest to korekta do zera.

Stripe zwraca pieniądze i zmienia status płatności. Fakturę korygującą wystawia program do faktur albo człowiek.

## Czy przy płatnościach Stripe potrzebna jest kasa fiskalna?

Przy usługach dla osób prywatnych kasa może nie być potrzebna. Zwolnienie z poz. 42 załącznika do rozporządzenia o kasach (Dz.U. 2024 poz. 1902) działa do 31 grudnia 2027 r. Warunek: sprzedawca „otrzyma w całości zapłatę za wykonaną czynność za pośrednictwem poczty, banku lub spółdzielczej kasy oszczędnościowo-kredytowej”, a z ewidencji wynika, czego zapłata dotyczy.

Instytucji płatniczych przepis nie wymienia. To, czy płatność przez Stripe spełnia ten warunek, warto potwierdzić w biurze rachunkowym. Zwolnienie nie obejmuje niektórych usług, na przykład prawniczych, doradztwa podatkowego i opieki medycznej świadczonej przez lekarzy (§ 4).

## Jakie programy wystawiają faktury z płatności Stripe?

Stan na 1 grudnia 2026 r., ze stron producentów i Zapiera:

|                      | Firmowid           | Fakturownia     | inFakt         | iFirma, wFirma |
| -------------------- | ------------------ | --------------- | -------------- | -------------- |
| Połączenie           | aplikacja w Stripe | klucz API       | Zapier         | brak           |
| Faktura do płatności | automatycznie      | automatycznie   | przez Zapier   | nie            |
| Do KSeF              | tak                | według ustawień | brak danych    | nie            |
| Zwrot jako korekta   | automatycznie      | nie opisano     | nie            | nie            |
| Paragon              | nie                | tak             | nie            | nie            |
| Starsze płatności    | nie                | import          | brak danych    | nie            |
| Plan                 | także Darmowy      | nie podano      | według Zapiera | nie dotyczy    |

Najbardziej zbliżone możliwości ma Fakturownia. Obsługuje paragony i import starszych płatności, których Firmowid nie ma. O korekcie po zwrocie jej strona nie pisze.

## Jak działa integracja Firmowida ze Stripe?

Administrator klika „Połącz ze Stripe” w Ustawieniach, w Integracjach. Wcześniej firma musi mieć połączony KSeF. Stripe instaluje wtedy aplikację Firmowid, która tylko czyta dane. Kluczy nie trzeba kopiować. Kto woli, może połączyć się ograniczonym kluczem z prawem odczytu, także produktów.

Dalej każda płatność idzie tak samo:

1. Klient płaci w Stripe: przez fakturę Stripe, Checkout albo Payment Intent.
2. Firmowid co 5 minut pobiera nowe udane płatności.
3. Wystawia jedną fakturę do jednej płatności, oznaczoną jako opłacona w dniu płatności. Forma płatności pochodzi ze Stripe: karta, BLIK albo inna metoda.
4. Wysyła ją do KSeF.
5. Polska firma odbiera fakturę z KSeF. Osoba prywatna i klient z zagranicy dostają ją e-mailem, na adres zapisany w Stripe.

Faktura od razu ma status opłaconej, więc nie czeka na przelew. Przy płatności w euro faktura też jest w euro, a VAT jest przeliczony na złote po kursie średnim NBP.

W ustawieniach połączenia wybiera się rodzaj dokumentu: fakturę VAT opłaconą w dniu płatności albo fakturę zaliczkową, gdy płatność przychodzi przed sprzedażą. Można tam też ustawić osobną numerację faktur ze Stripe.

## Skąd Firmowid bierze stawkę VAT?

Ze Stripe. Firmowid przyjmuje stawkę, którą naliczył Stripe, i sam żadnej nie dobiera. U podatnika zwolnionego z VAT każda pozycja ma stawkę „zw”.

Gdy czynny podatnik VAT ma w płatności pozycję, przy której Stripe nie naliczył podatku, faktura nie wystawi się automatycznie. Dotyczy to stawki 0%, zwolnienia, odwrotnego obciążenia i usług dla firm z zagranicy. Przy takiej płatności Firmowid pokazuje, że podatek trzeba ustawić w Stripe i wystawić fakturę ręcznie. Firmowid sprawdza też, czy suma faktury zgadza się z kwotą ze Stripe.

## Co Firmowid robi ze zwrotem w Stripe?

Wystawia korektę i wysyła ją do KSeF.

| Zwrot w Stripe                                | Co się dzieje                       |
| --------------------------------------------- | ----------------------------------- |
| pełny                                         | korekta do zera, automatycznie      |
| częściowy z notą kredytową wskazującą pozycje | korekta tych pozycji, automatycznie |
| częściowy bez noty kredytowej                 | do korekty ręcznej                  |
| do płatności z fakturą zaliczkową             | do korekty ręcznej                  |
| do płatności bez faktury                      | bez korekty                         |

Korekty z ostatnich 7 dni widać w Skrzynce. Tam trafiają też płatności bez faktury, zwroty bez korekty i informacja, że Firmowid nie może odczytać płatności ze Stripe. Jeśli plan ma powiadomienia e-mail, administratorzy dostają o płatnościach bez faktury i zwrotach bez korekty zbiorczą wiadomość.

Po połączeniu strona Stripe w Firmowidzie pokazuje historię płatności i zwrotów: fakturę, stan w KSeF, wysłany e-mail i powód błędu. Fakturę, której nie udało się wystawić, wystawisz ponownie po poprawieniu danych płatności w Stripe.

## Klient bez NIP: faktura czy nie?

Nabywca z numerem podatkowym, polskim albo zagranicznym, zawsze dostaje fakturę. O nabywcach bez numeru decyduje ustawienie: „Wystaw fakturę” albo „Nie wystawiaj faktury”.

Dla jednej płatności albo produktu można to zmienić. W Stripe dodajesz metadane `firmowid_invoice` z wartością `issue` albo `skip`. Działa to w Payment Intent, Checkout Session, fakturze Stripe i na produkcie. Metadane płatności wygrywają z produktem, a wśród nich pierwszeństwo ma Payment Intent. Gdy produkty w jednej płatności mają różne ustawienia, płatność zatrzymuje się z błędem. Fakturę do pominiętej płatności wystawisz później przyciskiem przy tej płatności.

## Czego integracja nie zrobi?

Płatności sprzed połączenia zostają bez faktur. Paragonów integracja nie wystawia. Ręcznie trzeba obsłużyć płatność bez naliczonego VAT u czynnego podatnika, częściowy zwrot bez noty kredytowej i zwrot do faktury zaliczkowej.

Po odłączeniu Stripe faktury zostają, a aplikacja w Stripe się odinstalowuje. Działa to też w drugą stronę: odinstalujesz ją w Stripe, a połączenie w Firmowidzie znika.

## Firmowid ze Stripe

Firmowid jest programem dla małych firm usługowych. Pokazuje, ile zostaje z projektu i klienta. Faktury z KSeF, przelewy z banku i czas pracy są w jednym miejscu. Integracja ze Stripe działa w każdym planie, także w Darmowym za 0 zł. Przy sprzedaży przez własny sklep, bez Stripe, faktury do KSeF można wystawiać przez [publiczne API](/funkcje/api).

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
