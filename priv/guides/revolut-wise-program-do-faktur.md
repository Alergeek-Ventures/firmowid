---
title: "Revolut i Wise w programie do faktur z KSeF"
description: "Konto Revolut albo Wise w programie do faktur: połączenie przez Open Banking, faktury w euro w KSeF, biała lista VAT i split payment przy zagranicznym IBAN."
published: 2026-11-12
updated: 2026-12-14
category: bank-i-platnosci
---

GoCardless, przez który [Firmowid](/funkcje/bank) łączy się z bankami, ma na liście Revolut i Wise obok PKO BP, Pekao, mBanku i ING, więc konto w euro z Wise podłącza się tak samo jak firmowe konto w polskim banku, przez Open Banking.

| Instytucja | Rodzaj              | Połączenie w Firmowidzie |
| ---------- | ------------------- | ------------------------ |
| Revolut    | konto wielowalutowe | Open Banking             |
| Wise       | konto wielowalutowe | Open Banking             |
| PayPal     | płatności online    | Open Banking             |
| Stripe     | płatności kartą     | Open Banking             |
| PKO BP     | bank                | Open Banking             |
| mBank      | bank                | Open Banking             |

## Waluty

Faktura może być w jednej z 33 walut. Każda waluta ma swoje domyślne konto: euro na przykład Wise, złote PKO. W planie Darmowym podłącza się jeden bank ze wszystkimi jego rachunkami, tylko do odczytu.

## Jak wygląda konto wielowalutowe po podłączeniu?

Revolut i Wise wybiera się z tej samej listy kafli co polskie banki. Po potwierdzeniu zgody w aplikacji Revoluta albo Wise Firmowid zakłada osobne konto dla każdej waluty, którą serwis udostępnił. Saldo w euro i saldo w złotych to dwie pozycje, nawet gdy mają ten sam numer IBAN. Dzięki temu przelew w euro szuka pary wśród faktur w euro, a przy każdej walucie da się wskazać konto domyślne.

Historia na start sięga do 90 dni wstecz, a zgoda działa 90 dni. Jej odnowienie wygląda jak w każdym innym banku: pozycja w Skrzynce, „Odnów zgodę”, potwierdzenie w aplikacji.

## Jak Firmowid opisuje transakcje z Revoluta?

Revolut przekazuje część operacji bez tytułu, na przykład wymianę walut albo pobraną opłatę. Firmowid uzupełnia wtedy opis, żeby na liście transakcji było wiadomo, co się stało:

| Operacja w Revolucie | Opis w Firmowidzie                   |
| -------------------- | ------------------------------------ |
| wymiana walut        | „Wymiana walut · EUR → PLN · kurs …” |
| opłata               | „Opłata Revolut”                     |
| doładowanie          | „Doładowanie Revolut”                |
| płatność kartą       | „Płatność kartą”                     |
| wypłata z bankomatu  | „Wypłata gotówki”                    |
| przelew bez tytułu   | „Przelew”                            |

Przy wymianie i opłacie stroną transakcji jest sam Revolut. Kurs z wymiany zostaje w opisie, więc przy rozliczeniu przychodu w euro widać, po ile poszły pieniądze. Wymiana nie ma faktury do pary, więc oznacza się ją przyciskiem „Pomiń”.

## Faktura w euro w KSeF

Kwoty na fakturze w walucie obcej zostają w tej walucie, ale według art. 106e ust. 11 ustawy o VAT kwotę podatku podaje się także w złotych. Kurs: średni NBP z dnia roboczego przed obowiązkiem podatkowym, a gdy faktura powstała wcześniej, przed dniem jej wystawienia. Przy np II dla firmy z UE na fakturze nie ma kwoty VAT do przeliczenia, ale przychód nadal przelicza się na złote.

## Konto z zagranicznym IBAN

Konta w euro z Wise mają belgijski IBAN, z BE na początku, a takich numerów nie ma w wykazie podatników VAT. Przy fakturach wystawionych do końca 2026 r. klient z Polski, który za transakcję powyżej 15 000 zł płaci na taki rachunek, nie zaliczy wydatku do kosztów, chyba że w 7 dni złoży ZAW-NR. Od faktur wystawionych 1 stycznia 2027 r. ta sankcja w PIT i CIT znika. Do faktur z obowiązkowym split paymentem potrzebny jest rachunek VAT, a ten prowadzą banki i SKOK-i.

![Revolut i Wise łączą się z Firmowidem przez Open Banking jak polskie banki, tylko do odczytu. Każda z 33 walut może mieć domyślne konto. Konto Wise w euro ma belgijski IBAN, którego nie ma w wykazie podatników VAT, więc przy fakturach z 2026 r. i transakcji powyżej 15 000 zł klient składa ZAW-NR, a od faktur z 2027 r. ta sankcja w PIT i CIT znika.](/images/guides/revolut-wise-konto-w-programie-do-faktur.webp)

## Źródła

- Art. 31a, art. 106e ust. 11 i art. 108a ustawy o VAT; art. 22p ustawy o PIT; art. 117ba Ordynacji podatkowej (ZAW-NR).
- Lista instytucji GoCardless w aplikacji Firmowid, stan 11.11.2026.
- [Firmowid: cennik](https://firmowid.pl/cennik), dostęp 11.11.2026.
- Faktura w euro dla firmy z UE: [np II i odwrotne obciążenie](/poradnik/faktura-dla-firmy-z-ue-ksef).
