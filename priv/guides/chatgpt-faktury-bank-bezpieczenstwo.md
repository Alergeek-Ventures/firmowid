---
title: "Czy podłączenie ChatGPT do faktur i banku jest bezpieczne?"
description: "Co ChatGPT i Claude widzą po podłączeniu do faktur i banku, co mogą zmienić, dokąd trafiają dane, jak ograniczyć ryzyko i jak odłączyć AI od firmy."
published: 2026-12-29
updated: 2026-12-29
category: ai-api-i-open-source
---

> **Najważniejsze wnioski**
>
> - Podłączony asystent AI widzi tyle, ile osoba, która go podłączyła. Decyduje jej rola w firmie, a nie ustawienia ChatGPT.
> - Faktura i korekta trafiają do KSeF dopiero po kliknięciu przycisku w podglądzie. Zdanie wpisane w rozmowie ich nie wystawi.
> - Połączenie z bankiem służy tylko do odczytu historii. Żadne narzędzie nie zleca przelewu.
> - Dostęp można odebrać w każdej chwili w ustawieniach Firmowida, a zmiana hasła odcina wszystkie połączenia danej osoby naraz.

Czy dawanie ChatGPT dostępu do faktur i konta firmowego jest bezpieczne? To zależy od trzech rzeczy: planu ChatGPT albo Claude, sposobu połączenia i tego, co program pozwala AI zmienić. Najwięcej ryzyka niesie wklejanie plików do rozmowy na prywatnym koncie i podawanie haseł. Najmniej ryzyka niesie połączenie przez oficjalny plugin albo serwer MCP, czyli łącze, przez które asystent AI pobiera dane z programu. AI nie zna wtedy żadnego hasła i działa w granicach roli użytkownika, a najważniejsze operacje czekają na kliknięcie człowieka. Poniżej opis tego, jak wygląda to w Firmowidzie, punkt po punkcie.

## Dokąd trafiają dane po pytaniu o faktury w ChatGPT?

W połączeniu biorą udział cztery strony i każda trzyma coś innego.

| Kto                    | Co przechowuje                                                      | Gdzie                                 |
| ---------------------- | ------------------------------------------------------------------- | ------------------------------------- |
| Firmowid               | faktury, przelewy, kontrahentów, czas pracy                         | serwery OVH w Warszawie               |
| ChatGPT albo Claude    | treść rozmowy razem z danymi, które model pobrał, żeby odpowiedzieć | u dostawcy AI, na zasadach jego planu |
| bank, przez GoCardless | rachunek; Firmowid dostaje historię operacji wyłącznie do odczytu   | Unia Europejska                       |
| KSeF                   | każdą wystawioną fakturę                                            | system Ministerstwa Finansów          |

Model nie dostaje kopii bazy. Gdy pada pytanie „które faktury z listopada są nieopłacone?”, ChatGPT wywołuje jedno narzędzie Firmowida i otrzymuje wynik tego jednego zapytania. Odpowiedź wraz z pobranymi danymi zostaje w historii rozmowy. Od tej chwili podlega zasadom OpenAI albo Anthropic, a nie Firmowida. Dlatego wybór planu AI ma znaczenie.

| Plan                              | Czy rozmowy służą do trenowania modeli                       |
| --------------------------------- | ------------------------------------------------------------ |
| ChatGPT Free, Plus, Pro           | domyślnie tak, można to wyłączyć w ustawieniach danych konta |
| ChatGPT Business, Enterprise, API | domyślnie nie                                                |
| Claude Free, Pro, Max             | zależy od ustawienia prywatności na koncie                   |
| Claude Team, Enterprise           | nie                                                          |

Stan na 11 grudnia 2026 r., według stron OpenAI i Anthropic. Przy danych osobowych kontrahentów, na przykład klientów prowadzących jednoosobową działalność, bezpieczniejszym wyborem jest plan firmowy, w którym dostawca AI zawiera z firmą umowę o przetwarzaniu danych. Ocena zgodności z RODO należy do firmy, najlepiej po rozmowie z prawnikiem albo inspektorem ochrony danych.

