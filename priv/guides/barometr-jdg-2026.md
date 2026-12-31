---
title: "Gdzie się podziały nowe firmy?"
meta_title: "Ile firm JDG powstaje i znika w Polsce: dane 2013–2026"
description: "Polacy nie zamykają firm częściej, tylko rzadziej je zakładają. Raport z dziennych danych CEIDG od 2013 r., z porównaniem do Unii i prognozą na cały 2026 r."
published: 2026-12-30
updated: 2026-12-30
category: raporty
---

> **Najważniejsze wnioski**
>
> - Na 1000 zarejestrowanych działalności znika co roku około 52, tyle samo co w 2013 r. Nowych było wtedy 108, a w 2026 r. będzie około 67.
> - W III kwartale 2026 r. rejestracji firm w Polsce było o 9% mniej niż rok wcześniej. W całej Unii Europejskiej było ich o 2% więcej.
> - Co czwarte zamknięcie przypada na ostatni lub pierwszy dzień roboczy miesiąca.

Polacy nie zamykają firm częściej, tylko rzadziej je zakładają. Raport powstał z dziennych danych CEIDG od 1 stycznia 2013 do 30 listopada 2026 r., danych GUS i Eurostatu. Szczegóły na wykresach widać po najechaniu albo dotknięciu.

## Zamknięcia stoją w miejscu, nowych firm jest coraz mniej

Wniosków o zamknięcie jest najwięcej w historii danych, ale firm w rejestrze też przybyło. Po przeliczeniu na 1000 zarejestrowanych rekord znika. Zmieniło się co innego: dopływ nowych firm spadł od 2013 r. o ponad jedną trzecią.

```wykres
type: lines
id: na-1000-firm
alt: Nowe i zamykane działalności na 1000 zarejestrowanych w latach 2013–2026. Nowych było 108, w 2026 r. będzie około 67. Zamykanych jest stale około 52.
caption: Wnioski w CEIDG na 1000 osób fizycznych z działalnością w rejestrze REGON. Rok 2026 to szacunek.
min: 0
max: 118
baseline: 0
series:
  - { name: "nowe", color: teal, start: "108 nowych", end: "ok. 67", estimate: true }
  - { name: "zamykane", color: rust, start: "52 zamykane", end: "ok. 52", estimate: true }
points:
  - { x: "2013", y: [107.6, 51.5], tip: "2013, na 1000 firm|107,6 nowych (316 345 wniosków)|51,5 zamykanych (151 521 wniosków)|65,2 zawieszanych (191 703 wniosków)" }
  - { y: [103.9, 54.4], tip: "2014, na 1000 firm|103,9 nowych (307 652 wniosków)|54,4 zamykanych (160 992 wniosków)|81,2 zawieszanych (240 560 wniosków)" }
  - { x: "2015", y: [99.7, 52.7], tip: "2015, na 1000 firm|99,7 nowych (295 840 wniosków)|52,7 zamykanych (156 361 wniosków)|86,5 zawieszanych (256 554 wniosków)" }
  - { y: [96.2, 50.6], tip: "2016, na 1000 firm|96,2 nowych (285 758 wniosków)|50,6 zamykanych (150 235 wniosków)|88,1 zawieszanych (261 768 wniosków)" }
  - { x: "2017", y: [103.0, 61.4], tip: "2017, na 1000 firm|103,0 nowych (307 434 wniosków)|61,4 zamykanych (183 178 wniosków)|103,5 zawieszanych (309 080 wniosków)" }
  - { y: [105.7, 57.9], tip: "2018, na 1000 firm|105,7 nowych (323 157 wniosków)|57,9 zamykanych (176 893 wniosków)|99,1 zawieszanych (302 868 wniosków)" }
  - { x: "2019", y: [98.0, 54.8], tip: "2019, na 1000 firm|98,0 nowych (309 864 wniosków)|54,8 zamykanych (173 320 wniosków)|97,0 zawieszanych (306 854 wniosków)" }
  - { y: [80.5, 43.4], tip: "2020, na 1000 firm|80,5 nowych (263 100 wniosków)|43,4 zamykanych (141 911 wniosków)|85,7 zawieszanych (280 262 wniosków)" }
  - { x: "2021", y: [87.5, 52.0], tip: "2021, na 1000 firm|87,5 nowych (296 308 wniosków)|52,0 zamykanych (176 106 wniosków)|82,2 zawieszanych (278 271 wniosków)" }
  - { y: [88.4, 55.0], tip: "2022, na 1000 firm|88,4 nowych (309 660 wniosków)|55,0 zamykanych (192 656 wniosków)|98,7 zawieszanych (345 542 wniosków)" }
  - { x: "2023", y: [83.1, 54.4], tip: "2023, na 1000 firm|83,1 nowych (300 042 wniosków)|54,4 zamykanych (196 356 wniosków)|102,1 zawieszanych (368 303 wniosków)" }
  - { y: [77.8, 50.8], tip: "2024, na 1000 firm|77,8 nowych (288 485 wniosków)|50,8 zamykanych (188 608 wniosków)|101,2 zawieszanych (375 540 wniosków)" }
  - { x: "2025", y: [75.6, 51.6], tip: "2025, na 1000 firm|75,6 nowych (287 864 wniosków)|51,6 zamykanych (196 454 wniosków)|101,9 zawieszanych (387 998 wniosków)" }
  - { y: [67.3, 51.8], tip: "2026, szacunek na 1000 firm|od 66,5 do 68,2 nowych|od 51,0 do 54,5 zamykanych|od 103,8 do 112,0 zawieszanych" }
```

