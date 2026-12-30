---
title: "Numer KSeF w tytule przelewu od 2027 r.: kto musi podać"
description: "Od 1 stycznia 2027 r. przelew za e-fakturę między czynnymi podatnikami VAT zawiera numer KSeF albo identyfikator zbiorczy. Kogo to obejmuje, a kogo nie."
published: 2026-11-12
updated: 2026-12-30
category: bank-i-platnosci
read_next:
  - jeden-przelew-za-kilka-faktur
  - numer-ksef-w-jpk
  - numeracja-faktur-ksef
---

Od 1 stycznia 2027 r. obowiązuje nowy art. 108g ustawy o VAT. W tytule przelewu za fakturę podaje się numer KSeF tej faktury albo, gdy przelew obejmuje kilka faktur jednego sprzedawcy, identyfikator zbiorczy. Przy poleceniu zapłaty ten obowiązek ma wystawca faktury.

Ministerstwo Finansów wyjaśnia, że obowiązek dotyczy płatności między czynnymi podatnikami VAT. Podatnik zwolniony z VAT podmiotowo nie musi więc podawać numeru, kiedy płaci za otrzymane e-faktury zwykłym przelewem. Czynny podatnik VAT nie musi go podawać, kiedy płaci podatnikowi zwolnionemu. Od tego samego dnia zmienia się też art. 108a ustawy i numer KSeF trafia również do przelewów w mechanizmie podzielonej płatności.

## Kilka faktur w jednym przelewie

Identyfikator zbiorczy obejmuje co najmniej dwa numery KSeF. Według odpowiedzi MF jeden identyfikator może objąć do 500 faktur wystawionych przez tego samego sprzedawcę, także na rzecz różnych nabywców. Wygenerowanego identyfikatora nie można edytować ani usunąć. Sprzedawca, który otrzyma przelew z takim identyfikatorem, odczytuje z niego numery faktur w KSeF, więc nabywca nie musi przesyłać mu ich osobno.

## Przypadki opisane przez MF

Ministerstwo wyjaśnia też, że numer podaje faktor lub inny podmiot płacący w imieniu nabywcy, o ile jest czynnym podatnikiem VAT. Nie podaje go nabywca, który przekazuje zapłatę komornikowi w ramach zajęcia wierzytelności dostawcy. Obowiązek nie obejmuje faktur wystawionych w trybie awaryjnym. O jego zastosowaniu decyduje data płatności, dlatego faktura otrzymana w KSeF 23 grudnia 2026 r. i opłacona 2 stycznia 2027 r. wymaga już podania numeru.

## Czy numer KSeF musi być w tytule przelewu?

| Kto płaci                        | Komu                     | Numer KSeF w przelewie |
| -------------------------------- | ------------------------ | ---------------------- |
| Czynny podatnik VAT              | czynnemu podatnikowi VAT | tak                    |
| Zwolniony z VAT                  | czynnemu podatnikowi VAT | nie                    |
| Czynny podatnik VAT              | zwolnionemu z VAT        | nie                    |
| Faktor, czynny podatnik VAT      | czynnemu podatnikowi VAT | tak                    |
| Nabywca                          | komornikowi              | nie                    |
| Dowolny, w podzielonej płatności | sprzedawcy               | tak                    |

Tam, gdzie obowiązku nie ma, ministerstwo powtarza to samo zdanie: „Nabywca może jednak podać te dane w tytule przelewu dobrowolnie”. Na pytanie o przesunięcie terminu MF odpowiada: „Nie, nie jest planowane odroczenie obowiązku podawania numeru KSeF lub zbiorczego identyfikatora podczas płatności za e-Fakturę”.

## Od kiedy trzeba podawać numer KSeF w przelewach?

Od płatności wykonanych 1 stycznia 2027 r. i później. O fakturze z grudnia opłacanej w styczniu MF pisze: „Nie ma przy tym znaczenia fakt, że e-Faktura była wystawiona w grudniu 2026 r.”. Tego samego dnia sprawdza się, czy obie strony są czynnymi podatnikami: „Status stron transakcji należy badać na dzień realizacji płatności, na podstawie danych zawartych w Wykazie podatników”.