![Schemat przepływu danych: Firmowid z fakturami i przelewami, ChatGPT albo Claude z treścią rozmowy, bank połączony tylko do odczytu i KSeF, do którego faktura trafia po kliknięciu.](/images/guides/chatgpt-faktury-bank-bezpieczenstwo-przeplyw.webp)

## Czy ChatGPT dostaje hasło do banku albo KSeF?

Nie. Połączenie powstaje przez OAuth, czyli ten sam mechanizm, co logowanie do innych serwisów kontem Google. Użytkownik loguje się na stronie Firmowida, wybiera firmę i klika „Zezwól” na ekranie zgody. ChatGPT albo Claude dostaje token, czyli czasową przepustkę ograniczoną do tej jednej firmy. Hasła do Firmowida nie widzi.

Dostęp do banku i KSeF jest ustawiany osobno, w aplikacji, i zostaje po stronie Firmowida. Ekran zgody mówi to wprost: „Nie dostaje danych logowania do KSeF ani do banku”. Asystent AI może sprawdzić, czy firma jest połączona z KSeF, ale nie zobaczy tokenu KSeF ani certyfikatu.

Przepustka ma krótki termin ważności. Token dostępu wygasa po godzinie i jest odnawiany w tle, a po 30 dniach bez użycia połączenie wymaga ponownego logowania.

## Co AI może zobaczyć, a co zmienić?

Serwer MCP Firmowida udostępnia 85 narzędzi, czyli pojedyncze operacje, które AI może wykonać: 43 czytają dane, 42 je zapisują. Dzielą się na trzy poziomy.

| Poziom              | Przykłady                                                                                                                  | Co chroni przed pomyłką                                         |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| odczyt              | lista faktur, przelewy, zaległości, prognoza podatków, wpisy Analizy                                                       | rola użytkownika; odczyt niczego nie zmienia                    |
| zapis od razu       | własny czas pracy, wniosek urlopowy, szkic faktury, notatka, połączenie przelewu z fakturą, przypisanie kosztu do projektu | rola użytkownika i potwierdzenia po stronie ChatGPT albo Claude |
| zapis po kliknięciu | wystawienie faktury i korekty do KSeF oraz pro formy                                                                       | przycisk w podglądzie dokumentu, którego model nie naciśnie     |

Na środkowym poziomie Firmowid nie pokazuje własnego okna potwierdzenia, więc zmiana zapisuje się od razu. Czy wcześniej padnie pytanie o zgodę, zależy od programu AI. ChatGPT domyślnie czyta dane bez pytania, a przed operacjami, które coś zmieniają, pokazuje kartę z opisem. Claude pozwala ustawić dla każdego narzędzia osobno, czy ma pytać przed użyciem. Wszystkie zmiany z tego poziomu da się odwrócić: przelew odłączyć, przypisanie cofnąć, szkic poprawić.

Dwie granice są stałe. Po pierwsze, żadne narzędzie niczego nie usuwa. Po drugie, faktura i korekta powstają wyłącznie po kliknięciu przycisku „Potwierdź i wyślij do KSeF” w oknie z podglądem. Jak wygląda to okno, pokazuje poradnik o [fakturze w ChatGPT](/poradnik/faktura-w-chatgpt-ksef).

O zakresie decyduje rola. Firmowid sprawdza uprawnienia przy każdej operacji, według tych samych reguł co w aplikacji.

| Rola w Firmowidzie | Co zobaczy i zrobi przez AI                                                               |
| ------------------ | ----------------------------------------------------------------------------------------- |
| pracownik          | własny czas pracy, urlopy, profil i lista projektów; faktur i przelewów firmy nie zobaczy |
| fakturowanie       | dodatkowo odczyt faktur, kontrahentów, przelewów i wpisów Analizy                         |
| księgowość         | dodatkowo szkice i podglądy faktur, łączenie płatności, przypisania kosztów               |
| admin              | dodatkowo prognoza podatków i wynagrodzenia zespołu                                       |

![Tabela trzech poziomów dostępu AI w Firmowidzie: odczyt, zapis od razu i zapis po kliknięciu, z przykładami operacji.](/images/guides/chatgpt-faktury-bank-bezpieczenstwo-uprawnienia.webp)

## Czy ChatGPT może zrobić przelew z konta firmowego?