## W 2026 r. nowe firmy wyhamowały od kwietnia

Styczeń był słaby, ale luty wypadł lepiej niż zwykle, a marzec przeciętnie. Od kwietnia każdy miesiąc jest słabszy od średniej z czterech poprzednich lat, a od sierpnia zwykle o około 20%.

```wykres
type: bars
id: miesiace-2026
alt: Nowe działalności w kolejnych miesiącach 2026 r. względem średniej z lat 2022–2025. Luty +7%, kwiecień −17%, listopad −22%.
caption: Nowe działalności w 2026 r., różnica względem średniej z tego samego miesiąca w latach 2022–2025.
color: teal
min: -27
max: 12
points:
  - { x: "sty", y: -12.2, tip: "Styczeń 2026|23 243 nowych firm|Średnia 2022–2025: 26 461|−12% względem średniej|−8% względem 2025 r." }
  - { x: "lut", y: 7.1, label: "+7%", tip: "Luty 2026|24 126 nowych firm|Średnia 2022–2025: 22 526|+7% względem średniej|+13% względem 2025 r." }
  - { x: "mar", y: -1.3, tip: "Marzec 2026|26 149 nowych firm|Średnia 2022–2025: 26 504|−1% względem średniej|−1% względem 2025 r." }
  - { x: "kwi", y: -17.0, label: "−17%", tip: "Kwiecień 2026|21 946 nowych firm|Średnia 2022–2025: 26 451|−17% względem średniej|−21% względem 2025 r." }
  - { x: "maj", y: -14.7, tip: "Maj 2026|21 825 nowych firm|Średnia 2022–2025: 25 590|−15% względem średniej|−14% względem 2025 r." }
  - { x: "cze", y: -11.1, tip: "Czerwiec 2026|21 918 nowych firm|Średnia 2022–2025: 24 664|−11% względem średniej|−2% względem 2025 r." }
  - { x: "lip", y: -12.3, tip: "Lipiec 2026|20 879 nowych firm|Średnia 2022–2025: 23 818|−12% względem średniej|−9% względem 2025 r." }
  - { x: "sie", y: -20.3, tip: "Sierpień 2026|19 478 nowych firm|Średnia 2022–2025: 24 441|−20% względem średniej|−13% względem 2025 r." }
  - { x: "wrz", y: -20.4, tip: "Wrzesień 2026|21 020 nowych firm|Średnia 2022–2025: 26 403|−20% względem średniej|−18% względem 2025 r." }
  - { x: "paź", y: -17.1, tip: "Październik 2026|21 841 nowych firm|Średnia 2022–2025: 26 346|−17% względem średniej|−15% względem 2025 r." }
  - { x: "lis", y: -21.7, label: "−22%", tip: "Listopad 2026|17 761 nowych firm|Średnia 2022–2025: 22 686|−22% względem średniej|−20% względem 2025 r." }
```

## Unia przyspiesza, Polska zostaje w tyle

Do 2023 r. Polska trzymała się unijnego tempa. Potem drogi się rozeszły: w III kwartale 2026 r. w Unii rejestracji firm było o 14% więcej niż w 2021 r., w Polsce o 10% mniej.

