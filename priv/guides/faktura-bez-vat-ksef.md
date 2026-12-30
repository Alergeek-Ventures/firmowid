---
title: "Faktura bez VAT w KSeF: zwolnienie, ryczałt i pole P_19"
description: "Jak wystawić fakturę bez VAT w KSeF: stawka zw, podstawa zwolnienia w polach P_19A–P_19C, limit 240 000 zł. Ryczałt nie zmienia wyglądu faktury."
published: 2026-12-12
updated: 2026-12-30
category: ksef-w-praktyce
read_next:
  - zwolnienie-z-vat-a-ksef-2027
  - faktura-dla-osoby-prywatnej-ksef
  - faktura-dla-firmy-z-ue-ksef
---

Faktura bez VAT ma w KSeF stawkę „zw” i podstawę prawną zwolnienia w polu P_19A, na przykład „art. 113 ust. 1 ustawy o VAT”. Wystawia ją podatnik zwolniony z VAT, a limit zwolnienia podmiotowego wynosi 240 000 zł sprzedaży netto w roku.

Ryczałtu na fakturze nie widać. Struktura FA(3) nie ma pola na stawkę ryczałtu, więc nie wpisuje się ani 8,5%, ani 12%.

## Kto wystawia fakturę bez VAT

| Podstawa           | Kto                                   | Co wpisać jako podstawę |
| ------------------ | ------------------------------------- | ----------------------- |
| art. 113 ust. 1    | sprzedaż do 240 000 zł netto w roku   | art. 113 ust. 1 ustawy  |
| art. 113 ust. 9    | firma założona w trakcie roku         | art. 113 ust. 9 ustawy  |
| art. 43 ust. 1     | określone usługi, np. ubezpieczeniowe | konkretny punkt art. 43 |
| przepisy z art. 82 | zwolnienia z rozporządzeń MF          | przepis rozporządzenia  |

Limit z art. 113 ust. 1 dotyczy sprzedaży bez podatku „w poprzednim ani bieżącym roku podatkowym”. Kto zaczyna działalność w trakcie roku, liczy go w proporcji do okresu działalności w tym roku.

Przedsiębiorca na ryczałcie może być czynnym podatnikiem VAT. Wtedy wystawia zwykłą fakturę z VAT, tak jak firma na skali podatkowej albo na podatku liniowym.

## Co musi być na fakturze bez VAT

Art. 106e ust. 1 pkt 19 ustawy o VAT wymaga przy sprzedaży zwolnionej wskazania „przepisu ustawy albo aktu wydanego na podstawie ustawy, na podstawie którego podatnik stosuje zwolnienie od podatku”. Zamiast przepisu ustawy można podać przepis dyrektywy 2006/112/WE albo inną podstawę prawną.

W pliku FA(3) wygląda to tak:

- P_19: wartość 1, czyli sprzedaż zwolniona.
- P_19A: przepis ustawy, np. „art. 113 ust. 1 ustawy o VAT”.
- P_19B: przepis dyrektywy, zamiast P_19A.
- P_19C: inna podstawa prawna, zamiast P_19A i P_19B.
- P_12: przy pozycji stawka „zw”, pole opcjonalne.
- P_13_7: suma sprzedaży zwolnionej, pole opcjonalne.

Broszura MF o strukturze FA(3) podaje przykład wpisu w P_19A: „Art. 43 ust. 1 pkt 37 ustawy o podatku od towarów i usług”. Faktura bez zwolnienia ma P_19N równe 1, a pola P_19, P_19A, P_19B i P_19C się pomija.

Kwoty VAT na takiej fakturze nie ma. Według art. 106e ust. 4 pkt 3 faktura na żądanie przy sprzedaży zwolnionej nie zawiera stawki podatku, sum netto według stawek ani kwoty podatku.

![Faktura bez VAT w pliku FA(3): pole P_12 przy pozycji ma stawkę „zw”, P_13_7 sumę sprzedaży zwolnionej, P_19 wartość 1, a P_19A podstawę zwolnienia, na przykład art. 113 ust. 1 ustawy o VAT. Na stawkę ryczałtu struktura nie ma pola.](/images/guides/faktura-bez-vat-ksef.webp)

## Faktura tylko na żądanie