Nie. Firmowid łączy się z bankiem przez GoCardless w trybie tylko do odczytu: pobiera historię operacji i nic poza tym. Nie istnieje narzędzie, które zleca płatność, zmienia odbiorcę albo zatwierdza przelew. Asystent AI może więc policzyć, co jest do zapłacenia, i przygotować listę, a pieniądze wysyła człowiek w bankowości.

Z tego samego powodu nie ma sensu podawać w rozmowie loginu, hasła ani kodów autoryzacyjnych do banku. Połączenie ich nie potrzebuje, a żaden uczciwy program o nie nie poprosi.

## Czym różni się wklejenie faktury do ChatGPT od połączenia przez MCP?

Kontrolą nad tym, co opuszcza firmę. Plik PDF wklejony do rozmowy trafia do dostawcy AI w całości: z adresem kontrahenta, numerem rachunku, czasem z PESEL-em albo danymi pracownika. Zostaje w historii konta, często prywatnego, o którym firma nic nie wie.

| Cecha               | Plik wklejony do rozmowy              | Połączenie przez plugin albo MCP                                   |
| ------------------- | ------------------------------------- | ------------------------------------------------------------------ |
| zakres danych       | cały dokument                         | pola potrzebne do odpowiedzi na pytanie                            |
| numer PESEL nabywcy | trafia do rozmowy, jeśli jest w pliku | narzędzia faktur nie zwracają ani nie przyjmują pola z tym numerem |
| kto ma dostęp       | każdy, kto ma plik                    | osoba z kontem w Firmowidzie, w granicach swojej roli              |
| aktualność          | stan z dnia zapisania pliku           | stan z chwili pytania                                              |
| odebranie dostępu   | niemożliwe, kopia już jest u dostawcy | jedno kliknięcie w ustawieniach                                    |

Serwer MCP Firmowida traktuje dane osób prywatnych ostrożniej niż reszta programu. Dlatego fakturę dla osoby prywatnej wystawia się w aplikacji. Do AI nie trafia też publiczny link do faktury, którym nabywca otwiera dokument bez logowania.

## Jak ograniczyć ryzyko przy pracy z AI?

Sześć zasad, od najważniejszej.

1. **Plan firmowy AI.** ChatGPT Business albo Claude Team zamiast prywatnych kont pracowników. Rozmowy nie służą wtedy do trenowania modeli, a firma zarządza dostępem.
2. **Najniższa wystarczająca rola.** Osoba, która ma tylko pytać o faktury, dostaje w Firmowidzie rolę fakturowanie, a nie admin. AI dziedziczy jej ograniczenia.
3. **Potwierdzanie zmian.** W ChatGPT i Claude ustawia się pytanie przed każdą operacją zapisu, przynajmniej na początku.
4. **Sprawdzanie kwot.** Modele mylą się w rachunkach przy długich listach. Sumy do decyzji finansowych porównuje się z ekranem programu.
5. **Ostrożność wobec treści z zewnątrz.** Opis na fakturze od obcej firmy albo tytuł przelewu może zawierać ukryte polecenie, które model potraktuje jak prośbę użytkownika. Dlatego wystawienie faktury wymaga kliknięcia człowieka, a pozostałe zmiany lepiej potwierdzać.
6. **Porządek w połączeniach.** Nieużywane połączenie odłącza się od razu, a dwuetapowe logowanie włącza na koncie AI.

Firma, która korzysta z AI na co dzień, powinna spisać te zasady w krótkim dokumencie: jakich kont wolno używać, czego nie wkleja się do rozmów i kto odpowiada za sprawdzenie wyniku.

## Jak odłączyć ChatGPT albo Claude od firmy?

W aplikacji, w trzech krokach:

1. Otworzyć „Integracje” w menu i wejść w kartę „Asystenci AI (MCP)”.
2. W sekcji „Połączone aplikacje” znaleźć ChatGPT albo Claude. Przy każdym połączeniu widać datę podłączenia i ostatniej aktywności.
3. Kliknąć „Odłącz” i potwierdzić.

Odłączenie działa od razu. Firmowid unieważnia przepustki wydane ChatGPT albo Claude i usuwa zapisaną zgodę, więc kolejne pytanie o dane firmy kończy się odmową. Każdy użytkownik widzi i odłącza tylko własne połączenia, a jedno połączenie obejmuje jedną firmę.