```wykres
type: lines
id: polska-i-unia
alt: Rejestracje firm od 2015 r., gdy średnia z 2021 r. to 100. W III kwartale 2026 r. Unia Europejska ma 114, a Polska 90.
caption: Rejestracje wszystkich firm, także spółek, po usunięciu sezonowości. Średnia z 2021 r. to 100. Źródło danych to Eurostat.
min: 66
max: 119
baseline: 100
series:
  - { name: "Unia", color: grey, end: "114" }
  - { name: "Polska", color: teal, end: "90" }
points:
  - { x: "2015", y: [89.2, 94.4], tip: "I kwartał 2015|Polska: 94,4|Unia Europejska: 89,2|100 to średnia z 2021 r." }
  - { y: [89.1, 95.2], tip: "II kwartał 2015|Polska: 95,2|Unia Europejska: 89,1|100 to średnia z 2021 r." }
  - { y: [89.3, 94.7], tip: "III kwartał 2015|Polska: 94,7|Unia Europejska: 89,3|100 to średnia z 2021 r." }
  - { y: [90.1, 102.6], tip: "IV kwartał 2015|Polska: 102,6|Unia Europejska: 90,1|100 to średnia z 2021 r." }
  - { y: [90.1, 93.4], tip: "I kwartał 2016|Polska: 93,4|Unia Europejska: 90,1|100 to średnia z 2021 r." }
  - { y: [91.2, 96.5], tip: "II kwartał 2016|Polska: 96,5|Unia Europejska: 91,2|100 to średnia z 2021 r." }
  - { y: [89.4, 94.0], tip: "III kwartał 2016|Polska: 94,0|Unia Europejska: 89,4|100 to średnia z 2021 r." }
  - { y: [88.3, 93.0], tip: "IV kwartał 2016|Polska: 93,0|Unia Europejska: 88,3|100 to średnia z 2021 r." }
  - { x: "2017", y: [92.1, 97.6], tip: "I kwartał 2017|Polska: 97,6|Unia Europejska: 92,1|100 to średnia z 2021 r." }
  - { y: [91.4, 97.3], tip: "II kwartał 2017|Polska: 97,3|Unia Europejska: 91,4|100 to średnia z 2021 r." }
  - { y: [91.7, 97.2], tip: "III kwartał 2017|Polska: 97,2|Unia Europejska: 91,7|100 to średnia z 2021 r." }
  - { y: [92.3, 99.2], tip: "IV kwartał 2017|Polska: 99,2|Unia Europejska: 92,3|100 to średnia z 2021 r." }
  - { y: [94.5, 102.8], tip: "I kwartał 2018|Polska: 102,8|Unia Europejska: 94,5|100 to średnia z 2021 r." }
  - { y: [94.8, 108.3], tip: "II kwartał 2018|Polska: 108,3|Unia Europejska: 94,8|100 to średnia z 2021 r." }
  - { y: [93.4, 103.8], tip: "III kwartał 2018|Polska: 103,8|Unia Europejska: 93,4|100 to średnia z 2021 r." }
  - { y: [96.7, 102.9], tip: "IV kwartał 2018|Polska: 102,9|Unia Europejska: 96,7|100 to średnia z 2021 r." }
  - { x: "2019", y: [101.1, 106.9], tip: "I kwartał 2019|Polska: 106,9|Unia Europejska: 101,1|100 to średnia z 2021 r." }
  - { y: [97.2, 102.6], tip: "II kwartał 2019|Polska: 102,6|Unia Europejska: 97,2|100 to średnia z 2021 r." }
  - { y: [97.7, 100.9], tip: "III kwartał 2019|Polska: 100,9|Unia Europejska: 97,7|100 to średnia z 2021 r." }
  - { y: [97.1, 94.9], tip: "IV kwartał 2019|Polska: 94,9|Unia Europejska: 97,1|100 to średnia z 2021 r." }
  - { y: [88.8, 94.3], tip: "I kwartał 2020|Polska: 94,3|Unia Europejska: 88,8|100 to średnia z 2021 r." }
  - { y: [69.0, 70.3], tip: "II kwartał 2020|Polska: 70,3|Unia Europejska: 69,0|100 to średnia z 2021 r." }
  - { y: [98.6, 100.3], tip: "III kwartał 2020|Polska: 100,3|Unia Europejska: 98,6|100 to średnia z 2021 r." }
  - { y: [95.7, 91.7], tip: "IV kwartał 2020|Polska: 91,7|Unia Europejska: 95,7|100 to średnia z 2021 r." }
  - { x: "2021", y: [97.0, 94.2], tip: "I kwartał 2021|Polska: 94,2|Unia Europejska: 97,0|100 to średnia z 2021 r." }
  - { y: [102.0, 101.5], tip: "II kwartał 2021|Polska: 101,5|Unia Europejska: 102,0|100 to średnia z 2021 r." }
  - { y: [99.2, 98.0], tip: "III kwartał 2021|Polska: 98,0|Unia Europejska: 99,2|100 to średnia z 2021 r." }
  - { y: [101.8, 106.4], tip: "IV kwartał 2021|Polska: 106,4|Unia Europejska: 101,8|100 to średnia z 2021 r." }
  - { y: [98.9, 103.5], tip: "I kwartał 2022|Polska: 103,5|Unia Europejska: 98,9|100 to średnia z 2021 r." }
  - { y: [99.9, 103.7], tip: "II kwartał 2022|Polska: 103,7|Unia Europejska: 99,9|100 to średnia z 2021 r." }
  - { y: [101.6, 108.3], tip: "III kwartał 2022|Polska: 108,3|Unia Europejska: 101,6|100 to średnia z 2021 r." }
  - { y: [100.4, 103.2], tip: "IV kwartał 2022|Polska: 103,2|Unia Europejska: 100,4|100 to średnia z 2021 r." }
  - { x: "2023", y: [102.8, 106.8], tip: "I kwartał 2023|Polska: 106,8|Unia Europejska: 102,8|100 to średnia z 2021 r." }
  - { y: [104.6, 98.7], tip: "II kwartał 2023|Polska: 98,7|Unia Europejska: 104,6|100 to średnia z 2021 r." }
  - { y: [103.5, 99.5], tip: "III kwartał 2023|Polska: 99,5|Unia Europejska: 103,5|100 to średnia z 2021 r." }
  - { y: [103.1, 105.3], tip: "IV kwartał 2023|Polska: 105,3|Unia Europejska: 103,1|100 to średnia z 2021 r." }
  - { y: [106.0, 101.8], tip: "I kwartał 2024|Polska: 101,8|Unia Europejska: 106,0|100 to średnia z 2021 r." }
  - { y: [104.3, 98.0], tip: "II kwartał 2024|Polska: 98,0|Unia Europejska: 104,3|100 to średnia z 2021 r." }
  - { y: [104.2, 98.7], tip: "III kwartał 2024|Polska: 98,7|Unia Europejska: 104,2|100 to średnia z 2021 r." }
  - { y: [106.9, 97.5], tip: "IV kwartał 2024|Polska: 97,5|Unia Europejska: 106,9|100 to średnia z 2021 r." }
  - { x: "2025", y: [102.3, 96.4], tip: "I kwartał 2025|Polska: 96,4|Unia Europejska: 102,3|100 to średnia z 2021 r." }
  - { y: [108.7, 99.4], tip: "II kwartał 2025|Polska: 99,4|Unia Europejska: 108,7|100 to średnia z 2021 r." }
  - { y: [111.6, 98.8], tip: "III kwartał 2025|Polska: 98,8|Unia Europejska: 111,6|100 to średnia z 2021 r." }
  - { y: [112.5, 99.2], tip: "IV kwartał 2025|Polska: 99,2|Unia Europejska: 112,5|100 to średnia z 2021 r." }
  - { y: [112.4, 98.1], tip: "I kwartał 2026|Polska: 98,1|Unia Europejska: 112,4|100 to średnia z 2021 r." }
  - { y: [111.4, 90.5], tip: "II kwartał 2026|Polska: 90,5|Unia Europejska: 111,4|100 to średnia z 2021 r." }
  - { y: [114.1, 89.8], tip: "III kwartał 2026|Polska: 89,8|Unia Europejska: 114,1|100 to średnia z 2021 r." }
```

