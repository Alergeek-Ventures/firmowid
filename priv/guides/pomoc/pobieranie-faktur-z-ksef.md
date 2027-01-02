---
title: "Pobieranie faktur z KSeF w Firmowidzie: co, kiedy i z jakiego okresu"
meta_title: "Pobieranie faktur z KSeF w Firmowidzie: co i kiedy"
description: "Firmowid sam pobiera z KSeF faktury kosztowe i sprzedażowe: od 1 lutego 2026 r. po połączeniu, potem co 2 godziny. Co trafia na listę, a co jest pomijane."
published: 2026-11-18
updated: 2027-01-02
category: faktury-i-ksef
---

Po połączeniu z KSeF Firmowid pobiera faktury sam. Zaraz po pierwszym połączeniu pobiera dokumenty zapisane w KSeF od 1 lutego 2026 r., a potem sprawdza KSeF co 2 godziny. Dotyczy to faktur kosztowych oraz faktur sprzedażowych, które wystawiłeś w innym programie.

## Co trzeba mieć

Aktywne połączenie z KSeF. Jak je ustawić, opisuje instrukcja [Jak połączyć Firmowid z KSeF](/pomoc/polaczenie-z-ksef). Łączy administrator, a pobrane faktury widzą role: fakturowanie, księgowość i admin. Rola „wystawianie faktur” widzi tylko faktury sprzedażowe.

## Co Firmowid pobiera

| Rodzaj              | Które dokumenty                                                                 | Gdzie je znajdziesz            |
| ------------------- | ------------------------------------------------------------------------------- | ------------------------------ |
| Faktury kosztowe    | wszystkie faktury, na których Twoja firma jest nabywcą                          | „Faktury”, filtr „Kosztowe”    |
| Faktury sprzedażowe | faktury VAT, zaliczkowe, rozliczeniowe i ich korekty wystawione poza Firmowidem | „Faktury”, filtr „Sprzedażowe” |

Faktur, które wystawiłeś w Firmowidzie, Firmowid nie pobiera drugi raz. Rozpoznaje je po numerze KSeF.

Pobrana faktura sprzedażowa jest od razu zablokowana do edycji, tak samo jak faktura przyjęta przez KSeF. Zachowuje dane sprzedawcy, daty i stawki z oryginalnego dokumentu.

![Lista faktur z filtrem „Kosztowe”](/images/guides/pomoc/faktury-zakupowe.webp)

## Kiedy i z jakiego okresu

| Zdarzenie                         | Zakres pobierania                                                                                        |
| --------------------------------- | -------------------------------------------------------------------------------------------------------- |
| Pierwsze połączenie z KSeF        | od 1 lutego 2026 r.                                                                                      |
| Automat co 2 godziny              | wszystko, co KSeF zapisał od ostatnio pobranej faktury, a gdy nie ma jeszcze żadnej, od 1 lutego 2026 r. |
| Przycisk „Pobierz faktury z KSeF” | to samo co automat                                                                                       |

Faktur sprzed 1 lutego 2026 r. Firmowid nie pobiera. Jeśli potrzebujesz starszego dokumentu kosztowego, wgraj go jako plik.

W planach Mini, Przedsiębiorca i Firma administratorzy dostają w dni robocze o 9:00 i 15:00 e-mail z nowymi fakturami kosztowymi z KSeF. Przez pierwsze 60 dni działa to w każdym planie. Przełącznik „Maile o nowych fakturach kosztowych w KSeF” jest w danych firmy.

## Jak pobrać faktury od razu

Nie musisz czekać na kolejne pobranie. Ręcznie uruchamia je administrator.

1. W menu, w części „Firma”, kliknij „KSeF”.
2. Kliknij „Pobierz faktury z KSeF”.
3. Poczekaj, aż zniknie napis „Trwa pobieranie faktur”.

Jeśli pobieranie właśnie trwa, przycisk nie uruchomi drugiego. Przy większej liczbie dokumentów KSeF przygotowuje paczkę nawet kilkanaście minut, więc faktury mogą pojawiać się na liście z opóźnieniem.

## Których faktur sprzedażowych Firmowid nie pobierze

Przy sprzedaży Firmowid zapisuje tylko te faktury, które potrafi wiernie pokazać. Pobiera faktury VAT, zaliczkowe i rozliczeniowe oraz ich korekty, także z mechanizmem podzielonej płatności, z faktoringiem, z cenami brutto, w procedurze marży, korekty podające same różnice i korekty zbiorcze do kilku faktur. Pomija między innymi:

- faktury uproszczone i inne rodzaje dokumentów,
- samofakturowanie i procedurę trójstronną,
- faktury z płatnością częściową, płatnością w kilku terminach albo skontem,
- faktury z okresem sprzedaży zamiast jednej daty albo z różnymi datami sprzedaży w pozycjach,
- faktury z kilkoma rachunkami bankowymi, z linkiem do płatności albo z adresem sprzedawcy poza Polską,
- dokumenty z numerem, który w Firmowidzie nosi już inna faktura.

