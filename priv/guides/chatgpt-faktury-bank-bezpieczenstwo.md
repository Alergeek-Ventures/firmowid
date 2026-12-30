---
title: "Czy podłączenie ChatGPT do faktur i banku jest bezpieczne?"
description: "Co ChatGPT i Claude widzą po podłączeniu do faktur i banku, co mogą zmienić, dokąd trafiają dane, jak ograniczyć ryzyko i jak odłączyć AI od firmy."
published: 2026-12-29
updated: 2026-12-30
category: ai-api-i-open-source
read_next:
  - faktura-w-chatgpt-ksef
  - nieoplacone-faktury-asystent-ai
  - ksef-self-hosted
---

> **Najważniejsze wnioski**
>
> - Podłączony asystent AI widzi tyle, ile osoba, która go podłączyła. Decyduje jej rola w firmie, a nie ustawienia ChatGPT.
> - Faktura i korekta trafiają do KSeF dopiero po kliknięciu przycisku w podglądzie. Zdanie wpisane w rozmowie ich nie wystawi.
> - Połączenie z bankiem służy tylko do odczytu historii. Żadne narzędzie nie zleca przelewu.
> - Dostęp można w każdej chwili ograniczyć do odczytu albo odebrać w ustawieniach Firmowida. Zmiana hasła zamyka wszystkie połączenia danej osoby naraz.

Bezpieczeństwo podłączenia ChatGPT do faktur i konta firmowego zależy od trzech rzeczy: planu ChatGPT albo Claude, sposobu połączenia i tego, co program pozwala AI zmienić. Największe ryzyko niesie wklejanie plików do rozmowy na prywatnym koncie i podawanie haseł. Najmniejsze niesie połączenie przez oficjalny plugin albo serwer MCP, czyli adres, pod którym program udostępnia dane asystentowi AI. AI nie zna wtedy żadnego hasła i działa w granicach roli użytkownika, a wystawienie faktury wymaga kliknięcia człowieka. Niżej opisujemy, jak działa to w Firmowidzie.

## Dokąd trafiają dane po pytaniu o faktury w ChatGPT?

W połączeniu biorą udział cztery strony i każda przechowuje inne dane.

| Kto                    | Co przechowuje                                                      | Gdzie                                 |
| ---------------------- | ------------------------------------------------------------------- | ------------------------------------- |
| Firmowid               | faktury, przelewy, kontrahentów, czas pracy                         | serwery OVH w Warszawie               |
| ChatGPT albo Claude    | treść rozmowy razem z danymi, które model pobrał, żeby odpowiedzieć | u dostawcy AI, na zasadach jego planu |
| bank, przez GoCardless | rachunek. Firmowid dostaje jego numer, saldo i historię operacji    | Unia Europejska                       |
| KSeF                   | każdą wystawioną fakturę                                            | system Ministerstwa Finansów          |

Model nie dostaje kopii bazy. Gdy pada pytanie „które faktury z listopada są nieopłacone?”, ChatGPT wywołuje jedno narzędzie Firmowida i otrzymuje wynik tego jednego zapytania. Odpowiedź wraz z pobranymi danymi zostaje w historii rozmowy. Od tej chwili obowiązują ją zasady OpenAI albo Anthropic. Dlatego wybór planu AI ma znaczenie.

| Plan                              | Czy rozmowy służą do trenowania modeli                       |
| --------------------------------- | ------------------------------------------------------------ |
| ChatGPT Free, Plus, Pro           | domyślnie tak, można to wyłączyć w ustawieniach danych konta |
| ChatGPT Business, Enterprise, API | domyślnie nie                                                |
| Claude Free, Pro, Max             | zależy od ustawienia prywatności na koncie                   |
| Claude Team, Enterprise           | nie                                                          |

Stan na 11 grudnia 2026 r., według stron OpenAI i Anthropic. Przy danych osobowych kontrahentów, na przykład klientów prowadzących jednoosobową działalność, bezpieczniejszym wyborem jest plan firmowy, w którym dostawca AI zawiera z firmą umowę o przetwarzaniu danych. Ocena zgodności z RODO należy do firmy, najlepiej po rozmowie z prawnikiem albo inspektorem ochrony danych.

![Dokąd trafiają dane firmy: Firmowid przechowuje faktury i przelewy na serwerach w Warszawie, ChatGPT albo Claude dostaje treść rozmowy bez haseł, bank udostępnia numer, saldo i historię rachunku tylko do odczytu, a do KSeF faktura trafia po kliknięciu człowieka.](/images/guides/chatgpt-faktury-bank-bezpieczenstwo-przeplyw.webp)

## Czy ChatGPT dostaje hasło do banku albo KSeF?