### Większy spadek niż Polska miały tylko trzy kraje Unii

```wykres
type: rows
id: kraje-unii
alt: Zmiana liczby rejestracji firm w krajach Unii w III kwartale 2026 r. względem roku wcześniej. Unia +2%, Polska −9%. Większy spadek mają Luksemburg, Bułgaria i Rumunia.
caption: Rejestracje firm w III kwartale 2026 r. względem III kwartału 2025 r. W małych krajach wyniki mocno skaczą między kwartałami.
color: teal-light
min: -48
max: 19
points:
  - { x: "Litwa", y: 16.3, label: "+16%", tip: "Litwa|III kwartał 2026: +16,3% rok do roku|II kwartał 2026: +15,8% rok do roku" }
  - { x: "Francja", y: 15.7, tip: "Francja|III kwartał 2026: +15,7% rok do roku|II kwartał 2026: +10,3% rok do roku" }
  - { x: "Finlandia", y: 12.0, tip: "Finlandia|III kwartał 2026: +12,0% rok do roku|II kwartał 2026: −3,1% rok do roku" }
  - { x: "Dania", y: 11.3, tip: "Dania|III kwartał 2026: +11,3% rok do roku|II kwartał 2026: +26,3% rok do roku" }
  - { x: "Malta", y: 10.9, tip: "Malta|III kwartał 2026: +10,9% rok do roku|II kwartał 2026: +9,5% rok do roku" }
  - { x: "Chorwacja", y: 10.3, tip: "Chorwacja|III kwartał 2026: +10,3% rok do roku|II kwartał 2026: +7,2% rok do roku" }
  - { x: "Irlandia", y: 8.6, tip: "Irlandia|III kwartał 2026: +8,6% rok do roku|II kwartał 2026: −24,1% rok do roku" }
  - { x: "Łotwa", y: 7.7, tip: "Łotwa|III kwartał 2026: +7,7% rok do roku|II kwartał 2026: +6,4% rok do roku" }
  - { x: "Szwecja", y: 7.7, tip: "Szwecja|III kwartał 2026: +7,7% rok do roku|II kwartał 2026: +27,2% rok do roku" }
  - { x: "Estonia", y: 7.5, tip: "Estonia|III kwartał 2026: +7,5% rok do roku|II kwartał 2026: +9,8% rok do roku" }
  - { x: "Czechy", y: 7.3, tip: "Czechy|III kwartał 2026: +7,3% rok do roku|II kwartał 2026: +11,2% rok do roku" }
  - { x: "Słowacja", y: 6.4, tip: "Słowacja|III kwartał 2026: +6,4% rok do roku|II kwartał 2026: −4,9% rok do roku" }
  - { x: "Holandia", y: 5.3, tip: "Holandia|III kwartał 2026: +5,3% rok do roku|II kwartał 2026: +4,8% rok do roku" }
  - { x: "Węgry", y: 5.1, tip: "Węgry|III kwartał 2026: +5,1% rok do roku|II kwartał 2026: +6,2% rok do roku" }
  - { x: "Niemcy", y: 3.5, tip: "Niemcy|III kwartał 2026: +3,5% rok do roku|II kwartał 2026: −1,2% rok do roku" }
  - { x: "Unia Europejska", y: 2.2, color: "grey", label: "+2%", tip: "Unia Europejska|III kwartał 2026: +2,2% rok do roku|II kwartał 2026: +2,5% rok do roku" }
  - { x: "Hiszpania", y: 2.1, tip: "Hiszpania|III kwartał 2026: +2,1% rok do roku|II kwartał 2026: −5,6% rok do roku" }
  - { x: "Belgia", y: 0.4, tip: "Belgia|III kwartał 2026: +0,4% rok do roku|II kwartał 2026: +10,7% rok do roku" }
  - { x: "Włochy", y: 0.2, tip: "Włochy|III kwartał 2026: +0,2% rok do roku|II kwartał 2026: +2,6% rok do roku" }
  - { x: "Cypr", y: -0.8, tip: "Cypr|III kwartał 2026: −0,8% rok do roku|II kwartał 2026: −6,9% rok do roku" }
  - { x: "Portugalia", y: -2.9, tip: "Portugalia|III kwartał 2026: −2,9% rok do roku|II kwartał 2026: +3,0% rok do roku" }
  - { x: "Słowenia", y: -3.6, tip: "Słowenia|III kwartał 2026: −3,6% rok do roku|II kwartał 2026: −5,4% rok do roku" }
  - { x: "Austria", y: -5.7, tip: "Austria|III kwartał 2026: −5,7% rok do roku|II kwartał 2026: −4,7% rok do roku" }
  - { x: "Grecja", y: -7.4, tip: "Grecja|III kwartał 2026: −7,4% rok do roku|II kwartał 2026: +1,0% rok do roku" }
  - { x: "Polska", y: -9.1, color: "teal", label: "−9%", tip: "Polska|III kwartał 2026: −9,1% rok do roku|II kwartał 2026: −9,0% rok do roku" }
  - { x: "Luksemburg", y: -20.6, tip: "Luksemburg|III kwartał 2026: −20,6% rok do roku|II kwartał 2026: −27,2% rok do roku" }
  - { x: "Bułgaria", y: -31.1, tip: "Bułgaria|III kwartał 2026: −31,1% rok do roku|II kwartał 2026: −8,9% rok do roku" }
  - { x: "Rumunia", y: -32.1, label: "−32%", tip: "Rumunia|III kwartał 2026: −32,1% rok do roku|II kwartał 2026: +17,9% rok do roku" }
```

