---
title: "Koszty firmy w projektach: jak przypisuje je asystent AI"
description: "Jak asystent AI przypisuje koszty firmy do projektów i kategorii: pensje według godzin, faktury poleceniem w ChatGPT, koszty stałe i kontrola wyniku."
published: 2026-12-28
updated: 2026-12-30
category: ai-api-i-open-source
read_next:
  - rentownosc-firmy-chatgpt-claude
  - koszty-posrednie-projektu
  - rentownosc-projektu-firma-uslugowa
---

> **Najważniejsze wnioski**
>
> - W Firmowidzie każdy koszt dostaje kategorię automatycznie: nadaje ją reguła, wcześniejsza decyzja właściciela dla danego kontrahenta albo klasyfikator AI, który podaje w procentach, na ile jest pewien wyboru.
> - Do projektu koszt przypisuje się w aplikacji albo poleceniem w ChatGPT lub Claude. Jedną fakturę można przypisać do kilku projektów. Kwota dzieli się wtedy po równo albo według podanych procentów.
> - Pensje rozkładają się na projekty same, według godzin z czasu pracy.
> - Każdą decyzję AI widać i można cofnąć, a zmiany zapisuje tylko osoba z rolą księgowość albo admin.

Czy AI może przypisać koszty firmy do projektów i kategorii? Może, jeśli działa w programie, który zna trzy rzeczy: koszty, projekty i godziny pracy zespołu. Sam ChatGPT bez dostępu do danych potrafi najwyżej zaproponować podział tabeli, którą ktoś mu wklei. Podłączony do Firmowida czyta faktury kosztowe i przelewy, widzi listę projektów i na polecenie zapisuje przypisanie. AI proponuje i wykonuje polecenia. O tym, który koszt obciąża który projekt, decyduje człowiek.

## Skąd koszt trafia do projektu?

Każdy wydatek firmy jest w Firmowidzie wpisem: fakturą kosztową, przelewem bez faktury albo przelewem wynagrodzenia. Wpis ma dwie niezależne cechy. Kategoria mówi, czym koszt jest, na przykład oprogramowaniem albo lokalem. Przypisanie mówi, czego koszt dotyczy: projektu, całej firmy czy podatków. Koszt idzie jedną z dróg z tabeli, a do projektu prowadzą dwie pierwsze.

| Droga                | Jak działa                                                                       | Kto decyduje                        |
| -------------------- | -------------------------------------------------------------------------------- | ----------------------------------- |
| pensja według godzin | przelew wynagrodzenia dzieli się na projekty w proporcji zapisanych godzin       | program, na podstawie czasu pracy   |
| projekt              | wpis dostaje jeden projekt albo kilka, kwota dzieli się po równo albo procentowo | człowiek, w aplikacji albo przez AI |
| funkcja firmy        | koszt działu wspólnego, na przykład marketingu albo kadr                         | człowiek                            |
| firma                | koszt ogólny, który nie należy do żadnego projektu                               | człowiek                            |
| podatki              | ZUS, VAT, PIT albo CIT                                                           | reguła albo człowiek                |
| czeka na przypisanie | wpis, którego nikt jeszcze nie przypisał                                         | nikt                                |

Pierwsza droga jest możliwa tylko w programie, który mierzy czas pracy. Jeśli pracownik z pensją 9 000 zł zapisał w miesiącu 120 godzin w projekcie A i 40 godzin w projekcie B, projekt A dostaje 6 750 zł kosztu, a projekt B 2 250 zł. Gdy pracownik nie zapisał w tym miesiącu żadnych godzin, cała pensja zostaje w kosztach firmy. Takich przelewów nie przypisuje się ręcznie, bo podział wynika z [ewidencji czasu pracy](/funkcje/czas-pracy).

![Sześć dróg kosztu w Firmowidzie. Pensję program dzieli na projekty według zapisanych godzin. O projekcie, jednym albo kilku, decyduje człowiek w aplikacji albo przez AI. Funkcję firmy i koszt firmy wybiera człowiek. Podatki, czyli ZUS, VAT, PIT i CIT, rozpoznaje reguła albo oznacza człowiek. Wpis bez decyzji czeka na przypisanie.](/images/guides/koszty-firmy-w-projektach-ai-drogi.webp)

## Jak AI dobiera kategorię kosztu?

W trzech krokach, od najpewniejszego źródła do najmniej pewnego.