Podatnik zwolniony z VAT nie musi dokumentować sprzedaży fakturą. Art. 106b ust. 2 znosi ten obowiązek przy zwolnieniu z art. 43 ust. 1 i art. 113 ust. 1 i 9.

Inaczej jest, gdy nabywca poprosi o fakturę w ciągu 3 miesięcy od końca miesiąca, w którym dostał towar albo usługę. Wtedy faktura jest obowiązkowa. Podręcznik KSeF 2.0 dodaje, że dokumentem wystawianym przez podatnika zwolnionego ma być faktura, bo „rachunek nie stanowi ekwiwalentu faktury”.

Od kiedy zwolnieni wystawiają faktury dla firm w KSeF i kiedy faktura dla konsumenta może zostać poza systemem, opisaliśmy w tekście [zwolnienie z VAT a KSeF od 2027 r.](/poradnik/zwolnienie-z-vat-a-ksef-2027)

## Po przekroczeniu 240 000 zł

Art. 113 ust. 5: zwolnienie „traci moc począwszy od czynności, którą przekroczono tę kwotę”. Faktura za tę sprzedaż ma już stawkę VAT zamiast „zw” i P_19N równe 1.

Przykład: grafik na ryczałcie ma od stycznia 228 000 zł sprzedaży. W listopadzie wystawia fakturę na 15 000 zł. Ta sprzedaż przekracza limit, więc faktura ma już VAT 23%, a zgłoszenie VAT-R grafik składa najpóźniej dzień wcześniej.

## Jaki program do faktur bez VAT wybrać?

Program dla firmy zwolnionej z VAT sprawdzisz w czterech miejscach:

| Co sprawdzić                    | Na co patrzeć                                                                                                                  |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Zwolnienie w ustawieniach firmy | zaznaczasz je raz, z podstawą prawną, i nie wybierasz stawki przy każdej pozycji                                               |
| Wydruk                          | tytuł „Faktura”, stawka „zw” i PDF bez kolumn VAT                                                                              |
| KSeF                            | wysyłka z programu, bo fakturę dla firmy podatnik zwolniony też wystawia w KSeF, a od 1 stycznia 2027 r. znika limit 10 000 zł |
| Limit i cena                    | liczba faktur w darmowym planie i cena po jego przekroczeniu                                                                   |

W bezpłatnej Aplikacji Podatnika KSeF też wystawisz fakturę ze stawką „zw”. Program przydaje się, gdy faktur jest kilka w miesiącu i mają być w jednym miejscu z wpłatami od klientów.

## Jak to wygląda w Firmowidzie

W [Firmowidzie](/ksef) zaznaczasz w danych firmy, że nie jest ona podatnikiem VAT, i wybierasz podstawę zwolnienia. Do wyboru są art. 113 ust. 1 i 9, art. 43 ust. 1, przepisy wydane na podstawie art. 82 ust. 3, dyrektywa 2006/112/WE i inna podstawa wpisana ręcznie.

Faktura firmy zwolnionej ma wtedy tytuł „Faktura”, wszystkie pozycje ze stawką „zw” i PDF bez kolumn VAT. Czynny podatnik VAT może ustawić „zw” przy pojedynczej pozycji i wtedy wybiera podstawę dla tej faktury.

Firmie zwolnionej na podstawie art. 113 podgląd faktury pokazuje przed wystawieniem, ile wyniesie sprzedaż krajowa w roku po tej fakturze i ile zostaje do limitu 240 000 zł. Firmowid liczy ją z faktur, które ma zapisane, więc sprzedaż bez faktury trzeba doliczyć samodzielnie. Ewidencji przychodów ani KPiR Firmowid nie prowadzi.

## Źródła

- [Ustawa o podatku od towarów i usług, tekst jednolity (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 106b, 106e i 113, dostęp 9.12.2026.
- [MF: Broszura informacyjna dotycząca struktury logicznej FA(3)](https://ksef.podatki.gov.pl/media/nuclnu0w/broszura-informacyjna-dotyczaca-struktury-logicznej-fa-3.pdf), tabela 30, dostęp 9.12.2026.
- [MF: Podręcznik KSeF 2.0, część II (6.08.2026)](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf), dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
