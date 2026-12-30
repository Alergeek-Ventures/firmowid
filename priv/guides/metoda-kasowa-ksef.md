---
title: "Metoda kasowa w KSeF: pole P_16 i VAT po zapłacie"
description: "Metoda kasowa w KSeF to pole P_16 z wartością 1 i adnotacja na fakturze. Kto może ją stosować w 2027 r. i jak Firmowid liczy VAT od dnia wpłaty."
published: 2026-12-20
updated: 2026-12-29
category: ksef-w-praktyce
read_next:
  - termin-platnosci-ksef
  - prognoza-podatkow-jdg-spolka
  - faktura-bez-vat-ksef
---

> **Najważniejsze wnioski**
>
> - Metodę kasową wybiera mały podatnik, czyli firma, której sprzedaż z VAT w poprzednim roku nie przekroczyła równowartości 2 mln euro.
> - W pliku FA(3) zaznacza ją pole P_16 z wartością 1, a na wydruku musi być adnotacja „metoda kasowa”.
> - KSeF nie przesuwa momentu powstania obowiązku podatkowego: przy metodzie kasowej decyduje dzień zapłaty, a nie dzień nadania numeru KSeF.
> - Firmowid ustawia P_16 przełącznikiem „Metoda kasowa” i w prognozie liczy VAT z takiej faktury od dat przelewów do niej dopasowanych.

Adnotacja „metoda kasowa” na fakturze oznacza, że sprzedawca rozliczy VAT dopiero wtedy, gdy otrzyma zapłatę. Ustawa o VAT ujmuje to w art. 21 ust. 1 tak, że obowiązek podatkowy powstaje „z dniem otrzymania całości lub części zapłaty”. W e-fakturze odpowiada za to jedno pole: P_16 w elemencie Adnotacje.

## Kto może stosować metodę kasową?

Mały podatnik w rozumieniu art. 2 pkt 25 ustawy o VAT. Granica to sprzedaż razem z podatkiem do równowartości 2 000 000 euro w poprzednim roku. Euro przelicza się po średnim kursie NBP z pierwszego dnia roboczego października poprzedniego roku i zaokrągla do 1000 zł.

Na 2027 r. liczy się kurs z 1 października 2026 r., czyli 4,3770 zł z tabeli NBP nr 191/A/NBP/2026. Daje to limit 8 754 000 zł sprzedaży brutto w 2026 r.

Pozostałe warunki z ustawy:

- **Zawiadomienie.** Metodę kasową zgłasza się na piśmie naczelnikowi urzędu skarbowego do końca miesiąca poprzedzającego okres, od którego ma działać (art. 21 ust. 1).
- **Deklaracje kwartalne.** Kto wybrał metodę kasową, rozlicza VAT za kwartały (art. 99 ust. 2).
- **Co najmniej 12 miesięcy.** Zrezygnować można dopiero po roku stosowania (art. 21 ust. 3).
- **Utrata prawa.** Po przekroczeniu limitu metoda przestaje obowiązywać od rozliczenia za miesiąc następujący po kwartale, w którym to się stało (art. 21 ust. 4).
- **Nowa firma.** Działalność założona w trakcie roku liczy limit w proporcji do okresu działania (art. 104 ust. 1).

Znaczenie ma też status nabywcy. Gdy nabywcą jest czynny podatnik VAT, obowiązek podatkowy powstaje dopiero z dniem zapłaty, bez względu na to, jak długo sprzedawca na nią czeka. Przy osobie prywatnej i każdym innym nabywcy art. 21 ust. 1 pkt 2 stawia granicę: z dniem zapłaty, „nie później niż 180. dnia, licząc od dnia wydania towaru lub wykonania usługi”. Gdy klient zapłaci połowę, obowiązek podatkowy powstaje tylko w tej części.

Metoda kasowa obejmuje też koszty. Mały podatnik odlicza VAT z faktur kosztowych dopiero w rozliczeniu za okres, w którym sam je zapłacił (art. 86 ust. 10e).

## Pole P_16 w strukturze FA(3)

Art. 106e ust. 1 pkt 16 wymaga na fakturze wyrazów „metoda kasowa”, gdy obowiązek podatkowy powstaje według art. 21 ust. 1 albo art. 19a ust. 5 pkt 1. W pliku FA(3) służy do tego `Fa/Adnotacje/P_16`:

| Wartość P_16 | Kiedy                             | Na wizualizacji faktury        |
| ------------ | --------------------------------- | ------------------------------ |
| 1            | sprzedaż rozliczana metodą kasową | adnotacja „metoda kasowa”      |
| 2            | każda inna faktura                | nic, informacji się nie dodaje |

