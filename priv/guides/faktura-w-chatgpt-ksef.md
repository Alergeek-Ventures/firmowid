---
title: "Faktura w ChatGPT: które programy wystawiają ją do KSeF przez AI"
meta_title: "Faktura w ChatGPT: które programy wysyłają ją do KSeF"
description: "Faktura z ChatGPT do KSeF: inFakt, Fakturownia, Fakturnia i Mobilna Faktura obok darmowego pluginu Firmowida. Do tego przelewy, czas pracy i zysk z projektu."
published: 2026-12-04
updated: 2026-12-30
category: ai-api-i-open-source
read_next:
  - chatgpt-faktury-bank-bezpieczenstwo
  - nieoplacone-faktury-asystent-ai
  - rentownosc-firmy-chatgpt-claude
---

Fakturę do KSeF można wystawić, pisząc do ChatGPT, na przykład przez darmowy [plugin Firmowida z katalogu ChatGPT](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a). Sam ChatGPT tego nie zrobi, bo nie ma dostępu do Krajowego Systemu e-Faktur. Potrzebny jest program połączony z KSeF i podłączony do ChatGPT, najprościej właśnie jako plugin.

Z pluginem Firmowida wygląda to tak. Piszesz w rozmowie, komu i za co chcesz wystawić fakturę. ChatGPT zbiera dane i otwiera w czacie okno z podglądem faktury. Sprawdzasz ją i klikasz „Potwierdź i wyślij do KSeF”. Kolejne kroki są z góry ustalone, więc nie trzeba prowadzić długiej rozmowy ani przepisywać danych.

Niżej porównujemy programy do faktur, które działają w ChatGPT, i pokazujemy krok po kroku, jak wystawić fakturę.

## Jakie programy do fakturowania działają w ChatGPT?

Fakturę z rozmowy wystawi już kilka programów. Różnią się tym, co jeszcze udostępniają ChatGPT: przelewy z banku, czas pracy i zysk z projektu. Stan na 3 grudnia 2026 r., według stron producentów:

| Program         | Faktura do KSeF z rozmowy       | Jak zatwierdzasz fakturę                   | Przelewy z banku               | Czas pracy | Zysk z projektu | Najtańszy plan z AI     |
| --------------- | ------------------------------- | ------------------------------------------ | ------------------------------ | ---------- | --------------- | ----------------------- |
| Firmowid        | tak                             | przyciskiem pod podglądem faktury w czacie | tak, łączy je z fakturami      | tak        | tak             | 0 zł                    |
| inFakt          | tak                             | odpowiedzią w rozmowie                     | nie                            | nie        | nie             | płatny, brak planu 0 zł |
| Fakturnia       | tak, wysyłka osobnym poleceniem | odpowiedzią w rozmowie                     | nie, tylko oznaczenie zapłaty  | nie        | nie             | brak danych             |
| Mobilna Faktura | tylko szkic                     | w panelu programu                          | propozycje rozliczenia wpływów | nie        | nie             | 0 zł                    |
| Fakturownia     | nie, tylko odczyt               | nie dotyczy                                | nie                            | nie        | nie             | 0 zł, tylko odczyt      |

Kolumny „Przelewy z banku”, „Czas pracy” i „Zysk z projektu” pokazują, jakie dane program oddaje ChatGPT, a nie co ma w samej aplikacji.

„Przycisk pod podglądem” oznacza, że w rozmowie otwiera się okno Firmowida z gotową fakturą: numer, nabywca, pozycje i kwoty wyglądają tak jak w programie, a pod spodem jest przycisk wysyłki do KSeF. W programach bez takiego okna ChatGPT opisuje fakturę tekstem i czeka na odpowiedź, np. „tak, wystaw”.

Firmowid i inFakt mają pluginy w katalogu ChatGPT. Fakturnia ma własny konektor, Mobilna Faktura i Fakturownia serwer MCP. KSeFGPT to osobny czat w cenie od 99 zł miesięcznie, a nie plugin w ChatGPT. wFirma i iFirma własnego połączenia z ChatGPT nie mają, są do nich tylko nakładki innych firm.

## Czym różni się plugin od konektora MCP?

