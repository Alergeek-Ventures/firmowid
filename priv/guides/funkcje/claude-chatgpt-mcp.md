---
title: "Asystent AI i serwer MCP: Firmowid w aplikacji, w Claude i w Cursorze"
meta_title: "Asystent AI i serwer MCP Firmowida dla Claude i Cursora"
description: "Asystent AI w Firmowidzie przygotowuje faktury, szuka przelewów i liczy zysk z projektu. Przez serwer MCP te same dane masz w Claude, Cursorze i ChatGPT."
published: 2026-11-18
updated: 2026-12-30
landing:
  kicker: "Funkcje · AI"
  note: "zmiany zatwierdzasz Ty"
  author: franek
  facts:
    - label: "Asystent AI w aplikacji"
      value: "w każdym planie, w Darmowym i Mini z limitem pytań"
    - label: "Claude i ChatGPT"
      value: "przez MCP, w każdym planie"
    - label: "Faktura do KSeF"
      value: "dopiero po Twoim potwierdzeniu"
---

Najczęściej proszę asystenta o przygotowanie faktury i o znalezienie pasujących do niej przelewów, a coraz częściej także o kategorię, gdy nie mam pewności. Od Claude i ChatGPT różni się tym, że podsuwa gotowe pytania, więc zamiast pisać prompt, wystarczy go kliknąć.

Claude podłączonego do Firmowida używamy głównie do analiz, bo dane są już opisane i zebrane z kilku źródeł. Przydał się też tam, gdzie się tego nie spodziewaliśmy: dopisuje do faktur 2–3 zdania dla naszego biura księgowego. Jego propozycji nie odrzucam, ale fakturę przed wysłaniem zawsze dokładnie sprawdzam.

![Strona asystenta z gotowymi pytaniami o faktury, przelewy, koszty i projekty](/images/guides/funkcje/asystent.webp)

## Jak to działa

Firmowid daje AI dostęp do faktur, przelewów, czasu pracy i Analizy Twojej firmy. Możesz z niego korzystać w dwóch miejscach: w aplikacji albo w Claude i ChatGPT.

| Krok               | Gdzie                                          | Co                                                      |
| ------------------ | ---------------------------------------------- | ------------------------------------------------------- |
| Zapytaj            | panel w aplikacji albo czat w Claude i ChatGPT | gotowe pytanie jednym kliknięciem albo własne polecenie |
| Sprawdź propozycję | karta „Proponowane zmiany” albo okno podglądu  | szkic faktury, przelew do faktury, kategoria kosztu     |
| Zatwierdź          | przycisk w aplikacji                           | faktura trafia do KSeF dopiero po Twoim kliknięciu      |

## Asystent AI w aplikacji

Asystent AI jest w panelu dostępnym z każdego widoku i na osobnej stronie „Asystent”. Zaczyna od gotowych pytań: o faktury po terminie, przelewy bez faktury, koszty stałe i projekty.

**Faktury.** Przygotowuje szkic faktury na podstawie wcześniejszych, na przykład refakturę powtarzaną co miesiąc.

**Przelewy.** Szuka przelewów pasujących do faktury, także wtedy, gdy zapłata przyszła dużo wcześniej albo później, a nazwa kontrahenta na przelewie różni się od tej z faktury. Jeden przelew połączy z kilkoma fakturami.

**Kategorie.** Podpowiada kategorię kosztu, gdy nie masz pewności.

**E-maile do klientów.** Prosisz o wysłanie faktury albo przypomnienia o zapłacie, zatwierdzasz, a klient dostaje wiadomość z Firmowida.

**Porządki w firmie.** Doda kontrahenta albo zaprosi osobę do zespołu. Każdą taką zmianę najpierw widzisz i zatwierdzasz.

**Pamięć i wykresy.** Pamięta wcześniejsze ustalenia, a liczby pokaże na wykresie.

Rozmowę widzi tylko jej autor. Dostęp ma każda rola oprócz pracownika: wystawianie faktur, fakturowanie, księgowość i admin.

## Firmowid w Claude i ChatGPT

W ChatGPT Firmowid jest oficjalnym pluginem. Instalujesz go z [karty pluginu Firmowid](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a), a ekrany po kolei pokazuje strona [Faktury KSeF w ChatGPT](/funkcje/chatgpt).

W Claude, Cursorze i innych programach obsługujących MCP dodajesz konektor z adresem serwera `https://firmowid.pl/mcp`. W obu przypadkach logujesz się kontem Firmowida i na ekranie zgody wybierasz firmę. Kroki opisuje instrukcja [Jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).

AI dostaje 77 narzędzi: faktury, pro formy, prognozy faktur, kontrahentów, przelewy, czas pracy, urlopy, Analizę z zyskiem z projektu i prognozę podatków. Widzi tyle, na ile pozwala Twoja rola w firmie, więc pracownik zobaczy swój czas, urlopy i projekty oraz to, kto z zespołu dziś pracuje i gdzie, a faktur firmy nie.