## Firmy zamyka się na przełomie miesiąca, a najmocniej na przełomie roku

W zwykłym miesiącu ostatni dzień roboczy przynosi około 1,9 tys. zamknięć, cztery razy więcej niż przeciętny dzień. W grudniu jest ich 4,3 tys. Piętnaście dni od 27 grudnia do 10 stycznia zbiera średnio 12% zamknięć z całego roku.

```wykres
type: bars
id: przelom-roku
alt: Zamknięcia firm w dniach roboczych wokół przełomu roku. Ostatni dzień roboczy grudnia to średnio 4325 wniosków.
caption: Przełom roku. Średnia liczba wniosków o zamknięcie w siedmiu ostatnich i siedmiu pierwszych dniach roboczych, lata 2013–2026.
color: rust-light
height: 220
min: 0
max: 4600
points:
  - { y: 601, tip: "7. od końca dzień roboczy grudnia|Średnio 601 zamknięć|Najwięcej: 984" }
  - { y: 567, tip: "6. od końca dzień roboczy grudnia|Średnio 567 zamknięć|Najwięcej: 840" }
  - { y: 675, tip: "5. od końca dzień roboczy grudnia|Średnio 675 zamknięć|Najwięcej: 1 295" }
  - { y: 664, tip: "4. od końca dzień roboczy grudnia|Średnio 664 zamknięć|Najwięcej: 1 857" }
  - { y: 1533, tip: "3. od końca dzień roboczy grudnia|Średnio 1 533 zamknięć|Najwięcej: 2 552" }
  - { y: 2396, tip: "2. od końca dzień roboczy grudnia|Średnio 2 396 zamknięć|Najwięcej: 3 907" }
  - { x: "ostatni", anchor: "end", y: 4325, color: "rust", label: "4 325", tip: "Ostatni dzień roboczy grudnia|Średnio 4 325 zamknięć|Najwięcej: 6 502" }
  - { x: "pierwszy", anchor: "start", y: 3587, color: "rust", tip: "Pierwszy dzień roboczy stycznia|Średnio 3 587 zamknięć|Najwięcej: 6 595" }
  - { y: 2598, tip: "2. dzień roboczy stycznia|Średnio 2 598 zamknięć|Najwięcej: 4 257" }
  - { y: 1813, tip: "3. dzień roboczy stycznia|Średnio 1 813 zamknięć|Najwięcej: 2 776" }
  - { y: 1138, tip: "4. dzień roboczy stycznia|Średnio 1 138 zamknięć|Najwięcej: 1 928" }
  - { y: 873, tip: "5. dzień roboczy stycznia|Średnio 873 zamknięć|Najwięcej: 1 566" }
  - { y: 644, tip: "6. dzień roboczy stycznia|Średnio 644 zamknięć|Najwięcej: 987" }
  - { y: 604, tip: "7. dzień roboczy stycznia|Średnio 604 zamknięć|Najwięcej: 838" }
```

