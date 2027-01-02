---
title: "Jak działa dopasowanie przelewów do faktur w Firmowidzie"
description: "Kiedy Firmowid sam łączy przelew z fakturą, co bierze pod uwagę, skąd biorą się propozycje i jak zatwierdzić, cofnąć albo pominąć dopasowanie."
published: 2026-11-18
updated: 2027-01-02
category: bank-i-platnosci
---

Firmowid porównuje każdą nieopłaconą fakturę z przelewami pobranymi z banku i wylicza, na ile do siebie pasują. Przy bardzo wysokiej pewności łączy je sam, przy niższej pokazuje propozycję do zatwierdzenia. Fakturę, którą powiązane przelewy pokrywają w całości, oznacza jako opłaconą.

## Co trzeba mieć

- Podłączone konto bankowe z synchronizacją. Jak to zrobić, opisuje instrukcja [Jak podłączyć konto bankowe](/pomoc/podlaczenie-konta-bankowego).
- Rolę „księgowość” albo administratora, żeby zatwierdzać, cofać i pomijać. Rola „fakturowanie” widzi dopasowania bez możliwości zmiany. Rola „wystawianie faktur” nie widzi przelewów.

## Kiedy Firmowid szuka pary

Dopasowanie uruchamia się bez Twojego udziału w trzech sytuacjach:

- gdy pojawia się nowa faktura kosztowa, z KSeF albo z pliku,
- po każdej udanej synchronizacji konta bankowego,
- raz na godzinę, kwadrans po pełnej godzinie, dla wszystkich nieopłaconych faktur, sprzedażowych i kosztowych.

## Które przelewy są brane pod uwagę

Automat najpierw zawęża listę. Dla danej faktury sprawdza tylko przelewy, które spełniają te warunki:

| Warunek          | Wartość                                                                     |
| ---------------- | --------------------------------------------------------------------------- |
| Kierunek         | wydatek dla faktury kosztowej, wpływ dla sprzedażowej                       |
| Data księgowania | od 30 dni przed wystawieniem faktury do 60 dni po terminie płatności        |
| Kwota            | od 90 do 110% kwoty faktury, przy różnych walutach po przeliczeniu na złote |
| Stan             | przelew nie jest jeszcze z niczym powiązany ani pominięty                   |

Faktura bez daty wystawienia albo bez terminu płatności nie dostanie żadnej propozycji.

Propozycje na stronie faktury i przelewu sięgają szerzej niż automat. Przelew z numerem faktury w tytule jest proponowany przy dowolnej kwocie i do 180 dni po terminie płatności. Przelew na dokładnie tę samą kwotę albo z numerem faktury w tytule jest proponowany także wtedy, gdy wyszedł do 60 dni przed wystawieniem faktury.

## Co decyduje o ocenie

Każda para faktura i przelew dostaje ocenę od 0 do 100%. Składają się na nią:

- numer faktury w tytule przelewu, czyli najsilniejsza wskazówka,
- podobieństwo nazwy nadawcy lub odbiorcy do nazwy kontrahenta z faktury,
- różnica kwot,
- odstęp między przelewem a terminem płatności (faktura kosztowa) albo datą wystawienia (faktura sprzedażowa),
- kwota wpisana w tytule przelewu,
- zgodność waluty i numeru rachunku.

W aplikacji ocena ma etykietę „Ocena AI: X% pewności”. Liczy ją model statystyczny o stałych wagach, bez udziału modelu językowego, dlatego ta sama para zawsze dostanie ten sam wynik. Przy fakturze w euro opłaconej z rachunku złotowego obie kwoty są przeliczane po kursie z dnia.

## Automat i propozycje

Automat łączy fakturę z przelewem, gdy ocena przekracza bardzo wysoki próg pewności i nic innego nie pasuje podobnie dobrze. Fakturę kosztową połączy też przy niższej ocenie, gdy kwota i sprzedawca się zgadzają, zapłata wyszła zaraz po wystawieniu faktury i żadna inna para nie wchodzi w grę. Nie połączy przelewu, którego tytuł wskazuje inną fakturę, ani przelewu na rachunek innego sprzedawcy.

Od końca grudnia 2026 r. automat rozlicza też płatności zbiorcze. Jeden przelew może opłacić kilka faktur tego samego kontrahenta, gdy tytuł je wymienia, a kwoty sumują się do kwoty przelewu. Kilka przelewów z numerem tej samej faktury w tytule może opłacić jedną fakturę, gdy razem dają jej kwotę.

Pozostałe pary widzisz jako propozycje. Otwórz fakturę i spójrz na panel „Dopasuj płatność” (przy fakturze sprzedażowej „Dopasuj wpłatę”). Przy każdej pozycji jest wskaźnik z kreskami. Trzy zielone oznaczają najlepszego kandydata, dwie albo jedna słabsze dopasowanie. Kliknij „Dopasuj” przy właściwym przelewie.

![Panel „Dopasuj płatność” przy fakturze kosztowej](/images/guides/pomoc/kosztowa-sugestie.webp)

To samo zrobisz od strony przelewu. Na stronie transakcji propozycje są w panelu „Dopasuj fakturę”. Gdy płacący wymienił w tytule kilka faktur, Firmowid pokazuje je razem jako „Jeden przelew za kilka faktur”.

![Strona przelewu z listą proponowanych faktur](/images/guides/pomoc/transakcja-sugestie.webp)

