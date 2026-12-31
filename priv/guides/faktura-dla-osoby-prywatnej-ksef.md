---
title: "Faktura dla osoby prywatnej a KSeF: czy trzeba ją wysłać?"
description: "Faktury dla osoby prywatnej nie trzeba wysyłać do KSeF. Kiedy warto zrobić to dobrowolnie, jak ją wystawić bez NIP i jak klient dostaje PDF z kodem QR."
published: 2026-11-23
updated: 2026-12-30
category: ksef-w-praktyce
read_next:
  - kasa-fiskalna-paragon-z-nip-po-2026
  - limit-10000-ksef
  - najem-ksef
product_top:
  heading: "Wystaw fakturę dla osoby prywatnej bez NIP"
  text: "W Firmowidzie sam wybierasz, czy trafi do KSeF, i możesz od razu wysłać ją klientowi e-mailem. Plan Darmowy kosztuje 0 zł."
---

Faktury dla osoby prywatnej nie trzeba wysyłać do KSeF. Ministerstwo Finansów odpowiada: „Wystawianie w KSeF faktur na rzecz konsumentów nie jest obowiązkowe”. Sprzedawca może taką fakturę wystawić w systemie dobrowolnie, bez NIP nabywcy, i wtedy sam przekazuje ją klientowi.

| Nabywca                                         | Faktura w KSeF | Jak trafia do nabywcy                                         |
| ----------------------------------------------- | -------------- | ------------------------------------------------------------- |
| Osoba prywatna (konsument)                      | dobrowolnie    | wydruk albo PDF, przy fakturze z KSeF z kodem QR              |
| Przedsiębiorca kupujący na prywatny użytek      | dobrowolnie    | wydruk albo PDF, przy fakturze z KSeF z kodem QR              |
| Osoba na działalności nierejestrowanej, bez NIP | obowiązkowo    | poza systemem, z kodem QR, bo bez NIP nie pobierze jej z KSeF |
| Firma z NIP                                     | obowiązkowo    | w KSeF                                                        |

## Czy fakturę na osobę prywatną trzeba wysłać do KSeF?

Nie. W podręczniku KSeF 2.0 faktury „na rzecz osoby fizycznej nieprowadzącej działalności gospodarczej (konsumenta)” są na liście wyłączeń z obowiązku, które wynikają ze statusu stron transakcji. Dla tego wyłączenia w harmonogramie MF nie ma daty końcowej, inaczej niż dla limitu 10 000 zł i faktur z kas rejestrujących, które kończą się 31 grudnia 2026 r.

Tak samo ministerstwo traktuje zakup prywatny przedsiębiorcy. O fakturach dla osób prowadzących działalność, które dotyczą zakupu „na użytek prywatny (czyli stanowiące w istocie transakcję B2C)”, MF pisze, że ich wystawianie „będzie w KSeF dobrowolne”.

## Czy w KSeF można wystawić fakturę na osobę prywatną?

Można. Sprzedawca sam decyduje, a decyzja nie wiąże go na przyszłość. W odpowiedziach MF czytamy: „Przepisy nie nakładają wymogu, wskazującego, że jeśli podatnik zdecyduje się wystawiać faktury konsumenckie w KSeF to musi już wystawiać w nim wszystkie tego typu faktury”.

Dotyczy to także faktury do paragonu. Przedsiębiorcy z kasą fiskalną online, który chce wszystkie faktury wystawiać w systemie, ministerstwo odpisało, że „może taką fakturę wystawić w KSeF (w tym fakturę do paragonu)”. Zasady dla kas zmieniają się od 2027 r., o czym jest osobny tekst: [kasa fiskalna i paragon z NIP po 2026 r.](/poradnik/kasa-fiskalna-paragon-z-nip-po-2026)

## Jak wystawić fakturę w KSeF dla osoby fizycznej bez NIP?

W danych nabywcy wpisuje się imię, nazwisko i adres, a zamiast identyfikatora podatkowego zaznacza jego brak. W strukturze e-faktury służy do tego pole BrakID z wartością „1” w części Podmiot2. Numeru PESEL się nie podaje, bo według MF „struktura e-Faktury nie przewiduje pola dedykowanego wskazaniu numeru PESEL”.

| Pole          | Faktura dla firmy        | Faktura dla osoby prywatnej |
| ------------- | ------------------------ | --------------------------- |
| Nazwa nabywcy | nazwa firmy              | imię i nazwisko             |
| Adres         | tak                      | tak                         |
| NIP nabywcy   | tak                      | nie, pole BrakID            |
| PESEL         | nie                      | nie                         |
| Stawka VAT    | według towaru lub usługi | według towaru lub usługi    |

NIP sprzedawcy jest zawsze obowiązkowy. Ministerstwo pisze: „W KSeF nie ma technicznej możliwości wystawienia faktury bez NIP sprzedawcy”.

## Jak osoba prywatna dostaje fakturę z KSeF?

Konsument nie loguje się do systemu i niczego z niego nie pobiera. Sprzedawca, który wystawił fakturę w KSeF, według MF „przekaże ją nabywcy w uzgodniony z nim sposób np. w postaci wydruku lub jako plik pdf wysłany w wiadomości e-mail, opatrzony dodatkowo kodem QR z oznaczeniem numeru KSeF”.

Osoba fizyczna nie musi kupować programu ani abonamentu, żeby odbierać faktury za telewizor czy laptop. Jeżeli sprzedawca nie korzysta przy takiej sprzedaży z KSeF, faktury według ministerstwa „będą mogły być nadal wystawione papierowo lub elektronicznie (np. wysłane mailem)”.