```wykres
type: bars
id: przelom-miesiaca
alt: Zamknięcia firm w dniach roboczych wokół przełomu pozostałych miesięcy. Ostatni dzień roboczy to średnio 1900 wniosków.
caption: Przełom pozostałych miesięcy, w tej samej skali.
color: rust-light
height: 220
min: 0
max: 4600
points:
  - { y: 412, tip: "7. od końca dzień roboczy miesiąca|Średnio 412 zamknięć|Najwięcej: 736" }
  - { y: 415, tip: "6. od końca dzień roboczy miesiąca|Średnio 415 zamknięć|Najwięcej: 766" }
  - { y: 480, tip: "5. od końca dzień roboczy miesiąca|Średnio 480 zamknięć|Najwięcej: 778" }
  - { y: 487, tip: "4. od końca dzień roboczy miesiąca|Średnio 487 zamknięć|Najwięcej: 821" }
  - { y: 545, tip: "3. od końca dzień roboczy miesiąca|Średnio 545 zamknięć|Najwięcej: 925" }
  - { y: 709, tip: "2. od końca dzień roboczy miesiąca|Średnio 709 zamknięć|Najwięcej: 1 162" }
  - { x: "ostatni", anchor: "end", y: 1900, color: "rust", label: "1 900", tip: "Ostatni dzień roboczy miesiąca|Średnio 1 900 zamknięć|Najwięcej: 3 290" }
  - { x: "pierwszy", anchor: "start", y: 1360, color: "rust", tip: "Pierwszy dzień roboczy miesiąca|Średnio 1 360 zamknięć|Najwięcej: 2 811" }
  - { y: 817, tip: "2. dzień roboczy miesiąca|Średnio 817 zamknięć|Najwięcej: 1 346" }
  - { y: 647, tip: "3. dzień roboczy miesiąca|Średnio 647 zamknięć|Najwięcej: 1 482" }
  - { y: 567, tip: "4. dzień roboczy miesiąca|Średnio 567 zamknięć|Najwięcej: 875" }
  - { y: 515, tip: "5. dzień roboczy miesiąca|Średnio 515 zamknięć|Najwięcej: 922" }
  - { y: 466, tip: "6. dzień roboczy miesiąca|Średnio 466 zamknięć|Najwięcej: 831" }
  - { y: 450, tip: "7. dzień roboczy miesiąca|Średnio 450 zamknięć|Najwięcej: 1 514" }
```

