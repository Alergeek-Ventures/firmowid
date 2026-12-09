---
title: "Program do faktur z mBank, PKO, ING, Pekao: wpłata a faktura"
description: "Moduły faktur w mBanku, PKO, ING, Pekao i czterech innych bankach: ceny oraz to, jak Firmowid sam łączy przelew z fakturą sprzedaży i kosztową."
published: 2026-12-21
updated: 2026-12-21
category: bank-i-platnosci
---

> **Najważniejsze wnioski**
>
> - Osiem dużych banków ma moduł do faktur z KSeF z fakturowaniem za 0 zł. Automatyczne zamknięcie faktury sprzedaży wpłatą od klienta opisuje tylko Santander przez inFakt, a Millennium je zapowiada.
> - Firmowid czyta konto przez Open Banking, tylko do odczytu, i sam przypina przelew do faktury sprzedaży albo kosztowej, gdy para jest prawie pewna.
> - Jeden przelew za kilka faktur rozlicza asystent AI w aplikacji, plugin w ChatGPT albo Claude przez MCP.
> - Plan Darmowy obejmuje jeden podłączony bank, a wygasłą zgodę odnawia się z pozycji w Skrzynce.

Program do faktur z kontem w mBanku, PKO, ING czy Pekao można mieć na dwa sposoby. Pierwszy to moduł w bankowości, zwykle darmowy przy samym fakturowaniu. Drugi to osobny program, który łączy się z kontem przez Open Banking i porównuje przelewy z fakturami. Różnica wychodzi przy pytaniu, kto zapłacił: banki opisują głównie płacenie faktur kosztowych, a o wpływach za faktury sprzedaży milczą.

## Co banki oferują same?

Moduł w bankowości to najczęściej program partnera banku, osadzony w serwisie transakcyjnym. mBank, Millennium i Credit Agricole korzystają z CashDirector, Santander z inFaktu, Alior z Comarch Betterfly.

