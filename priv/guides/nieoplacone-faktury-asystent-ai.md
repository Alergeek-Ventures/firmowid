---
title: "Nieopłacone faktury po terminie: jak sprawdzić je z AI"
description: "Asystent AI wskaże klientów z fakturami po terminie, gdy widzi faktury i wpłaty z banku. Jak pytać ChatGPT i Claude, jak działa przypomnienie e-mail."
published: 2026-12-23
updated: 2027-01-01
category: ai-api-i-open-source
read_next:
  - termin-platnosci-ksef
  - dopasowanie-przelewow-do-faktur
  - rentownosc-firmy-chatgpt-claude
---

> **Najważniejsze wnioski**
>
> - Asystent AI podłączony do Firmowida zwraca listę faktur po terminie z nabywcą, numerem, terminem i kwotą do zapłaty po korektach.
> - O tym, czy faktura jest opłacona, decyduje przelew z banku przypięty do faktury. Numer KSeF potwierdza wystawienie, a nie zapłatę.
> - Przypomnienie o płatności wychodzi do nabywcy e-mailem automatycznie, co 7 dni, dopóki do faktury nie trafi przelew.
> - Lista zaległości działa w każdym planie, także Darmowym. Przypomnienia e-mail są od planu Mini.

Asystent AI może sprawdzić, którzy klienci nie zapłacili faktur po terminie, jeśli ma dostęp do faktur z terminami płatności i do wpłat z konta bankowego. Sam ChatGPT albo Claude nie zna rozliczeń firmy. Poznaje je dopiero po połączeniu z programem, który ma i faktury, i przelewy. Bez danych z banku model widzi tylko termin, więc każdą fakturę po terminie uzna za zaległą, także tę zapłaconą tydzień temu.

## Skąd asystent AI wie, że faktura jest nieopłacona?

Z zestawienia dwóch źródeł. Pierwsze to faktura: numer, nabywca, kwota i termin płatności. Drugie to historia rachunku, którą Firmowid [pobiera z banku przez Open Banking](/funkcje/bank), wyłącznie do odczytu. Faktura liczy się jako opłacona od chwili, gdy przypięte przelewy pokrywają całą kwotę do zapłaty. Część przelewów program łączy z fakturami sam, pozostałe czekają na zatwierdzenie. Opisuje to poradnik o [dopasowaniu przelewów do faktur](/poradnik/dopasowanie-przelewow-do-faktur).

Częste nieporozumienie dotyczy KSeF. Numer KSeF oznacza, że faktura została przyjęta przez system Ministerstwa Finansów. O pieniądzach nie mówi nic, bo KSeF nie zbiera informacji o przelewach. Dlatego programy, które mają tylko faktury z KSeF, pokażą termin, ale nie odpowiedzą, kto zapłacił. Od kiedy biegnie termin faktury z KSeF, wyjaśnia tekst o [terminie płatności w KSeF](/poradnik/termin-platnosci-ksef).

Firmowid uznaje fakturę sprzedaży za zaległą, gdy spełnia wszystkie warunki z tabeli.

| Warunek                 | Co sprawdza program                                                   |
| ----------------------- | --------------------------------------------------------------------- |
| termin minął            | termin płatności, po korekcie ten z korekty, jest przed dniem pytania |
| zostało coś do zapłaty  | przypięte przelewy nie pokrywają kwoty do zapłaty po korektach        |
| płatność przelewem      | faktury gotówkowe i opłacone przy wystawieniu nie trafiają na listę   |
| brak wpłaty do korekty  | do żadnej z korekt tej faktury nie jest przypięty przelew             |
| brak oczekiwanej wpłaty | faktura nie czeka na zbiorczą wypłatę, na przykład ze Stripe          |
| nie jest pominięta      | faktury oznaczonej „Pomiń” program nie pilnuje                        |

Dzięki tym warunkom na listę nie trafiają faktury rozliczone poza bankiem ani te, które czekają na wypłatę od operatora płatności. Nie trafia na nią też starsza faktura pobrana z KSeF ponad dwa miesiące po wystawieniu, dopóki Firmowid nie sprawdzi jej płatności w historii rachunku.

## Jak zapytać ChatGPT albo Claude o zaległe faktury?

Zwykłym zdaniem. Po podłączeniu [pluginu Firmowida w ChatGPT](/funkcje/chatgpt) albo serwera MCP w Claude, czyli łącza, przez które asystent AI pobiera dane z programu, model sam sięga po listę faktur zaległych na dany dzień (narzędzie `list_sales_invoices` z filtrem `overdue_on`). To narzędzie tylko czyta dane, więc odpowiedź przychodzi bez pytania o zgodę na zmianę. Przykładowe polecenia:

- „Pokaż faktury sprzedaży po terminie na dziś. Podaj nabywcę, numer, termin, kwotę do zapłaty i liczbę dni po terminie.”
- „Którzy klienci zalegają z więcej niż jedną fakturą? Zsumuj zaległość na klienta.”
- „Podziel zaległości na trzy grupy: do 30 dni, od 31 do 60 dni i powyżej 60 dni po terminie.”
- „Co było zaległe 30 listopada, a co jest zaległe dziś?”
- „Które faktury kosztowe są po terminie i nadal czekają na zapłatę?”

Ostatnie polecenie dotyczy drugiej strony: faktur, których firma sama jeszcze nie zapłaciła. Ten sam filtr działa na fakturach kosztowych, więc asystent AI pokaże i należności, i zobowiązania firmy.

Każda faktura z listy przychodzi do modelu z tymi polami:

| Pole               | Do czego służy w odpowiedzi                                         |
| ------------------ | ------------------------------------------------------------------- |
| nabywca            | nazwa i NIP, więc ten sam klient pod dwiema nazwami liczy się razem |
| numer faktury      | wskazanie dokumentu, o który trzeba się upomnieć                    |
| termin płatności   | podstawa do policzenia dni po terminie                              |
| kwota do zapłaty   | kwota po korektach, obciążeniach i odliczeniach, w walucie faktury  |
| ile zostało        | reszta po odjęciu przypiętych wpłat                                 |
| numer KSeF         | potwierdzenie, że nabywca ma fakturę w systemie                     |
| notatka wewnętrzna | ustalenia z klientem, na przykład „obiecał zapłatę do piątku”       |

Liczbę dni po terminie i sumy na klienta liczy już model. Przy fakturach w kilku walutach trzeba poprosić o osobne sumy dla każdej waluty, bo kwot w złotych i w euro nie można dodawać.

Odpowiedź na pierwsze polecenie, zadane 28 grudnia 2026 r., wygląda mniej więcej tak (dane przykładowe):

| Nabywca           | Faktura    | Termin     | Do zapłaty   | Po terminie |
| ----------------- | ---------- | ---------- | ------------ | ----------- |
| Pracownia Modrzew | 14/11/2026 | 27.11.2026 | 2 460,00 zł  | 31 dni      |
| Studio Trzy Okna  | 03/12/2026 | 14.12.2026 | 6 150,00 zł  | 14 dni      |
| Warsztat Północ   | 09/12/2026 | 21.12.2026 | 9 840,00 zł  | 7 dni       |
| Razem             |            |            | 18 450,00 zł |             |

![Odpowiedź asystenta AI z listą trzech faktur po terminie: nabywca, numer faktury, termin płatności, kwota do zapłaty i liczba dni po terminie, na danych przykładowych.](/images/guides/nieoplacone-faktury-asystent-ai-lista.webp)

Listę zaległości zobaczy osoba, której rola w Firmowidzie obejmuje płatności firmy. Pracownik z dostępem tylko do własnego czasu pracy dostanie odmowę, bo Firmowid sprawdza uprawnienia przy każdym pytaniu.

## Co, gdy przelew przyszedł, a faktura dalej jest na liście zaległych?

To znaczy, że wpłata jest w banku, ale nie została połączona z fakturą. Zdarza się to przy przelewie z prywatnego konta wspólnika, przy tytule „zapłata” bez numeru albo przy kwocie innej niż na fakturze. Wystarczy wtedy polecenie „znajdź przelew, który może być zapłatą za fakturę 14/11/2026”.

Asystent AI używa narzędzia `suggest_sales_invoice_transactions`. Narzędzie szuka przelewów o zbliżonej dacie i kwocie, a także takich, których tytuł podaje numer faktury, nawet gdy kwota jest inna albo przelew przyszedł kilka miesięcy po terminie. Ustawia je od najbardziej do najmniej prawdopodobnego. Korzysta z tego samego mechanizmu, który w programie dopasowuje przelewy automatycznie. Mechanizm działa na serwerze Firmowida, nie u dostawcy AI. Ranking jest podpowiedzią i wysoko może stać przelew na inną kwotę: przed połączeniem trzeba porównać płatnika, kwotę, datę i tytuł.

Połączenie wykonuje osobne narzędzie, `connect_sales_invoice_transactions`, dostępne dla ról księgowość i admin. Model ma go użyć dopiero po zgodzie na konkretny przelew i konkretną fakturę, czyli po zdaniu w rodzaju „tak, połącz ten przelew z fakturą”. Narzędzie dopuszcza trzy układy:

1. Jeden przelew za jedną fakturę.
2. Kilka przelewów za jedną fakturę, czyli raty.
3. Jeden przelew za kilka faktur, co szerzej opisuje tekst [jeden przelew za kilka faktur](/poradnik/jeden-przelew-za-kilka-faktur).

Po wpłacie częściowej faktura sprzedaży dostaje status „Częściowo” i nadal jest na liście zaległych, z kwotą, która została. Jedno się zmienia: automatyczne przypomnienia e-mail ustają, gdy do faktury trafi pierwszy przelew. O resztę upomina się asystent w aplikacji. Na polecenie „przypomnij klientowi o reszcie za fakturę 14/11/2026” przygotuje wiadomość z kwotą, która została, i wyśle ją dopiero po zatwierdzeniu.

Korekta nie zaburza wyliczenia. Gdy faktura na 12 300 zł dostała korektę zmniejszającą o 2 460 zł, do zapłaty zostaje 9 840 zł i tę kwotę zobaczy model. Przelew przypięty do oryginału albo do korekty rozlicza cały łańcuch dokumentów.

## Jak działa automatyczne przypomnienie o płatności?

Firmowid wysyła przypomnienia automatycznie, bez udziału asystenta AI. Raz dziennie, rano, przegląda faktury sprzedaży każdej firmy z planem Mini lub wyższym i wysyła e-mail z tematem „Przypomnienie o płatności: numer faktury”. Wiadomość zawiera kwotę do zapłaty, termin, dane do przelewu, link do faktury i PDF w załączniku. Nabywca z Polski dostaje przypomnienie po polsku, a nabywca z zagranicy po angielsku.

Przypomnienie wychodzi, gdy faktura spełnia wszystkie warunki:

- została wystawiona: ma numer KSeF albo jest fakturą dla osoby prywatnej wystawioną poza KSeF,
- termin płatności minął, więc pierwsza wiadomość idzie dzień po terminie,
- nie ma przypiętego przelewu ani oczekiwanej wpłaty,
- nie została oznaczona jako rozliczona poza bankiem,
- przy wystawianiu zaznaczono pole „Wyślij fakturę e-mailem do kontrahenta po otrzymaniu numeru KSeF”, a przy fakturze poza KSeF „Wyślij fakturę e-mailem do kontrahenta po wystawieniu”.

To ostatnie pole jest wyłącznikiem. Do faktury wystawionej bez tej zgody program nie wyśle też przypomnienia. O tym, których klientów upomina, decyduje się więc przy każdej fakturze osobno. Wiadomość trafia na adres zapisany przy kontrahencie, a gdy go tam nie ma, na adres nabywcy z faktury. Jeśli na fakturze jest podmiot trzeci z włączoną wysyłką, na przykład odbiorca albo płatnik, dostaje własną kopię.

Kolejne przypomnienie idzie po 7 dniach od poprzedniego. Faktura z terminem 14 grudnia upomni się więc 15, 22 i 29 grudnia, a potem dalej co tydzień. Wysyłka kończy się, gdy do faktury trafi przelew, gdy faktura zostanie oznaczona przyciskiem „Pomiń” albo gdy ostatnia wiadomość do danego odbiorcy nie została doręczona, na przykład przez błędny adres.

Całą wysyłkę przypomnień administrator może wyłączyć w ustawieniach firmy, w karcie „Faktury”.

Przy korektach program patrzy na cały łańcuch. Przypomnienie dotyczy zawsze najnowszego dokumentu, czyli stanu po ostatniej korekcie. Wpłata przypięta do któregokolwiek dokumentu w łańcuchu zatrzymuje wysyłkę.

![Schemat czterech kroków: faktura z terminem płatności, przelew z banku, status faktury i przypomnienie e-mail wysyłane co 7 dni, gdy przelewu brak.](/images/guides/nieoplacone-faktury-asystent-ai-schemat.webp)

## Lista w programie, pytanie do AI czy przypomnienie: co kiedy?

Każdy z tych sposobów służy do czego innego.

| Sposób                        | Co daje                                                                       | Kiedy się sprawdza                                    |
| ----------------------------- | ----------------------------------------------------------------------------- | ----------------------------------------------------- |
| Skrzynka w aplikacji          | faktura po terminie z kwotą i przyciskiem „Skopiuj przypomnienie dla klienta” | codzienny przegląd bez zadawania pytań                |
| Karta kontrahenta             | filtry „Nieopłacone” i „Opłacone” dla jednego klienta                         | rozmowa z klientem o jego rozliczeniach               |
| Pytanie w ChatGPT albo Claude | dowolne zestawienie: sumy na klienta, grupy według dni, porównanie dat        | raport dla wspólnika, przygotowanie do windykacji     |
| Przypomnienie e-mail          | wiadomość do nabywcy co 7 dni, bez udziału człowieka                          | stałe pilnowanie terminów przy wielu małych fakturach |

