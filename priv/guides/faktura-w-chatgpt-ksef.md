---
title: "Faktura w ChatGPT: które programy wystawiają ją do KSeF przez AI"
description: "Faktura z ChatGPT do KSeF: porównanie inFaktu, Fakturowni, Fakturni, Mobilnej Faktury, KSeFGPT i darmowej wtyczki Firmowida w katalogu ChatGPT. Stan na 1.12.2026."
published: 2026-12-02
updated: 2026-12-02
category: ai-api-i-open-source
---

Wtyczkę Firmowida do ChatGPT zrobiliśmy po to, żeby było dużo wygodniej, bo można sobie po prostu przeklikać „Potwierdź fakturę”. Wszystko jest zaprojektowane tak, że nie trzeba z ChatGPT dużo pisać, tylko wszystko jest już ustrukturyzowane. Jeżeli da mu się polecenie zrobienia faktury, to cały proces jest już trochę zaprogramowany wewnątrz ChatGPT i nie wymaga ciągłego pisania i tracenia czasu.

Sam ChatGPT faktury do KSeF nie wyśle, bo nie ma dostępu do Krajowego Systemu e-Faktur.

## Jakie programy do fakturowania działają w ChatGPT?

Stan na 1 grudnia 2026 r., według stron producentów:

| Program         | Jak działa z AI                                             | Faktura z czatu                  | Wysyłka do KSeF     | Okno aplikacji w czacie | Koszt dostępu dla AI                              |
| --------------- | ----------------------------------------------------------- | -------------------------------- | ------------------- | ----------------------- | ------------------------------------------------- |
| Firmowid        | wtyczka w katalogu ChatGPT, serwer MCP dla Claude i Cursora | tak                              | tak, po kliknięciu  | tak                     | 0 zł, plan Darmowy                                |
| inFakt          | aplikacja w katalogu ChatGPT, serwer MCP z kluczem          | tak                              | tak                 | nie                     | MCP bez opłaty, ale inFakt nie ma planu darmowego |
| Fakturnia       | własny konektor w ChatGPT, Claude i Gemini                  | tak                              | na osobne polecenie | brak danych             | brak danych                                       |
| Mobilna Faktura | serwer MCP, 34 narzędzia                                    | tylko szkic                      | nie, w panelu WWW   | nie                     | każdy plan, także Free                            |
| Fakturownia     | serwer MCP                                                  | nie, tylko odczyt                | nie                 | nie                     | w cenie planu                                     |
| KSeFGPT         | własny czat w aplikacji                                     | tak                              | tak                 | nie dotyczy             | od 99 zł miesięcznie                              |
| wFirma, iFirma  | brak oficjalnego MCP                                        | tylko przez nakładki innych firm | różnie              | nie                     | różnie                                            |

Okno aplikacji w czacie to nie to samo co odpowiedź tekstowa. W oknie widzisz fakturę tak, jak wygląda w programie, z numerem i przyciskiem. W rozmowie potwierdzasz ją zdaniem „tak, wystaw”.

## Czym różni się wtyczka od konektora MCP?

MCP (Model Context Protocol) to standard, przez który ChatGPT, Claude i inne programy z AI łączą się z cudzymi danymi. Konektor dodajesz sam, wklejając adres serwera. W ChatGPT taka opcja jest w trybie dewelopera i w części planów płatnych.

Wtyczka z katalogu ChatGPT działa na tym samym MCP, ale przeszła przegląd OpenAI. Instalujesz ją przyciskiem „Install plugin”, bez wpisywania adresu. Firmowid jest w katalogu od 27 listopada 2026 r. jako wtyczka wydawcy Alergeek Ventures.

## Jak wystawić fakturę do KSeF w ChatGPT?

Na przykładzie wtyczki Firmowida:

1. Instalujesz wtyczkę w katalogu ChatGPT albo przechodzisz do niej z Firmowida: Ustawienia, Integracje, „Dodaj do ChatGPT”.
2. Logujesz się kontem Firmowida i wybierasz firmę na ekranie zgody.
3. Piszesz w rozmowie, komu i za co wystawiasz fakturę. Na przykład: „Faktura dla Pracowni Lipa sp. z o.o., 12 godzin wdrożenia po 200 zł netto, termin 14 dni”.
4. ChatGPT dopytuje o brakujące dane: NIP, stawkę VAT, datę sprzedaży.
5. Otwiera się okno „Potwierdź fakturę” z podglądem. Wybierasz numer albo serię.
6. Klikasz „Potwierdź i wyślij do KSeF”. Okno pokazuje stan wysyłki, a numer KSeF wraca do rozmowy.

Bez kliknięcia faktura nie powstanie. Zdanie „zgadzam się” napisane w czacie jej nie wystawi.

## Czy AI może wysłać fakturę bez mojej zgody?

W Firmowidzie nie. Faktura i korekta czekają na przycisk w oknie. Dwa szybkie kliknięcia dadzą jedną fakturę. Gdy dane zmienią się po podglądzie, okno pokaże: „Dane faktury się zmieniły. Sprawdź zaktualizowany podgląd i potwierdź ponownie.”

Inne zapisy, na przykład godziny pracy albo powiązanie przelewu z fakturą, wykonują się od razu po poleceniu.

## Co ChatGPT może zrobić w Firmowidzie poza fakturą?

