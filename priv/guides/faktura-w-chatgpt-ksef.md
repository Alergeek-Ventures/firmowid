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

Stan na 1 grudnia 2026 r.:

| Program         | Faktura z czatu        | Do KSeF            | Okno w czacie | Koszt           |
| --------------- | ---------------------- | ------------------ | ------------- | --------------- |
| Firmowid        | tak                    | po kliknięciu      | tak           | 0 zł            |
| inFakt          | tak                    | tak                | nie           | plan płatny     |
| Fakturnia       | tak                    | osobnym poleceniem | brak danych   | brak danych     |
| Mobilna Faktura | szkic                  | w panelu WWW       | nie           | także plan Free |
| Fakturownia     | nie, odczyt            | nie                | nie           | w cenie planu   |
| KSeFGPT         | tak, we własnym czacie | tak                | nie dotyczy   | od 99 zł/mies.  |
| wFirma, iFirma  | nakładki innych firm   | różnie             | nie           | różnie          |

Firmowid i inFakt mają aplikacje w katalogu ChatGPT. Fakturnia ma własny konektor, Mobilna Faktura i Fakturownia serwer MCP.

Co daje okno? Fakturę widać tak jak w programie, razem z numerem. Gdzie okna nie ma, piszesz po prostu „tak, wystaw”.

## Czym różni się wtyczka od konektora MCP?

Konektor dodajesz ręcznie: wklejasz adres serwera, a ChatGPT musi być w trybie dewelopera. Wtyczkę znajdziesz w katalogu i klikasz „Install plugin”. Każdą wtyczkę najpierw przegląda OpenAI. Nasza jest tam od 27 listopada 2026 r. Jedno i drugie korzysta z MCP (Model Context Protocol).

## Jak wystawić fakturę do KSeF w ChatGPT?

Na przykładzie wtyczki Firmowida:

1. Zainstaluj wtyczkę z katalogu. Albo wejdź w Firmowidzie w Ustawienia, Integracje, „Dodaj do ChatGPT”.
2. Zaloguj się do Firmowida i wybierz firmę.
3. Napisz, co ma być na fakturze. Np. „Faktura dla Pracowni Lipa sp. z o.o., 12 godzin wdrożenia po 200 zł netto, termin 14 dni”.
4. ChatGPT czasem dopyta, np. o NIP.
5. Sprawdzasz podgląd i numer w oknie „Potwierdź fakturę”.
6. Klikasz „Potwierdź i wyślij do KSeF” i czekasz chwilę na numer KSeF.

Dopóki nie klikniesz, faktury nie ma. Napisanie „zgadzam się” nic tu nie da.

## Czy AI może wysłać fakturę bez mojej zgody?

Nie wyśle. Korekta też czeka na kliknięcie. Podwójne kliknięcie niczego nie zdubluje. Zmieniły się dane po podglądzie? Wtedy pojawi się: „Dane faktury się zmieniły. Sprawdź zaktualizowany podgląd i potwierdź ponownie.”

Godziny pracy czy połączenie przelewu z fakturą zapisują się od razu. Tu okna nie ma.

## Co ChatGPT może zrobić w Firmowidzie poza fakturą?

My w AV używamy ChatGPT do analizy. Zadajemy różne pytania dotyczące naszych finansów, naszych faktur, prognoz i dzięki temu możemy się dowiedzieć wielu rzeczy, których nie wiedzieliśmy. Możemy tworzyć dużo bardziej zaawansowane analizy.

Narzędzi jest 48. Faktury to tylko część:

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

Tyle, ile pozwala jego rola. Pracownik widzi swój czas, swoje urlopy i listę projektów. Faktur firmy nie zobaczy. Fakturę wystawi rola księgowość albo admin. Masz kilka firm? Każdą łączysz osobno.

Haseł do KSeF i banku AI nie widzi. KSeF podłącza administrator, w Firmowidzie.

## Czego ChatGPT nie zrobi z fakturą?

Faktury dla osoby prywatnej. Przez MCP przyjmujemy tylko nabywców z NIP albo zagranicznym numerem podatkowym. Fakturę dla osoby prywatnej robisz w aplikacji.

Nie podłączy też KSeF. Bez połączenia ChatGPT pokaże podgląd i zapisze szkic. Do KSeF nic nie pójdzie.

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