Nie. Połączenie powstaje przez OAuth, czyli ten sam mechanizm, co logowanie do innych serwisów kontem Google. Użytkownik loguje się na stronie Firmowida, wybiera firmę i klika „Zezwól” na ekranie zgody. ChatGPT albo Claude dostaje token, czyli czasową przepustkę ograniczoną do tej jednej firmy. Hasła do Firmowida nie widzi.

Dostęp do banku i KSeF jest ustawiany osobno, w aplikacji, i zostaje po stronie Firmowida. Ekran zgody mówi to wprost: „Nie dostaje danych logowania do KSeF ani do banku”. Asystent AI może sprawdzić, czy firma jest połączona z KSeF, ale nie zobaczy tokenu KSeF ani certyfikatu.

Przepustka ma krótki termin ważności. Token dostępu wygasa po godzinie i jest odnawiany w tle, a po 30 dniach bez użycia połączenie wymaga ponownego logowania.

## Co AI może zobaczyć, a co zmienić?

Serwer MCP Firmowida udostępnia 77 narzędzi, czyli pojedynczych operacji, które AI może wykonać: 42 czytają dane, 35 je zapisuje. Dzielą się na trzy poziomy.

| Poziom              | Przykłady                                                                                                                                                                                      | Co chroni przed pomyłką                                                            |
| ------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| odczyt              | lista faktur, przelewy, zaległości, prognoza podatków, wpisy Analizy                                                                                                                           | rola użytkownika. Odczyt niczego nie zmienia                                       |
| zapis od razu       | własny czas pracy, wniosek urlopowy, własny profil z numerem konta do wypłaty, szkic faktury, faktura kosztowa z pliku, notatka, połączenie przelewu z fakturą, przypisanie kosztu do projektu | rola użytkownika, przełącznik „Tylko odczyt” i potwierdzenia w ChatGPT albo Claude |
| zapis po kliknięciu | wystawienie faktury i korekty do KSeF oraz pro formy                                                                                                                                           | przycisk w podglądzie dokumentu, którego model nie naciśnie                        |

Na środkowym poziomie Firmowid nie pokazuje własnego okna potwierdzenia, więc zmiana zapisuje się od razu. Czy wcześniej padnie pytanie o zgodę, zależy od programu AI. ChatGPT domyślnie czyta dane bez pytania, a przed operacjami, które coś zmieniają, pokazuje kartę z opisem. Claude pozwala ustawić dla każdego narzędzia osobno, czy ma pytać przed użyciem. Większość tych zmian łatwo odwrócić: przelew odłączyć, przypisanie zmienić, szkic poprawić. Po zmianie numeru konta w profilu sprawdź go jeszcze raz w aplikacji.

Zapis można wyłączyć całkiem. Przy każdej połączonej aplikacji jest przełącznik „Tylko odczyt”. Po jego włączeniu ChatGPT albo Claude nadal czyta te same dane, ale niczego nie doda ani nie zmieni, także faktury w oknie podglądu. Przełącznik działa od razu, również w trwającej rozmowie, i dotyczy tylko tej jednej aplikacji. Nowe połączenie zaczyna bez tego ograniczenia.

Dwie granice są stałe. Po pierwsze, żadne narzędzie nie usuwa faktur, przelewów ani innych dokumentów. Po drugie, faktura i korekta powstają wyłącznie po kliknięciu przycisku „Potwierdź i wyślij do KSeF” w oknie z podglądem. Okno jest ważne 15 minut. Jak wygląda to okno, pokazuje poradnik o [fakturze w ChatGPT](/poradnik/faktura-w-chatgpt-ksef).

O zakresie decyduje rola. Firmowid sprawdza uprawnienia przy każdej operacji, według tych samych reguł co w aplikacji.

| Rola w Firmowidzie | Co zobaczy i zrobi przez AI                                                               |
| ------------------ | ----------------------------------------------------------------------------------------- |
| pracownik          | własny czas pracy, urlopy, profil i lista projektów. Faktur i przelewów firmy nie zobaczy |
| wystawianie faktur | to, co pracownik, oraz faktury sprzedażowe bez informacji o płatnościach i bez korekt     |
| fakturowanie       | dodatkowo odczyt faktur, kontrahentów, przelewów i wpisów Analizy                         |
| księgowość         | dodatkowo szkice i podglądy faktur, łączenie płatności, przypisania kosztów               |
| admin              | dodatkowo prognoza podatków, wynagrodzenia zespołu i pobranie nowych przelewów z banku    |

