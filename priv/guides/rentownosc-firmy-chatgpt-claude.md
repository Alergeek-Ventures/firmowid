---
title: "Rentowność firmy w ChatGPT i Claude: jak zapytać AI o wynik"
description: "Jak Firmowid przekazuje ChatGPT i Claude przychody, koszty, kategorie i projekty firmy przez MCP: jak to działa, co asystent AI policzy i czego nie zrobi."
published: 2026-12-15
updated: 2026-12-30
category: ai-api-i-open-source
read_next:
  - rentownosc-klienta
  - koszty-firmy-w-projektach-ai
  - prognoza-podatkow-jdg-spolka
  - rentownosc-projektu-firma-uslugowa
---

> **Najważniejsze wnioski**
>
> - Przez MCP asystent AI dostaje z Firmowida wszystkie przychody i koszty firmy z wybranych miesięcy, z kategorią, kontrahentem i podziałem na projekty.
> - Wynik, marżę czy zysk z projektu liczy model, więc te same wpisy odpowiadają na różne pytania.
> - Pensje są rozdzielone na projekty według godzin z czasu pracy, czego zwykłe zestawienie faktur nie pokaże.
> - Osoba z rolą księgowość albo admin może w rozmowie poprawić kategorię albo projekt wpisu.

Jak sprawdzić rentowność własnej firmy w ChatGPT albo Claude? Podłączyć Firmowid przez MCP i zapytać o wynik za wybrany okres. Asystent AI nie opiera się wtedy na opisie ani na wklejonej tabeli, tylko na tych samych wpisach, z których Firmowid liczy przychody, koszty i to, co zostaje w firmie. Każdy wpis ma kategorię, kontrahenta i przypisanie do projektu.

## Jak działa analiza wyniku przez MCP?

MCP, czyli Model Context Protocol, to otwarty standard łączenia asystentów AI z programami. Firmowid udostępnia przez niego narzędzie `list_analysis_entries`, które zwraca wpisy z pełnych miesięcy, najwyżej z dwunastu naraz. Wpisem jest faktura sprzedaży, faktura kosztowa, przelew bez faktury albo przelew wynagrodzenia.

| Pole wpisu       | Co zawiera                                                                                                          |
| ---------------- | ------------------------------------------------------------------------------------------------------------------- |
| kwota            | kwota dokumentu, a przy sprzedaży opłaconej częściowo to, co wpłynęło. Podana w walucie i w zł, ujemna dla wydatków |
| miesiąc          | miesiąc, do którego wpis jest liczony                                                                               |
| kontrahent       | nazwa, NIP i działalność z rejestrów publicznych (PKD)                                                              |
| kategoria        | na przykład wynagrodzenia, oprogramowanie, lokal, sprzedaż                                                          |
| źródło kategorii | zatwierdzona przez właściciela, z reguły (pensja, ZUS, podatek) albo z klasyfikatora z pewnością w procentach       |
| data i opis      | data dokumentu albo przelewu i jego opis lub tytuł                                                                  |
| podział          | ile kwoty idzie na każdy projekt, koszty wspólne, firmę, podatki albo czeka na przypisanie                          |

Firmowid nie podaje gotowej sumy, tylko pojedyncze wpisy. Model może je więc zsumować po miesiącach, kategoriach, kontrahentach albo projektach, zależnie od pytania. Ma to jedną wadę: przy setkach wpisów modele językowe mylą się w rachunkach. Bezpieczniej poprosić o sumy według miesięcy razem z liczbą wpisów i o policzenie ich kodem, czyli analizą danych w ChatGPT albo narzędziem analizy w Claude.

Miesiąc wpisu wynika z trzech zasad. Faktura trafia do miesiąca według daty sprzedaży, ale do wyniku wchodzi dopiero po zapłacie. Przelew bez faktury liczy się w miesiącu zaksięgowania przez bank. Wynagrodzenie trafia do miesiąca, za który jest wypłacane, więc pensja za listopad przelana 10 grudnia zostaje w listopadzie. Kwoty są brutto, waluty obce przeliczane po kursie z dnia wpisu, a przelewy między własnymi kontami pominięte.