| Bank i moduł                                                                                                                      | Cena                                                                         | Wpłata za fakturę sprzedaży                                                          |
| --------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- | ------------------------------------------------------------------------------------ |
| [mBank, mOrganizer finansów](https://www.mbank.pl/firmy/ksiegowosc/fakturowanie/)                                                 | fakturowanie 0 zł, pakiety 10, 45 i 99 zł netto miesięcznie                  | strona banku tego nie opisuje                                                        |
| [PKO BP, e-Księgowość](https://www.pkobp.pl/firmy/konta/eksiegowosc/)                                                             | pakiet Podstawowy 0 zł, Standardowy 10 zł, Rozszerzony 45 zł miesięcznie     | monitoring płatności od pakietu Standardowego, automatycznego oznaczania nie opisuje |
| [ING, ING Księgowość i płatności za faktury z KSeF](https://www.ingksiegowosc.pl/uslugi-dodatkowe/krajowy-system-e-faktur)        | fakturowanie 0 zł dla klientów ING, samodzielna księgowość 20 zł miesięcznie | status „opłacona” zmienia się sam przy fakturach kosztowych zapłaconych w ING        |
| [Pekao, Księgowość z Żubrem](https://www.pekao.com.pl/przedsiebiorcy/uslugi-dodatkowe/ksef.html)                                  | fakturowanie 0 zł, Self Service 9 zł, Biznes 45 zł netto miesięcznie         | strona banku tego nie opisuje                                                        |
| [Santander, eKsięgowość inFakt](https://www.infakt.pl/eksiegowosc-santander/)                                                     | inFakt KSeF 0 zł, Faktury 4,99 zł, Samodzielna Księgowość 39,99 zł           | inFakt oznacza fakturę jako opłaconą, gdy tytuł ma jej numer, a kwota brutto pasuje  |
| [Millennium, Millennium Księgowość](https://bankmillennium.pl/biznes/produkty/ksiegowosc)                                         | fakturowanie 0 zł, samodzielna księgowość 30 zł miesięcznie                  | powiązanie faktury z płatnością bank zapowiada jako przyszłą funkcję                 |
| [Alior, Comarch Betterfly](https://bank.pl/?p=540622)                                                                             | eFaktury 0 zł do 10 faktur miesięcznie, eFaktury Plus od 47,90 zł rocznie    | status płatności przy fakturach kosztowych                                           |
| [Credit Agricole, Księgowość dla Biznesu](https://bank.pl/rozliczanie-podatkow-i-faktur-online-z-credit-agricole-i-cashdirector/) | fakturowanie 0 zł, pakiety 10, 45 i 200 zł miesięcznie                       | strona banku tego nie opisuje                                                        |

Stan na 9.12.2026. Ceny pakietów według stron banków i zestawienia moneteo.com.

![Tabela ośmiu banków: mBank, PKO BP, ING, Pekao, Santander, Millennium, Alior i Credit Agricole mają moduł do faktur z KSeF z fakturowaniem za 0 zł, a o automatycznym zamknięciu faktury sprzedaży wpłatą od klienta piszą tylko Santander przez inFakt i Millennium jako zapowiedź.](/images/guides/program-do-faktur-z-bankiem.webp)

PKO BP, Pekao i Millennium kierują swoje moduły przede wszystkim do jednoosobowych działalności, a e-Księgowość PKO wymaga rachunku w PKO. O samym KSeF w bankowości i o bezpłatnych aplikacjach ministerstwa więcej mówi tekst [KSeF w banku, aplikacja MF czy program](/poradnik/ksef-w-banku-aplikacja-mf-czy-program).

## Jak program do faktur łączy się z kontem w banku?

Przez usługę dostępu do informacji o rachunku, wprowadzoną dyrektywą PSD2 i ustawą o usługach płatniczych. Dostawca takiej usługi musi mieć wpis w rejestrze Komisji Nadzoru Finansowego. Firmowid korzysta z GoCardless, a listę polskich banków pobiera od niego na bieżąco. mBank, PKO BP, ING i Pekao są na niej obok Millennium, Aliora, BNP Paribas, Revoluta i Wise.

Połączenie zakłada administrator firmy w Firmowidzie. W „Kontach bankowych” klika „Nowe konto”, wybiera kafel banku i loguje się w bankowości jak zwykle. Tam wskazuje rachunki i potwierdza zgodę na odczyt sald, szczegółów rachunku i transakcji. Login i hasło zostają w banku. Po powrocie Firmowid pobiera historię do 90 dni wstecz, więc dopasowanie obejmuje też faktury z ostatnich trzech miesięcy.

Rachunek w kilku walutach pojawia się jako kilka kont. Opcja „Domyślne dla {waluta}” wskazuje, który rachunek wchodzi na faktury w euro, a który na złotowe. Krok po kroku ze zrzutami ekranu opisuje instrukcja [podłączenia konta bankowego](/pomoc/podlaczenie-konta-bankowego), a Revolut i Wise osobny tekst o [kontach wielowalutowych](/poradnik/revolut-wise-program-do-faktur).

## Jak Firmowid łączy przelew z fakturą?

Po każdym pobraniu przelewów z banku, co godzinę i po dodaniu faktury kosztowej Firmowid zestawia nieopłacone faktury z przelewami bez pary. Wpływy porównuje z fakturami sprzedaży, wydatki z kosztowymi. Pod uwagę bierze tylko przelewy zaksięgowane od 30 dni przed wystawieniem faktury do 60 dni po terminie płatności, z kwotą w granicach 90 do 110% kwoty faktury.

Każda para dostaje ocenę pewności. Liczy się w niej:

- numer faktury w tytule przelewu, najmocniejszy sygnał;
- nazwa nadawcy albo odbiorcy porównana z kontrahentem;
- różnica kwot i kwota wpisana w tytule;
- liczba dni między przelewem a terminem płatności albo datą wystawienia;
- numer rachunku i waluta.

Gdy ocena przekroczy bardzo wysoki próg pewności, Firmowid łączy parę sam, a faktura dostaje plakietkę „Komplet”. Słabsze pary trafiają na listę „Potencjalne transakcje dla dokumentu” przy fakturze i „Potencjalne faktury dla tej transakcji” przy przelewie, z przyciskiem „Zatwierdź”. Ocena pochodzi z modelu statystycznego o stałych wagach, więc ta sama para zawsze dostaje ten sam wynik.

Przykład: faktura FV 14/12/2026 na 12 300 zł, a dwa dni po terminie wpływa 12 300 zł od tego samego klienta z numerem faktury w tytule. Taka para zamyka się bez kliknięcia. Gdy klient wpisze tylko „za usługi”, ta sama wpłata pojawi się jako propozycja.

Faktury w walutach też się łączą. Przy fakturze w euro zapłaconej na rachunek złotowy obie kwoty są przeliczane po kursie z dnia, a zgodna waluta podnosi ocenę. Fakturę zapłaconą gotówką albo przelew między własnymi rachunkami zamyka przycisk „Pomiń”, a „Przywróć” cofa tę decyzję.

Efekt widać w kilku miejscach. Lista faktur ma filtr „Niedopasowane”, karta kontrahenta filtry „Nieopłacone” i „Opłacone”, a Skrzynka pokazuje zaległe faktury sprzedaży z liczbą dni zwłoki. Do tego dochodzi rentowność: wpłaty i koszty przypięte do faktur pokazują, ile naprawdę zostaje z klienta i projektu. Szczegóły progów opisuje [pomoc o dopasowaniu przelewów](/pomoc/dopasowanie-przelewow).

## Jak rozliczyć jeden przelew za kilka faktur?

Przez asystenta AI. Na stronie przelewu przycisk „Zapytaj” otwiera rozmowę z podpowiedziami, takimi jak „To był przelew zbiorczy za kilka dokumentów” albo „Ta transakcja opłaciła kilka faktur z poprzedniego miesiąca”. Asystent AI wyszukuje nieopłacone faktury tego klienta i po akceptacji przypina do każdej z nich ten sam przelew. Działa to też w drugą stronę: kilka wpłat można przypiąć do jednej faktury, na przykład przy ratach.

W aplikacji asystent AI jest od planu Przedsiębiorca. Ten sam efekt w planie Darmowym daje [plugin w ChatGPT](/funkcje/chatgpt) albo [połączenie z Claude przez MCP](/funkcje/claude-chatgpt-mcp). Wystarczy napisać na przykład: „Przelew 18 450 zł od klienta z 12 grudnia opłacił trzy faktury z listopada, połącz je”. Narzędzia MCP przypinają przelew dopiero po zgodzie osoby z rolą księgowość albo administrator.

Od 1 stycznia 2027 r. czynni podatnicy VAT wpisują w tytule przelewu numer KSeF albo identyfikator zbiorczy faktur (art. 108g ustawy o VAT). Zasady opisuje tekst o [numerze KSeF w przelewie](/poradnik/numer-ksef-w-przelewie-2027), a tytuł przelewu zbiorczego poradnik [jeden przelew za kilka faktur](/poradnik/jeden-przelew-za-kilka-faktur).

## Ile banków można podłączyć w każdym planie?

| Plan           | Cena netto miesięcznie | Podłączone banki |
| -------------- | ---------------------- | ---------------- |
| Darmowy        | 0 zł                   | 1                |
| Mini           | 9 zł                   | 2                |
| Przedsiębiorca | 29 zł                  | 3                |
| Firma          | 149 zł                 | bez limitu       |

Limit liczy banki, nie rachunki: kilka rachunków w jednym banku to jedna pozycja. Faktury sprzedaży i wysyłka do KSeF są bez limitu w każdym planie. Konto dodane przyciskiem „Dodaj ręcznie”, z samym numerem IBAN do faktur, do limitu się nie wlicza.

## Co, gdy zgoda w banku wygaśnie?

Zgoda w GoCardless obowiązuje 90 dni. Po tym czasie karta konta pokazuje „Konto rozłączone”, a w Skrzynce pojawia się pilna pozycja z nazwą konta i dopiskiem „synchronizacja wstrzymana”, z datą ostatniego pobrania transakcji. Przycisk „Odnów zgodę” prowadzi prosto do kont bankowych. Tam „Połącz ponownie” otwiera stronę banku, gdzie zgodę potwierdza się jeszcze raz.

Po odnowieniu historia, dopasowania i nazwa konta zostają na miejscu, a nowe przelewy znów trafiają do porównania z fakturami.

## Najczęstsze pytania

### Czy podłączenie banku do programu jest bezpieczne?

Dostęp obejmuje tylko odczyt sald i historii, a logowanie odbywa się na stronie banku. Hasło do bankowości nie trafia ani do GoCardless, ani do Firmowida.

### Czy program zrobi przelew za fakturę kosztową?

Zgoda w Open Banking dotyczy odczytu, więc przelewy zleca się w bankowości. Firmowid po zapłacie sam odnajduje wydatek i przypina go do faktury kosztowej.

### Co, jeśli mojego banku nie ma na liście?

Konto dodaje się przyciskiem „Dodaj ręcznie”, z nazwą, właścicielem, numerem IBAN i walutą. Numer trafia wtedy na faktury jako rachunek do wpłat.

### Czy można korzystać z modułu banku i Firmowida jednocześnie?

Tak. Faktury wystawione w module banku trafiają do KSeF, a Firmowid pobiera z KSeF faktury firmy bez względu na to, gdzie powstały, i łączy je z przelewami.

## Źródła

- Strony banków podane w tabeli, dostęp 9.12.2026.
- [moneteo.com: KSeF a konto firmowe, zmiany w bankach](https://moneteo.com/artykuly/ksef-konto-firmowe-zmiany-w-bankach), dostęp 9.12.2026.
- [bank.pl: mBank i CashDirector](https://bank.pl/?p=538139), [ING](https://bank.pl/?p=539026), dostęp 9.12.2026.
- [Komisja Nadzoru Finansowego: działalność AISP](https://www.knf.gov.pl/dla_rynku/procesy_licencyjne/platniczy/AISP/Informacje_Ogolne_Dzialalnosc_AISP), dostęp 9.12.2026.
- Art. 108g ustawy o VAT z 11 marca 2004 roku: numer KSeF w tytule przelewu od 2027 roku.
- [Firmowid: cennik](https://firmowid.pl/cennik) i napisy w aplikacji, stan 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
