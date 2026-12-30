---
title: "Tryb offline w KSeF: co zrobić, gdy nie możesz wysłać faktury"
meta_title: "Tryb offline w KSeF: co robić, gdy nie wyślesz faktury"
description: "Tryb offline24, niedostępność i awaria KSeF: kiedy wolno wystawić fakturę poza systemem, do kiedy ją dosłać i jak robi to Firmowid. Stan na grudzień 2026."
published: 2026-11-06
updated: 2026-12-30
category: ksef-w-praktyce
read_next:
  - certyfikat-ksef-typ-1-i-2
  - kod-qr-na-fakturze-ksef
  - kary-ksef-2027
---

KSeF działa wyłącznie online, więc ustawa o VAT przewiduje, co zrobić, gdy w biurze nie ma internetu, zawiedzie program do faktur albo nie działa sam system. Faktury odbiera się przez KSeF od 1 lutego 2026 r., a większość przedsiębiorców wystawia je w nim od 1 kwietnia 2026 r. Najmniejsze firmy, z fakturami do [10 000 zł brutto miesięcznie](/poradnik/limit-10000-ksef), robią to od 1 stycznia 2027 r. Wszystkie terminy podaje poradnik [co to jest KSeF i e-faktura](/poradnik/co-to-jest-ksef-i-e-faktura).

## Tryb offline24

Tryb offline24 opisuje art. 106nda ustawy o VAT. Fakturę wystawia się poza KSeF i wysyła do systemu najpóźniej w następnym dniu roboczym po dniu wystawienia. Z trybu offline24 możesz skorzystać z dowolnego powodu po swojej stronie i nie musisz go nigdzie zgłaszać.

## Gdy nie działa sam KSeF

Inne terminy obowiązują, gdy nie działa sam KSeF, a Ministerstwo Finansów ogłosi niedostępność systemu w Biuletynie Informacji Publicznej. Faktury wystawione w czasie przerwy trzeba dosłać do KSeF najpóźniej w następnym dniu roboczym po jej zakończeniu. Jeśli w tym czasie MF ogłosi jeszcze awarię KSeF, termin wydłuża się do 7 dni roboczych od jej zakończenia. Przy awarii całkowitej, o której ministerstwo informuje w radiu, telewizji i prasie, faktur do KSeF się nie dosyła.

![Cztery sytuacje i terminy dosłania faktury do KSeF. Tryb offline24: następny dzień roboczy po dniu wystawienia. Niedostępność ogłoszona w BIP: następny dzień roboczy po zakończeniu przerwy. Awaria KSeF: 7 dni roboczych od zakończenia. Awaria całkowita: faktur się nie dosyła.](/images/guides/tryb-offline-ksef-terminy-dosylania-faktur.webp)
_Terminy według Ministerstwa Finansów, stan na listopad 2026._

## Kiedy faktura w KSeF jest offline?

Wtedy, gdy do systemu trafia później niż w dniu, który wystawca wpisał jako datę wystawienia. Nie trzeba niczego zaznaczać. Ministerstwo opisuje to tak: „Jeżeli zrobisz to dopiero następnego dnia, system potraktuje ją jako fakturę wystawioną w trybie offline24”.

| Data w polu P_1 a dzień wysyłki | Tryb      | Data wystawienia |
| ------------------------------- | --------- | ---------------- |
| Ten sam dzień                   | online    | dzień wysyłki    |
| Wysyłka później                 | offline24 | data z pola P_1  |
| Data z przyszłości              | brak      | plik odrzucony   |

Podręcznik KSeF 2.0 pokazuje to na przykładzie: w polu P_1 jest 2 lutego 2026 r., plik trafia do systemu 3 lutego i tego dnia dostaje numer KSeF. MF rozstrzyga: „Fakturę uznaje się za wystawioną w trybie offline24”, z datą wystawienia 2 lutego.

## Która data jest datą wystawienia faktury offline?

Data z pola P_1. Typowy przypadek z forów biur rachunkowych: w polu P_1 jest 2 marca 2026 r., a numer KSeF został nadany 3 marca. Podręcznik odpowiada, że w takim przypadku „datą jej wystawienia będzie data z pola P_1”.

Dla nabywcy liczy się druga data. W odpowiedziach MF czytamy: „Zgodnie z ogólną zasadą fakturę ustrukturyzowaną uznaje się za otrzymaną w dniu przydzielenia numeru KSeF”. Nabywca, który kieruje się datą wystawienia z wizualizacji, może więc odliczyć VAT za wcześnie, gdy faktura trafiła do KSeF dopiero w następnym miesiącu.

| Data        | Skąd                      | Dla kogo ważna |
| ----------- | ------------------------- | -------------- |
| Wystawienia | pole P_1                  | sprzedawca     |
| Otrzymania  | dzień nadania numeru KSeF | nabywca        |

## Faktura wysłana po terminie

System jej nie odrzuca. Podręcznik stwierdza: „Przesłanką odrzucenia pliku XML przez system nie jest jednak wskazanie w polu P_1 daty wcześniejszej niż data przesłania pliku XML do KSeF”. KSeF przyjmie więc także fakturę z datą wystawienia 9 lutego przesłaną 27 lutego.