Konektor dodajesz ręcznie: wklejasz adres serwera, a ChatGPT musi być w trybie dewelopera. Plugin znajdziesz w katalogu i klikasz „Zainstaluj wtyczkę”. OpenAI najpierw sprawdza każdy plugin. Nasz jest tam od 27 listopada 2026 r. Jedno i drugie korzysta z MCP (Model Context Protocol).

## Które programy do faktur mają serwer MCP?

Serwer MCP to adres, pod którym program do faktur udostępnia swoje dane asystentowi AI. Jeden serwer obsługuje Claude, ChatGPT, Cursor i inne programy zgodne z MCP. Stan na 14 grudnia 2026 r., według stron producentów:

| Program         | Własny serwer MCP | Adres serwera                              | Co AI może zapisać                                                                    | Opłata za MCP          |
| --------------- | ----------------- | ------------------------------------------ | ------------------------------------------------------------------------------------- | ---------------------- |
| Firmowid        | tak               | `https://firmowid.pl/mcp`                  | fakturę, korektę i pro formę po kliknięciu w oknie, czas pracy, dopasowanie przelewów | 0 zł, każdy plan       |
| inFakt          | tak               | `https://mcp.infakt.pl/mcp`                | dane po potwierdzeniu, sposobu potwierdzania strona nie opisuje                       | wymaga płatnego planu  |
| Fakturnia       | tak               | podany w Integracjach w Fakturni           | fakturę po „tak” w rozmowie, wysyłkę do KSeF po drugim „tak”                          | brak danych            |
| Mobilna Faktura | tak               | `https://mobilna-faktura.pl/panel/api/mcp` | wersje robocze, które zatwierdzasz w panelu                                           | 0 zł w każdym pakiecie |
| Fakturownia     | tak               | osobny dla każdego konta                   | nic, tylko odczyt                                                                     | w cenie planu          |
| wFirma          | nie               | serwery innych firm                        | zależy od pośrednika                                                                  | zależy od pośrednika   |
| iFirma          | nie               | serwery innych firm                        | zależy od pośrednika                                                                  | zależy od pośrednika   |

Każdy z pięciu własnych serwerów podłączysz w Claude jako konektor. W ChatGPT plugin z katalogu mają Firmowid i inFakt, a pozostałe programy dodaje się ręcznie jako konektor.

## Czy Fakturownia ma serwer MCP?

Tak, ale działa tylko w trybie odczytu. Fakturownia pisze, że asystent AI „może tylko odczytywać dane”. Claude albo ChatGPT odpowie więc, ile zapłacił klient i które faktury czekają na wpłatę. Faktury nie wystawi i niczego nie zmieni. Każde konto ma własny adres serwera, a dostęp jest w cenie planu.

## Czy wFirma i iFirma mają serwer MCP?

Na swoich stronach żadna z nich nie podaje własnego serwera MCP. wFirma opisuje w pomocy funkcje AI wbudowane w program: odczyt faktur kosztowych przez OCR i rozpoznawanie kolumn przy imporcie wyciągu z banku. iFirma o MCP nie pisze.

Do obu programów są serwery innych firm. Fakto.app łączy z AI wFirmę i Fakturownię, a odczyt i wystawianie faktur kosztuje tam 9,90 zł za 30 dni. Do iFirmy jest serwer UsefulAPI i otwarty projekt na GitHubie, który uruchamia się na własnym komputerze. Taki pośrednik łączy się z kontem kluczem API, więc dane firmy przechodzą przez kogoś innego niż producent programu.

## Jak wystawić fakturę do KSeF w ChatGPT?

Na przykładzie pluginu Firmowida:

1. Otwórz [kartę pluginu Firmowid w ChatGPT](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a) i zainstaluj go. Tę samą kartę otwiera przycisk „Dodaj do ChatGPT” w Firmowidzie, w Ustawieniach, w zakładce Integracje.
2. Zaloguj się do Firmowida, wybierz firmę i kliknij „Zezwól”. Jeśli nie masz konta, załóż je wcześniej na stronie [rejestracji](/rejestracja).
3. Napisz, co ma być na fakturze. Np. „Faktura dla Pracowni Lipa sp. z o.o., 12 godzin wdrożenia po 200 zł netto, termin 14 dni”.
4. Jeśli czegoś brakuje, np. NIP-u nabywcy, ChatGPT o to dopyta.
5. Sprawdź podgląd i numer w oknie „Potwierdź fakturę”.
6. Kliknij „Potwierdź i wyślij do KSeF”. Po chwili w rozmowie pojawia się numer KSeF.

