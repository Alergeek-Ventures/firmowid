---
title: "Jak połączyć Firmowid z KSeF: krok po kroku"
description: "Połączenie Firmowida z KSeF Profilem Zaufanym, certyfikatem albo tokenem, ze zrzutem ekranu przy każdym kroku. Trwa kilka minut."
published: 2026-11-18
updated: 2027-01-02
category: faktury-i-ksef
---

Połączenie robi się raz i zajmuje kilka minut. Masz trzy sposoby: Profil Zaufany, własny certyfikat KSeF albo token. Jeśli nie masz jeszcze certyfikatu, wybierz Profil Zaufany, bo wtedy certyfikat powstaje sam.

## Przy rejestracji albo później

Połączenie z KSeF to jeden z pierwszych kroków zakładania firmy w Firmowidzie, zaraz po podaniu NIP-u. Możesz połączyć się tam Profilem Zaufanym albo certyfikatem KSeF. Możesz też kliknąć **Zrobię to później**, dokończyć rejestrację i połączyć KSeF w aplikacji, w dowolnym momencie. Ta strona opisuje właśnie tę drugą drogę.

Bez połączenia z KSeF Firmowid działa, ale nie wystawi faktury dla firmy i nie pobierze faktur kosztowych. Do czasu połączenia możesz przygotować szkice faktur.

**Co trzeba mieć:** rolę administratora w Firmowidzie i dostęp do KSeF dla NIP-u firmy. W jednoosobowej działalności masz go z urzędu, a w spółce zależy od uprawnień ([dostęp do KSeF w JDG i dla biura księgowego](/poradnik/dostep-do-ksef-jdg-i-ksiegowa)).

## Krok 1. Otwórz ustawienia KSeF

W menu, w części „Firma”, kliknij **KSeF**. Status pokaże „Niepołączono z KSeF”, a pod nim trzy zakładki z metodami: „Profil Zaufany”, „Certyfikat KSeF” i „Token”.

![Pasek boczny z pozycją KSeF i formularz łączenia z trzema zakładkami](/images/guides/pomoc/ksef-1-ustawienia.webp)

## Sposób A: Profil Zaufany (polecany)

**Krok 2.** Na zakładce „Profil Zaufany” kliknij **Pobierz wniosek**. Na dysk trafi plik `wniosek.xml` z NIP-em Twojej firmy. Od pobrania masz 10 minut na podpisanie i wgranie pliku.

![Krok „Pobierz wniosek”](/images/guides/pomoc/ksef-2-pobierz-wniosek.webp)

**Krok 3.** Kliknij link **Profilem Zaufanym**. Otworzy się podpis.gov.pl. Wgraj tam pobrany plik i podpisz go Profilem Zaufanym (podpis kwalifikowany też zadziała). Zapisz podpisany plik.

![Link do podpisu na podpis.gov.pl](/images/guides/pomoc/ksef-3-podpisz.webp)

**Krok 4.** Wróć do Firmowida, kliknij **Dodaj podpisany plik (.xml)**, wskaż podpisany plik i kliknij **Wyślij plik**. Jeśli minęło więcej niż 10 minut, zobaczysz komunikat, że KSeF przyjmuje wniosek tylko przez 10 minut od pobrania. Pobierz wtedy nowy wniosek i podpisz go jeszcze raz.

![Pole na podpisany plik i przycisk „Wyślij plik”](/images/guides/pomoc/ksef-4-wgraj.webp)

Resztę Firmowid robi sam. Uwierzytelnia się w KSeF Twoim podpisem, składa wniosek o certyfikat i go odbiera. W tym czasie zobaczysz kolejno „Trwa uwierzytelnianie w KSeF.”, „Trwa przygotowanie wniosku o certyfikat.” i „KSeF wystawia certyfikat.”.

## Sposób B: własny certyfikat KSeF

Wygeneruj w Aplikacji Podatnika KSeF certyfikat o przeznaczeniu „Uwierzytelnienie w systemie KSeF”. Na zakładce **Certyfikat KSeF** dodaj dwa pliki (`.crt` i `.key`), wpisz hasło do klucza prywatnego i kliknij **Wyślij certyfikat**. Pliki muszą być w formacie tekstowym (PEM). Różnice między typami certyfikatów: [certyfikat KSeF typu 1 i 2](/poradnik/certyfikat-ksef-typ-1-i-2).