## Co mogło zatrzymać nowe firmy

CEIDG nie pyta o powody. Można jednak sprawdzić, czy popularne wyjaśnienia pasują do tego, kiedy i gdzie spadek się zaczął. Oceny poniżej to wnioski autorów raportu.

- **Słabsza koniunktura w Europie: nie pasuje.** W całej Unii rejestracji przybywa, więc przyczyny trzeba szukać raczej w Polsce.
- **Wniosek wyłącznie przez internet: tylko listopad.** Obowiązuje od 1 listopada 2026 r. Mógł pogłębić ostatni wynik, ale spadek zaczął się siedem miesięcy wcześniej.
- **Łatwiejsza działalność bez rejestracji: pasuje częściowo.** Limit liczy się teraz za kwartał, co ułatwia dorabianie bez firmy. Zmiana działa od stycznia, a luty był jeszcze dobry.
- **Składki i demografia: pasują do trendu.** Mogą tłumaczyć powolny spadek od lat, ale nie nagłą zmianę w jednym miesiącu.
- **Obowiązkowy KSeF: pasuje w czasie.** Od 1 kwietnia 2026 r. objął kolejną, dużo szerszą grupę firm. Zbieżność dat to jeszcze nie dowód, a [najmniejsi mają ulgę do końca roku](/poradnik/limit-10000-ksef).

## Rok 2026 będzie najsłabszy od 2013 r.

Nawet gdyby grudzień był najmocniejszy z ostatnich trzynastu lat, nowych firm będzie mniej niż w pandemicznym 2020 r. Zamknięć będzie od 196 do 210 tys., czyli tyle co w 2025 r. albo trochę więcej.

```wykres
type: bars
id: nowe-firmy-rocznie
alt: Nowe działalności w kolejnych latach od 2013 do 2026. W 2020 r. było ich 263 tys., w 2026 r. będzie około 259 tys.
caption: Wnioski o założenie działalności w CEIDG. Rok 2026 to jedenaście miesięcy i typowy grudzień.
color: teal-light
min: 0
max: 340000
points:
  - { x: "2013", y: 316345, tip: "2013|316 345 nowych firm" }
  - { y: 307652, tip: "2014|307 652 nowych firm" }
  - { x: "2015", y: 295840, tip: "2015|295 840 nowych firm" }
  - { y: 285758, tip: "2016|285 758 nowych firm" }
  - { x: "2017", y: 307434, tip: "2017|307 434 nowych firm" }
  - { y: 323157, label: "323 tys.", tip: "2018|323 157 nowych firm" }
  - { x: "2019", y: 309864, tip: "2019|309 864 nowych firm" }
  - { y: 263100, label: "263 tys.", tip: "2020|263 100 nowych firm" }
  - { x: "2021", y: 296308, tip: "2021|296 308 nowych firm" }
  - { y: 309660, tip: "2022|309 660 nowych firm" }
  - { x: "2023", y: 300042, tip: "2023|300 042 nowych firm" }
  - { y: 288485, tip: "2024|288 485 nowych firm" }
  - { y: 287864, tip: "2025|287 864 nowych firm" }
  - { x: "2026", y: 259262, color: "teal", label: "259 tys.", tip: "2026, szacunek|Słaby grudzień: 256,4 tys.|Typowy grudzień: 259,3 tys.|Mocny grudzień: 262,7 tys." }
```

## Co z tego wynika przy zamykaniu firmy

- **Liczy się miesiąc, nie rok.** Składka zdrowotna jest co do zasady miesięczna i niepodzielna. Działalność prowadzona choćby jeden dzień stycznia oznacza składkę za cały styczeń. Najniższa podstawa składek społecznych zmniejsza się proporcjonalnie do liczby dni.
- **Zawieszenie trwa co najmniej 30 dni** i może być bezterminowe. To rozwiązanie na przerwę, gdy powrót jest realny. Zawieszonych jest już 881 tys. podmiotów, o 60 tys. więcej niż rok temu.
- **Wniosku lepiej nie zostawiać na ostatnią godzinę.** Na przełomie 2025 i 2026 r. CEIDG miało planową przerwę od 31 grudnia od 15:00 do 2 stycznia do 10:00.