Dostęp znika także bez wchodzenia w ustawienia, w czterech sytuacjach:

- po zmianie albo resecie hasła do Firmowida, co odcina wszystkie połączenia tej osoby,
- po odejściu osoby z firmy albo usunięciu jej z zespołu,
- po usunięciu konta,
- po 30 dniach bez użycia połączenia.

Przy podejrzeniu, że ktoś niepowołany ma dostęp do konta AI, najszybszą reakcją jest zmiana hasła w Firmowidzie. Zamyka ona wszystkie połączenia tej osoby naraz.

## Najczęstsze pytania

### Czy OpenAI trenuje modele na fakturach firmy?

To zależy od planu ChatGPT. W planach Business, Enterprise i w API dane domyślnie nie służą do trenowania. W planach Free, Plus i Pro służą, dopóki użytkownik nie wyłączy tego w ustawieniach danych. Osobną sprawą są funkcje AI wbudowane w Firmowida, na przykład odczyt faktur kosztowych. Dane z tych zapytań nie służą OpenAI do trenowania i nie zostają tam na stałe: pamięć podręczna trzyma je do 24 godzin, a kopie do wykrywania nadużyć najwyżej 30 dni.

### Czy biuro księgowe może podłączyć swoje AI do firmy klienta?

Tak, jeśli osoba z biura księgowego ma konto w Firmowidzie i została zaproszona do tej firmy. Osoba z biura księgowego łączy wtedy własny ChatGPT albo Claude i działa w granicach roli, którą dostała od administratora. Właściciel firmy nie widzi cudzych rozmów, ale w każdej chwili może odebrać tej osobie dostęp do firmy, co zamyka także jej połączenie AI.

### Co się dzieje z dostępem AI, gdy pracownik odchodzi z firmy?

Połączenia tej osoby kończą się w chwili, gdy zostaje usunięta z zespołu firmy. Nie trzeba pamiętać o osobnym odłączaniu ChatGPT. Rozmowy, które wcześniej prowadziła, zostają na jej koncie AI, dlatego przy danych wrażliwych lepszy jest plan firmowy, w którym konto należy do pracodawcy.

### Czy asystent AI może usunąć fakturę albo dane firmy?

Nie. Żadne narzędzie serwera MCP nie usuwa danych. Wystawioną fakturę zmienia się korektą, a ta wymaga kliknięcia w oknie podglądu, tak samo jak faktura.

### Czy połączenie z AI jest bezpieczniejsze w wyższym planie Firmowida?

Zabezpieczenia są takie same w każdym planie, także Darmowym: logowanie przez OAuth, role, potwierdzenie faktury i odłączanie. Plany różnią się liczbą osób, banków i projektów, a nie poziomem ochrony.

### Gdzie sprawdzić, jakie dane przetwarza Firmowid?

W [Polityce prywatności](/polityka-prywatnosci) i w opisie [narzędzi MCP](/pomoc/narzedzia-mcp), który podaje każde narzędzie z rodzajem dostępu i najniższą rolą. Sposób połączenia krok po kroku opisuje [instrukcja podłączenia Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt), a funkcje opisuje strona [Firmowid w Claude i ChatGPT](/funkcje/claude-chatgpt-mcp).

## Źródła

- [OpenAI: prywatność danych biznesowych](https://openai.com/business-data/), dostęp 11.12.2026.
- [OpenAI: jak ChatGPT używa danych i jak wyłączyć trenowanie](https://help.openai.com/en/articles/8983130), dostęp 11.12.2026.
- [OpenAI: aplikacje i konektory MCP w ChatGPT](https://help.openai.com/en/articles/12584461), dostęp 11.12.2026.
- [Anthropic: zmiany w warunkach dla użytkowników indywidualnych](https://www.anthropic.com/news/updates-to-our-consumer-terms), dostęp 11.12.2026.
- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp) i [podłączenie Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt), dostęp 11.12.2026.
- [Kod źródłowy Firmowida](https://github.com/Alergeek-Ventures/firmowid), moduły połączeń OAuth, uprawnień narzędzi i prywatności serwera MCP, stan z 11.12.2026.

_To informacja ogólna, nie porada prawna ani podatkowa._