Przyjęcie pliku nie znaczy, że termin został dotrzymany. W trybie offline24 jest nim następny dzień roboczy po dniu wystawienia, a sankcje za jego przekroczenie opisuje tekst [kary za KSeF](/poradnik/kary-ksef-2027).

## Czy faktura offline ma numer KSeF?

Dopiero po przesłaniu do systemu. Do tego czasu faktura wydana nabywcy ma dwa kody QR z napisami „OFFLINE” i „CERTYFIKAT”, a po nadaniu numeru jeden kod z numerem KSeF.

## Tryb offline24 w Firmowidzie

Większość programów pozwala ponowić wysyłkę faktury, której nie udało się przesłać. Po powrocie internetu trzeba to zrobić przed upływem terminu.

[Firmowid](/ksef) dosyła takie faktury sam. Tryb offline24 włącza administrator w ustawieniach KSeF, o ile firma jest połączona z systemem Profilem Zaufanym albo certyfikatem. Przy połączeniu tokenem tryb nie jest dostępny. [Certyfikatu typu 2](/poradnik/certyfikat-ksef-typ-1-i-2) nie zamawiasz w Aplikacji Podatnika KSeF, bo Firmowid pobiera go z KSeF sam i odnawia, gdy do końca ważności zostaje najwyżej 30 dni.

Przy włączonym trybie faktura jest wystawiona od razu, ma oba kody QR i trafia e-mailem do klienta. Na jej stronie widać, do kiedy musi trafić do KSeF, czyli następny dzień roboczy po dniu wystawienia. Wysyłkę Firmowid ponawia sam, z przerwami rosnącymi do godziny, do 200 razy. Do czasu przyjęcia przez KSeF takiej faktury nie da się zmienić, usunąć, skorygować ani anulować. Gdy KSeF ją odrzuci, wysyłasz ją ponownie przyciskiem na stronie faktury. Idzie wtedy jako korekta techniczna, więc kody na egzemplarzu, który klient już ma, prowadzą do poprawionego dokumentu. W trybie offline24 wystawisz też fakturę korygującą, o ile faktura pierwotna ma już numer KSeF.

Osobnego trybu na ogłoszoną niedostępność albo awarię KSeF Firmowid nie ma. Termin widoczny przy fakturze jest zawsze terminem trybu offline24. Asystent Firmowida sprawdzi, czy Ministerstwo Finansów ogłosiło awarię albo przerwę, i poda ostatni dzień na dosłanie faktury z daną datą wystawienia.

## Najczęstsze pytania

![Cztery zasady dla faktury wystawionej offline: internet nie jest potrzebny w chwili wystawienia, datą wystawienia jest data z pola P_1, podatnik VAT odbiera fakturę przez KSeF, a konsument i kontrahent zagraniczny dostają ją z kodami QR OFFLINE i CERTYFIKAT. Korektę wystawia się po nadaniu numeru KSeF.](/images/guides/faktura-offline-ksef-data-klient-korekta.webp)
_Najczęstsze pytania w skrócie._

### Czy przy trybie offline24 trzeba mieć internet w chwili wystawiania faktury?

Nie. Do KSeF wysyłasz ją później, najpóźniej w następnym dniu roboczym po dniu wystawienia.

### Jaką datę wystawienia ma taka faktura?

Datą wystawienia jest data podana na fakturze w polu P_1, nawet jeśli do KSeF trafi ona dzień później.

### Jak klient dostaje fakturę wystawioną offline?

Nabywca będący podatnikiem VAT odbiera ją przez KSeF, a datą otrzymania jest dzień nadania numeru. Konsumentowi i kontrahentowi zagranicznemu udostępnia się ją w sposób uzgodniony, a jeśli jeszcze przed wysłaniem do KSeF, to z dwoma kodami QR: „OFFLINE” i „CERTYFIKAT”.

### Czy można skorygować fakturę z trybu offline?

Tak, ale fakturę korygującą wystawia się dopiero po nadaniu fakturze pierwotnej numeru KSeF.

### Czy Firmowid wystawia faktury w trybie offline24?

Tak, gdy administrator włączy ten tryb w ustawieniach KSeF. Fakturę z kodami QR klient dostaje od razu, a Firmowid sam dosyła ją do systemu.

## Źródła

- [Ministerstwo Finansów, Podręcznik KSeF 2.0, cz. II, rozdziały 1.4 i 1.6](https://ksef.podatki.gov.pl/media/rronoxyt/podrecznik-ksef-20-cz-ii-wystawianie-i-otrzymywanie-faktur-w-ksef-06082026.pdf) (wersja z sierpnia 2026 r.), dostęp 23.11.2026.
- [Ministerstwo Finansów, Pytania i odpowiedzi KSeF 2.0](https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/), dostęp 23.11.2026.
- [Ministerstwo Finansów, „Tryb offline24”](https://ksef.podatki.gov.pl/informacje-ogolne-ksef-20/tryb-offline24/), dostęp 4.11.2026.
- [Ministerstwo Finansów, „Tryb offline – niedostępność KSeF”](https://ksef.podatki.gov.pl/informacje-ogolne-ksef-20/tryb-offline-niedostepnosc-ksef/), dostęp 4.11.2026.