## Gdy propozycji nie ma

Komunikat „Nie znaleźliśmy przelewów pasujących do tej faktury” oznacza, że żaden przelew nie spełnił warunków propozycji. Najczęstsze powody:

- przelew jeszcze nie dotarł, bo synchronizacja z bankiem odbywa się co drugi dzień,
- bank jeszcze nie zaksięgował przelewu, więc na liście ma on oznaczenie „Niezaksięgowana” i nie da się go połączyć,
- klient zapłacił inną kwotę i nie podał numeru faktury w tytule, na przykład ratę albo kilka faktur naraz,
- płatność przyszła gotówką, kartą albo na rachunek, którego nie podłączyłeś.

W dwóch pierwszych przypadkach wystarczy poczekać. W trzecim kliknij „Zapytaj Firmowida”. Otworzy się rozmowa z asystentem, który przeszuka starsze transakcje i potrafi powiązać jeden przelew z kilkoma fakturami. W ostatnim użyj przycisku „Pomiń”.

Na stronie niedopasowanego przelewu są przyciski „Znajdź fakturę” i, przy wydatku, „Wgraj fakturę”. Pierwszym wyszukujesz fakturę po numerze albo kontrahencie, także spoza propozycji i opłaconą już w części. Drugim wgrywasz PDF albo zdjęcie, a Firmowid połączy fakturę z przelewem, gdy będzie do niego pasować.

## Pomijanie i przywracanie

„Pomiń” oznacza fakturę albo przelew jako rozliczone poza systemem. Tak zamykasz opłaty bankowe i faktury zapłacone gotówką albo kartą. Pominięty przelew przestaje pojawiać się w propozycjach. Decyzję cofasz na stronie faktury albo przelewu. Gdy nie masz podłączonego banku, zamiast „Pomiń” jest przycisk „Oznacz jako opłaconą”. Koszty zapłacone poza podłączonym kontem pominiesz i przywrócisz też w rozmowie z asystentem albo z Claude i ChatGPT.

## Cofanie dopasowania

Na stronie faktury ze stanem „Komplet” jest przycisk cofnięcia. Odłącza on wszystkie przelewy powiązane z fakturą. Cofnięcie na stronie przelewu odłącza go od wszystkich faktur. Po odłączeniu faktura i przelew wracają na listy niedopasowanych, jeśli nie mają innych powiązań, i znów mogą dostać propozycje.

Firmowid pamięta odłączoną parę. Przy kolejnych automatycznych przeglądach nie połączy jej ponownie, a Skrzynka jej nie zaproponuje. Tak samo działa przycisk „To nie ta faktura” przy propozycji. Jeśli para nadal spełnia warunki propozycji, zobaczysz ją w propozycjach na stronie faktury i na stronie przelewu i po pomyłce połączysz ją tam ręcznie.

## Czego Firmowid tu nie robi

- Na stronie faktury nie wskażesz przelewu spoza listy propozycji. Starsze transakcje przeszukuje asystent, wywoływany przyciskiem „Zapytaj Firmowida”.
- Nie rozpoznaje sam opłat bankowych. Zamykasz je przyciskiem „Pomiń”.

## Wpłata częściowa i nadpłata

Faktura opłacona w części ma stan „Częściowo”, a lista i strona faktury pokazują kwotę, która została do zapłaty. Dotyczy to faktur sprzedażowych i kosztowych. Przelew w innej walucie niż faktura zamyka ją w całości. Przy automatycznym dopasowaniu Firmowid pomija też drobną różnicę, do 1% kwoty i najwyżej 20 zł, na przykład opłatę bankową.

Faktura sprzedażowa czeka na resztę wpłaty, a po terminie nadal jest na liście zaległych. Automatyczne przypomnienia o zapłacie do takiej faktury nie wychodzą. Przy fakturze kosztowej „Dane do przelewu” i Skrzynka podają tylko brakującą kwotę, więc kolejnej raty nie musisz liczyć. Koszty powiązane z niższym przelewem do 31 grudnia 2026 r. mają stan opłaconych w całości.

Gdy klient zapłaci więcej, niż wynosi faktura, strona przelewu pokazuje nadpłatę. Możesz ją zaliczyć na kolejną fakturę tego klienta albo zwrócić przelewem. Firmowid zaproponuje wtedy połączenie zwrotu z nadpłatą.

Przelewy między własnymi rachunkami firmy Firmowid rozpoznaje sam i nie wlicza ich do przychodów ani kosztów w Analizie.

## Jak zwiększyć liczbę automatycznych dopasowań

Najwięcej daje pełny numer faktury w tytule przelewu, więc poproś o niego klientów. Przy fakturze z KSeF płatnej przelewem Firmowid podaje klientowi z polskim NIP-em gotowy tytuł w e-mailu: numer KSeF i numer faktury. Po korekcie podaje sam numer faktury. Pomagają też terminy płatności zgodne z tym, jak klienci faktycznie płacą. O numerze KSeF w tytule przelewu od 2027 r. piszemy w [osobnym poradniku](/poradnik/numer-ksef-w-przelewie-2027).

## Powiązane

- [Bank i dopasowanie przelewów do faktur](/funkcje/bank)
- [Jak podłączyć konto bankowe](/pomoc/podlaczenie-konta-bankowego)
- [Które programy dopasowują przelewy do faktur: import to nie Open Banking](/poradnik/dopasowanie-przelewow-do-faktur)
