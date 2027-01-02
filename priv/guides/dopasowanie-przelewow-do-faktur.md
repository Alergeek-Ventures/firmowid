---
title: "Które programy dopasowują przelewy do faktur: import to nie Open Banking"
meta_title: "Które programy same dopasowują przelewy do faktur"
description: "Jak automatycznie sprawdzać, które faktury są opłacone: import MT940 a Open Banking, programy, które łączą przelewy z fakturami, i ich darmowe plany."
published: 2026-11-06
updated: 2027-01-02
category: bank-i-platnosci
read_next:
  - program-do-faktur-z-bankiem
  - jeden-przelew-za-kilka-faktur
  - nieoplacone-faktury-asystent-ai
---

Przelewy do faktur dopasowuje automatycznie Firmowid: sam pobiera historię rachunku przez Open Banking i przypina wpłaty do faktur, w planie Darmowym z jednego banku. Część programów działa podobnie, a pozostałe czekają, aż wgrasz wyciąg z banku. Nadanie numeru KSeF potwierdza przyjęcie dokumentu przez system, lecz nie oznacza, że nabywca zapłacił należność. Informacja o wpłacie nadal znajduje się w banku i stamtąd trzeba ją dostarczyć do programu do faktur.

## Jak automatycznie sprawdzać, które faktury są już opłacone?

Bez zaglądania do wyciągu da się to robić tylko w programie, który sam pobiera historię rachunku i sam przypina wpłatę do faktury. Import pliku też oszczędza czytania wyciągu wiersz po wierszu, ale status faktury jest wtedy tak aktualny jak ostatni wgrany plik. Bez żadnego z tych rozwiązań zostaje porównywanie listy faktur z bankiem na własną rękę, co przy kilkudziesięciu fakturach w miesiącu zajmuje dużo czasu.

| Sposób                    | Co trzeba zrobić                                          | Kiedy faktura dostaje status „opłacona” |
| ------------------------- | --------------------------------------------------------- | --------------------------------------- |
| Ręczne porównanie         | porównać wyciąg z listą faktur                            | kiedy sam to zaznaczysz                 |
| Import MT940, CSV lub XML | co jakiś czas pobrać plik z banku i wgrać go do programu  | po wgraniu pliku                        |
| Open Banking              | raz na kilka miesięcy potwierdzić w banku zgodę na dostęp | po kolejnym pobraniu transakcji         |

Najwięcej kłopotu sprawiają przelewy z tytułem „zapłata za usługę” albo za dwie faktury naraz, bo przy nich żaden automat nie ma pewności. Takie pary zatwierdza człowiek.

## Skąd program bierze informacje o wpłacie

Informacja trafia do programu na dwa sposoby. Pierwszy to wyciąg MT940, CSV lub XML, który wgrywa się ręcznie po pobraniu z bankowości elektronicznej. Drugi to Open Banking, gdzie historię rachunku pobiera uprawniony dostawca po zgodzie właściciela konta. Przy rozliczaniu bierze się pod uwagę kwotę wpłaty, numer rachunku nadawcy oraz treść wpisaną w tytule przelewu.

![Dwie drogi informacji o wpłacie do programu do faktur. Import pliku: eksport wyciągu MT940, CSV lub XML i ręczne wgranie. Open Banking: zgoda właściciela konta i pobranie historii przez AISP wpisanego do rejestru KNF. Przy rozliczaniu liczy się kwota wpłaty, numer rachunku nadawcy i tytuł przelewu.](/images/guides/skad-program-wie-o-wplacie-import-open-banking.webp)
_Numer KSeF potwierdza przyjęcie faktury, nie zapłatę. Informacja o wpłacie jest w banku._

## Porównanie programów

![Osiem programów do faktur w kolejności alfabetycznej, z podziałem na połączenie z bankiem i import pliku. Open Banking przez GoCardless mają Firmowid (27 banków i fintechów) i Mobilna Faktura (2300+ banków UE). Afaktury i Fakturoza importują MT940 (Fakturoza w planie Darmowym 1 wyciąg miesięcznie), a wFirma CSV, MT940 i XML.](/images/guides/jak-transakcje-trafiaja-do-programu-do-faktur.webp)
_Źródła: strony producentów, dostęp 22.10–5.11.2026._