Faktura konsumencka może też powstać w trybie offline24. Wydana klientowi przed przesłaniem do systemu ma dwa kody z napisami OFFLINE i CERTYFIKAT. Więcej: [tryb offline w KSeF](/poradnik/tryb-offline-ksef).

## Kiedy można wystawić fakturę na osobę fizyczną?

Na jej żądanie. Art. 106b ust. 3 ustawy o VAT daje nabywcy 3 miesiące na zgłoszenie żądania, licząc od końca miesiąca, w którym dostarczono towar, wykonano usługę albo otrzymano zapłatę. KSeF tych terminów nie zmienił, co MF potwierdza w odpowiedzi dla jednostki zwolnionej z VAT: wystawianie faktur B2C odbywa się „na żądanie konsumenta”.

## Czy faktury dla osób prywatnych liczyły się do limitu 10 000 zł?

Nie. Limit 10 000 zł brutto miesięcznie, który obowiązywał do 31 grudnia 2026 r., obejmował wyłącznie faktury wymagające wystawienia w systemie. Ministerstwo wyjaśnia: „Faktury konsumenckie nie są objęte obowiązkowym KSeF”. Nie wliczała się do niego też sprzedaż dla osób prywatnych zarejestrowana tylko na kasie. Jak liczyło się próg, opisuje tekst [limit 10 000 zł w KSeF](/poradnik/limit-10000-ksef).

## Jak wystawić fakturę jako działalność nierejestrowana?

Tu są dwie różne sytuacje.

| Sytuacja                                                            | Co mówi MF                                                                                             |
| ------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Kupuje osoba na działalności nierejestrowanej, bez NIP              | faktura w KSeF, bo „nabywca ten jest podatnikiem w rozumieniu ustawy o VAT”, a w danych nabywcy BrakID |
| Sprzedaje osoba bez NIP, która ma obowiązek wystawić fakturę w KSeF | potrzebny NIP sprzedawcy, a MF wskazuje zgłoszenie NIP-7 i VAT-R w urzędzie skarbowym                  |

Sprzedawca musi sam ustalić, kim jest nabywca. Jeden ze sprzedawców napisał na forum swojego programu do faktur: „Powodzenia w odróżnianiu (po imieniu i nazwisku?), kiedy kupuje rolnik/osoba na działalność niezarejestrowaną, a kiedy osoba na użytek prywatny”. Odpowiedzi MF tego nie rozstrzygają.

## Faktura dla osoby prywatnej w Firmowidzie

Firmowid, nasz [program do KSeF](/ksef), wystawia faktury dla firm i dla osób prywatnych. Po [rejestracji](/rejestracja) pierwszy płatny plan jest przez 60 dni bezpłatny, a kartę podajesz przy jego wyborze.

W pierwszym kroku kreatora wybierasz typ nabywcy: firma albo osoba prywatna. Osobę prywatną wybierasz tylko wtedy, gdy kupuje na własny użytek. Przy osobie prywatnej z Polski jest pole „PESEL (opcjonalnie)”. Numer drukuje się na PDF, do KSeF nie jest wysyłany. Po zaznaczeniu „Wyślij fakturę e-mailem do kontrahenta po otrzymaniu numeru KSeF” klient dostaje PDF z kodem QR.

W podglądzie faktury dla osoby prywatnej wybierasz „Wystaw poza KSeF” albo „Wystaw w KSeF”. Przy wystawieniu poza KSeF potwierdzasz, że nabywca kupuje prywatnie. Taka faktura ma od razu numer i PDF, ale nie dostaje numeru KSeF ani kodu QR i nie da się jej później wysłać do systemu. Do jej wystawienia nie trzeba łączyć Firmowida z KSeF, a e-mail do klienta wychodzi zaraz po wystawieniu. Gdy nabywca ma polski NIP, zostaje tylko wystawienie w KSeF.

Korektę faktury wystawionej poza KSeF też wystawiasz poza systemem. Jeśli faktura albo jej wcześniejsza korekta jest już w KSeF, kolejna korekta również tam trafia. Faktury dla osób prywatnych mają domyślnie osobną numerację, którą można wyłączyć w ustawieniach firmy. Więcej w tekście o [numeracji faktur](/poradnik/numeracja-faktur-ksef).

Przez Claude i ChatGPT wystawisz fakturę tylko dla firmy z numerem NIP albo jego zagranicznym odpowiednikiem. Fakturę dla osoby prywatnej wystawiasz w aplikacji.

![Faktura dla osoby prywatnej i dla przedsiębiorcy kupującego prywatnie jest w KSeF dobrowolna, a nabywca dostaje wydruk albo PDF, przy fakturze z KSeF z kodem QR. Faktura dla osoby na działalności nierejestrowanej bez NIP i dla firmy z NIP jest w KSeF obowiązkowa. Do KSeF nie trafia NIP ani PESEL osoby prywatnej, w danych nabywcy zaznacza się pole BrakID.](/images/guides/faktura-osoba-prywatna-ksef-kiedy-obowiazkowa.webp)

## Źródła

- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/) (wersja z 10.11.2026), dostęp 23.11.2026.
- [MF: Podręcznik KSeF 2.0, cz. I](https://ksef.podatki.gov.pl/media/dmrfdixs/podrecznik-ksef-20-cz-i-rozpoczecie-korzystania-z-ksef-06082026.pdf) (wersja z sierpnia 2026 r., wyłączenia z obowiązku i harmonogram), dostęp 23.11.2026.
- Ustawa z 11 marca 2004 r. o podatku od towarów i usług, art. 106b ust. 3.

_To informacja ogólna, nie porada podatkowa._
