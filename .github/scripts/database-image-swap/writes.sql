-- The writes a running application makes after the swap: inserts, updates and deletes through the indexes.
INSERT INTO organizations (id, name, nip)
SELECT md5('orgw' || i)::uuid, 'Kowalski Nowy ' || i, lpad((i * 31)::text, 10, '0') FROM generate_series(1, 200) AS i;
UPDATE organizations SET name = name || ' Zmieniona' WHERE id IN (SELECT md5('org' || i)::uuid FROM generate_series(1, 200) AS i);
DELETE FROM organizations WHERE id IN (SELECT md5('org' || i)::uuid FROM generate_series(201, 300) AS i);
INSERT INTO transactions (id, organization_id, debtor_name, creditor_name, remittance_information_unstructured, transaction_currency)
SELECT md5('txw' || i)::uuid, md5('org1')::uuid, 'Nowy płatnik ' || i, 'Nowy odbiorca ' || i, 'Faktura korygująca KOR/' || i, 'PLN'
FROM generate_series(1, 300) AS i;
UPDATE transactions SET remittance_information_unstructured = 'Zmieniony tytuł ' || remittance_information_unstructured
WHERE id IN (SELECT md5('tx' || i)::uuid FROM generate_series(1, 300) AS i);
INSERT INTO users (id, email) SELECT md5('userw' || i)::uuid, 'nowa' || i || '@example.test' FROM generate_series(1, 100) AS i;
INSERT INTO users (id, email) VALUES (md5('dup')::uuid, 'OSOBA1@example.TEST') ON CONFLICT (email) DO NOTHING;
SELECT 'users after writes', count(*) FROM users;
