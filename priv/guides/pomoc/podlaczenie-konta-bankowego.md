---
title: "Jak podłączyć konto bankowe do Firmowida: krok po kroku"
description: "Podłączenie banku przez Open Banking w kilka kliknięć, ze zrzutami ekranu. Do tego odnawianie zgody co 90 dni i konto dodane ręcznie."
published: 2026-11-18
updated: 2026-12-29
category: bank-i-platnosci
---

Żeby podłączyć bank, wybierasz go z listy, logujesz się na stronie banku i tam wyrażasz zgodę. Trwa to około minuty. Bank można podłączyć już przy zakładaniu firmy, w kroku rejestracji. Ten krok da się pominąć przyciskiem **Pomiń na razie** i podłączyć bank później w aplikacji, jak niżej. Hasło do bankowości zostaje w banku, a Firmowid dostaje przez GoCardless tylko dostęp do odczytu sald i historii.

**Co trzeba mieć:** rolę administratora w Firmowidzie i dostęp do bankowości elektronicznej rachunku.

## Krok 1. Otwórz „Konta bankowe” i kliknij „Nowe konto”

W menu, w części „Firma”, kliknij **Konta bankowe**, a potem **Nowe konto**.

![Pozycja „Konta bankowe” w pasku bocznym i przycisk „Nowe konto”](/images/guides/pomoc/bank-1-konta-bankowe.webp)

## Krok 2. Wybierz swój bank

Otworzy się strona „Dodaj konto bankowe” z kaflami banków. Kliknij swój bank. W miejscu listy pojawi się link „Kliknij, aby potwierdzić połączenie”.

![Strona „Dodaj konto bankowe” z kaflami banków](/images/guides/pomoc/bank-2-wybor-banku.webp)

## Krok 3. Potwierdź zgodę w banku

Kliknij link. Przejdziesz na stronę banku, gdzie logujesz się tak jak zwykle i wskazujesz rachunki, które Firmowid ma widzieć. Zgoda obejmuje salda, szczegóły rachunku i transakcje, tylko do odczytu.

## Krok 4. Wróć do Firmowida

Po zatwierdzeniu wrócisz na listę kont z komunikatem „Konto bankowe zostało pomyślnie połączone!”. Przez chwilę zobaczysz „Trwa konfiguracja połączenia bankowego.”, a potem karty kont. Firmowid pobiera historię do 90 dni wstecz, a nowe przelewy co drugi dzień.

Rachunek w kilku walutach pojawi się jako kilka kont. Pierwsze konto w danej walucie od razu jest domyślne, czyli jego numer podstawia się na fakturach w tej walucie. Inny rachunek wskażesz w menu konta (⋯), wybierając „Domyślne dla…” z nazwą waluty. W tym samym menu są „Połącz ponownie” i „Usuń”. Usunięcie konta usuwa też jego transakcje.

## Po 90 dniach: „Połącz ponownie”

Zgoda w banku jest ważna 90 dni. Karta konta pokazuje wiersz „Zgoda banku” z datą „ważna do…”. Na 14 dni przed końcem pojawia się przy nim liczba pozostałych dni i przycisk **Połącz ponownie**. W ostatnim dniu roboczym przed końcem zgody Skrzynka pokazuje przypomnienie „Zgoda… wygasa…” z przyciskiem „Odnów”. Zgodę możesz odnowić wcześniej, bez czekania na jej koniec.

Gdy zgoda wygaśnie, karta pokaże „Konto rozłączone” i „wygasła…” z datą, a w Skrzynce, w części „Do naprawy”, pojawi się „… nie pobiera transakcji” z nazwą konta. Kliknij **Połącz ponownie** i potwierdź zgodę w banku jeszcze raz. Historia, dopasowania i nazwa konta zostają. E-maila o kończącej się zgodzie Firmowid nie wysyła.

![Karta konta ze stanem „Konto rozłączone” i przyciskiem „Połącz ponownie”](/images/guides/pomoc/bank-4-polacz-ponownie.webp)

## Bank, którego nie ma na liście

Kliknij **Dodaj ręcznie** i podaj nazwę konta, właściciela, IBAN i walutę. Takie konto możesz wybrać na fakturze jako rachunek do wpłat. Nie pobiera ono przelewów, więc faktur z tym rachunkiem Firmowid nie oznaczy sam jako opłaconych.

![Przycisk „Dodaj ręcznie”](/images/guides/pomoc/bank-5-dodaj-recznie.webp)

## Ograniczenia i limity

- Firmowid nie wczytuje wyciągów MT940 ani CSV i nie zleca przelewów.
- Gdy czekasz na przelew, kliknij **Synchronizuj teraz** na karcie konta albo poproś o to asystenta, ChatGPT lub Claude: „pobierz najnowsze przelewy”. Bank pozwala na to tylko kilka razy na dobę, niektóre banki cztery razy. Po wykorzystaniu limitu Firmowid poda godzinę, od której znów można. Asystent, ChatGPT i Claude nie pytają banku ponownie o konto pobrane w ostatniej godzinie.
- Limit w cenniku liczy banki, a rachunków w jednym banku może być wiele. Plan Darmowy obejmuje 1 bank, Mini 2, Przedsiębiorca 3, a Firma dowolną liczbę. Konta dodane ręcznie się nie liczą ([cennik](/cennik)). Konto ponad limit planu ma znaczek „Wstrzymane przez plan”.
- Gdy lista banków się nie wczyta, odśwież stronę po kilku minutach. Gdy po powrocie z banku zobaczysz „Połączenie z bankiem nie zostało utworzone w tym momencie.”, zacznij od kroku 1.

Zobacz też: [Bank i dopasowanie przelewów do faktur](/funkcje/bank) · [Jak działa dopasowanie przelewów](/pomoc/dopasowanie-przelewow) · [Revolut i Wise w programie do faktur z KSeF](/poradnik/revolut-wise-program-do-faktur)
