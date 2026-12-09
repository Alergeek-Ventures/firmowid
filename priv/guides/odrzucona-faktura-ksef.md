---
title: "Faktura odrzucona przez KSeF: numer, poprawka i UPO"
description: "Odrzucona faktura nie jest wystawiona, nie ma numeru KSeF ani UPO. Poprawiasz plik i wysyłasz go ponownie, z tym samym numerem faktury i bez korekty."
published: 2026-12-10
updated: 2026-12-10
category: ksef-w-praktyce
---

Odrzucona faktura nie ma numeru KSeF ani UPO. Według MF nie została wystawiona, więc nie robisz korekty: poprawiasz plik i wysyłasz go jeszcze raz, może być pod tym samym numerem.

Podręcznik KSeF 2.0, część II z 6 sierpnia 2026 r.: „W przypadku negatywnej weryfikacji system nie przydziela numeru KSeF faktury. Oznacza to, że faktura nie została wystawiona.” Klient takiej faktury w KSeF nie zobaczy.

## Za co KSeF odrzuca plik

Przyczyny odrzucenia według podręcznika:

| Przyczyna       | Przykład                     |
| --------------- | ---------------------------- |
| struktura FA(3) | brak wymaganego pola         |
| uprawnienia     | wysyła osoba bez uprawnień   |
| data w P_1      | data z przyszłości           |
| załącznik       | brak zgłoszenia w e-Urzędzie |
| duplikat        | kod 440, opisany niżej       |

A data wcześniejsza niż dzień wysyłki? Ta przejdzie. Faktura będzie traktowana jak wystawiona w trybie [offline24](/poradnik/tryb-offline-ksef), z datą z pola P_1.

Błędu rachunkowego KSeF też nie wyłapie. W podręczniku stoi: „KSeF nie dokonuje weryfikacji obliczeń matematycznych”. Źle policzony VAT dostanie numer, a poprawisz go [fakturą korygującą](/poradnik/korekta-faktury-ksef).

![Faktura odrzucona przez KSeF nie jest wystawiona i można ją wysłać ponownie z tym samym numerem, bez korekty. Plik niezgodny z FA(3): poprawić i wysłać ponownie. Brak uprawnienia w KSeF: nadać uprawnienie i wysłać ponownie. Data z przyszłości w polu P_1: poprawić datę. Kod 440, duplikat: sprawdzić, czy faktura ma już numer KSeF. Faktura offline wydana klientowi: korekta techniczna.](/images/guides/odrzucona-faktura-ksef.webp)

## Kod 440: duplikat faktury

Kod 440 „Duplikat faktury” KSeF zwraca, gdy plik ma te same trzy dane co faktura, która już jest w systemie. Te dane to NIP sprzedawcy, numer faktury z pola P_2 i rodzaj faktury. Według podręcznika unikalność sprawdzana jest 10 lat wstecz.

Typowa sytuacja: połączenie zerwało się w trakcie wysyłki, program wysłał fakturę drugi raz, a pierwsza wysyłka już przeszła. Sprawdź w programie albo w Aplikacji Podatnika KSeF, czy faktura ma numer KSeF. Ma? Nic więcej nie wysyłasz.

## Czy w KSeF wystawia się duplikat faktury?

Nie. Faktura z numerem KSeF leży w systemie 10 lat i nabywca pobiera ją stamtąd tyle razy, ile potrzebuje. Gdy klient zgubi wydruk albo PDF z kodem QR, art. 106l ust. 1 ustawy o VAT każe udostępnić mu tę samą fakturę ponownie, z kodem QR, a nie wystawiać nowy dokument.

Duplikat w starym rozumieniu zostaje dla faktur spoza KSeF. Fakturę papierową wystawia się ponownie na podstawie egzemplarza sprzedawcy albo nabywcy, a elektroniczną spoza systemu można przesłać jeszcze raz. Tak samo traktuje się faktury z 2025 r. i inne wystawione przed obowiązkiem KSeF. Ponownie wystawiona faktura może mieć napis „DUPLIKAT” i datę ponownego wystawienia (art. 106l ust. 5).