## Jaki tytuł przelewu za fakturę z KSeF?

Numer KSeF ma 35 znaków, a pole tytułu w banku zwykle 140. Ministerstwo wylicza, że „w jednym tytule zmieszczą się trzy 35-znakowe identyfikatory zbiorcze lub numery KSeF, oddzielone przecinkami”. Własny numer faktury można dopisać obok, bo według MF „Regulacje w zakresie płatności nie zabraniają podatnikowi podawania dodatkowych danych w tytule płatności”.

| Płatność                             | Co w tytule                                          |
| ------------------------------------ | ---------------------------------------------------- |
| Jedna faktura                        | numer KSeF                                           |
| Dwie albo trzy faktury               | numery KSeF po przecinku albo identyfikator zbiorczy |
| Więcej faktur jednego sprzedawcy     | identyfikator zbiorczy albo osobne przelewy          |
| Kilka faktur w podzielonej płatności | zawsze identyfikator zbiorczy                        |

## Jak wygenerować identyfikator zbiorczy KSeF?

W [Nowej Aplikacji Podatnika KSeF](https://ksef.podatki.gov.pl/nowa-aplikacja-podatnika-ksef/), którą MF udostępnia od 1 stycznia 2027 r., albo w programie, który ma tę funkcję przez API. W aplikacji jeden identyfikator obejmie najwyżej 50 faktur, a przez API do 500.

| Cecha                                     | Wartość                            |
| ----------------------------------------- | ---------------------------------- |
| Najmniej faktur                           | 2                                  |
| Najwięcej faktur                          | 500, w Aplikacji Podatnika KSeF 50 |
| Jeden numer KSeF w wielu identyfikatorach | do 132                             |
| Sprzedawca                                | zawsze ten sam                     |
| Edycja i usunięcie                        | nie                                |
| Kwota częściowa, waluta, opis faktury     | można dodać                        |

Gdy w dniu płatności KSeF ma awarię i identyfikatora nie da się wygenerować, ministerstwo każe podać numery KSeF faktur albo zapłacić po przywróceniu tej funkcji, jeśli termin na to pozwala.

## Co sprzedawca widzi w przelewie z identyfikatorem zbiorczym?

Sam identyfikator. Ministerstwo wyjaśnia: „Sprzedawca może zdekodować ten identyfikator w KSeF i otrzyma dzięki temu informacje, jakie numery KSeF wchodzą w jego skład”. Nabywców po nim rozpoznać się nie da, „ponieważ w identyfikatorze zbiorczym znajduje się NIP sprzedawcy, a nie NIP nabywcy (podobnie jak w strukturze numeru KSeF)”. Dwóch identyfikatorów nie łączy się w trzeci. MF pisze, że identyfikator zbiorczy „jest generowany wyłącznie dla numerów KSeF, a nie dla identyfikatorów zbiorczych”.

Cel zmiany ministerstwo podaje w jednym zdaniu: „Głównym celem jest przeciwdziałanie zatorom płatniczym”.

## Czy za brak numeru KSeF w przelewie grozi kara?

Art. 108g ustawy o VAT kary nie przewiduje. Przepis mówi tyle, że płacący „jest obowiązany do podania numeru identyfikującego te faktury w Krajowym Systemie e-Faktur lub identyfikatora zbiorczego”. Kary z art. 106ni dotyczą wystawiania faktur, a nie tytułów przelewów, i opisuje je poradnik o [karach w KSeF](/poradnik/kary-ksef-2027). Tak samo czyta to JWW w swoim omówieniu przepisu.

Obowiązek ma płacący. O bankach art. 108g nie wspomina, więc nie każe im sprawdzać tytułu ani wstrzymywać przelewu. Progu kwotowego też w nim nie ma. 15 000 zł to próg obowiązkowej podzielonej płatności, czyli innego przepisu.

## Czy numer KSeF podaje się przy płatności kartą, gotówką albo kompensacie?

Art. 108g obejmuje zapłatę „za pośrednictwem polecenia przelewu” albo innego instrumentu płatniczego „umożliwiającego podanie tytułu transferu środków pieniężnych”. Bez tytułu nie ma gdzie wpisać numeru.

| Forma zapłaty                      | Numer KSeF                   |
| ---------------------------------- | ---------------------------- |
| Przelew                            | tak                          |
| Polecenie zapłaty                  | tak, podaje wystawca faktury |
| Karta w terminalu, bez pola tytułu | nie                          |
| Gotówka                            | nie                          |
| Kompensata (potrącenie)            | nie                          |

O poleceniu zapłaty ustawa mówi osobno: „obowiązek, o którym mowa w ust. 1, dotyczy wystawcy faktury”.

## Czy przy pro formie i zaliczce trzeba podać numer KSeF?

Pro forma nie jest fakturą i numeru KSeF nie ma. Infor opisuje interpretację Dyrektora KIS z 8 lipca 2026 r. (0111-KDIB3-1.4012.306.2026.2.MG), według której art. 108g odnosi się tylko do płatności za faktury. Po wpłacie sprzedawca wystawia w KSeF [fakturę zaliczkową](/poradnik/faktura-zaliczkowa-ksef) i dopiero ona dostaje numer. Gdy faktura trafiła do KSeF przed zapłatą, numer już istnieje i wchodzi do tytułu.

## Faktura bez numeru KSeF: co w tytule przelewu?

Obowiązek obejmuje faktury ustrukturyzowane oraz faktury z trybu offline24 i z czasu niedostępności KSeF. Wyjątek zapisano w art. 108g ust. 4: przepisu nie stosuje się do faktur offline „niewprowadzone do Krajowego Systemu e-Faktur w związku z komunikatami” o awarii.

| Faktura                                        | Numer KSeF w przelewie |
| ---------------------------------------------- | ---------------------- |
| Wystawiona w KSeF                              | tak                    |
| Offline24, dosłana do KSeF                     | tak                    |
| Offline, niedosłana z powodu ogłoszonej awarii | nie                    |
| Z trybu awaryjnego                             | nie                    |
| Wystawiona poza KSeF                           | nie                    |

Poza KSeF powstały między innymi faktury z 2026 r. wystawione w ramach [limitu 10 000 zł](/poradnik/limit-10000-ksef). Numeru KSeF nie mają, więc opłacone w styczniu 2027 r. zostają przy numerze sprzedawcy.

Faktura offline24 dostaje numer, gdy sprzedawca dośle ją do systemu, czyli najpóźniej w następnym dniu roboczym. Zapłaty sprzed tego momentu odpowiedzi MF nie opisują. Terminy dosyłania są w tekście o [trybie offline w KSeF](/poradnik/tryb-offline-ksef).

## Czy firma zagraniczna podaje numer KSeF w przelewie?

Tylko wtedy, gdy jest w Polsce czynnym podatnikiem VAT i płaci za fakturę z KSeF innemu czynnemu podatnikowi. Art. 108g wymaga, żeby nabywca był „zarejestrowany jako podatnik VAT czynny”, a status sprzedawcy każe sprawdzać w polskim Wykazie podatników. Przelew do kontrahenta z zagranicy, który polskiej rejestracji VAT nie ma, numeru nie wymaga.

Doradcy podatkowi z MDDP opisują kłopot firm zagranicznych zarejestrowanych w Polsce wyłącznie do VAT. Faktur w KSeF wystawiać nie muszą, dostępu do systemu mogą nie mieć, a bez niego nie wygenerują identyfikatora zbiorczego.

## Gdzie znaleźć numer KSeF faktury?

Numer nadaje KSeF po przyjęciu faktury, dlatego w pliku FA(3) nie ma na niego pola. Jest w UPO, w Aplikacji Podatnika KSeF i w programie, który pobiera faktury z KSeF. Czym różni się od numeru nadanego przez sprzedawcę, wyjaśnia poradnik o [numeracji faktur w KSeF](/poradnik/numeracja-faktur-ksef).

## Numer KSeF w przelewie a Firmowid

Firmowid, nasz program do faktur, przelewów nie wysyła. Przy fakturze kosztowej, która czeka na zapłatę, jest okno „Dane do przelewu”, w którym każde pole kopiuje się osobnym przyciskiem. Tytułem przy fakturze z KSeF jest tam numer KSeF i numer nadany przez sprzedawcę, a przy pozostałych sam numer sprzedawcy. Numer KSeF można też skopiować osobno. Listę faktur do zapłaty z gotowymi tytułami przelewów poda też asystent. Identyfikatorów zbiorczych program nie generuje.

Przy fakturze płatnej przelewem klient z polskim NIP-em dostaje od Ciebie taki sam tytuł, czyli numer KSeF i numer faktury: w e-mailu z fakturą i w przypomnieniu o płatności. Ten sam tytuł pokazuje okno „Dane do wpłaty” na stronie faktury sprzedażowej. Osoby prywatne i firmy bez polskiego NIP-u widzą sam numer faktury. Tak samo jest przy fakturze, która nie ma jeszcze numeru KSeF, i przy skorygowanej, bo w odpowiedziach MF nie ma informacji, który numer podać po korekcie. E-mail z fakturą wysłaną do KSeF wychodzi, gdy faktura ma już numer. Fakturę z trybu offline24 klient dostaje od razu, więc numeru KSeF jeszcze na niej nie ma.

Wpłaty od klientów Firmowid pobiera z banku i [sam łączy z fakturami](/funkcje/bank). Numer KSeF w tytule przelewu rozpoznaje tak samo jak numer faktury. Przelew z kilkoma numerami KSeF albo z identyfikatorem zbiorczym traktuje jako zapłatę za kilka faktur, a listę faktur pod identyfikatorem pobiera z KSeF. Gdy kwota przelewu pokrywa te faktury w całości albo płacący podał w identyfikatorze podział kwot, Firmowid rozlicza je sam. W pozostałych przypadkach pokazuje proponowany podział na stronie przelewu i zostawia decyzję Tobie.

![Od 2027 r. numer KSeF w tytule przelewu podaje czynny podatnik VAT płacący innemu czynnemu podatnikowi, a zwolnionych z VAT to nie dotyczy, chyba że płacą w MPP. Przelew za kilka faktur jednego sprzedawcy ma identyfikator zbiorczy do 500 faktur. O obowiązku decyduje data płatności.](/images/guides/numer-ksef-w-przelewie-kto-podaje.webp)

## Źródła

- [MF: Pytania i odpowiedzi KSeF 2.0, część „Płatność z numerem KSeF/Identyfikatorem zbiorczym od 1 stycznia 2027 r.”](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/), dostęp 30.12.2026.
- Art. 108g i art. 108a ust. 3 pkt 3 ustawy z 11 marca 2004 r. o podatku od towarów i usług, w brzmieniu z [ustawy z 5 sierpnia 2025 r.](https://api.sejm.gov.pl/eli/acts/DU/2025/1203/text.pdf) (Dz.U. z 2025 r. poz. 1203), dostęp 30.12.2026.
- [Infor: Nowe zasady przelewów od 2027 roku](https://ksiegowosc.infor.pl/ksef/7728766,nowe-zasady-przelewow-od-2027-r-bez-numeru-ksef-w-tytule-ani-rusz-kogo-dotyczy-obowiazek-i-czy-groza-za-to-kary.html), dostęp 30.12.2026.
- [MDDP: Numer KSeF w przelewie od 2027 r.](https://www.mddp.pl/numer-ksef-w-przelewie-od-2027-r-kogo-obejmie-nowy-obowiazek-i-jakie-budzi-watpliwosci/) (13.11.2026), dostęp 30.12.2026.
- [JWW: Numer KSeF w tytule przelewu od 1 stycznia 2027 r.](https://jww.pl/numer-ksef-w-tytule-przelewu-od-1-stycznia-2027-r-obowiazek-zasady-i-wyjatki/), dostęp 30.12.2026.

_To informacja ogólna, nie porada podatkowa._