W ChatGPT faktura otwiera się w oknie aplikacji Firmowida wewnątrz czatu. Sprawdzasz ją na podglądzie i dopiero wtedy wysyłasz do KSeF.

![Okno „Potwierdź fakturę” w ChatGPT z podglądem faktury i przyciskiem „Potwierdź i wyślij do KSeF”](/images/guides/funkcje/mcp-potwierdz-fakture.webp)

Pełna lista narzędzi: [Narzędzia MCP Firmowida](/pomoc/narzedzia-mcp).

## Zatwierdzanie zmian

| Co robi AI                                                         | Kiedy zmiana wchodzi w życie                |
| ------------------------------------------------------------------ | ------------------------------------------- |
| Faktura i korekta do KSeF, pro forma                               | po Twoim kliknięciu w oknie podglądu        |
| Zmiany proponowane przez asystenta AI w aplikacji                  | po zatwierdzeniu karty „Proponowane zmiany” |
| Godziny pracy, notatki i łączenie przelewów przez Claude i ChatGPT | od razu po poleceniu                        |

Faktury i pro formy przez Claude i ChatGPT wystawisz tylko dla firm. Dla osoby prywatnej wystawiasz je w aplikacji.

## Ile to kosztuje

| Plan           | Asystent AI w aplikacji, pytań miesięcznie | Claude i ChatGPT przez MCP | Cena                     |
| -------------- | ------------------------------------------ | -------------------------- | ------------------------ |
| Darmowy        | 5, w pierwszych 60 dniach 10               | tak                        | 0 zł                     |
| Mini           | 25                                         | tak                        | 9 zł netto miesięcznie   |
| Przedsiębiorca | bez limitu, najmocniejszy model AI         | tak                        | 29 zł netto miesięcznie  |
| Firma          | bez limitu, najmocniejszy model AI         | tak                        | 149 zł netto miesięcznie |

Pierwsze 60 dni płatnego planu jest bez opłat. Konto w Claude albo ChatGPT opłacasz osobno u ich dostawców.

## Porównanie z innymi programami

Fakturę przez AI wystawi już kilka programów. Te, które działają w samym ChatGPT, z pluginem albo konektorem, zestawia poradnik [Faktura w ChatGPT: które programy wystawiają ją do KSeF](/poradnik/faktura-w-chatgpt-ksef). W Firmowidzie AI pracuje też na przelewach z banku, czasie pracy i zysku z projektu, w aplikacji oraz w Claude i ChatGPT.

| Program         | Czat w aplikacji                | Faktura do KSeF przez AI | Jak zatwierdzasz                                                                     | Przelewy z banku                 | Czas pracy i zysk z projektu | AI w planie za 0 zł        |
| --------------- | ------------------------------- | ------------------------ | ------------------------------------------------------------------------------------ | -------------------------------- | ---------------------------- | -------------------------- |
| Firmowid        | tak                             | tak                      | karta „Proponowane zmiany” w aplikacji albo przycisk pod podglądem faktury w ChatGPT | tak, łączy je z fakturami        | tak                          | asystent, Claude i ChatGPT |
| inFakt          | nie, plugin do ChatGPT i Claude | tak                      | odpowiedzią w rozmowie                                                               | nie                              | nie                          | nie                        |
| Mobilna Faktura | tak                             | tylko szkic              | w panelu programu                                                                    | propozycje rozliczenia wpływów   | nie                          | tak                        |
| Fakturownia     | nie, MCP tylko do odczytu       | nie                      | nie dotyczy                                                                          | nie                              | nie                          | tak, tylko odczyt          |
| wFirma          | nie                             | nie                      | AI tylko podpowiada                                                                  | częściowo, przy imporcie wyciągu | nie                          | nie dotyczy                |
| KSeFGPT         | tak, pytania o KSeF i faktury   | nie                      | brak                                                                                 | nie                              | nie                          | nie, 7 dni próbnych        |