![Zakładka „Certyfikat KSeF”](/images/guides/pomoc/ksef-5a-certyfikat.webp)

## Sposób C: token

Wygeneruj w Aplikacji Podatnika KSeF token z uprawnieniami do wystawiania i przeglądania faktur. Na zakładce **Token** wklej go i kliknij **Połącz z KSeF**. Firmowid sprawdzi, czy NIP w tokenie zgadza się z NIP-em firmy.

Token wygenerowany przed 1 stycznia 2027 r. jest ważny do 30 listopada 2027 r., a późniejszy przez 90 dni albo przez okres wybrany przy generowaniu, najwyżej 365 dni ([rozporządzenie z 21 grudnia 2026 r., Dz.U. poz. 1771](https://dziennikustaw.gov.pl/DU/2026/1771)). Datę wygaśnięcia zobaczysz w ustawieniach. Token nie odnawia się sam, więc przejdź wcześniej na certyfikat. W tym celu rozłącz KSeF i połącz go ponownie Profilem Zaufanym. Między rozłączeniem a ponownym połączeniem nie wyślesz faktur do KSeF.

![Zakładka „Token” z ostrzeżeniem, że token nie odnawia się sam](/images/guides/pomoc/ksef-5b-token.webp)

## Krok 5. Sprawdź, czy działa

Status zmieni się na **Połączono z KSeF**. Pod nim zobaczysz „Typ autoryzacji”, „Data wygaśnięcia”, „Ostatnie pobranie faktur kosztowych” i wiersz „Tryb offline24”, a niżej przyciski „Rozłącz” i „Pobierz faktury z KSeF”. Od tej chwili możesz wystawiać faktury, a Firmowid pobiera z KSeF faktury od 1 lutego 2026 r. i potem co 2 godziny ([Pobieranie faktur z KSeF](/pomoc/pobieranie-faktur-z-ksef)).

![Status „Połączono z KSeF”, typ autoryzacji i data wygaśnięcia](/images/guides/pomoc/ksef-6-polaczono.webp)

Gdy po wysłaniu certyfikatu albo tokenu KSeF akurat nie działa, nie musisz nic powtarzać. Firmowid ponawia połączenie co 5 minut przez około dobę. Jeśli przez ten czas się nie uda, zobaczysz „Nie udało się połączyć z KSeF. Spróbuj ponownie.” i połączysz się od nowa.

## Odnowienie i rozłączenie

- Certyfikat, któremu zostało mniej niż 30 dni, Firmowid odnawia sam w nocy. Token się nie odnawia.
- Przed końcem ważności w Skrzynce pojawia się „Token KSeF wygasa…” albo „Certyfikat KSeF wygasa…” z datą.
- Gdy dostęp wygaśnie, w Skrzynce, w części „Do naprawy”, pojawi się „KSeF nie pobiera faktur” z dopiskiem „Dostęp wygasł” i przyciskiem „Odnów”. Do czasu ponownego połączenia fakturę dla firmy zapiszesz tylko jako szkic, a nowe faktury kosztowe nie będą pobierane.
- **Rozłącz** wymaga potwierdzenia w oknie „Potwierdź rozłączenie”. Usuwa zapisane dane dostępowe i zatrzymuje pobieranie faktur. Faktury pobrane wcześniej zostają.

## Tryb offline24

Przy połączeniu certyfikatem w wierszu „Tryb offline24” jest przycisk „Włącz”. Firmowid pobiera wtedy z KSeF certyfikat Offline. Faktura trafia do nabywcy od razu, a do KSeF do następnego dnia roboczego, także gdy KSeF nie działa. Przy połączeniu tokenem trybu offline24 nie włączysz ([tryb offline w KSeF](/poradnik/tryb-offline-ksef)).

Zobacz też: [Faktury z wysyłką do KSeF](/ksef) · [Pierwsza faktura w KSeF krok po kroku](/poradnik/pierwsza-faktura-ksef)