Asystent AI przydaje się przy pytaniach, na które aplikacja nie ma gotowego ekranu. Polecenie „napisz uprzejmą wiadomość do Studia Trzy Okna w sprawie faktury 03/12/2026, z kwotą i terminem” daje gotowy szkic do wklejenia w pocztę. Polecenie „którzy klienci płacili po terminie także w październiku i listopadzie?” pokazuje, czy opóźnienie było jednorazowe, czy się powtarza.

W firmie usługowej wystawiona faktura nie oznacza jeszcze wpływu: rentowność projektu widać dopiero po wpłacie. Połączenie z ChatGPT i Claude jest w każdym planie, także Darmowym, a przypomnienia od planu Mini. Kroki instalacji opisuje [instrukcja podłączenia](/pomoc/podlaczenie-claude-chatgpt).

## Najczęstsze pytania

### Czy asystent AI może sam wysłać wezwanie do zapłaty?

Sam nie. ChatGPT i Claude mogą przygotować treść wiadomości albo wezwania z numerem faktury, kwotą i terminem, a wysyłka zostaje po stronie człowieka. Asystent w aplikacji wyśle przypomnienie o zaległej fakturze, ale dopiero gdy ktoś je zatwierdzi. Bez udziału człowieka wychodzi tylko automatyczne przypomnienie e-mail, na zasadach opisanych wyżej.

### Czy przypomnienie idzie przy fakturze dla osoby prywatnej?

Tak, na tych samych warunkach: faktura ma numer KSeF albo została wystawiona poza KSeF, termin minął, brakuje przelewu i przy wystawianiu włączono wysyłkę e-mail. Przez ChatGPT i Claude taką fakturę widać na liście zaległości z nazwiskiem nabywcy, ale bez numeru PESEL wpisanego w jego danych.

### Co z fakturą zapłaconą gotówką?

Faktura z formą płatności „gotówka” nie trafia na listę zaległych. Gdy klient zapłacił fakturę przelewową gotówką albo na inne konto, oznacza się ją w aplikacji przyciskiem „Pomiń”. Program uznaje ją wtedy za rozliczoną poza bankiem i przestaje o nią pytać.

### Czy ChatGPT widzi konto bankowe firmy?

Widzi przelewy, które Firmowid pobrał z banku: datę, kwotę, kontrahenta i tytuł. Nie dostaje loginu ani hasła do bankowości i nie może zlecić przelewu, bo połączenie z bankiem służy wyłącznie do odczytu historii.

### Czy asystent AI policzy odsetki za opóźnienie?

Tak. Narzędzie `calculate_late_payment_interest` liczy odsetki ustawowe za opóźnienie w transakcjach handlowych i rekompensatę za koszty odzyskiwania należności od firmy, która nie zapłaciła faktury w terminie. Działa dla faktury, która nie jest jeszcze zapłacona w całości. Gdy klient zapłacił tylko część, odsetki od reszty są liczone do dziś, a od każdej części wpłaconej po terminie do dnia jej wpłaty. Wynik jest wyliczeniem pomocniczym, a podstawę żądania warto potwierdzić z biurem rachunkowym.

### Jak sprawdzić, czy lista od AI jest pełna?

Poprosić o liczbę faktur na liście i porównać ją ze Skrzynką w aplikacji. Jedno wywołanie narzędzia zwraca najwyżej 100 faktur, więc przy dłuższej liście model pobiera kolejne strony i dobrze jest zapytać, czy to zrobił.

## Źródła

- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp), opis `list_sales_invoices`, `suggest_sales_invoice_transactions`, `connect_sales_invoice_transactions` i `calculate_late_payment_interest`, dostęp 29.12.2026.
- [Firmowid: dopasowanie przelewów](/pomoc/dopasowanie-przelewow), dostęp 11.12.2026.
- [Kod źródłowy Firmowida](https://github.com/Alergeek-Ventures/firmowid), moduły faktur sprzedaży: filtr zaległości i przypomnienia e-mail, stan z 29.12.2026.
- [OpenAI: Aplikacje w ChatGPT](https://help.openai.com/pl-pl/articles/12584461), dostęp 11.12.2026.

_To informacja ogólna, nie porada podatkowa._