1. **Reguły.** Przelew wynagrodzenia, wpłata do ZUS i przelew na mikrorachunek podatkowy dostają kategorię bez udziału modelu.
2. **Decyzja właściciela dla kontrahenta.** Wystarczy raz potwierdzić, że faktury od danego dostawcy to na przykład oprogramowanie. Program stosuje tę decyzję do wszystkich jego faktur, także przyszłych.
3. **Klasyfikator.** Wpisy, których nie rozstrzygnęły dwa pierwsze kroki, ocenia model OpenAI. Wybiera kategorię z listy dopasowanej do branży firmy i podaje, na ile procent jest jej pewien.

Klasyfikator nie zgaduje po samej nazwie dostawcy. Dostaje to, co widać na dokumencie i w rejestrach publicznych:

| Co widzi klasyfikator                    | Skąd pochodzi                                      |
| ---------------------------------------- | -------------------------------------------------- |
| nazwa kontrahenta                        | faktura albo przelew                               |
| główna działalność kontrahenta (PKD)     | rejestry publiczne, gdy na fakturze jest NIP       |
| pozycje faktury, najwyżej 10             | faktura kosztowa                                   |
| tytuł przelewu, do 500 znaków            | wyciąg z banku, gdy wydatek nie ma faktury         |
| kwota i kierunek: koszt albo przychód    | wpis                                               |
| branża firmy i lista kategorii z opisami | ustawienia firmy                                   |
| do 20 przykładów                         | kategorie potwierdzone wcześniej przez właściciela |

Ostatni wiersz odpowiada za uczenie. Wśród przykładów pierwsze miejsce mają poprawki, czyli przypadki, w których właściciel wybrał inną kategorię niż podpowiedź. Każda korekta wpływa więc na kolejne propozycje w tej samej firmie. Każde zapytanie do OpenAI zawiera dane tylko jednej firmy, a OpenAI nie trenuje na nich modeli.

Źródło kategorii jest zapisane przy każdym wpisie. Asystent AI w rozmowie widzi, czy kategorię zatwierdził właściciel, nadała reguła, czy wybrał klasyfikator, i z jaką pewnością. Wystarczy poprosić o listę wpisów, przy których klasyfikator miał mniej niż 70% pewności, i przejrzeć tylko je.

## Jak przypisać koszty do projektów poleceniem w ChatGPT albo Claude?

Potrzebne jest połączenie z Firmowidem: [plugin w ChatGPT](/funkcje/chatgpt) albo serwer MCP w Claude, czyli łącze, przez które asystent AI czyta i zapisuje dane w programie. Potem wystarczy napisać, który koszt ma trafić do którego projektu. Przykładowe polecenia:

- „Pokaż koszty z listopada, które czekają na przypisanie, od największego.”
- „Fakturę od dostawcy serwerów z 12 listopada przypisz do projektu Platforma.”
- „Licencje na oprogramowanie do projektowania podziel między projekty Sklep i Aplikacja.”
- „Abonament za biuro oznacz jako koszt firmy.”
- „Cofnij przypisanie faktury za sprzęt, zostaw ją do decyzji.”

Te polecenia wykonują cztery narzędzia.

| Narzędzie                         | Co robi                                                                                                                       | Najniższa rola |
| --------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- | -------------- |
| `list_analysis_entries`           | zwraca wpisy z całych miesięcy, także bieżącego, najwyżej z 12, z kategorią i podziałem kwoty                                 | fakturowanie   |
| `list_analysis_tags`              | podaje listę projektów i funkcji firmy, do których można przypisywać                                                          | pracownik      |
| `set_analysis_entry_project_tags` | przypisuje wpis do wybranych projektów i dzieli kwotę po równo albo według podanych proporcji, a pusta lista cofa przypisanie | księgowość     |
| `set_analysis_entry_category`     | oznacza wpis jako koszt firmy, podatki albo pomija go w sumach                                                                | księgowość     |

Podział po równo działa tak: faktura za licencje na 1 200 zł przypisana do trzech projektów obciąża każdy kwotą 400 zł. Gdy projekty korzystają z licencji w różnym stopniu, wystarczy podać procenty: przy podziale 50%, 30% i 20% dostają 600 zł, 360 zł i 240 zł. Nowe przypisanie zastępuje poprzednie, więc pomyłkę naprawia się kolejnym poleceniem, bez szukania wpisu w aplikacji.