Dopóki nie klikniesz tego przycisku, faktura nie powstaje. Samo napisanie „zgadzam się” jej nie wystawi.

## Jak wystawić fakturę z maila od klienta?

Wklej do rozmowy treść maila z zamówieniem albo akceptacją oferty i dopisz „wystaw z tego fakturę”. ChatGPT wyciągnie z maila nazwę klienta, usługi, ilości i ceny, a o brakujący NIP dopyta. Dalej jest tak samo jak przy każdej fakturze: okno „Potwierdź fakturę” i kliknięcie przycisku. Ta droga działa dla nabywców z NIP-em. Fakturę dla osoby prywatnej wystawia się w aplikacji Firmowida.

Fakturę kosztową, która przyszła mailem jako PDF, dodaje się w ChatGPT podobnie: wystarczy załączyć plik do rozmowy i poprosić o dodanie go do kosztów. Firmowid odczyta z pliku sprzedawcę, numer, daty i kwotę.

## Czy AI może wysłać fakturę bez mojej zgody?

Nie. Plugin Firmowida nie wystawi faktury ani korekty, dopóki nie klikniesz przycisku w oknie. Jeśli klikniesz dwa razy, powstanie jedna faktura. Gdy dane zmienią się po podglądzie, okno pokaże komunikat: „Dane faktury się zmieniły. Sprawdź zaktualizowany podgląd i potwierdź ponownie.”

Inne zmiany, np. zapisanie godzin pracy albo połączenie przelewu z fakturą, ChatGPT wykonuje od razu, bez okna potwierdzenia. Żeby ChatGPT tylko czytał dane, włącz przy jego połączeniu przełącznik „Tylko odczyt” w ustawieniach Firmowida. Więcej w poradniku [Czy podłączenie ChatGPT do faktur i banku jest bezpieczne?](/poradnik/chatgpt-faktury-bank-bezpieczenstwo).

## Co ChatGPT może zrobić w Firmowidzie poza fakturą?

W Alergeek Ventures używamy ChatGPT głównie do analiz. Pytamy o finanse, faktury i prognozy i dostajemy zestawienia, których wcześniej nie mieliśmy.

Plugin Firmowida ma 77 narzędzi, a faktury to jedna z grup. Przykładowe polecenia:

| Obszar          | Przykładowe polecenie                                                |
| --------------- | -------------------------------------------------------------------- |
| Korekta faktury | „daj 10% rabatu na fakturę 12/11/2026”                               |
| Pro forma       | „wystaw pro formę dla Pracowni Lipa na 2 000 zł netto”               |
| Przelewy        | „które faktury sprzedaży nie mają przelewu?”                         |
| Dopasowanie     | „znajdź przelew do tej faktury i połącz je”                          |
| Koszty          | „pokaż faktury kosztowe z listopada bez kategorii”                   |
| Czas pracy      | „zapisz mi 3 godziny na projekt Strona dla Lipy”                     |
| Urlopy          | „złóż wniosek o urlop od 22 do 24 grudnia” (od planu Przedsiębiorca) |
| Projekty        | „ile zostało nam z projektu Lipa w tym kwartale?”                    |
| Podatki         | „ile VAT i ZUS zapłacę za grudzień?”                                 |

Ostatnie dwa wiersze to dane z Analizy i prognozy podatków. Pokazują, ile zostaje w firmie z każdego projektu i klienta, bo czas pracy, faktury i wpłaty z banku są w jednym miejscu. Żaden z pozostałych programów z tabeli nie wymienia czasu pracy ani zysku z projektu wśród danych dostępnych dla AI.

## Jakie narzędzia ma plugin Firmowida w ChatGPT?

Pełna lista według obszarów, stan na 29 grudnia 2026 r.:

| Obszar                          | Narzędzia | Co możesz zlecić ChatGPT                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| ------------------------------- | --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Faktury sprzedaży i kontrahenci | 12        | wyszukać faktury, pokazać prognozy faktur do wystawienia, otworzyć fakturę z korektami i statusem KSeF, policzyć odsetki za spóźnioną zapłatę, podać następny wolny numer, zapisać i zmienić szkic, wystawić fakturę albo korektę po kliknięciu w oknie, dopisać notatkę wewnętrzną, wyszukać kontrahenta i przypiąć do niego fakturę                                                                                                                                                                                                             |
| Pro formy                       | 4         | wyszukać i otworzyć pro formę, wystawić ją po kliknięciu w oknie, zapisać z niej szkic faktury                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| Faktury kosztowe                | 11        | wyszukać faktury kosztowe z KSeF i wgrane ręcznie, otworzyć jedną z pozycjami, VAT i kontem do zapłaty, dodać fakturę z pliku, sprawdzić, których plików nie udało się odczytać, i odczytać je ponownie, pominąć koszty zapłacone poza bankiem i je przywrócić, dopisać notatkę                                                                                                                                                                                                                                                                   |
| Przelewy i płatności            | 21        | poprosić podłączone banki o najnowsze przelewy i sprawdzić stan pobierania (tylko administrator), pokazać, co zapłacić dostawcom, przygotować tytuły przelewów za faktury, pokazać pary faktura i przelew do potwierdzenia oraz wydatki bez faktury, wyszukać przelewy, wskazać faktury, które może opłacać przelew, połączyć przelew z fakturą sprzedaży albo kosztową i cofnąć błędne połączenie, przywrócić pominięty przelew, rozliczyć spodziewane wpływy, np. zbiorczą wypłatę ze Stripe, poprawić kwotę albo termin spodziewanej płatności |
| Wynagrodzenia                   | 4         | pokazać wynagrodzenia zespołu za miesiąc, wskazać, czyje wynagrodzenie opłaca przelew, i to rozliczyć (tylko administrator)                                                                                                                                                                                                                                                                                                                                                                                                                       |
| Czas pracy                      | 8         | włączyć i zatrzymać licznik, dopisać przepracowane godziny wstecz, poprawić wpis, pokazać własne godziny, zaznaczyć miejsce pracy i sprawdzić, kto dziś gdzie pracuje                                                                                                                                                                                                                                                                                                                                                                             |
| Urlopy                          | 2         | złożyć wniosek o nieobecność i pokazać własne wnioski (od planu Przedsiębiorca)                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| Projekty i Analiza              | 5         | pokazać projekty, wpisy Analizy i kategorie, przypisać koszt albo przychód do projektu lub kategorii                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| Podatki i ZUS                   | 4         | pokazać ustawienia podatkowe, zaproponować je na podstawie przelewów na mikrorachunek podatkowy, prognozować VAT, PIT, CIT i ZUS, sprawdzić, które podatki i ZUS zostały do zapłaty w miesiącu                                                                                                                                                                                                                                                                                                                                                    |
| KSeF                            | 2         | sprawdzić, czy firma jest połączona z KSeF i czy ogłoszono awarię KSeF                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| Skrzynka                        | 1         | podać, co czeka w Skrzynce, co przyszło z banku i KSeF od wybranego dnia i kiedy ostatnio pobrano dane                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| Profil                          | 2         | zmienić własne dane i numer konta do wypłaty, pokazać udostępnioną datę urodzin                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| Zgłoszenia                      | 1         | wysłać zespołowi Firmowida opis problemu z narzędziami                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |

Przez plugin nie założysz nowego kontrahenta ani projektu, nie zaakceptujesz wniosku urlopowego, nie rozliczysz delegacji i nie podłączysz banku. To robi się w aplikacji. Szczegóły każdego narzędzia są na stronie [narzędzia MCP](/pomoc/narzedzia-mcp).

## Kto w firmie co zobaczy przez AI?

Tyle, ile pozwala jego rola. Pracownik widzi swój czas, swoje urlopy i listę projektów. Faktur firmy nie zobaczy. Fakturę wystawi rola wystawianie faktur, księgowość albo admin, a osoba z biura księgowego łączy własny ChatGPT w granicach swojej roli. Jeśli masz kilka firm, każdą łączysz z ChatGPT osobno.

ChatGPT nie dostaje haseł do KSeF ani do banku. Połączenie z KSeF ustawia administrator firmy w Firmowidzie.

## Czego ChatGPT nie zrobi z fakturą?