![Poziomy dostępu AI w Firmowidzie: odczyt w granicach roli użytkownika, zapis od razu ograniczony rolą i przełącznikiem „Tylko odczyt”, zapis po kliknięciu dla faktury, korekty i pro formy. Narzędzia do przelewu z konta nie ma.](/images/guides/chatgpt-faktury-bank-bezpieczenstwo-uprawnienia.webp)

## Czy ChatGPT może zrobić przelew z konta firmowego?

Nie. Firmowid łączy się z bankiem przez GoCardless w trybie tylko do odczytu: pobiera numer rachunku, saldo i historię operacji. Nie ma narzędzia, które zleca płatność, zmienia odbiorcę albo zatwierdza przelew. Asystent AI może więc policzyć, co jest do zapłacenia, i przygotować tytuły przelewów, a przelew zleca człowiek w bankowości elektronicznej.

Z tego samego powodu w rozmowie nie podaje się loginu, hasła ani kodów autoryzacyjnych do banku. Połączenie ich nie potrzebuje i Firmowid nigdy o nie nie prosi.

## Czym różni się wklejenie faktury do ChatGPT od połączenia przez MCP?

Kontrolą nad tym, jakie dane opuszczają firmę. Plik PDF wklejony do rozmowy trafia do dostawcy AI w całości: z adresem kontrahenta, numerem rachunku, czasem z numerem PESEL albo danymi pracownika. Zostaje w historii konta, często prywatnego, o którym firma nie wie.

| Cecha               | Plik wklejony do rozmowy              | Połączenie przez plugin albo MCP                                   |
| ------------------- | ------------------------------------- | ------------------------------------------------------------------ |
| zakres danych       | cały dokument                         | pola potrzebne do odpowiedzi na pytanie                            |
| numer PESEL nabywcy | trafia do rozmowy, jeśli jest w pliku | narzędzia faktur nie zwracają ani nie przyjmują pola z tym numerem |
| kto ma dostęp       | każdy, kto ma plik                    | osoba z kontem w Firmowidzie, w granicach swojej roli              |
| aktualność          | stan z dnia zapisania pliku           | stan z chwili pytania                                              |
| odebranie dostępu   | niemożliwe, kopia już jest u dostawcy | przycisk „Odłącz” w ustawieniach                                   |

Przez serwer MCP Firmowid udostępnia mniej danych osób prywatnych niż w aplikacji. Dlatego fakturę dla osoby prywatnej wystawia się w aplikacji. Do AI nie trafia też publiczny link do faktury, którym nabywca otwiera dokument bez logowania.

## Jak ograniczyć ryzyko przy pracy z AI?

Sześć zasad, od najważniejszej.

1. **Plan firmowy AI.** ChatGPT Business albo Claude Team zamiast prywatnych kont pracowników. Rozmowy nie służą wtedy do trenowania modeli, a firma zarządza dostępem.
2. **Najniższa wystarczająca rola.** Osoba, która ma tylko pytać o faktury, dostaje w Firmowidzie rolę fakturowanie, a nie admin. AI dziedziczy jej ograniczenia.
3. **Odczyt i potwierdzanie zmian.** Połączeniu, które ma tylko odpowiadać na pytania, włącza się w Firmowidzie przełącznik „Tylko odczyt”. W pozostałych ustawia się w ChatGPT i Claude pytanie przed każdą operacją zapisu, przynajmniej na początku.
4. **Sprawdzanie kwot.** Modele mylą się w rachunkach przy długich listach. Sumy do decyzji finansowych porównuje się z ekranem programu.
5. **Ostrożność wobec treści z zewnątrz.** Opis na fakturze od obcej firmy albo tytuł przelewu może zawierać ukryte polecenie, które model potraktuje jak prośbę użytkownika. Dlatego wystawienie faktury wymaga kliknięcia człowieka, a pozostałe zmiany lepiej potwierdzać.
6. **Porządek w połączeniach.** Nieużywane połączenie odłącza się od razu, a na koncie AI włącza się logowanie dwuetapowe.

Firma, która korzysta z AI na co dzień, powinna spisać te zasady w krótkim dokumencie: jakich kont wolno używać, czego nie wkleja się do rozmów i kto odpowiada za sprawdzenie wyniku.

## Jak odłączyć ChatGPT albo Claude od firmy?

W aplikacji, w trzech krokach:

1. Otwórz Ustawienia, zakładkę „Integracje” i kartę „Asystenci AI (MCP)”.
2. W sekcji „Połączone aplikacje” znajdź ChatGPT albo Claude. Przy każdym połączeniu widać firmę, datę podłączenia i ostatniej aktywności.
3. Kliknij „Odłącz” i potwierdź.

Odłączenie działa od razu. Firmowid unieważnia przepustki wydane ChatGPT albo Claude i usuwa zapisaną zgodę, więc kolejne pytanie o dane firmy kończy się odmową. Każdy użytkownik widzi i odłącza tylko własne połączenia, a jedno połączenie obejmuje jedną firmę.