Kto może zapisywać? Osoba z rolą księgowość albo admin. Rola fakturowanie widzi wpisy, ale ich nie zmieni, a pracownik zobaczy tylko listę projektów. Uprawnienia sprawdza serwer Firmowida przy każdym wywołaniu, więc model nie obejdzie ich żadnym poleceniem.

Zapis wykonuje się od razu po wywołaniu narzędzia. Czy wcześniej pojawi się pytanie o zgodę, zależy od ustawień ChatGPT albo Claude. Na początek warto ustawić potwierdzanie każdej zmiany i prosić model, żeby przed zapisem wypisał plan: który wpis, do którego projektu, jaka kwota.

## Co z kosztami stałymi: lokal, licencje, biuro księgowe?

Koszty stałe rzadko należą do jednego projektu, dlatego mają w Firmowidzie własne miejsce. Czynsz, abonament biura księgowego czy ubezpieczenie oznacza się jako koszt firmy. Wydatki działów, które pracują dla wszystkich projektów, na przykład marketingu, trafiają do funkcji firmy. Funkcja firmy to własna kategoria: tworzy się ją przy wpisie opcją „Nowa kategoria”, a funkcją firmy oznacza ją asystent w aplikacji. Jedne i drugie obniżają wynik całej firmy, ale nie zniekształcają wyniku pojedynczego projektu.

Licencję używaną w dwóch albo trzech projektach przypisuje się do nich wszystkich, tak jak w przykładzie z 1 200 zł.

Jak w takim razie rozłożyć koszty stałe na projekty, żeby zobaczyć pełny koszt każdego z nich? Asystent AI policzy to z tych samych wpisów, według wybranego klucza:

| Klucz podziału      | Kiedy pasuje                              | Przykładowe polecenie                                                      |
| ------------------- | ----------------------------------------- | -------------------------------------------------------------------------- |
| po równo            | projekty podobnej wielkości               | „Rozłóż koszty firmy z listopada po równo na aktywne projekty.”            |
| według kosztu pracy | projekty różnią się liczbą godzin zespołu | „Rozłóż koszty firmy proporcjonalnie do pensji przypisanych do projektów.” |
| według przychodu    | koszty rosną razem ze sprzedażą           | „Rozłóż koszty firmy proporcjonalnie do przychodu projektów.”              |

Przykład dla klucza według kosztu pracy. Koszty firmy w miesiącu to 12 000 zł. Pensje przypisane do projektów wynoszą 30 000 zł w projekcie A, 20 000 zł w projekcie B i 10 000 zł w projekcie C, razem 60 000 zł. Projekt A bierze połowę kosztów firmy, czyli 6 000 zł, projekt B jedną trzecią, czyli 4 000 zł, a projekt C jedną szóstą, czyli 2 000 zł.

Taki rachunek jest zestawieniem w rozmowie i niczego nie zapisuje w programie. Można więc porównać dwa klucze i wybrać ten, który lepiej opisuje firmę. Jak czytać wynik po takim podziale, tłumaczy poradnik o [rentowności projektu w firmie usługowej](/poradnik/rentownosc-projektu-firma-uslugowa).

## Jak sprawdzić, czy wszystko jest przypisane?

Najprościej zapytać o to, czego brakuje. Wpis bez przypisania ma w danych osobne oznaczenie, więc asystent AI znajdzie go jednym pytaniem. Kolejność kontroli na koniec miesiąca:

1. „Ile wpisów z listopada czeka na przypisanie i na jaką kwotę?”
2. „Pokaż te wpisy z kontrahentem, opisem i kwotą.”
3. „Przy których kosztach kategorię wybrał klasyfikator z pewnością poniżej 70%?”
4. „Podaj sumę kosztów każdego projektu za listopad z liczbą wpisów.”

Czwarte pytanie sprawdza rachunki. Przy kilkuset wpisach modele językowe mylą się w dodawaniu. Dlatego warto poprosić, żeby ChatGPT albo Claude policzył sumy narzędziem do analizy danych, a jedną z nich porównać z ekranem w aplikacji.

