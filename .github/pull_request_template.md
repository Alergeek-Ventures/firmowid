<!--
Po polsku, przed „Szczegółami” najwyżej jeden ekran. Usuń komentarze i to, co nie dotyczy zmiany.
Repozytorium jest publiczne: tylko zmyślone dane.
Etykieta merge scheduled: zacznij od terminu, powodu i tego, kto lub co zmerguje.
-->

**Co się zmieniło dla użytkownika albo zespołu.** Jedno, dwa zdania: co przeszkadzało i jak jest teraz.

<!--
Zrzuty, gdy zmienia się to, co widać: ten sam ekran i dane. Nowy ekran ma tylko „Po”, usunięty tylko „Przed”.
gh --attach nie działa z tokenem agenta. Z katalogu z kompletem obrazów (i niczym więcej):
  tree=$(for f in *.png; do printf '100644 blob %s\t%s\n' "$(git -C <repo> hash-object -w "$PWD/$f")" "$f"; done | git -C <repo> mktree) &&
  commit=$(git -C <repo> commit-tree "$tree" -m "docs: add screenshots") &&
  git -C <repo> push origin "$commit:refs/heads/screenshots/<nazwa>"
Każde wgranie ma nową <nazwę>: fir-123, potem fir-123-2. Gałęzi nie usuwaj, bo opis straci obrazy.
-->

| Przed                                                                                                   | Po                                                                                                   |
| ------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| ![Co widać](https://raw.githubusercontent.com/Alergeek-Ventures/firmowid/screenshots/<nazwa>/przed.png) | ![Co widać](https://raw.githubusercontent.com/Alergeek-Ventures/firmowid/screenshots/<nazwa>/po.png) |

<!-- Stany, które zmiana dodaje lub zmienia (pusty, błąd, telefon…), podpisane na jednym obrazie. -->

![Stany](https://raw.githubusercontent.com/Alergeek-Ventures/firmowid/screenshots/<nazwa>/stany.png)

**Ryzyko:** dotknięta ścieżka krytyczna, co może pójść źle i czego nie sprawdzono, albo „brak”.

**Decyzja:** o co pytasz człowieka i co polecasz. Bez pytania usuń tę linię.

<details>
<summary>Szczegóły</summary>

Przyczyna, sprawdzenie i założenia, w punktach.

</details>

Refs: FIR-000