Dostęp znika także bez wchodzenia w ustawienia, w czterech sytuacjach:

- po zmianie albo resecie hasła do Firmowida, co zamyka wszystkie połączenia tej osoby,
- po zarchiwizowaniu osoby w zespole firmy,
- po usunięciu konta,
- po 30 dniach bez użycia połączenia.

Przy podejrzeniu, że ktoś nieuprawniony ma dostęp do konta AI, najszybciej działa zmiana hasła w Firmowidzie. Zamyka ona wszystkie połączenia tej osoby naraz.

## Najczęstsze pytania

### Czy OpenAI trenuje modele na fakturach firmy?

To zależy od planu ChatGPT. W planach Business, Enterprise i w API dane domyślnie nie służą do trenowania. W planach Free, Plus i Pro służą, dopóki użytkownik nie wyłączy tego w ustawieniach danych. Osobną sprawą są funkcje AI wbudowane w Firmowida, na przykład odczyt faktur kosztowych i asystent AI w aplikacji. Dane z tych zapytań trafiają do OpenAI albo Anthropic. Nie służą do trenowania modeli i nie zostają tam na stałe: pamięć podręczna przechowuje je do 24 godzin, a rejestry do wykrywania nadużyć najwyżej 30 dni.

### Czy biuro księgowe może podłączyć swoje AI do firmy klienta?

Tak, jeśli osoba z biura księgowego ma konto w Firmowidzie i została zaproszona do tej firmy. Łączy wtedy własny ChatGPT albo Claude i działa w granicach roli, którą dostała od administratora. Właściciel firmy nie widzi cudzych rozmów, ale w każdej chwili może odebrać tej osobie dostęp do firmy, co zamyka także jej połączenie AI.

### Co się dzieje z dostępem AI, gdy pracownik odchodzi z firmy?

Połączenia tej osoby kończą się w chwili, gdy administrator archiwizuje ją w zespole firmy. Nie trzeba osobno odłączać ChatGPT. Rozmowy, które wcześniej prowadziła, zostają na jej koncie AI, dlatego przy danych wrażliwych lepszy jest plan firmowy, w którym konto należy do pracodawcy.

### Czy ChatGPT albo Claude może usunąć fakturę albo dane firmy?

Nie. Żadne narzędzie serwera MCP nie usuwa faktur, przelewów ani innych dokumentów. Wystawioną fakturę zmienia się fakturą korygującą, a ta wymaga kliknięcia w oknie podglądu, tak samo jak faktura. Asystent AI wbudowany w aplikację ma szerszy zakres, na przykład usuwa szkic faktury, ale każdą zmianę pokazuje najpierw na karcie do zatwierdzenia.

### Czy połączenie z AI jest bezpieczniejsze w wyższym planie Firmowida?

Zabezpieczenia są takie same w każdym planie, także w Darmowym: logowanie przez OAuth, role, potwierdzenie faktury, tryb „Tylko odczyt” i odłączanie. Plany różnią się liczbą osób, banków i projektów oraz zakresem funkcji.

### Gdzie sprawdzić, jakie dane przetwarza Firmowid?

W [Polityce prywatności](/polityka-prywatnosci) i w opisie [narzędzi MCP](/pomoc/narzedzia-mcp), który podaje każde narzędzie z rodzajem dostępu i najniższą rolą. Sposób połączenia krok po kroku opisuje [instrukcja podłączenia Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt), a funkcje opisuje strona [Firmowid w Claude i ChatGPT](/funkcje/claude-chatgpt-mcp).

## Źródła

- [OpenAI: prywatność danych biznesowych](https://openai.com/business-data/), dostęp 11.12.2026.
- [OpenAI: jak ChatGPT używa danych i jak wyłączyć trenowanie](https://help.openai.com/en/articles/8983130), dostęp 11.12.2026.
- [OpenAI: aplikacje i konektory MCP w ChatGPT](https://help.openai.com/en/articles/12584461), dostęp 11.12.2026.
- [Anthropic: zmiany w warunkach dla użytkowników indywidualnych](https://www.anthropic.com/news/updates-to-our-consumer-terms), dostęp 11.12.2026.
- [Firmowid: narzędzia MCP](/pomoc/narzedzia-mcp) i [podłączenie Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt), dostęp 29.12.2026.
- [Kod źródłowy Firmowida](https://github.com/Alergeek-Ventures/firmowid), moduły połączeń OAuth, uprawnień narzędzi i prywatności serwera MCP, stan z 29.12.2026.

_To informacja ogólna, nie porada prawna ani podatkowa._