| Program                   | Jak wchodzą transakcje                                               | Jak łączy z fakturą                                              | Tani albo darmowy próg                                      | Główne ograniczenie                                                    |
| ------------------------- | -------------------------------------------------------------------- | ---------------------------------------------------------------- | ----------------------------------------------------------- | ---------------------------------------------------------------------- |
| [Firmowid](/funkcje/bank) | Open Banking (GoCardless), 27 banków i fintechów, bez importu plików | pewne pary łączy sam, pozostałe proponuje do zatwierdzenia       | Darmowy: 1 bank, faktury i KSeF bez limitu                  | brak księgowości i magazynu                                            |
| wFirma                    | integracja z bankiem oraz import CSV, MT940 i XML                    | automatyczne parowanie i sugestie, ręcznie albo nocą             | Księgowość: 60 zł netto / mies., test 30 dni                | pakiet Fakturowanie i CRM za 25 zł netto jest bez banku                |
| Fakturownia               | Kontomatik albo import pliku                                         | automatyczne łączenie płatności z fakturami                      | Micro: 3 faktury sprzedażowe / mies.                        | powyżej 3 faktur plan płatny                                           |
| Mobilna Faktura           | Open Banking PSD2 przez GoCardless, 2300+ banków UE, także CSV/MT940 | automatyczne dopasowanie transakcji do faktur                    | Free: 3 faktury / mies., bez połączenia z bankiem           | oficjalny cennik opisuje znacznie szerszy system niż samo fakturowanie |
| Afaktury                  | import MT940                                                         | automatyczne przypisanie wpłat i aktualizacja statusów           | Free: 3 dokumenty i 10 PDF / mies.                          | Open Banking niepotwierdzony                                           |
| ING Księgowość            | historia transakcji z kont ING                                       | podpowiada pasujące przelewy, łączenie bywa ręczne               | fakturowanie 0 zł dla klientów ING                          | poza ING cena i limit niepodane                                        |
| SaldeoSMART               | automatyczne pobieranie przez Banqup                                 | łączenie transakcji z fakturami, także kilku faktur jedną wpłatą | cennik niepubliczny                                         | narzędzie raczej dla większych firm i biur                             |
| Fakturoza                 | import MT940                                                         | dopasowanie po numerze faktury lub KSeF, rachunku, NIP i kwocie  | Darmowy: 5 faktur sprzedaży / mies., 1 wyciąg MT940 / mies. | więcej faktur i wyciągów w płatnym planie Firma                        |

## Kiedy Open Banking ma sens

O tym, kto może pobierać informacje z rachunku bankowego, rozstrzyga ustawa z 19 sierpnia 2011 r. o usługach płatniczych, zmieniona przy wdrożeniu dyrektywy PSD2. Przewidziano w niej AISP, czyli dostawcę świadczącego usługę dostępu do informacji o rachunku. Działalność ta jest regulowana i wymaga wpisu do rejestru prowadzonego przez Komisję Nadzoru Finansowego, lecz nie zezwolenia KNF. Usługa dotyczy wyłącznie rachunków dostępnych online. Po zgodzie właściciela konta AISP przekazuje historię do programu do faktur. Ręczny eksport MT940 albo CSV nie jest wtedy potrzebny przy kolejnych synchronizacjach. Za dzień rozpoczęcia działalności AISP uważa się dzień dokonania wpisu do rejestru.

## Opłacone i nieopłacone faktury w Firmowidzie

Firmowid, nasz program, [pobiera transakcje z banku przez Open Banking](/funkcje/bank): zwykle co dwa dni, a po kliknięciu „Synchronizuj teraz” od razu. Po każdym pobraniu i dodatkowo co godzinę porównuje przelewy z nieopłaconymi fakturami sprzedażowymi i kosztowymi. Sam łączy tylko pary, co do których prawie nie ma wątpliwości. Przy pozostałych strona faktury pokazuje pasujące przelewy z przyciskiem „Dopasuj”, a decyzja należy do Ciebie. Wyciągów MT940 ani CSV Firmowid nie wczytuje.

| Miejsce w programie | Co tam widać                                                                                                                                                                              |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Lista faktur        | status „Komplet” przy fakturze, którą przelewy pokryły w całości, kwota pozostała do zapłaty przy fakturze opłaconej w części, filtr „Niedopasowane” z liczbą pozycji bez pary w miesiącu |
| Karta kontrahenta   | filtry „Nieopłacone” i „Opłacone”, czyli od razu widać, który klient zalega                                                                                                               |
| Skrzynka            | faktura sprzedażowa po terminie z kwotą i przyciskiem „Skopiuj przypomnienie dla klienta”, a przy fakturze z pasującym przelewem prośba o potwierdzenie pary                              |

Propozycje sięgają szerzej niż automat. Pokazują też przelew na inną kwotę albo zaksięgowany do 180 dni po terminie, jeśli jego tytuł wymienia fakturę. Gdy proponowany przelew nie dotyczy faktury, wystarczy odpowiedzieć „To nie ta faktura”. Firmowid zapamiętuje tę odmowę: nie połączy tej pary sam i nie zaproponuje jej ponownie w Skrzynce. Fakturę, której nie ma w propozycjach, wyszukasz na stronie przelewu przyciskiem „Znajdź fakturę”.