Wynik to w praktyce rentowność sprzedaży (ROS) w ujęciu kasowym: ile złotych zostaje z każdych 100 zł przychodu. Nie zgadza się z dochodem z KPiR ani z księgami, bo zawiera VAT i liczy pieniądze, które faktycznie wpłynęły i wypłynęły. Polecenie „policz wynik z kwot netto” usuwa pierwszą z tych różnic.

Narzędzie zwraca całe miesiące kalendarzowe, także bieżący. Jego wynik zmienia się jednak z każdą zapłatą, więc do porównań lepiej brać miesiące zakończone. Bieżące faktury model może sprawdzić osobno, narzędziami `list_sales_invoices` i `list_cost_invoices`.

Wynik jest tak dokładny, jak przypisania. Wpisy, które czekają na przypisanie, albo kategorie nadane przez klasyfikator z niską pewnością zmieniają obraz, dlatego przed analizą warto zapytać o wpisy bez kategorii.

Firmowid rozkłada wynagrodzenie na projekty według godzin z czasu pracy: 120 godzin w jednym projekcie i 40 w drugim to podział 3 do 1. Pensja z miesiąca bez zapisanych godzin zostaje w wyniku firmy. Dzięki temu zysk z projektu uwzględnia faktury sprzedaży, faktury kosztowe i koszt pracy ludzi.

## Co asystent AI może, a czego nie może zrobić?

| Asystent AI może                                                          | Asystent AI nie może                                       |
| ------------------------------------------------------------------------- | ---------------------------------------------------------- |
| policzyć wynik, marżę i udział kosztów za dowolne miesiące, także bieżący | przewidzieć, ile faktur klienci opłacą do końca miesiąca   |
| rozbić wynik na projekty, kategorie i kontrahentów                        | policzyć gotówki ani wydatków spoza Firmowida              |
| porównać okresy i wskazać kategorie, które rosną                          | podać ostatecznego podatku, `forecast_taxes` daje szacunek |
| dołączyć prognozę podatków i ZUS                                          | przestawić pensji podzielonych według czasu pracy          |
| zmienić kategorię albo projekt wpisu (księgowość i admin)                 | zadziałać bez logowania i zgody na dostęp do firmy         |

## Do czego wykorzystać analizę wyniku w ChatGPT i Claude?

Sprawdza się prosty schemat polecenia: „Policz [co] za [okres] według [projektu, kategorii albo kontrahenta]”. Kolejne pytania mogą korzystać z poprzedniej odpowiedzi, na przykład: wynik kwartału, potem najsłabszy projekt, potem jego koszty według kategorii.

### Wynik firmy za okres

Pytanie „ile zostało w firmie z każdych 100 zł przychodu w III kwartale?” wystarczy, żeby model pobrał wpisy z lipca, sierpnia i września i podał wynik. Równie dobrze sprawdza się „jaki był wynik miesiąc po miesiącu od stycznia?”, które daje gotowe zestawienie do porównania.

### Zysk z projektu

„Ile zarobiliśmy na projekcie dla klienta X po wynagrodzeniach?” to pytanie, przy którym przydaje się podział pensji według godzin. Model odejmuje od faktur dla klienta koszty przypisane do projektu i część pensji wynikającą z czasu pracy. Szerzej opisuje to poradnik o [rentowności projektu w firmie usługowej](/poradnik/rentownosc-projektu-firma-uslugowa).

### Rosnące koszty

„Które trzy kategorie kosztów rosły najszybciej od lipca?” wymaga porównania kategorii miesiąc po miesiącu. Ponieważ każdy wpis ma kontrahenta, kolejne pytanie może zejść do konkretnego dostawcy.

### Zależność od klientów

