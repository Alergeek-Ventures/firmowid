---
title: "Kontrahent nie widzi faktury w KSeF? 6 przyczyn i co zrobić"
description: "Najczęściej to błędny NIP nabywcy: KSeF go nie sprawdza i faktura trafia do innej firmy. Inne przyczyny: plik odrzucony, offline24, brak uprawnień biura."
published: 2026-11-12
updated: 2027-01-02
category: ksef-w-praktyce
read_next:
  - odrzucona-faktura-ksef
  - kod-qr-na-fakturze-ksef
  - termin-platnosci-ksef
---

Ministerstwo Finansów podaje w odpowiedziach na pytania podatników, że KSeF nie sprawdza danych kontrahenta. Faktura z błędnym NIP nabywcy zostaje więc przyjęta i trafia do firmy, do której ten numer należy, a właściwy klient jej nie widzi.

| Przyczyna                                        | Co widzi wystawca                     | Co zrobić                                                                                 |
| ------------------------------------------------ | ------------------------------------- | ----------------------------------------------------------------------------------------- |
| Błędny NIP nabywcy                               | faktura ma numer KSeF                 | [korekta do zera](/poradnik/korekta-faktury-ksef) i nowa faktura z poprawnym NIP          |
| Plik odrzucony przez KSeF                        | brak numeru KSeF, komunikat o błędzie | poprawić plik i wysłać ponownie, bez korekty                                              |
| Faktura offline24 jeszcze niewysłana             | brak numeru KSeF                      | wysłać najpóźniej następnego dnia roboczego ([tryb offline](/poradnik/tryb-offline-ksef)) |
| Nabywca to osoba prywatna albo firma z zagranicy | faktura w KSeF, nabywca bez dostępu   | przekazać PDF z kodem QR                                                                  |
| Biuro rachunkowe nabywcy                         | faktura w KSeF                        | nabywca nadaje biuru uprawnienie do przeglądania faktur                                   |
| Brak powiadomień z KSeF                          | faktura w KSeF                        | wysłać klientowi PDF albo link                                                            |

## Co sprawdzić po stronie klienta

Spółka cywilna ma własny NIP, a każdy wspólnik swój. Wspólnik loguje się do Aplikacji Podatnika KSeF na własny NIP i widzi faktury swojej jednoosobowej działalności. Faktura wystawiona na spółkę jest widoczna dopiero po wybraniu kontekstu spółki. Pracownik zaloguje się do KSeF Profilem Zaufanym, ale faktur firmy nie zobaczy, dopóki właściciel nie nada mu uprawnienia do przeglądania faktur. To samo dotyczy biura rachunkowego.

Drugą przyczyną bywa wyszukiwarka. Faktury kosztowe i sprzedażowe są w aplikacji MF na osobnych listach, a filtr dat działa albo po dacie wystawienia, albo po dacie przyjęcia do KSeF. Faktury z 30 listopada wysłanej w trybie offline 1 grudnia nie ma w listopadzie liczonym po dacie przyjęcia. Wtedy wystarczy wysłać klientowi PDF z kodem QR. Po zeskanowaniu kodu strona ministerstwa pokaże fakturę razem z NIP, na który została wystawiona.

## Faktura dla gminy i jej jednostek

Od 2017 r. VAT w samorządach rozlicza gmina, więc szkoła czy przedszkole są odbiorcą, a nabywcą jest gmina. W FA(3) gminę wpisuje się w polu nabywcy, a szkołę w Podmiot3, z rolą odbiorcy przewidzianą dla jednostek samorządu. Bez Podmiot3 fakturę widzi tylko gmina, a szkoła czeka, aż urząd ją przekaże.

## Kiedy faktury w KSeF nie ma i nie musi być

Jeśli faktura jest z 2026 r., mogła zgodnie z prawem powstać poza KSeF: w ramach [limitu 10 000 zł miesięcznie](/poradnik/limit-10000-ksef) albo z [kasy rejestrującej](/poradnik/kasa-fiskalna-paragon-z-nip-po-2026). Klient ma wtedy PDF albo wydruk i to wystarcza. Od 1 stycznia 2027 r. tych wyjątków już nie ma.

## Numer KSeF

Faktura, która ma numer KSeF, jest w systemie. Według art. 106na ustawy o VAT za datę jej otrzymania przez nabywcę uznaje się dzień nadania tego numeru, niezależnie od tego, czy klient zalogował się do KSeF. Osoba prywatna albo firma z zagranicy, która dostaje fakturę poza systemem, otrzymuje ją w dniu, w którym faktura faktycznie do niej dotrze.

Firmowid, nasz [program do KSeF](/ksef), pokazuje przy każdej fakturze stan wysyłki i numer KSeF. Gdy po 2 godzinach od nieudanej wysyłki faktury nadal nie ma w KSeF, osoba, która ją wystawiła, dostaje e-mail, więc nie dowiaduje się o tym dopiero od klienta. Odrzuconą fakturę poprawisz i wystawisz ponownie, a wystawioną w trybie offline24 wyślesz jeszcze raz jednym przyciskiem. Fakturę z trybu offline24 klient dostaje e-mailem od razu, a pozostałe, gdy KSeF nada im numer. Klientowi bez dostępu do KSeF przekażesz PDF z kodem QR albo link do faktury, który otwiera ją bez logowania.

![Sześć przyczyn, dla których klient nie widzi faktury w KSeF: błędny NIP nabywcy (korekta do zera i nowa faktura), plik odrzucony (wysłać ponownie), niewysłana faktura offline24, nabywca bez dostępu do KSeF (PDF z kodem QR), biuro rachunkowe bez uprawnienia i brak powiadomień z KSeF.](/images/guides/kontrahent-nie-widzi-faktury-ksef-przyczyny.webp)

## Źródła

- [MF: Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/), dostęp 11.11.2026.
- Art. 106na i art. 106nda ustawy z 11 marca 2004 r. o podatku od towarów i usług.
- Uprawnienia dla biura: [dostęp do KSeF w JDG](/poradnik/dostep-do-ksef-jdg-i-ksiegowa).
