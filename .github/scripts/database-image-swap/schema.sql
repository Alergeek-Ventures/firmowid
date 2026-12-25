-- The extensions the application's migrations create (20260412150546_baseline_schema_extensions_1.exs:131-133,
-- 20260720124305_add_leave_requests.exs:11) and four of its seven bm25 indexes, with the DDL of the migrations.
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "citext";
CREATE EXTENSION IF NOT EXISTS "btree_gist";
CREATE EXTENSION IF NOT EXISTS pg_search;

CREATE TABLE organizations (id uuid PRIMARY KEY, name text NOT NULL, nip text);
CREATE TABLE users (id uuid PRIMARY KEY, email citext NOT NULL);
CREATE UNIQUE INDEX users_unique_email_index ON users (email);
CREATE TABLE counterparties (
  id uuid PRIMARY KEY, organization_id uuid NOT NULL, full_name text, given_name text, surname text,
  tax_id text, email text, display_name text
);
CREATE INDEX counterparties_name_index ON counterparties (organization_id, full_name);
CREATE TABLE transactions (
  id uuid PRIMARY KEY, organization_id uuid NOT NULL, debtor_name text, creditor_name text,
  remittance_information_unstructured text, transaction_currency text
);
CREATE TABLE assistant_notes (id uuid PRIMARY KEY, text text NOT NULL);

CREATE INDEX IF NOT EXISTS organizations_search_idx
ON organizations
USING bm25 (id, name, nip)
WITH (key_field='id', text_fields='{
  "name": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 4, "prefix_only": false}},
  "nip": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 10, "prefix_only": true}}
}');

CREATE INDEX counterparties_search_idx
ON counterparties
USING bm25 (id, full_name, given_name, surname, tax_id, email, display_name)
WITH (key_field='id', text_fields='{
  "full_name": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 4, "prefix_only": false}},
  "given_name": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 4, "prefix_only": false}},
  "surname": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 4, "prefix_only": false}},
  "tax_id": {"tokenizer": {"type": "keyword"}},
  "email": {"tokenizer": {"type": "default"}},
  "display_name": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 4, "prefix_only": false}}
}');

CREATE INDEX transactions_search_idx
ON transactions
USING bm25 (id, debtor_name, creditor_name, remittance_information_unstructured, transaction_currency)
WITH (key_field='id', text_fields='{
  "debtor_name": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 3, "prefix_only": false}},
  "creditor_name": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 3, "prefix_only": false}},
  "remittance_information_unstructured": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 3, "prefix_only": false}},
  "transaction_currency": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 3, "prefix_only": false}}
}');

CREATE INDEX assistant_notes_search_idx
ON assistant_notes
USING bm25 (id, text)
WITH (key_field='id', text_fields='{
  "text": {"tokenizer": {"type": "ngram", "min_gram": 3, "max_gram": 4, "prefix_only": false}}
}');