„Którzy kontrahenci dają 80% przychodu?” pokazuje, czy firma nie opiera się na dwóch czy trzech odbiorcach. Model ma przy każdym z nich NIP i PKD, więc może też pogrupować klientów według branży. NIP rozwiązuje przy okazji częsty problem: ten sam kontrahent zapisany pod różnymi nazwami liczy się razem.

### Wynik po podatkach

„Ile zostanie w firmie w grudniu po podatkach i ZUS?” wymaga dwóch narzędzi. Wynik nie zawiera podatków, które dopiero trzeba zapłacić, dlatego model dobiera do niego `forecast_taxes`, czyli [prognozę podatków i ZUS](/poradnik/prognoza-podatkow-jdg-spolka), dostępną dla roli admin. Narzędzie `list_tax_payments` podaje z kolei, ile w danym miesiącu zostało do zapłaty do urzędu skarbowego i ZUS i czy przelew jest już widoczny w banku.

### Porządkowanie kategorii

Wpisy bez kategorii albo z błędną poprawia się w rozmowie. Narzędzie `set_analysis_entry_category` przypisuje wpis do firmy, do podatków albo pomija go w wyniku, a `set_analysis_entry_project_tags` wiąże go z jednym projektem lub kilkoma, dzieląc kwotę po równo albo według podanych proporcji. Listę projektów i własnych kategorii zwraca `list_analysis_tags`. Przykładowe polecenia:

- „Przypisz faktury od dostawcy serwerów z listopada do projektu Platforma.”
- „Pokaż wpisy z października bez kategorii i zaproponuj, gdzie je dać.”
- „Przelew do ZUS z 15 listopada oznacz jako podatki.”

W Claude narzędziom, które zapisują, można ustawić akceptację przed każdym użyciem. Wtedy żadna zmiana nie przejdzie bez kliknięcia.

## Ile to kosztuje i kto ma dostęp?

Plugin w ChatGPT i serwer MCP działają w każdym planie Firmowida, także Darmowym, a plugin również w darmowym ChatGPT. W darmowym Claude można dodać jeden własny konektor, więc Firmowid zmieści się i tam. Wpisy z wynikami widzą role fakturowanie, księgowość i admin. Pracownik dostaje przez asystenta AI tylko swój czas pracy, urlopy, profil i listę projektów. Te same pytania można zadać asystentowi w aplikacji: plan Darmowy obejmuje 5 pytań miesięcznie, Mini 25, a plany Przedsiębiorca i Firma nie mają limitu.

## Czym to się różni od wklejenia pliku CSV?

Plik wgrany do ChatGPT albo Claude to kopia danych z dnia eksportu, bez kategorii, projektów i podziału pensji, chyba że ktoś przygotuje je ręcznie. Przez MCP model czyta wpisy w chwili pytania, już przypisane i przeliczone na złote, a po poprawce kategorii kolejne pytanie od razu uwzględnia zmianę.

## Jak Firmowid wypada na tle innych programów?

Stan na 9 grudnia 2026 r., według stron producentów.

| Program     | Z czego model liczy wynik                                                                   | Wynik po projektach z kosztem pracy | Co asystent AI zapisuje                            | Koszt połączenia                                            |
| ----------- | ------------------------------------------------------------------------------------------- | ----------------------------------- | -------------------------------------------------- | ----------------------------------------------------------- |
| Firmowid    | faktury z KSeF, przelewy z banku, pensje, kategorie, projekty, prognoza VAT, PIT, CIT i ZUS | tak, pensje według godzin           | kategorie i projekty wpisów, szkice faktur         | w każdym planie, także Darmowym                             |
| Norman      | KPiR albo księgi spółki, faktury, KSeF, bank, szacunki PIT, ZUS i CIT                       | strona tego nie opisuje             | faktury, dokumenty, JPK_V7 w JDG, po potwierdzeniu | w planach od 49 zł (spółka) i 55 zł (JDG) netto miesięcznie |
| inFakt      | faktury, płatności i zaległości, raporty finansowe                                          | strona tego nie opisuje             | faktury, klienci, produkty, po potwierdzeniu       | bez dopłaty, ale konto inFakt nie ma planu za 0 zł          |
| Fakturownia | faktury, klienci, rozliczenia z klientami                                                   | nie                                 | nic, tylko odczyt                                  | w cenie planu Fakturowni                                    |