W Firmowidzie PDF każdej faktury sprzedaży z numerem KSeF i kodem QR generuje się na nowo przyciskiem pobierania, więc ponowne udostępnienie klientowi zajmuje kilka sekund.

## Czy można użyć tego samego numeru faktury?

Można. Przykład 5 z podręcznika:

- Faktury 7/02/2026, 8/02/2026 i 9/02/2026 przygotowane w programie.
- 7/02/2026 odrzucona, plik niezgodny ze strukturą.
- 8/02/2026 i 9/02/2026 z numerami KSeF.
- 7/02/2026 poprawiona i wysłana tego samego dnia, z tym samym numerem.

Wniosek MF: faktura z niższym numerem trafiła do KSeF później niż dwie następne i to nie jest powód do odrzucenia. Korekty numeru też się nie wystawia.

## Faktura offline, którą klient już ma

Z fakturą offline jest inaczej, bo klient już ją ma, na papierze albo w PDF z dwoma kodami QR. Po odrzuceniu idzie do KSeF korekta techniczna. To ten sam dokument w poprawionym pliku, z odwołaniem do skrótu odrzuconej wersji.

Treści faktury zmieniać przy tym nie wolno. Przy braku uprawnień korekta techniczna nie pomoże.

## UPO: czym jest i czy je pobierać

UPO to Urzędowe Poświadczenie Odbioru. Osobny plik XML, w którym KSeF potwierdza, że przyjął fakturę. Powstaje dopiero po nadaniu numeru KSeF, więc odrzucona faktura UPO nie ma.

W UPO jest m.in. numer KSeF, numer faktury nadany przez Ciebie, NIP sprzedawcy, data wystawienia, data przesłania i data nadania numeru. Ta ostatnia to dzień, w którym nabywca otrzymał fakturę.

Musisz je pobierać? Nie. W odpowiedziach na pytania o KSeF 2.0 MF pisze: „Pobieranie i archiwizowanie UPO nie jest jednak konieczne. Fakt nadania fakturze numeru KSeF jest równoznaczny z jej prawidłowym przetworzeniem.” Gdy kiedyś będzie potrzebne, np. przy sporze o datę otrzymania faktury, pobierzesz je w Aplikacji Podatnika KSeF.

Klient może nie widzieć faktury także z innych powodów niż odrzucony plik. Opisaliśmy je w tekście [kontrahent nie widzi faktury w KSeF](/poradnik/kontrahent-nie-widzi-faktury-ksef).

## Jak to wygląda w Firmowidzie

W [Firmowidzie](/ksef) odrzucona faktura wraca do wersji roboczej bez numeru. Widzisz treść błędu, którą przysłał KSeF. Przy duplikacie dostajesz osobny komunikat, że trzeba zmienić dane faktury. Poprawiasz i wystawiasz jeszcze raz.

Jeśli to KSeF anuluje przetwarzanie po swojej stronie, Firmowid ponawia wysyłkę sam, najwyżej trzy razy. UPO program nie pobiera. Numer KSeF widzisz przy każdej fakturze, a UPO weźmiesz z Aplikacji Podatnika KSeF.

## Źródła

- [MF: Podręcznik KSeF 2.0, część II. Wystawianie i otrzymywanie faktur w KSeF (6.08.2026)](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf), rozdziały 1.6, 3.4 i 4.2, dostęp 9.12.2026.
- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/), dostęp 9.12.2026.
- [Dokumentacja API KSeF 2.0: weryfikacja faktury i korekta techniczna](https://github.com/CIRFMF/ksef-api), dostęp 9.12.2026.
- [Ustawa o podatku od towarów i usług, tekst jednolity (Dz.U. 2026 poz. 1263)](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 106l i 106na, dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
