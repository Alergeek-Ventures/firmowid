---
title: "Asystent AI i serwer MCP: Firmowid w aplikacji, w Claude i w Cursorze"
description: "Asystent AI w Firmowidzie przygotowuje faktury, szuka do nich przelewów i liczy zysk z projektu. Przez serwer MCP te same dane masz w Claude, Cursorze i ChatGPT. Fakturę zatwierdzasz sam."
published: 2026-11-18
updated: 2026-12-04
landing:
  kicker: "Funkcje · AI"
  note: "zmiany zatwierdzasz Ty"
  author: franek
  facts:
    - label: "Asystent AI w aplikacji"
      value: "od planu Przedsiębiorca"
    - label: "Claude i ChatGPT"
      value: "przez MCP, w każdym planie"
    - label: "Faktura do KSeF"
      value: "dopiero po Twoim potwierdzeniu"
---

Najczęściej proszę Firmowida, żeby mi przygotował fakturę. Druga rzecz to lista kandydatów, czyli przelewów do faktury, żeby mi znalazł jak najwięcej. To dwie najczęstsze rzeczy. Teraz coraz częściej pytam też, jaka to kategoria, kiedy nie mam pewności.

Dla mnie asystent różni się od Claude i ChatGPT tylko tym, że lepiej sugeruje mi konkretne pytania. Nie muszę ich pisać od zera, po prostu klikam przygotowany prompt. W Claude i w ChatGPT trzeba to robić trochę samodzielnie.

Claude podłączonego do Firmowida używamy głównie do analiz, bo dane są już opisane i zebrane z kilku źródeł. Robi też rzecz, której się nie spodziewaliśmy: opisuje faktury dla naszego biura księgowego. Dopisuje do faktury 2–3 zdania, które pomagają zrozumieć, co to za faktura.

Nie zdarza mi się odrzucać jego propozycji. Zazwyczaj tylko dokładnie sprawdzam fakturę, zanim ją wyślę.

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

Rozmowę widzi tylko jej autor. Dostęp mają role, które widzą finanse firmy, czyli fakturowanie, księgowość i admin.

## Firmowid w Claude i ChatGPT

W ChatGPT Firmowid jest oficjalnym pluginem. Instalujesz go z [karty pluginu Firmowid](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a), a ekrany po kolei pokazuje strona [Faktury KSeF w ChatGPT](/funkcje/chatgpt).

W Claude, Cursorze i innych programach obsługujących MCP dodajesz konektor z adresem serwera `https://firmowid.pl/mcp`. W obu przypadkach logujesz się kontem Firmowida i na ekranie zgody wybierasz firmę. Kroki opisuje instrukcja [Jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).

AI dostaje 48 narzędzi: faktury, kontrahentów, przelewy, czas pracy, urlopy, Analizę z zyskiem z projektu i prognozę podatków. Widzi tyle, na ile pozwala Twoja rola w firmie, więc pracownik zobaczy swój czas, urlopy i projekty, a faktur firmy nie.

W ChatGPT faktura otwiera się w oknie aplikacji Firmowida wewnątrz czatu. Sprawdzasz ją na podglądzie i dopiero wtedy wysyłasz do KSeF.

![Okno „Potwierdź fakturę” w ChatGPT z podglądem faktury i przyciskiem „Potwierdź i wyślij do KSeF”](/images/guides/funkcje/mcp-potwierdz-fakture.webp)

Pełna lista narzędzi: [Narzędzia MCP Firmowida](/pomoc/narzedzia-mcp).

## Zatwierdzanie zmian

| Co robi AI                                                         | Kiedy zmiana wchodzi w życie                |
| ------------------------------------------------------------------ | ------------------------------------------- |
| Faktura i korekta do KSeF                                          | po Twoim kliknięciu w oknie podglądu        |
| Zmiany proponowane przez asystenta AI w aplikacji                  | po zatwierdzeniu karty „Proponowane zmiany” |
| Godziny pracy, notatki i łączenie przelewów przez Claude i ChatGPT | od razu po poleceniu                        |

Faktury przez Claude i ChatGPT wystawisz tylko dla firm. Fakturę dla osoby prywatnej wystawiasz w aplikacji.

## Ile to kosztuje

| Plan           | Asystent AI w aplikacji | Claude i ChatGPT przez MCP | Cena                     |
| -------------- | ----------------------- | -------------------------- | ------------------------ |
| Darmowy        | nie                     | tak                        | 0 zł                     |
| Mini           | nie                     | tak                        | 9 zł netto miesięcznie   |
| Przedsiębiorca | tak                     | tak                        | 29 zł netto miesięcznie  |
| Firma          | tak                     | tak                        | 149 zł netto miesięcznie |

Pierwsze 60 dni płatnego planu jest bez opłat. Konto w Claude albo ChatGPT opłacasz osobno u ich dostawców.

## Porównanie z innymi programami

Fakturę przez AI wystawi już kilka programów. Te, które działają w samym ChatGPT, z pluginem albo konektorem, zestawia poradnik [Faktura w ChatGPT: które programy wystawiają ją do KSeF](/poradnik/faktura-w-chatgpt-ksef). W Firmowidzie AI pracuje też na przelewach z banku, czasie pracy i zysku z projektu, w aplikacji oraz w Claude i ChatGPT.