Firmowid różni się od pozostałych połączeń tym, że łączy faktury z bankiem i czasem pracy. Norman ma za to pełne księgi, więc poda wynik księgowy przed podatkiem, którego Firmowid nie liczy.

## Jak podłączyć Firmowid do ChatGPT i Claude?

W ChatGPT instaluje się oficjalny plugin Firmowida z katalogu, a w Claude dodaje konektor MCP z adresem `https://firmowid.pl/mcp`. Następnie trzeba zalogować się kontem Firmowida i wybrać firmę, do której asystent AI dostanie dostęp. Kolejne kroki opisuje [instrukcja podłączenia](/pomoc/podlaczenie-claude-chatgpt).

![Co asystent AI dostaje z Firmowida przez MCP: faktury sprzedaży i kosztowe z kwotą w zł, kontrahentem z NIP i PKD i kategorią, przelewy bez faktury z miesiącem księgowania, kategorią i projektem, pensje podzielone na projekty według godzin z czasu pracy, a wynik liczy model.](/images/guides/rentownosc-firmy-chatgpt-claude.webp)

## Najczęstsze pytania

### Czy ChatGPT zobaczy dane firmy bez zgody właściciela?

Nie. Dostęp powstaje dopiero po zalogowaniu do Firmowida i wybraniu firmy, a połączenie można w każdej chwili odłączyć.

### Czy asystent AI widzi faktury, które nie są jeszcze zapłacone?

Tak, ale poza wynikiem. Faktury czekające na zapłatę model pobiera narzędziami `list_sales_invoices` i `list_cost_invoices`.

### Czy to zastępuje biuro księgowe?

Nie. Wynik z asystenta AI nie jest rozliczeniem podatkowym i nie trafi do deklaracji. Pokazuje, ile pieniędzy zostaje w firmie i który projekt na to pracuje.

### Czy asystent AI widzi pensje pracowników?

Tak. Przelew wynagrodzenia trafia do modelu z nazwą odbiorcy, tytułem i kwotą. Widzą go osoby z rolą fakturowanie, księgowość albo admin, więc to rola w Firmowidzie decyduje, kto zobaczy wynagrodzenia przez asystenta AI.

### Czy dane firmy posłużą do trenowania modeli?

To zależy od dostawcy AI, nie od Firmowida. W planach firmowych ChatGPT i Claude dane z rozmów domyślnie nie służą do trenowania, a w planach prywatnych decyduje o tym ustawienie konta.

### Jak sprawdzić, czy asystent AI dobrze policzył?

W trzech krokach. Najpierw poprosić o listę wpisów, z których powstała największa suma. Potem policzyć jeden miesiąc ręcznie i porównać z odpowiedzią. Na koniec zestawić kilka największych pozycji z wyciągiem z banku.

## Źródła

- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp), opis `list_analysis_entries`, `set_analysis_entry_category`, `set_analysis_entry_project_tags`, `forecast_taxes` i `list_tax_payments`, dostęp 29.12.2026.
- [Model Context Protocol: specyfikacja](https://modelcontextprotocol.io/specification), dostęp 9.12.2026.
- [Claude: własne konektory MCP](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp), dostęp 9.12.2026.
- [Norman: MCP dla ChatGPT i Claude](https://norman.finance/pl/mcp), dostęp 9.12.2026.
- [inFakt: MCP w inFakcie](https://www.infakt.pl/blog/mcp-w-infakcie-polacz-ai-ze-swoja-firma-i-oszczedzaj-czas/), dostęp 9.12.2026.
- [Fakturownia MCP](https://fakturownia.pl/mcp), dostęp 9.12.2026.