My w AV używamy ChatGPT do analizy. Zadajemy różne pytania dotyczące naszych finansów, naszych faktur, prognoz i dzięki temu możemy się dowiedzieć wielu rzeczy, których nie wiedzieliśmy. Możemy tworzyć dużo bardziej zaawansowane analizy.

Wtyczka Firmowida ma 48 narzędzi, a faktury to tylko jedna grupa:

| Obszar          | Przykładowe polecenie                              |
| --------------- | -------------------------------------------------- |
| Korekta faktury | „daj 10% rabatu na fakturę 12/11/2026”             |
| Przelewy        | „które faktury sprzedaży nie mają przelewu?”       |
| Dopasowanie     | „znajdź przelew do tej faktury i połącz je”        |
| Koszty          | „pokaż faktury kosztowe z listopada bez kategorii” |
| Czas pracy      | „zapisz mi 3 godziny na projekt Strona dla Lipy”   |
| Urlopy          | „złóż wniosek o urlop od 22 do 24 grudnia”         |
| Projekty        | „ile zostało nam z projektu Lipa w tym kwartale?”  |
| Podatki         | „ile VAT i ZUS zapłacę za grudzień?”               |

Ostatnie dwa wiersze to dane z Analizy i prognozy podatków. Pokazują, ile zostaje w firmie z każdego projektu i klienta, bo czas pracy, faktury i wpłaty z banku są w jednym miejscu. Pozostałe programy z tabeli czasu pracy ani rentowności projektów nie prowadzą, więc AI nie ma ich skąd wziąć.

## Kto w firmie co zobaczy przez AI?

Tyle, ile pozwala jego rola. Pracownik widzi swój czas, swoje urlopy i listę projektów. Faktur firmy nie zobaczy. Fakturę wystawi rola księgowość albo admin. Jedno połączenie obejmuje jedną firmę, a przy kilku firmach łączysz każdą osobno.

Haseł do KSeF ani do banku AI nie dostaje. Połączenie z KSeF ustawia administrator firmy w Firmowidzie, nie w czacie.

## Czego ChatGPT nie zrobi z fakturą?

Nie wystawi faktury dla osoby prywatnej. Przez MCP Firmowid przyjmuje tylko nabywców z NIP albo zagranicznym numerem podatkowym. Fakturę na osobę prywatną wystawiasz w aplikacji, tak jak przy innych programach.

Nie połączy też KSeF. Gdy firma nie ma połączenia, ChatGPT pokaże podgląd i zapisze szkic, ale do KSeF nic nie wyśle.

## Czy wtyczka Firmowida w ChatGPT jest darmowa?

Tak. Połączenie z ChatGPT, Claude i innymi programami przez MCP jest w każdym planie Firmowida, także w Darmowym za 0 zł. MCP jest w planie darmowym, bo uważamy, że czegoś takiego na rynku nie ma: każdy przedsiębiorca może sobie wystawiać faktury przez ChatGPT. Jak ma się wyższy plan, to jest też dużo więcej opcji, żeby wykorzystać ChatGPT.

Asystent AI wbudowany w samą aplikację jest od planu Przedsiębiorca, 29 zł netto miesięcznie. To, w których planach ChatGPT działają wtyczki, ustala OpenAI.

## Firmowid w ChatGPT i Claude

Czym różnimy się od inFaktu? Myślę, że tym, że nasze rozwiązanie jest bardziej dostępne i można w nim robić więcej rzeczy, w tym analizować rentowność spółki i projektów.

Firmowid to nasz program dla małych firm usługowych. Pokazuje, ile zostaje z każdego projektu, a faktury z KSeF są w nim jednym z modułów.

Więcej na stronie [Firmowid w Claude i ChatGPT](/funkcje/claude-chatgpt-mcp). Podłączenie krok po kroku: [jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).

![Faktura w ChatGPT: porównanie programów z KSeF. Firmowid ma darmową wtyczkę w katalogu ChatGPT, wystawia fakturę i korektę do KSeF po kliknięciu w oknie podglądu i daje AI także przelewy, czas pracy, urlopy i rentowność projektów. inFakt wystawia po potwierdzeniu w rozmowie, Mobilna Faktura tworzy szkic, Fakturownia tylko czyta.](/images/guides/faktura-w-chatgpt-ksef-porownanie.webp)

## Źródła

- [OpenAI: Aplikacje w ChatGPT](https://help.openai.com/pl-pl/articles/12584461), dostęp 1.12.2026.
- [inFakt: serwer MCP](https://www.infakt.pl/blog/?p=80793) i [regulamin serwera MCP](https://www.infakt.pl/regulamin/serwer-mcp/), dostęp 1.12.2026.
- [Fakturownia: MCP](https://fakturownia.pl/mcp) i [asystent AI](https://fakturownia.pl/asystent-ai-mcp), dostęp 1.12.2026.
- [Fakturnia: asystent AI do faktur](https://fakturnia.pl/asystent-ai-do-faktur), dostęp 1.12.2026.
- [Mobilna Faktura: MCP](https://mobilna-faktura.pl/mcp), dostęp 18.11.2026.
- [KSeFGPT](https://ksefgpt.pl/), dostęp 1.12.2026.
- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp) i [cennik](/cennik), dostęp 1.12.2026.

_To informacja ogólna, nie porada podatkowa._