Tym ekranem jest [Analiza](/funkcje/analiza) w aplikacji. Zakładka „Podsumowanie” pokazuje koszty według kategorii, a wpisy bez decyzji zbiera pod nazwami „Do przypisania” i „Bez kategorii”. Po kliknięciu kategorii widać kontrahentów, którzy się na nią składają, i tam osoba z rolą księgowość albo admin zatwierdza kategorię dla kontrahenta. Przycisk „Sprawdź kategorie” otwiera przegląd wszystkich propozycji naraz. Przycisk „Cała firma” obok zakładek zawęża „Podsumowanie” i „Trendy” do jednego projektu: przychody i koszty przypisane do niego oraz pensje podzielone według godzin.

![Ekran Analizy w Firmowidzie, zakładka Trendy zawężona do jednego projektu: wynik miesiąc po miesiącu, na danych przykładowych.](/images/guides/koszty-firmy-w-projektach-ai-analiza.webp)

Rozmowa z AI i ekran korzystają z tych samych wpisów. Przypisanie zapisane poleceniem w ChatGPT jest od razu widoczne w Analizie, a kategoria zatwierdzona w aplikacji wraca do modelu przy kolejnym pytaniu. Co z tak uporządkowanych danych da się policzyć, pokazuje tekst o [rentowności firmy w ChatGPT i Claude](/poradnik/rentownosc-firmy-chatgpt-claude).

## Najczęstsze pytania

### Czy AI przypisze koszt bez zgody właściciela?

Kategorię, czyli rodzaj kosztu, klasyfikator proponuje sam i oznacza ją jako własny wybór z podaną pewnością. Do projektu koszt trafia dopiero na polecenie wydane w rozmowie albo po decyzji w aplikacji. Wyjątkiem są pensje, które program dzieli według godzin z czasu pracy.

### Czy da się podzielić koszt inaczej niż po równo?

Tak. Asystent AI zapisze podział jednej faktury albo przelewu w procentach lub według wartości pozycji na fakturze, a na stronie dokumentu mały wykres kołowy pokazuje potem udział każdego projektu. W aplikacji procentów nie wpisuje się ręcznie: wybór kilku projektów dzieli kwotę po równo, a inne proporcje ustala się w rozmowie, także z asystentem w aplikacji po kliknięciu „Ustal procenty z asystentem”.

### Co z fakturą kosztową bez projektu?

Zostaje jako wpis czekający na przypisanie albo dostaje oznaczenie kosztu firmy. W obu przypadkach wchodzi do wyniku całej firmy. Różnica dotyczy porządku w danych: koszt firmy jest decyzją, a wpis bez przypisania oznacza, że decyzji jeszcze nie ma.

### Czy biuro księgowe może przypisywać koszty?

Tak. Osoba z biura księgowego zaproszona do firmy z rolą księgowość przypisuje koszty w aplikacji albo przez własne połączenie z ChatGPT lub Claude. Zakres uprawnień wynika z roli w Firmowidzie, a nie z tego, czyje konto AI jest podłączone.

### Czy AI przypisze koszt z faktury w pliku PDF?

Faktury kosztowe z KSeF trafiają do Firmowida same. Dokument spoza KSeF, na przykład fakturę zagraniczną w PDF, można przekazać w rozmowie, a program odczyta z niego dane i doda fakturę kosztową. Od tej chwili faktura jest zwykłym wpisem: dostaje kategorię i czeka na projekt.

### Czy trzeba nazywać projekty w szczególny sposób?

Nie, ale jednoznaczne nazwy pomagają. Model wybiera projekt z listy zwróconej przez `list_analysis_tags`, więc „Strona 2026” i „Strona 2027” rozróżni łatwiej niż dwa projekty o nazwie „Strona”. Dostawcy nie muszą dopisywać nazwy projektu na fakturze, choć taki dopisek ułatwia decyzję.

## Źródła

- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp), opis `list_analysis_entries`, `list_analysis_tags`, `set_analysis_entry_project_tags` i `set_analysis_entry_category`, dostęp 29.12.2026.
- [Firmowid: Analiza, jak czytać Podsumowanie i Trendy](/pomoc/analiza-podsumowanie-i-trendy), dostęp 11.12.2026.
- [Kod źródłowy Firmowida](https://github.com/Alergeek-Ventures/firmowid), moduł Analizy: klasyfikator kategorii i przypisania wpisów, stan z 29.12.2026.
- [OpenAI: dane klientów biznesowych i API](https://openai.com/business-data/), dostęp 11.12.2026.

_To informacja ogólna, nie porada podatkowa._
