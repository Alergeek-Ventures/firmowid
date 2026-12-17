---
title: "Rentowność projektu: jak ją liczyć w firmie usługowej"
description: "Rentowność projektu to wynik podzielony przez przychód. Jak przypisać koszty i godziny do projektu i co te liczby dały nam w rozmowie z klientem o cenie."
published: 2026-11-12
updated: 2026-12-14
category: firma-uslugowa
---

Wcześniej nie do końca wiedzieliśmy, czy projekt się opłaca, mogliśmy szacować czas i niektóre koszty, jak wyjazdy. Teraz każdy koszt możemy oznaczyć i przypisać do konkretnego projektu. To bardzo wygodne, może to za nas zrobić Claude przez MCP, ChatGPT albo asystent. Bazuje na analogii, na wcześniejszych opisach faktur z poprzednich miesięcy.

Do tego mamy pełny dashboard za zeszły rok: rentowność każdego projektu, czyli koszty kontra faktury, oraz to, co już jest opłacone, a co nie. Możemy poprosić czat o wykres, na którym nam zależy, na przykład symulację, jak nowy etat wpłynie na kolejne miesiące. Pytamy też o prognozy na podstawie trendów i o to, gdzie warto obciąć wydatki.

Małe firmy żyją z miesiąca na miesiąc. Takie dane pozwalają mądrzej planować budżet, strategicznie zrozumieć, gdzie jest problem, i rozwiązać go w ciągu kolejnych miesięcy.

## Jak liczyliśmy rentowność projektu wcześniej?

Zazwyczaj braliśmy wyciągi i patrzyliśmy na to w Excelu. Kosztowało nas to sporo czasu i nie robiliśmy tego regularnie. W czasach jeszcze przed AI naprawdę trudno było wszystko sobie policzyć, bo trzeba było zaznaczyć, co jest powtarzalne, a co jednorazowe, i zobaczyć, jak to będzie w przyszłych miesiącach.

Teraz w teorii można korzystać z czatów, ale one też nie są doskonałe, bo i tak trzeba im wprowadzić cały kontekst finansowy firmy, co jest dosyć skomplikowane.

## Co nas zaskoczyło w pierwszych liczbach?

Zaskoczyło nas, jak wiele rzeczy jest powtarzalnych i jak wielki ma to wpływ na rentowność firmy. Zaskoczyło nas też, jak duża część kosztów jest powiązana z projektami, czego wcześniej nie do końca widzieliśmy.

## Jak rentowność projektu pomogła podnieść cenę?

Na podstawie rentowności projektów byliśmy w stanie przedstawić klientowi solidne argumenty za tym, żeby podwyższyć mu cenę za projekt. Pokazaliśmy po prostu, dlaczego kosztuje nas to więcej, i dzięki temu zwiększyliśmy trochę rentowność na tym projekcie.

## Jak obliczyć rentowność projektu?

| Miara               | Wzór                                          |
| ------------------- | --------------------------------------------- |
| Wynik projektu      | przychód minus koszty                         |
| Rentowność projektu | wynik podzielony przez przychód, w procentach |
| Koszt godziny       | koszty podzielone przez liczbę godzin         |

Własne liczby podstawisz w [kalkulatorze rentowności projektu](/kalkulator-rentownosci-projektu). Pokazuje też, po ilu godzinach projekt zaczyna przynosić stratę.

## Co wlicza się do kosztów projektu?

| Koszt         | Przykłady                              |
| ------------- | -------------------------------------- |
| Bezpośredni   | podwykonawcy, licencje, wyjazdy        |
| Wynagrodzenia | godziny osób pracujących nad projektem |
| Pośredni      | biuro, programy, podatki               |

## Jak liczymy rentowność projektu

| Pozycja                | Skąd się bierze                                                                       |
| ---------------------- | ------------------------------------------------------------------------------------- |
| Przychód projektu      | opłacone faktury sprzedaży przypisane do projektu                                     |
| Koszty bezpośrednie    | faktury kosztowe i wydatki oznaczone projektem, także dzielone między kilka projektów |
| Wynagrodzenia          | dzielone między projekty według [godzin danej osoby](/funkcje/czas-pracy) w miesiącu  |
| Koszty firmy i podatki | w wyniku całej firmy, poza wynikiem projektu                                          |
| Projekty wewnętrzne    | widoczne osobno                                                                       |
| Nieopłacone faktury    | pokazane osobno, poza wynikiem                                                        |

W Firmowidzie te liczby zbiera [Analiza przychodów i kosztów](/funkcje/analiza), w której widok Trendy można zawęzić do jednego projektu.

W iFirmie projekt też zbiera przychody i koszty, ale wynagrodzenia pracowników dodaje się do niego ręcznie.

![Rentowność projektu w Firmowidzie: przychód to opłacone faktury przypisane do projektu, koszty bezpośrednie to faktury oznaczone projektem, wynagrodzenia dzieli się według godzin, a nieopłacone faktury są poza wynikiem.](/images/guides/rentownosc-projektu-jak-liczymy.webp)

## Jak policzyć koszt godziny zespołu?

Stawka dla klienta zaczyna się od kosztu godziny, a ten liczy się w trzech krokach:

| Krok                 | Wzór                                                                |
| -------------------- | ------------------------------------------------------------------- |
| Koszt osoby w roku   | wynagrodzenie brutto plus składki pracodawcy, sprzęt i licencje     |
| Godziny sprzedawalne | godziny dostępne w roku razy udział czasu fakturowanego klientom    |
| Koszt pełny godziny  | koszt osoby przez godziny sprzedawalne, plus narzut kosztów stałych |

Godzin dostępnych jest mniej, niż wynika z kalendarza. Izba Architektów RP w kalkulatorze z 18 lutego 2026 r. przyjmuje 1920 godzin w roku minus 240 godzin płatnej nieobecności, czyli 1680. Przy przeciętnym wynagrodzeniu z IV kwartału 2025 r. godzina kosztuje tam 65,70 zł, zanim doliczy się składki i koszty ogólne. Fakturowana jest tylko część tych godzin: według SPI Research zespoły usługowe fakturowały w 2025 r. średnio 66,4% czasu.

Firmowid zapisuje stawkę godzinową każdej osoby razem z historią zmian i wylicza z niej wynagrodzenie za przepracowane godziny. Pensja trafia potem do projektów w proporcji do godzin, które ta osoba w nich spędziła. Koszt godziny w projekcie bierze się więc z prawdziwych wypłat, a nie z założeń przyjętych przy wycenie, i po zamknięciu miesiąca widać, czy stawka z oferty go pokrywa.

## Źródła

- Firmowid: kod źródłowy (AGPL-3.0), moduł analizy i rentowności projektów, stan 11.11.2026.
- [iFirma: projekty w ifirma.pl](https://www.ifirma.pl/blog/projekty-w-ifi-do-czego-sluza/), dostęp 11.11.2026.
- [Izba Architektów RP: kalkulator stawki roboczogodziny architekta (18.02.2026)](https://www.izbaarchitektow.pl/pliki/r-g_ared.18.02.2026r_dc834ecb69196a8cc7788e66c34e787f.pdf), dostęp 9.12.2026.
- [Deltek: billable utilization według SPI Research 2026](https://www.deltek.com/resources/articles/professional-services-billable-utilization-historic-low/), dostęp 9.12.2026.
- Skąd biorą się godziny w projektach: [faktura za godziny pracy](/poradnik/fakturowanie-za-godziny-czas-pracy).
