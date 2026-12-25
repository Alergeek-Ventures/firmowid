-- Deterministic made-up rows, the same in every arm.
INSERT INTO organizations (id, name, nip)
SELECT md5('org' || i)::uuid,
       (ARRAY['Kowalski','Nowak','Wiśniewski','Wójcik','Zażółć','Gęślą','Jaźń','Łódzka','Świętokrzyska','Żuraw','Acme','Firma','Trans','Agro','Elektro'])[1 + (i % 15)]
         || ' ' || (ARRAY['Sp. z o.o.','S.A.','Usługi','Handel','Transport','Biuro','Serwis'])[1 + (i % 7)] || ' ' || i,
       lpad(((i::bigint * 7919) % 10000000000)::text, 10, '0')
FROM generate_series(1, 20000) AS i;

INSERT INTO users (id, email)
SELECT md5('user' || i)::uuid, 'Osoba' || i || '@Example.test' FROM generate_series(1, 5000) AS i;

INSERT INTO counterparties (id, organization_id, full_name, given_name, surname, tax_id, email, display_name)
SELECT md5('cp' || i)::uuid, md5('org' || (1 + i % 50))::uuid,
       (ARRAY['Jan','Anna','Paweł','Łucja','Żaneta','Świętosław'])[1 + (i % 6)] || ' ' ||
         (ARRAY['Kowalski','Nowak','Wiśniewska','Wójcik','Zażółć','Gęślą','Jaźń'])[1 + (i % 7)],
       (ARRAY['Jan','Anna','Paweł','Łucja','Żaneta','Świętosław'])[1 + (i % 6)],
       (ARRAY['Kowalski','Nowak','Wiśniewska','Wójcik','Zażółć','Gęślą','Jaźń'])[1 + (i % 7)],
       lpad(((i::bigint * 7919) % 10000000000)::text, 10, '0'),
       'kontakt' || i || '@example.test',
       (ARRAY['Hurtownia','Biuro rachunkowe','Warsztat','Sklep','Kancelaria'])[1 + (i % 5)] || ' nr ' || i
FROM generate_series(1, 20000) AS i;

INSERT INTO transactions (id, organization_id, debtor_name, creditor_name, remittance_information_unstructured, transaction_currency)
SELECT md5('tx' || i)::uuid, md5('org' || (1 + i % 50))::uuid,
       (ARRAY['Kowalski','Nowak','Acme','Budmex','Żabka'])[1 + (i % 5)] || ' ' || (i % 97),
       (ARRAY['Urząd','Hurtownia','Trans','Agro','Łódzka'])[1 + (i % 5)] || ' ' || (i % 89),
       (ARRAY['Faktura FV/','Zapłata za fakturę ','Przelew własny ','Wynagrodzenie za ','Zwrot kaucji '])[1 + (i % 5)] || i || '/2026',
       (ARRAY['PLN','EUR','USD'])[1 + (i % 3)]
FROM generate_series(1, 30000) AS i;

INSERT INTO assistant_notes (id, text)
SELECT md5('note' || i)::uuid,
       (ARRAY['Podatek dochodowy za miesiąc ','Zaliczka na podatek VAT ','Termin płatności faktury ','Urlop pracownika w tygodniu ','Kurs waluty z dnia '])[1 + (i % 5)] || i
FROM generate_series(1, 5000) AS i;

ANALYZE;