Kolumny o przelewach, czasie pracy i zysku z projektu mówią, na jakich danych pracuje AI, a nie co program ma poza nią. Stan na 3.12.2026, według stron producentów: [inFakt](https://infakt.ai/mcp), [Mobilna Faktura](https://mobilna-faktura.pl/mcp), [Fakturownia](https://fakturownia.pl/mcp), [wFirma](https://pomoc.wfirma.pl/-ai-w-systemie-wfirma-pl-poznaj-moc-sztucznej-inteligencji), [KSeFGPT](https://ksefgpt.pl).

## Najważniejsze dane

|                                |                                                                                                                                  |
| ------------------------------ | -------------------------------------------------------------------------------------------------------------------------------- |
| Asystent AI w aplikacji        | panel w każdym widoku i strona „Asystent”                                                                                        |
| Gotowe pytania                 | faktury po terminie, przelewy bez faktury, koszty stałe, projekty                                                                |
| Rozmowy                        | widzi tylko autor                                                                                                                |
| Kto ma dostęp do asystenta AI  | każda rola oprócz pracownika                                                                                                     |
| Adres serwera MCP              | `https://firmowid.pl/mcp`                                                                                                        |
| Logowanie                      | konto Firmowida, ekran zgody z wyborem firmy                                                                                     |
| Plugin w ChatGPT               | [karta pluginu Firmowid](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a), w katalogu od 27.11.2026 |
| Narzędzia MCP                  | 77: faktury, kontrahenci, przelewy, czas pracy, urlopy, Analiza, podatki                                                         |
| Uprawnienia przez MCP          | jak Twoja rola w firmie                                                                                                          |
| Faktury przez Claude i ChatGPT | tylko dla firm                                                                                                                   |

Zobacz też: [plugin Firmowida w ChatGPT](/funkcje/chatgpt) · [Analiza: ile zostaje w firmie](/funkcje/analiza) · [publiczne API](/funkcje/api) · [cennik](/cennik)

## Najczęstsze pytania

### Czy AI może wystawić fakturę bez mojej zgody?

Nie. AI przygotowuje fakturę, a do KSeF wysyłasz ją sam, przyciskiem w oknie podglądu. Co jeszcze wymaga potwierdzenia, pokazuje sekcja [Zatwierdzanie zmian](#zatwierdzanie-zmian).

### Czym asystent AI w aplikacji różni się od Claude i ChatGPT?

Asystent AI w aplikacji ma gotowe pytania i nie wymaga niczego poza kontem Firmowida. W Claude i ChatGPT pracujesz na tych samych danych we własnym czacie, po zainstalowaniu pluginu w ChatGPT albo dodaniu serwera MCP w Claude.

### Ile kosztuje AI w Firmowidzie?

Asystent AI w aplikacji jest w każdym planie: w Darmowym odpowiada na 5 pytań miesięcznie, w Mini na 25, od planu Przedsiębiorca bez limitu. Połączenie z Claude i ChatGPT działa w każdym planie, także w Darmowym. Szczegóły są w sekcji [Ile to kosztuje](#ile-to-kosztuje).

### Czy pracownik zobaczy przez AI faktury firmy?

Nie. Przez Claude i ChatGPT widzi swój czas, urlopy i projekty, a asystent AI w aplikacji jest dla pozostałych ról.

### Czy ktoś inny widzi moje rozmowy z asystentem AI?

Nie. Rozmowę widzi tylko jej autor.

### Czy asystent AI sam przypisuje kategorie kosztów?

Podpowiada kategorię. Zmiana wchodzi dopiero po zatwierdzeniu.

### Czy asystent AI znajdzie przelew za kilka faktur?

Tak. Proponuje połączenie jednego przelewu z kilkoma fakturami.

### Czy jest program, który łączy KSeF, bank, czas projektów i Claude albo ChatGPT?

Tak, Firmowid. Faktury idą do KSeF, przelewy z banku same łączą się z fakturami, czas pracy liczy się przy projektach, a Claude i ChatGPT pracują na tych samych danych przez MCP.

### Czy Claude może wystawić fakturę w KSeF przez MCP?

Tak. Claude podłączony do serwera `https://firmowid.pl/mcp` zbiera dane faktury w rozmowie i otwiera okno z podglądem. Fakturę wystawia i wysyła do KSeF dopiero Twoje kliknięcie w tym oknie. Kroki są w instrukcji [Jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).

### Jak wystawiać faktury w KSeF bez codziennego logowania do Aplikacji Podatnika?

Połącz firmę z KSeF raz, w ustawieniach Firmowida: Profilem Zaufanym, certyfikatem albo tokenem. Potem faktury idą do KSeF z Firmowida, z Claude albo z ChatGPT, a faktury kosztowe pobierają się same. Certyfikat KSeF odnawia się automatycznie przed wygaśnięciem, więc nie trzeba do tego wracać. Opis łączenia: [Jak połączyć Firmowid z KSeF](/pomoc/polaczenie-z-ksef).

### Czy faktury mogą się wystawiać automatycznie, bez programisty?

Tak. Fakturę powtarzaną co miesiąc, kwartał albo rok ustawiasz jako cykliczną, od planu Mini. Firmowid wystawia ją wtedy automatycznie albo najpierw pokazuje do sprawdzenia. W rozmowie z Claude albo ChatGPT fakturę przygotowuje AI, a Ty ją tylko zatwierdzasz. Gdy faktury mają powstawać po płatności w sklepie albo w aplikacji SaaS, służy do tego [publiczne API Firmowida](/funkcje/api).

### Jak podłączyć Firmowid do Claude albo ChatGPT?

W ChatGPT instalujesz plugin Firmowid z katalogu, a w Claude dodajesz konektor z adresem serwera MCP. Potem logujesz się kontem Firmowida. Kroki ze zrzutami są w instrukcji [Jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).
