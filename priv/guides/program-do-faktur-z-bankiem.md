---
title: "Program do faktur z mBank, PKO, ING, Pekao: wpłata a faktura"
description: "Moduły faktur w mBanku, PKO, ING, Pekao i czterech innych bankach: ceny oraz to, jak Firmowid sam łączy przelew z fakturą sprzedaży i kosztową."
published: 2026-12-21
updated: 2027-01-02
category: bank-i-platnosci
read_next:
  - dopasowanie-przelewow-do-faktur
  - revolut-wise-program-do-faktur
  - ksef-w-banku-aplikacja-mf-czy-program
---

> **Najważniejsze wnioski**
>
> - Osiem dużych banków ma moduł do faktur z KSeF z fakturowaniem za 0 zł. Łączenie wpłat z fakturami wymienia Erste (dawniej Santander) w pakiecie za 55 zł netto miesięcznie, Pekao podaje „automatyczne rozrachunki” bez opisu zasad, a Millennium je zapowiada.
> - Firmowid tylko czyta konto przez Open Banking. Gdy przelew i faktura (sprzedaży albo kosztowa) pasują prawie na pewno, łączy je sam.
> - Przelew za kilka faktur Firmowid rozlicza sam, gdy tytuł wymienia faktury, a kwoty się zgadzają. Pozostałe rozpisuje asystent AI w aplikacji, plugin w ChatGPT albo Claude przez MCP.
> - Jeden bank jest w planie Darmowym. Zgodę odnawia się co 90 dni na stronie kont bankowych, a Skrzynka o tym przypomina.

Faktury z KSeF da się dziś wystawiać prosto z bankowości: w mBanku, PKO, ING, Pekao i kilku innych bankach, często za 0 zł. Można też podpiąć konto do osobnego programu przez Open Banking. Trudniej o odpowiedź na pytanie, kto już zapłacił. Strony banków opisują płacenie faktur kosztowych, a o tym, czy wpłata od klienta oznaczy fakturę sprzedaży jako opłaconą, piszą niewiele.

## Co banki oferują same?

Moduł w bankowości to najczęściej program partnera banku, osadzony w serwisie transakcyjnym. mBank, Erste, Millennium i Credit Agricole korzystają z CashDirector, Alior z Comarch Betterfly.