Zapłata części kwoty daje fakturze status „Częściowo”, także kosztowej, a program pokazuje, ile zostało do zapłaty. Fakturę zapłaconą gotówką albo na inne konto oznacza się przyciskiem „Pomiń”, a program uznaje ją za rozliczoną poza systemem. Przelew za kilka faktur Firmowid rozlicza sam, gdy tytuł wymienia te faktury, a ich kwoty sumują się do kwoty przelewu. W pozostałych przypadkach pomaga asystent AI, o czym piszemy w tekście [jeden przelew za kilka faktur](/poradnik/jeden-przelew-za-kilka-faktur).

Konto w banku spoza listy dodaje się ręcznie, po numerze IBAN. Taki rachunek można wskazać na fakturze, ale przelewów z niego program nie pobiera.

O zaległości można też zapytać w ChatGPT albo Claude. Po podłączeniu [pluginu Firmowida w ChatGPT](/funkcje/chatgpt) lub [serwera MCP](/funkcje/claude-chatgpt-mcp) wystarczy napisać na przykład „pokaż faktury sprzedażowe po terminie, których nikt jeszcze nie zapłacił”. Asystent filtruje faktury po statusie płatności i terminie, a przelew przypina dopiero wtedy, gdy się na to zgodzisz. W planie Darmowym działa to z jednym bankiem.

## Czy numer KSeF w tytule przelewu ułatwia dopasowanie?

Tak. Od 1 stycznia 2027 r. czynni podatnicy VAT, którzy płacą sobie nawzajem, podają w tytule numer KSeF faktury. Ten numer nie powtarza się w całym systemie, więc program nie musi zgadywać, czy „FV 12/11” to faktura z tego roku, czy z ubiegłego. Firmowid rozpoznaje w tytule przelewu zarówno numer faktury, jak i numer KSeF. Kogo obowiązek omija i jak wygląda tytuł przelewu zbiorczego, wyjaśnia tekst o [numerze KSeF w przelewie od 2027 r.](/poradnik/numer-ksef-w-przelewie-2027)

## Źródła

- [Komisja Nadzoru Finansowego, „Informacje ogólne: działalność AISP”](https://www.knf.gov.pl/dla_rynku/procesy_licencyjne/platniczy/AISP/Informacje_Ogolne_Dzialalnosc_AISP), dostęp 5.11.2026.
- Firmowid: [firmowid.pl/cennik](https://firmowid.pl/cennik), [firmowid.pl/funkcje](https://firmowid.pl/funkcje), dostęp 22.10.2026.
- wFirma: [pomoc.wfirma.pl/-automatyczne-parowanie-transakcji-bankowych](https://pomoc.wfirma.pl/-automatyczne-parowanie-transakcji-bankowych), [pomoc.wfirma.pl/-sugestie-parowania-w-banku-jak-system-podpowiada-rozliczenia-przelewow](https://pomoc.wfirma.pl/-sugestie-parowania-w-banku-jak-system-podpowiada-rozliczenia-przelewow), [wfirma.pl/program-do-fakturowania](https://wfirma.pl/program-do-fakturowania), dostęp 24.10.2026. Cennik: [wfirma.pl/cennik](https://wfirma.pl/cennik), dostęp 17.12.2026.
- Fakturownia: [pomoc.fakturownia.pl/580203-Import-platnosci-z-banku](https://pomoc.fakturownia.pl/580203-Import-platnosci-z-banku), [pomoc.fakturownia.pl/164964491-Polaczenie-z-kontem-bankowym-w-Fakturowni](https://pomoc.fakturownia.pl/164964491-Polaczenie-z-kontem-bankowym-w-Fakturowni), [fakturownia.pl/cennik](https://fakturownia.pl/cennik), dostęp 26.10.2026.
- [Mobilna Faktura](https://mobilna-faktura.pl/cennik/), dostęp 5.11.2026.
- Afaktury: [afaktury.pl/wgranie-pliku-mt940,0,52,10,203](https://afaktury.pl/wgranie-pliku-mt940,0,52,10,203/), [afaktury.pl/cennik,0,31](https://afaktury.pl/cennik,0,31/), dostęp 23.10.2026.
- [ING Księgowość](https://www.ingksiegowosc.pl/fakturowanie/integracja-z-bankowoscia), dostęp 25.10.2026.
- [SaldeoSMART](https://www.saldeosmart.pl/automatyzacja-rozliczen-i-rozrachunkow), dostęp 24.10.2026.
- [Fakturoza](https://fakturoza.pl/), dostęp 11.11.2026.
- Napisy w aplikacji Firmowid, stan 29.12.2026.
- Art. 108g ustawy z 11 marca 2004 r. o podatku od towarów i usług.