| Program         | Czat w aplikacji                | Faktura do KSeF przez AI | Jak zatwierdzasz                                                                     | Przelewy z banku                 | Czas pracy i zysk z projektu | AI w planie za 0 zł |
| --------------- | ------------------------------- | ------------------------ | ------------------------------------------------------------------------------------ | -------------------------------- | ---------------------------- | ------------------- |
| Firmowid        | tak                             | tak                      | karta „Proponowane zmiany” w aplikacji albo przycisk pod podglądem faktury w ChatGPT | tak, łączy je z fakturami        | tak                          | Claude i ChatGPT    |
| inFakt          | nie, plugin do ChatGPT i Claude | tak                      | odpowiedzią w rozmowie                                                               | nie                              | nie                          | nie                 |
| Mobilna Faktura | tak                             | tylko szkic              | w panelu programu                                                                    | propozycje rozliczenia wpływów   | nie                          | tak                 |
| Fakturownia     | nie, MCP tylko do odczytu       | nie                      | nie dotyczy                                                                          | nie                              | nie                          | tak, tylko odczyt   |
| wFirma          | nie                             | nie                      | AI tylko podpowiada                                                                  | częściowo, przy imporcie wyciągu | nie                          | nie dotyczy         |
| KSeFGPT         | tak, pytania o KSeF i faktury   | nie                      | brak                                                                                 | nie                              | nie                          | nie, 7 dni próbnych |

Kolumny o przelewach, czasie pracy i zysku z projektu mówią, na jakich danych pracuje AI, a nie co program ma poza nią. Stan na 3.12.2026, według stron producentów: [inFakt](https://infakt.ai/mcp), [Mobilna Faktura](https://mobilna-faktura.pl/mcp), [Fakturownia](https://fakturownia.pl/mcp), [wFirma](https://pomoc.wfirma.pl/-ai-w-systemie-wfirma-pl-poznaj-moc-sztucznej-inteligencji), [KSeFGPT](https://ksefgpt.pl).

## Najważniejsze dane

|                                |                                                                                                                                  |
| ------------------------------ | -------------------------------------------------------------------------------------------------------------------------------- |
| Asystent AI w aplikacji        | panel w każdym widoku i strona „Asystent”                                                                                        |
| Gotowe pytania                 | faktury po terminie, przelewy bez faktury, koszty stałe, projekty                                                                |
| Rozmowy                        | widzi tylko autor                                                                                                                |
| Kto ma dostęp do asystenta AI  | role od fakturowania wzwyż, pracownik nie                                                                                        |
| Adres serwera MCP              | `https://firmowid.pl/mcp`                                                                                                        |
| Logowanie                      | konto Firmowida, ekran zgody z wyborem firmy                                                                                     |
| Plugin w ChatGPT               | [karta pluginu Firmowid](https://chatgpt.com/plugins/plugin_asdk_app_6ad767e3962081918299eef00fc0533a), w katalogu od 27.11.2026 |
| Narzędzia MCP                  | 48: faktury, kontrahenci, przelewy, czas pracy, urlopy, Analiza, podatki                                                         |
| Uprawnienia przez MCP          | jak Twoja rola w firmie                                                                                                          |
| Faktury przez Claude i ChatGPT | tylko dla firm                                                                                                                   |

Zobacz też: [plugin Firmowida w ChatGPT](/funkcje/chatgpt) · [Analiza: ile zostaje w firmie](/funkcje/analiza) · [publiczne API](/funkcje/api) · [cennik](/cennik)

## Najczęstsze pytania

### Czy AI może wystawić fakturę bez mojej zgody?

Nie. AI przygotowuje fakturę, a do KSeF wysyłasz ją sam, przyciskiem w oknie podglądu. Co jeszcze wymaga potwierdzenia, pokazuje sekcja [Zatwierdzanie zmian](#zatwierdzanie-zmian).

### Czym asystent AI w aplikacji różni się od Claude i ChatGPT?

Asystent AI w aplikacji ma gotowe pytania i nie wymaga niczego poza kontem Firmowida. W Claude i ChatGPT pracujesz na tych samych danych we własnym czacie, po zainstalowaniu pluginu w ChatGPT albo dodaniu serwera MCP w Claude.

### Ile kosztuje AI w Firmowidzie?

Asystent AI w aplikacji jest od planu Przedsiębiorca. Połączenie z Claude i ChatGPT działa w każdym planie, także darmowym. Szczegóły są w sekcji [Ile to kosztuje](#ile-to-kosztuje).

### Czy pracownik zobaczy przez AI faktury firmy?

Nie. Przez Claude i ChatGPT widzi swój czas, urlopy i projekty, a asystent AI w aplikacji jest tylko dla ról, które widzą finanse.

### Czy ktoś inny widzi moje rozmowy z asystentem AI?

Nie. Rozmowę widzi tylko jej autor.

### Czy asystent AI sam przypisuje kategorie kosztów?

Podpowiada kategorię. Zmiana wchodzi dopiero po zatwierdzeniu.

### Czy asystent AI znajdzie przelew za kilka faktur?

Tak. Proponuje połączenie jednego przelewu z kilkoma fakturami.

### Czy jest program, który łączy KSeF, bank, czas projektów i Claude albo ChatGPT?

Tak, Firmowid. Faktury idą do KSeF, przelewy z banku same łączą się z fakturami, czas pracy liczy się przy projektach, a Claude i ChatGPT pracują na tych samych danych przez MCP.

### Jak podłączyć Firmowid do Claude albo ChatGPT?

W ChatGPT instalujesz plugin Firmowid z katalogu, a w Claude dodajesz konektor z adresem serwera MCP. Potem logujesz się kontem Firmowida. Kroki ze zrzutami są w instrukcji [Jak podłączyć Firmowid do Claude i ChatGPT](/pomoc/podlaczenie-claude-chatgpt).
