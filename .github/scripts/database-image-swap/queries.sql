-- The shapes Firmowid.Preparations.ParadeDBSearch builds: "column &&& term" joined by OR over the
-- configured columns, sorted by pdb.score(id) when the read is not paginated. Each count has the
-- answer of a plain ILIKE beside it where the two must agree.
\echo == Q1 organizations, conjunction, by score
SELECT id, round(pdb.score(id)::numeric, 3) FROM organizations WHERE (name &&& 'kowal' OR nip &&& 'kowal') ORDER BY pdb.score(id) DESC, id LIMIT 40;
\echo == Q2 organizations count / ilike
SELECT count(*) FROM organizations WHERE (name &&& 'kowal' OR nip &&& 'kowal');
SELECT count(*) FROM organizations WHERE name ILIKE '%kowal%';
\echo == Q3 tax number prefix / like
SELECT count(*) FROM organizations WHERE (name &&& '0000' OR nip &&& '0000');
SELECT count(*) FROM organizations WHERE nip LIKE '0000%' OR name LIKE '%0000%';
\echo == Q4 diacritics: lower, upper, folded
SELECT count(*) FROM organizations WHERE name &&& 'zażółć';
SELECT count(*) FROM organizations WHERE name &&& 'ZAŻÓŁĆ';
SELECT count(*) FROM organizations WHERE name &&& 'zazolc';
SELECT count(*) FROM organizations WHERE name &&& 'święto';
\echo == Q5 disjunction
SELECT count(*) FROM organizations WHERE name ||| 'kowal nowak';
\echo == Q6 counterparties inside one tenant; keyword and default tokenizers
SELECT count(*) FROM counterparties WHERE organization_id = md5('org1')::uuid AND (full_name &&& 'nowak' OR given_name &&& 'nowak' OR surname &&& 'nowak' OR tax_id &&& 'nowak' OR email &&& 'nowak' OR display_name &&& 'nowak');
SELECT count(*) FROM counterparties WHERE tax_id &&& '0000007919';
SELECT count(*) FROM counterparties WHERE tax_id &&& '00000079';
SELECT count(*) FROM counterparties WHERE email &&& 'example';
SELECT count(*) FROM counterparties WHERE email &&& 'kontakt17@example.test';
\echo == Q7 transactions by score
SELECT id, round(pdb.score(id)::numeric, 3) FROM transactions WHERE (debtor_name &&& 'faktur' OR creditor_name &&& 'faktur' OR remittance_information_unstructured &&& 'faktur' OR transaction_currency &&& 'faktur') ORDER BY pdb.score(id) DESC, id LIMIT 40;
SELECT count(*) FROM transactions WHERE (debtor_name &&& 'faktur' OR creditor_name &&& 'faktur' OR remittance_information_unstructured &&& 'faktur' OR transaction_currency &&& 'faktur');
SELECT count(*) FROM transactions WHERE remittance_information_unstructured ILIKE '%faktur%';
SELECT count(*) FROM transactions WHERE transaction_currency &&& 'eur';
\echo == Q8 notes
SELECT count(*) FROM assistant_notes WHERE text &&& 'podatek';
SELECT count(*) FROM assistant_notes WHERE text ILIKE '%podatek%';
\echo == Q9 paginated shape: no score, sorted by a column
SELECT id FROM organizations WHERE (name &&& 'trans' OR nip &&& 'trans') ORDER BY name, id LIMIT 20;
\echo == Q10 short and special terms
SELECT count(*) FROM organizations WHERE name &&& 'sp. z o.o.';
SELECT count(*) FROM organizations WHERE name &&& 'a';
SELECT count(*) FROM organizations WHERE name &&& '"';
SELECT count(*) FROM organizations WHERE name &&& 'kowalski sp';
\echo == Q11 bound parameter in an unnamed statement, as the application sends it
SELECT count(*) FROM organizations WHERE (name &&& $1::text OR nip &&& $1::text) \bind 'nowak' \g
\echo == Q12 rows the writes add or change (zero before them)
SELECT count(*) FROM organizations WHERE name &&& 'zmieniona';
SELECT count(*) FROM organizations WHERE name ILIKE '%zmieniona%';
SELECT count(*) FROM organizations WHERE name &&& 'nowy';
SELECT count(*) FROM transactions WHERE remittance_information_unstructured &&& 'koryguj';
SELECT count(*) FROM transactions WHERE remittance_information_unstructured ILIKE '%koryguj%';
\echo == Q13 citext unique index and row counts
SELECT count(*) FROM users WHERE email = 'osoba17@example.test';
SELECT count(*) FROM organizations;
SELECT count(*) FROM transactions;