## Na co patrzeć w 2027 r.

- **Na nowe firmy, nie na zamknięcia.** Nagłówki o rekordzie zamknięć pomijają to, że firm w rejestrze jest o 30% więcej niż w 2013 r.
- **Na styczeń i luty.** Powrót do średniej z lat 2022–2025, czyli około 26 tys. nowych firm w styczniu i 23 tys. w lutym, oznaczałby, że spadek był przejściowy.
- **Na dwa sygnały, które zmieniłyby tę ocenę:** więcej niż 58 zamknięć na 1000 firm w skali roku albo podobny spadek rejestracji w całej Unii.

## Metoda i zastrzeżenia

- Liczby to wnioski złożone w CEIDG, a nie firmy. Data wniosku może różnić się od daty zamknięcia, a jedna osoba może złożyć kilka wniosków. Dane nie obejmują spółek z KRS. Pięć miesięcy ma po jednym brakującym dniu.
- Na 1000 firm przeliczono średnią liczbę osób fizycznych z działalnością w REGON na początku i końcu roku. Dla 2026 r. użyto stanu z końca 2025 r.: 3,85 mln. Rejestr obejmuje też firmy zawieszone. Po ich odjęciu wniosek się nie zmienia, ale takie porównanie jest możliwe dopiero od 2022 r.
- Jedna miara częściowo przeczy tezie. Eurostat liczy firmy, które faktycznie przestały działać. Według niego w Polsce zniknęło w 2024 r. 13,5% jednoosobowych działalności, a rok wcześniej 10,5%. W Unii było to 11,0%. Ta miara mocno się waha, a najnowszy rok bywa korygowany.
- Kwartalne porównanie z Unią obejmuje wszystkie firmy, nie tylko jednoosobowe. Dla samych jednoosobowych działalności GUS podał w III kwartale 2026 r. spadek o 13,8%, w CEIDG wychodzi 13,5%.
- Przełom 2025 i 2026 r. zaburzyła przerwa techniczna CEIDG. Dane za grudzień ministerstwo publikuje zwykle w połowie stycznia.

## Źródła

- [Dane.gov.pl: liczba wniosków złożonych w CEIDG](https://dane.gov.pl/pl/dataset/745), dostęp 30.12.2026.
- [GUS, Bank Danych Lokalnych: podmioty gospodarki narodowej w rejestrze REGON](https://bdl.stat.gov.pl/bdl/start), dostęp 30.12.2026.
- [Eurostat: rejestracje firm, sts_rb_q](https://ec.europa.eu/eurostat/databrowser/view/sts_rb_q/default/table), dostęp 30.12.2026.
- [Eurostat: demografia firm według formy prawnej, bd_l_form](https://ec.europa.eu/eurostat/databrowser/view/bd_l_form/default/table), dostęp 30.12.2026.
- [Ustawa o świadczeniach opieki zdrowotnej, tekst jednolity Dz.U. 2025 poz. 1461, art. 79 ust. 2](https://api.sejm.gov.pl/eli/acts/DU/2025/1461/text.pdf), dostęp 30.12.2026.
- [Ustawa o systemie ubezpieczeń społecznych, tekst jednolity Dz.U. 2026 poz. 1474, art. 18 ust. 9](https://api.sejm.gov.pl/eli/acts/DU/2026/1474/text.pdf), dostęp 30.12.2026.
- [Prawo przedsiębiorców, tekst jednolity Dz.U. 2026 poz. 1484, art. 5 i art. 23](https://api.sejm.gov.pl/eli/acts/DU/2026/1484/text.pdf), dostęp 30.12.2026.
- [Zmiana ustawy o CEIDG, Dz.U. 2026 poz. 507, art. 16](https://api.sejm.gov.pl/eli/acts/DU/2026/507/text.pdf), dostęp 30.12.2026.
- [Ustawa o VAT, tekst jednolity Dz.U. 2026 poz. 1263, art. 145l i art. 145m](https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf), dostęp 30.12.2026.
- [Manager+: zawieszone działalności gospodarcze według GUS](https://managerplus.pl/zawieszone-dzialalnosci-gospodarcze-polska-gus-62506), dostęp 30.12.2026.
- [Życie Regionu: przerwa techniczna CEIDG na przełomie roku](https://zycieregionu.com.pl/2025/12/30/ogolnopolska-przerwa-techniczna-w-funkcjonowaniu-ceidg-na-przelomie-roku/), dostęp 30.12.2026.

_To informacja ogólna, nie porada prawna ani podatkowa._