Faktura w procedurze marży ma na liście kwotę brutto i rodzaj marży, na przykład „Marża: biura podróży”. Taka faktura nie podaje VAT-u, więc Firmowid nie liczy podatku od marży i prognoza VAT go nie obejmuje. Faktur w tej procedurze ani ich korekt nie wystawisz w Firmowidzie.

Korekta zbiorcza rozwija się na liście przy każdej fakturze, którą poprawia, z kwotą przypadającą na tę fakturę. Gdy brakuje którejś z poprawianych faktur, korekta pojawi się dopiero po jej pobraniu. W Firmowidzie takiej korekty nie wystawisz.

Pominięta faktura pozostaje w KSeF bez zmian. Firmowid zapisuje ją jako brakującą, pokazuje w Skrzynce osobom z rolą fakturowanie, księgowość i admin oraz zgłasza błąd zespołowi Firmowida. Każde kolejne pobieranie zaczyna od najstarszej pominiętej faktury, więc gdy przyczyna zostanie usunięta, faktura zapisze się przy najbliższym pobraniu.

Faktur kosztowych to ograniczenie nie dotyczy. Na listę trafiają wszystkie.

## Ta sama faktura z KSeF i z pliku

Zdarza się, że dostawca wysyła PDF e-mailem, a faktura jest też w KSeF. Jeśli wgrasz taki plik, a Firmowid odczyta z niego numer KSeF dokumentu, który już pobrał, druga faktura nie powstanie. Zobaczysz komunikat „Duplikat faktury” z informacją „Ta faktura z KSeF jest już w systemie.”.

Plik bez numeru KSeF nie zostanie rozpoznany jako ten sam dokument. Dlatego faktury od dostawców, którzy wystawiają w KSeF, lepiej zostawić automatowi.

## Jak pobrać plik XML faktury

Biuro księgowe zwykle wczytuje do swojego programu plik XML, a nie PDF. Pobierzesz go ze strony każdej faktury, która ma numer KSeF: sprzedażowej, korekty i kosztowej.

1. Otwórz fakturę i kliknij „Pobierz”.
2. Wybierz „XML z KSeF”.
3. Jeśli faktura ma korekty, wskaż dokument, którego plik chcesz pobrać.
4. Kliknij „Pobierz”.

Na dysk trafi oryginalny dokument, dokładnie taki jak w KSeF, nazwany numerem KSeF. Plik faktury sprzedażowej Firmowid pobiera z KSeF za pierwszym razem i zapisuje, więc wtedy potrzebne jest działające połączenie z KSeF. Gdy plik nie może się pobrać, okno poda przyczynę, na przykład wyczerpany godzinny limit pobrań z KSeF.

## Jak pobrać UPO

UPO (Urzędowe Poświadczenie Odbioru) to plik XML, w którym KSeF potwierdza, że przyjął fakturę. Pobierzesz je przy fakturze sprzedażowej lub korekcie, którą wysłałeś do KSeF z Firmowida: kliknij „Pobierz”, wybierz „UPO” i jeszcze raz „Pobierz”. Jeśli faktura ma korekty, wskaż najpierw dokument, którego UPO chcesz pobrać.

KSeF przypisuje UPO do wysyłki, w której dostał fakturę, a Firmowid zna tylko własne wysyłki. Gdy faktura wyszła z innego programu, okno o tym informuje, a UPO pobierzesz w Aplikacji Podatnika KSeF. Przy fakturach kosztowych opcji „UPO” nie ma.

## Co się dzieje po rozłączeniu KSeF

Pobieranie zatrzymuje się, a faktury pobrane wcześniej zostają w Firmowidzie. Po ponownym połączeniu Firmowid dociąga dokumenty zapisane w KSeF od ostatnio pobranej faktury.

## Czego Firmowid tu nie robi

Pliki XML z KSeF i UPO pobierzesz pojedynczo, bo paczka miesiąca dla biura księgowego zawiera PDF-y i obrazy. „E-faktura dla klienta z UE (XML)” w oknie pobierania to inny plik: ma europejski format EN 16931 i jest przeznaczony dla nabywcy z innego kraju UE.

## Powiązane

- [Faktury z wysyłką do KSeF](/ksef)
- [Paczka dokumentów dla biura księgowego](/pomoc/paczka-dla-biura-ksiegowego)
- [Obca faktura w KSeF: co zrobić przed zapłatą](/poradnik/obca-faktura-w-ksef)
- [Limit 10 000 zł brutto w KSeF](/poradnik/limit-10000-ksef)