| Bank i moduł                                                                                                                      | Cena                                                                         | Wpłata za fakturę sprzedaży                                                                           |
| --------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| [mBank, mOrganizer finansów](https://www.mbank.pl/firmy/ksiegowosc/fakturowanie/)                                                 | fakturowanie 0 zł, pakiety 10, 45 i 99 zł netto miesięcznie                  | strona banku tego nie opisuje                                                                         |
| [PKO BP, e-Księgowość](https://www.pkobp.pl/firmy/konta/eksiegowosc/)                                                             | pakiet Podstawowy 0 zł, Standardowy 10 zł, Rozszerzony 45 zł miesięcznie     | monitoring płatności od pakietu Standardowego, automatycznego oznaczania nie opisuje                  |
| [ING, ING Księgowość i płatności za faktury z KSeF](https://www.ingksiegowosc.pl/uslugi-dodatkowe/krajowy-system-e-faktur)        | fakturowanie 0 zł dla klientów ING, samodzielna księgowość 20 zł miesięcznie | status „opłacona” zmienia się sam przy fakturach kosztowych zapłaconych w ING                         |
| [Pekao, Księgowość z Żubrem](https://ksiegowosczzubrem.pl)                                                                        | fakturowanie 0 zł, Self Service 9 zł, Biznes 45 zł netto miesięcznie         | monitoring płatności w pakiecie Biznes, planer „wraz z automatycznymi rozrachunkami”, bez opisu zasad |
| [Erste (dawniej Santander), eKsięgowanie](https://www.erste.pl/firmy/uslugi-dla-firm/eksiegowanie)                                | fakturowanie 0 zł, pakiety 25, 55 i 95 zł netto miesięcznie                  | „Automatyczne łączenie płatności” od pakietu Optymalny za 55 zł, bez opisu zasad                      |
| [Millennium, Millennium Księgowość](https://bankmillennium.pl/biznes/produkty/ksiegowosc)                                         | fakturowanie 0 zł, samodzielna księgowość 30 zł miesięcznie                  | powiązanie faktury z płatnością bank zapowiada jako przyszłą funkcję                                  |
| [Alior, Comarch Betterfly](https://bank.pl/?p=540622)                                                                             | eFaktury 0 zł do 10 faktur miesięcznie, eFaktury Plus od 47,90 zł rocznie    | status płatności przy fakturach kosztowych                                                            |
| [Credit Agricole, Księgowość dla Biznesu](https://bank.pl/rozliczanie-podatkow-i-faktur-online-z-credit-agricole-i-cashdirector/) | fakturowanie 0 zł, pakiety 10, 45 i 200 zł miesięcznie                       | strona banku tego nie opisuje                                                                         |

Stan na 9.12.2026, Erste i Pekao na 30.12.2026. Ceny pakietów według stron banków i zestawienia moneteo.com.

![Porównanie: Firmowid wystawia faktury z KSeF za 0 zł i sam łączy wpłaty z fakturami, z jednym bankiem za 0 zł. Moduły ośmiu banków mają fakturowanie za 0 zł, w Aliorze do 10 faktur. PKO BP ma monitoring płatności od pakietu za 10 zł, Pekao w pakiecie za 45 zł, Erste (dawniej Santander) łączenie płatności od pakietu za 55 zł, Millennium je zapowiada, a mBank, ING, Alior i Credit Agricole nie opisują go dla faktur sprzedaży.](/images/guides/program-do-faktur-z-bankiem.webp)

PKO BP, Pekao i Millennium kierują swoje moduły przede wszystkim do jednoosobowych działalności, a e-Księgowość PKO wymaga rachunku w PKO. O samym KSeF w bankowości i o bezpłatnych aplikacjach ministerstwa więcej mówi tekst [KSeF w banku, aplikacja MF czy program](/poradnik/ksef-w-banku-aplikacja-mf-czy-program).

## Jak program do faktur łączy się z kontem w banku?

Przez usługę dostępu do informacji o rachunku. Ustawa o usługach płatniczych w art. 3 ust. 6 opisuje ją jako „usługę on-line polegającą na dostarczaniu skonsolidowanych informacji” o rachunku prowadzonym u innego dostawcy. Usługa pozwala pobierać dane, ale nie zlecać przelewów, a jej dostawca musi mieć wpis w rejestrze Komisji Nadzoru Finansowego. Firmowid korzysta z GoCardless, a listę polskich banków pobiera od niego na bieżąco. mBank, PKO BP, ING i Pekao są na niej obok Millennium, Aliora, BNP Paribas, Revoluta i Wise.

Konto podłącza administrator. Na stronie „Konta bankowe” klika „Nowe konto”, wybiera kafel banku i loguje się do bankowości tak jak zwykle, z kodem SMS albo potwierdzeniem w aplikacji banku. Loginu i hasła Firmowid nie widzi. Po powrocie od razu pobiera historię z ostatnich 90 dni albo krótszą, jeśli bank udostępnia mniej. Dzięki temu październikowe faktury łączą się z październikowymi wpłatami, choć konto podłączono w grudniu. Nowe przelewy pobiera potem zwykle co dwa dni, a po kliknięciu „Synchronizuj teraz” od razu.

Konto w złotych i subkonto w euro to w Firmowidzie dwa osobne konta. Pierwsze konto w danej walucie jest od razu domyślne i jego numer trafia na faktury w tej walucie. Inne konto wskazuje się w menu konta. Krok po kroku ze zrzutami ekranu opisuje instrukcja [podłączenia konta bankowego](/pomoc/podlaczenie-konta-bankowego), a Revolut i Wise osobny tekst o [kontach wielowalutowych](/poradnik/revolut-wise-program-do-faktur).

## Co widać po podłączeniu mBanku, PKO BP, ING albo Pekao?

Wszystkie cztery banki przechodzą przez tę samą ścieżkę. Na stronie „Dodaj konto bankowe” wybiera się kafel banku, potem link „Kliknij, aby potwierdzić połączenie”, i dalej jest już bankowość. O tym, które rachunki można zaznaczyć i jak potwierdza się zgodę, decyduje bank.

![Strona „Dodaj konto bankowe” w Firmowidzie z kaflami banków: PKO Bank Polski, Bank Pekao, ING, Revolut, Wise i inne](/images/guides/pomoc/bank-2-wybor-banku.webp)

Po powrocie Firmowid zakłada osobne konto dla każdego rachunku, który bank udostępnił w zgodzie. Każde ma numer IBAN, nazwę z banku, właściciela i walutę. Rachunek w złotych, subkonto w euro i drugie w dolarach z jednej zgody dają więc trzy pozycje na liście kont, a w limicie planu wciąż jeden bank.

| Co                       | Jak to działa w Firmowidzie                                                              |
| ------------------------ | ---------------------------------------------------------------------------------------- |
| Zakres zgody             | salda, dane rachunku i transakcje, bez zlecania przelewów                                |
| Historia na start        | tyle dni, ile udostępnia bank, najwyżej 90                                               |
| Nowe przelewy            | co dwa dni, a na żądanie przyciskiem „Synchronizuj teraz”                                |
| Ważność zgody            | 90 dni, datę końca pokazuje karta konta w wierszu „Zgoda banku”                          |
| Rachunek walutowy        | osobne konto z własną walutą, można je oznaczyć jako domyślne dla EUR                    |
| Rachunek, którego nie ma | bank go nie udostępnił: ten sam bank jeszcze raz przez „Nowe konto” albo „Dodaj ręcznie” |
| Import wyciągu           | nie ma, Firmowid nie wczytuje plików MT940 ani CSV                                       |

![Lista kont bankowych w Firmowidzie: rachunki ING w złotych, funtach i dolarach jako trzy osobne konta, jedno oznaczone „Domyślne PLN”](/images/guides/program-do-faktur-z-bankiem-konta-walutowe.webp)

## Jak Firmowid łączy przelew z fakturą?

Po każdym pobraniu przelewów z banku, co godzinę i po dodaniu faktury kosztowej Firmowid zestawia nieopłacone faktury z przelewami bez pary. Wpływy porównuje z fakturami sprzedaży, wydatki z kosztowymi. Do automatycznego łączenia bierze przelewy zaksięgowane od 30 dni przed wystawieniem faktury do 60 dni po terminie płatności, z kwotą w granicach 90 do 110% kwoty faktury.

Każda para dostaje ocenę pewności. Liczy się w niej:

- numer faktury w tytule przelewu, najmocniejszy sygnał,
- nazwa nadawcy albo odbiorcy porównana z kontrahentem,
- różnica kwot i kwota wpisana w tytule,
- liczba dni między przelewem a terminem płatności albo datą wystawienia,
- numer rachunku i waluta.

Ocena to liczba od 0 do 1. Firmowid łączy parę sam dopiero przy ocenie co najmniej 0,9989 i tylko wtedy, gdy nic jej nie przeczy, na przykład numer innej faktury w tytule albo druga, równie pewna para. Faktura dostaje wtedy status „Komplet”. Dla przelewów od 29 grudnia 2026 r. łączy też parę o niższej ocenie, jeśli faktura i przelew nie mają żadnej innej możliwej pary. Ocena pochodzi z modelu statystycznego o stałych wagach, więc ta sama para zawsze dostaje ten sam wynik.

Słabsze pary trafiają do propozycji: przy fakturze w panelu „Dopasuj płatność”, a przy przelewie na jego stronie, w obu miejscach z przyciskiem „Dopasuj”. Propozycje sięgają szerzej niż automat. Pokazują też przelew na inną kwotę albo zaksięgowany do 180 dni po terminie, jeśli jego tytuł wymienia fakturę. Odpowiedź „To nie ta faktura” Firmowid zapamiętuje: nie połączy tej pary sam i nie zaproponuje jej ponownie w Skrzynce. Fakturę spoza propozycji wyszukasz na stronie przelewu przyciskiem „Znajdź fakturę”.

Przykład: faktura FV 14/12/2026 na 12 300 zł, a dwa dni po terminie wpływa 12 300 zł od tego samego klienta z numerem faktury w tytule. Taka para łączy się bez kliknięcia. Gdy klient wpisze tylko „za usługi”, ta sama wpłata pojawi się jako propozycja.

Gdy klient zapłacił w euro, a wpłata trafiła na konto złotowe, Firmowid przelicza obie kwoty na złote i dopiero wtedy je porównuje. Fakturę zapłaconą gotówką albo przelew, do którego nie będzie faktury, oznacza się przyciskiem „Pomiń”. Pominięcie można cofnąć.

Na co dzień filtr „Niedopasowane” pokazuje faktury i przelewy bez pary. Na karcie kontrahenta widać, które faktury zapłacił. Skrzynka pokazuje faktury sprzedaży po terminie i daje gotową treść przypomnienia dla klienta. Gdy wpłaty i koszty są połączone z fakturami, analiza pokazuje, ile zostało z klienta i projektu. Szczegóły progów opisuje [pomoc o dopasowaniu przelewów](/pomoc/dopasowanie-przelewow).

## Jak rozliczyć jeden przelew za kilka faktur?

Gdy tytuł przelewu wymienia faktury, Firmowid rozlicza go sam. Tak jest przy numerach KSeF i identyfikatorze zbiorczym, a dla przelewów od 29 grudnia 2026 r. także przy zwykłych numerach faktur jednego kontrahenta, jeśli ich kwoty sumują się do kwoty przelewu. Trudniejszy jest przelew na 18 450 zł z tytułem „faktury listopad”. Na stronie przelewu klika się wtedy „Zapytaj” i wybiera podpowiedź „To był przelew zbiorczy za kilka dokumentów”. Asystent AI przegląda nieopłacone faktury tego klienta i pokazuje te, które jego zdaniem składają się na tę kwotę. Po zatwierdzeniu przelew przypina się do każdej z nich. Przy ratach jest odwrotnie: kilka wpłat i jedna faktura. Dopóki faktura, sprzedażowa albo kosztowa, nie jest opłacona w całości, ma status „Częściowo” i widać przy niej, ile zostało.

Asystent AI w aplikacji jest w każdym planie, w Darmowym na 5 pytań miesięcznie. Bez limitu pytań ten sam efekt daje [plugin w ChatGPT](/funkcje/chatgpt) albo [połączenie z Claude przez MCP](/funkcje/claude-chatgpt-mcp). Wystarczy napisać na przykład: „Przelew 18 450 zł od klienta z 12 grudnia opłacił trzy faktury z listopada, połącz je”. Narzędzia MCP przypinają przelew dopiero po zgodzie osoby z rolą księgowość albo administrator.

Od 1 stycznia 2027 r. zgadywania jest mniej. Art. 108g ustawy o VAT każe czynnemu podatnikowi płacącemu innemu czynnemu podatnikowi podać w przelewie numer faktury w KSeF „lub identyfikatora zbiorczego nadanego przez Krajowy System e-Faktur”. Zasady opisuje tekst o [numerze KSeF w przelewie](/poradnik/numer-ksef-w-przelewie-2027), a tytuł przelewu zbiorczego poradnik [jeden przelew za kilka faktur](/poradnik/jeden-przelew-za-kilka-faktur).

## Ile banków można podłączyć w każdym planie?

| Plan           | Cena netto miesięcznie | Podłączone banki |
| -------------- | ---------------------- | ---------------- |
| Darmowy        | 0 zł                   | 1                |
| Mini           | 9 zł                   | 2                |
| Przedsiębiorca | 29 zł                  | 3                |
| Firma          | 149 zł                 | bez limitu       |

Limit liczy banki, nie rachunki: kilka rachunków w jednym banku to jedna pozycja. Faktury sprzedaży i wysyłka do KSeF są bez limitu w każdym planie. Konto dodane przyciskiem „Dodaj ręcznie”, z samym numerem IBAN do faktur, do limitu się nie wlicza.

## Co, gdy zgoda w banku wygaśnie?

Zgoda w GoCardless obowiązuje 90 dni. Karta konta pokazuje w wierszu „Zgoda banku” datę, do której zgoda jest ważna. Od 14 dni przed końcem widać tam także liczbę pozostałych dni i przycisk „Połącz ponownie”, a w ostatnim dniu roboczym przed końcem przypomina o tym Skrzynka. E-maila o końcu zgody Firmowid nie wysyła.

Po wygaśnięciu zgody karta konta pokazuje „Konto rozłączone”, a w Skrzynce, w sekcji „Do naprawy”, pojawia się sprawa z nazwą konta i datą ostatnio pobranych transakcji. Prowadzi ona do kont bankowych. Tam „Połącz ponownie” otwiera stronę banku, gdzie zgodę potwierdza się jeszcze raz.

Po odnowieniu historia, dopasowania i nazwa konta zostają na miejscu, a nowe przelewy znów trafiają do porównania z fakturami.

## Najczęstsze pytania

### Czy podłączenie banku do programu jest bezpieczne?

Dostęp obejmuje tylko odczyt sald i historii, a logowanie odbywa się na stronie banku. Hasło do bankowości nie trafia ani do GoCardless, ani do Firmowida.

### Czy Firmowid działa z mBankiem, PKO BP, ING i Pekao?

Tak, wszystkie cztery są na liście banków, którą Firmowid pobiera od GoCardless. Podłącza się je tak samo i w każdym planie, a plan Darmowy obejmuje jeden z nich.

### Czy konto walutowe trzeba podłączać osobno?

Nie, jeśli bank pokaże je w tej samej zgodzie co rachunek w złotych. Wtedy po powrocie z banku na liście kont są obie pozycje, każda w swojej walucie.

### Co, jeśli mojego banku nie ma na liście?

Konto dodaje się przyciskiem „Dodaj ręcznie”, z nazwą, właścicielem, numerem IBAN i walutą. Numer trafia wtedy na faktury jako rachunek do wpłat, ale przelewów z takiego konta Firmowid nie pobiera.

### Czy można korzystać z modułu banku i Firmowida jednocześnie?

Tak. Faktury wystawione w module banku trafiają do KSeF, a Firmowid pobiera z KSeF faktury firmy bez względu na to, gdzie powstały, i łączy je z przelewami.

## Źródła

- Strony banków podane w tabeli, dostęp 9.12.2026, Erste i Pekao 30.12.2026.
- [moneteo.com: KSeF a konto firmowe, zmiany w bankach](https://moneteo.com/artykuly/ksef-konto-firmowe-zmiany-w-bankach), dostęp 9.12.2026.
- [bank.pl: mBank i CashDirector](https://bank.pl/?p=538139), [ING](https://bank.pl/?p=539026), dostęp 9.12.2026.
- [Komisja Nadzoru Finansowego: działalność AISP](https://www.knf.gov.pl/dla_rynku/procesy_licencyjne/platniczy/AISP/Informacje_Ogolne_Dzialalnosc_AISP), dostęp 9.12.2026.
- Art. 108g ustawy o VAT z 11 marca 2004 roku: numer KSeF w tytule przelewu od 2027 roku.
- [Firmowid: cennik](https://firmowid.pl/cennik) i napisy w aplikacji, stan 29.12.2026.

_To informacja ogólna, nie porada podatkowa._