Pole jest obowiązkowe, więc każda faktura ma w nim 1 albo 2. Podręcznik KSeF 2.0, część II, wyjaśnia, że przy wartości 2 nie trzeba drukować ani „P_16 = 2”, ani zdania, że faktura nie zawiera adnotacji.

KSeF zmienia tylko datę wystawienia faktury: art. 106na ust. 1 uznaje ją za wystawioną w dniu przesłania do systemu. Obowiązek podatkowy przy metodzie kasowej nadal powstaje w dniu zapłaty.

Dla nabywcy adnotacja ma skutek praktyczny. Art. 86 ust. 10 wiąże prawo do odliczenia z okresem, w którym u sprzedawcy powstał obowiązek podatkowy, więc nabywca odlicza VAT z takiej faktury po jej zapłaceniu.

![Metoda kasowa w KSeF: pole P_16 równe 1 i adnotacja „metoda kasowa” na fakturze, limit małego podatnika 2 mln euro, w 2027 r. 8 754 000 zł, VAT należny w dniu zapłaty, a dzień nadania numeru KSeF tego nie zmienia.](/images/guides/metoda-kasowa-ksef.webp)

## Przełącznik „Metoda kasowa” w Firmowidzie

Przełącznik jest w kreatorze faktury sprzedażowej, w kroku „Sprzedawane towary/usługi”. Podpowiedź przy nim tłumaczy zasadę jednym zdaniem: „Przy metodzie kasowej VAT jest należny dopiero po zapłacie przez nabywcę, a nie w dniu wystawienia faktury.” Widzi go czynny podatnik VAT przy fakturze krajowej.

Po włączeniu Firmowid wpisuje do pliku FA(3) wartość P_16 równą 1, a na PDF drukuje „Metoda kasowa”. Osobnego ustawienia w danych firmy nie trzeba: program zapamiętuje wybór z ostatniej faktury krajowej i z nim otwiera następną. Korekta przejmuje oznaczenie korygowanej faktury, a faktura pobrana z KSeF zachowuje oznaczenie odczytane z jej pola P_16.

## Rozliczenie VAT po zapłacie a dopasowanie przelewów

Podatnik rozliczający się metodą kasową, żeby wiedzieć, ile VAT zapłaci za kwartał, musi najpierw ustalić, kto mu zapłacił i kiedy. Te dane zbiera [dopasowanie przelewów do faktur](/pomoc/dopasowanie-przelewow): Firmowid łączy wpływ z banku z fakturą sprzedażową i zapisuje przy niej datę przelewu.

Z tych dat korzysta [prognoza podatków](/poradnik/prognoza-podatkow-jdg-spolka). VAT z faktury oznaczonej metodą kasową trafia do okresu, w którym wpłynęły dopasowane przelewy, w proporcji do zapłaconej części. Przykład: faktura na 12 300 zł brutto z 2 300 zł VAT, klient płaci 6 150 zł w marcu i 6 150 zł w kwietniu. Prognoza przypisze po 1 150 zł VAT do marca i do kwietnia. Gdyby druga rata nie wpłynęła, jej VAT nie trafiłby do żadnego okresu. Przelew, który opłaca kilka faktur, liczy się przy każdej z nich tylko w jej części.

Tak samo prognoza traktuje koszty. Gdy firma wystawia faktury metodą kasową, VAT z faktur kosztowych prognoza odlicza w okresie, w którym wyszły dopasowane do nich przelewy, zgodnie z art. 86 ust. 10e.

## Najczęstsze pytania

### Czy metodę kasową trzeba zgłosić w KSeF?

Nie. Zgłasza się ją naczelnikowi urzędu skarbowego, a w KSeF zaznacza na każdej fakturze w polu P_16.

### Czy limit na 2027 r. to 8 754 000 zł?

Tak, jeśli liczyć według art. 2 pkt 25 i kursu NBP z 1 października 2026 r. Liczy się sprzedaż z VAT za cały 2026 r.

## Źródła

- [Ustawa o podatku od towarów i usług, tekst jednolity Dz.U. 2026 poz. 1263](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), art. 2 pkt 25, 21, 86, 99, 104, 106e i 106na, dostęp 9.12.2026.
- [NBP: kurs średni euro z 1.10.2026, tabela 191/A/NBP/2026](https://api.nbp.pl/api/exchangerates/rates/a/eur/2026-10-01/?format=json), dostęp 9.12.2026.
- [MF: Broszura informacyjna dotycząca struktury logicznej FA(3)](https://ksef.podatki.gov.pl/media/nuclnu0w/broszura-informacyjna-dotyczaca-struktury-logicznej-fa-3.pdf), tabela 29, dostęp 9.12.2026.
- [MF: Podręcznik KSeF 2.0, część II (6.08.2026)](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf), s. 21-22, dostęp 9.12.2026.

_To informacja ogólna, nie porada podatkowa._