Nie wystawi faktury dla osoby prywatnej. Przez plugin Firmowid przyjmuje tylko nabywców z NIP albo zagranicznym numerem podatkowym. Fakturę dla osoby prywatnej trzeba wystawić w aplikacji Firmowida. Sklep internetowy zrobi to bez udziału człowieka, bo [API Firmowida](/funkcje/api) przyjmuje też nabywcę bez NIP-u.

Nie połączy też firmy z KSeF. Jeśli firma nie ma tego połączenia, ChatGPT pokaże podgląd i zapisze szkic, ale nic nie wyśle do KSeF.

## Czy plugin Firmowida w ChatGPT jest darmowy?

Tak. Połączenie z ChatGPT, Claude i innymi programami przez MCP jest w każdym planie Firmowida, także w Darmowym za 0 zł. MCP jest w planie Darmowym po to, żeby każdy przedsiębiorca, także bez płatnego planu, mógł wystawiać faktury przez ChatGPT. Wyższe plany dają w ChatGPT więcej: wnioski urlopowe działają od planu Przedsiębiorca, a każdy kolejny plan ma więcej osób, banków i projektów. W Darmowym są 2 osoby, 1 bank i 3 aktywne projekty.

Asystent AI wbudowany w samą aplikację też jest w każdym planie, w Darmowym na 5 pytań miesięcznie, a od planu Przedsiębiorca (29 zł netto miesięcznie) bez limitu. To, w których planach ChatGPT działają pluginy, ustala OpenAI.

## Firmowid w ChatGPT i Claude

Od inFaktu Firmowid różni się ceną i zakresem. Plugin działa w planie Darmowym, a przez ChatGPT można też analizować rentowność firmy i poszczególnych projektów.

Firmowid to nasz program dla małych firm usługowych. Pokazuje, ile zostaje z każdego projektu, a faktury z KSeF są w nim jednym z modułów.

Ekrany instalacji i gotowe polecenia pokazuje strona [plugin Firmowida w ChatGPT](/funkcje/chatgpt). O Claude i asystencie AI w aplikacji piszemy na stronie [Firmowid w Claude i ChatGPT](/funkcje/claude-chatgpt-mcp). Podłączenie krok po kroku: [jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).

![Co program udostępnia ChatGPT, stan na 3 grudnia 2026 r. Firmowid: faktura do KSeF zatwierdzana przyciskiem pod podglądem, przelewy z banku, czas pracy i zysk z projektu. inFakt i Fakturnia: faktura zatwierdzana odpowiedzią w rozmowie. Mobilna Faktura: szkic faktury i propozycje rozliczenia wpływów. Fakturownia: tylko odczyt.](/images/guides/faktura-w-chatgpt-ksef-porownanie.webp)

## Źródła

- [OpenAI: Aplikacje w ChatGPT](https://help.openai.com/pl-pl/articles/12584461), dostęp 1.12.2026.
- [inFakt: serwer MCP](https://www.infakt.pl/blog/?p=80793) i [regulamin serwera MCP](https://www.infakt.pl/regulamin/serwer-mcp/), dostęp 1.12.2026.
- [Fakturownia: MCP](https://fakturownia.pl/mcp) i [asystent AI](https://fakturownia.pl/asystent-ai-mcp), dostęp 1.12.2026.
- [Fakturnia: asystent AI do faktur](https://fakturnia.pl/asystent-ai-do-faktur), dostęp 1.12.2026.
- [Mobilna Faktura: MCP](https://mobilna-faktura.pl/mcp), dostęp 14.12.2026.
- [inFakt: serwer MCP i plugin](https://www.infakt.ai/mcp), [Fakturownia MCP](https://fakturownia.pl/mcp), dostęp 14.12.2026.
- [wFirma: AI w systemie](https://pomoc.wfirma.pl/-ai-w-systemie-wfirma-pl-poznaj-moc-sztucznej-inteligencji), [Fakto.app: MCP dla wFirmy i Fakturowni](https://fakto.app/mcp), dostęp 14.12.2026.
- [iFirma MCP od UsefulAPI](https://mcpservers.org/servers/usefulapi-io-ifirma), [ifirma-mcp-server na GitHubie](https://github.com/adriandmitroca/ifirma-mcp-server), dostęp 14.12.2026.
- [KSeFGPT](https://ksefgpt.pl/), dostęp 1.12.2026.
- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp) i [cennik](/cennik), dostęp 29.12.2026.

_To informacja ogólna, nie porada podatkowa._
