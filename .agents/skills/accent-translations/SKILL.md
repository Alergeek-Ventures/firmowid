---
name: accent-translations
description: Write Polish and Ukrainian translations into Accent so translation CI passes. Use when translations must reach Accent, when mix translations.check or the CI translation export fails, or when a Gettext plural error appears.
---

# Accent Translations

How translated text reaches a green build: English source in code, Polish and
Ukrainian values written into Accent, and CI exporting the current Accent catalog,
validating it against the POT and marking it with the commit SHA. On `main`, CI
publishes that validated catalog as `<sha>.tar.gz` in the `translation-snapshots`
GitHub release, which the deployment build installs.

For how to *write* source msgids, contexts, and placeholders, see
`user-facing-text`. For secret handling rules, see `infisical-secrets`.

## Rules

1. **Never upload the extracted POT to Accent, and never run `accent sync` or
   `accent sync --add-translations`.** It maps translations onto the English
   single-plural shape and permanently destroys Polish's third form, which
   Accent cannot recreate, and it removes every key missing from the uploaded
   file, also with `sync_type=passive`. The only way to add a key is
   `scripts/accent_add.exs` (step 3): never call `/sync` or `/add-translations`
   yourself, because two agents who upload the same export delete each other's
   keys. The one exception is the repair below.
2. **Models write the translations; the user's own copy wins.** English
   (msgids), Polish and Ukrainian are written by you or your subagents. When the
   user supplies wording (e.g. in the task or a design), use it verbatim. Do not
   use Accent's built-in machine translation (Google Translate, DeepL): write
   the values yourself so terminology and tone stay consistent.
3. **Always write all three Polish plural slots**, non-empty, even when slot 1
   and slot 2 hold the same value, which is correct for nouns like `%{count}
   dni`. A two-slot entry is always wrong.
4. **Change an existing value with `correctTranslation`, then verify** by
   re-reading the record and exporting. Import endpoints accept uploads and leave
   records empty.
5. **Write the values before CI needs them.** Every CI run exports the current
   Accent catalog and fails when a POT entry lacks a Polish or Ukrainian value.
   A published `main` snapshot is immutable: it never changes for its commit.

## Polish plural forms

| Slot | Counts | Example (`%{count} employee`) |
| --- | --- | --- |
| `msgstr[0]` | exactly 1 | `%{count} pracownik` |
| `msgstr[1]` | 2–4, 22–24, … (not teens) | `%{count} pracownicy` |
| `msgstr[2]` | 0, 5+, 12–14, 25+ | `%{count} pracowników` |

A correct entry keeps the placeholder in every slot, and the three values need
not differ: the paucal and genitive-plural forms are identical for some nouns.
`mix translations.check` requires the slot keys to be exactly `[0, 1, 2]`, every
value non-empty, and placeholders preserved per slot.

```po
msgid "%{count} bank account"
msgid_plural "%{count} bank accounts"
msgstr[0] "%{count} konto bankowe"
msgstr[1] "%{count} konta bankowe"
msgstr[2] "%{count} kont bankowych"
```

## Ukrainian plural forms

Ukrainian also has three forms, with a different rule: slot 0 for counts ending
in 1 except 11 (1, 21, 31…), slot 1 for counts ending in 2–4 except 12–14, slot 2
for the rest (`%{count} рахунок`, `%{count} рахунки`, `%{count} рахунків`). The
same checks apply to `priv/gettext/uk/LC_MESSAGES/default.po`.

## Credential

Use the write-capable developer credential from Infisical: environment `dev`,
path `/dev`. It can read, export and write translations; it cannot add languages.

```sh
ACCENT_KEY=$(infisical secrets get ACCENT_API_KEY \
  --domain https://infisical.alergeek.me --env=dev --path="/dev" --plain)
```

Never print it or write it into a tracked file; unset it after use.

## Procedure

Write the translations (step 3) before pushing, or rerun CI afterwards: the PR's
translation job exports whatever Accent holds when it runs.

### 1. Extract the English source and commit

```sh
mix gettext.extract
```

Read the `priv/gettext/default.pot` diff and note every new msgid, its context,
its placeholders, and whether it is plural.

### 2. Write the Polish and Ukrainian text

- If the user gave wording (in the task, a design or the message), use it as is
  for that language and translate only the rest.
- Otherwise write the Polish and Ukrainian yourself. Open the code where the
  string renders to judge context and length; keep labels as short as the
  English and as the space allows.
- Reuse the terms the app already uses (search `priv/gettext/default.pot` and
  the current Accent export): one concept, one term, in every language. Polish
  addresses the user informally ("Twoja firma"), Ukrainian politely with
  lowercase "ви/ваш"; Ukrainian uses ’ and «», keeps KSeF, NIP and PLN, and
  calls an invoice «фактура».
- Take proper names and domain terms from official sources (see
  `user-facing-text`).
- Write all three plural forms for counts 1, 2–4 and 5+ in both languages.

### 3. Add the new keys to Accent

List the new entries in a JSON file outside the repository, each with both
languages. Plural values are the forms for slots 0, 1 and 2:

```json
[
  { "msgid": "Yearly", "msgctxt": "billing period", "pl": "Rocznie", "uk": "Щороку" },
  {
    "msgid": "%{count} bank account",
    "msgid_plural": "%{count} bank accounts",
    "pl": ["%{count} konto bankowe", "%{count} konta bankowe", "%{count} kont bankowych"],
    "uk": ["%{count} рахунок", "%{count} рахунки", "%{count} рахунків"]
  }
]
```

```sh
elixir scripts/accent_add.exs /tmp/entries.json
```

- The script takes the write key from Infisical itself (see Credential) or from
  `ACCENT_API_KEY`. In a sandbox run it inside `devenv shell --`.
- It checks the entries against `priv/gettext/default.pot` and CI's rules, takes
  the lock, adds the missing keys to Accent's own English export, checks with
  `/sync/peek` that nothing but the new keys would change, syncs, and checks that
  no earlier key disappeared. Then, without the lock, it writes the values and
  checks them in a fresh export.
- It is done only when it prints `Accent holds N entries in pl and uk.` After any
  error, fix the cause and run it again with the same file: it adds only what is
  missing.
- The lock is the ref `refs/locks/accent` in the repository, so it works between
  machines; you need push access. While another run holds it, the script waits up
  to 15 minutes, so give the command a timeout of 20. A run that was killed, or got
  no answer to its sync, leaves the lock behind; the next run takes it over once
  it is 10 minutes old. Do not delete the ref yourself.
- It refuses a key that already has another value. When that value really should
  change, change it as below.

To change the value of an existing key, find its record (read-only GraphQL query;
contexts appear in the key as `msgid.__CONTEXT__<context>`, plural slots as
`msgid.[0]`) and write the new text:

```graphql
mutation {
  correctTranslation(id: "TRANSLATION_RECORD_ID", text: "Wartość po polsku") {
    errors
    translation {
      id
      correctedText
    }
  }
}
```

`correctTranslation` sets the final text; `updateTranslation` only proposes. A key
that may not write gets `correctTranslation: null` without an error. Re-read the
record: `correctedText` must be non-empty; `isTranslated: true` with empty
`correctedText` counts as untranslated.

Do not use the panel's PO import, `/add-translations`, or `--add-translations`.
Uploading a patched file with the panel's sync button is a different operation
and is only for the repair in
[Damaged plural forms](references/damaged-plurals.md).

Call the API with `curl`; Accent rejects some HTTP clients with 403 before
checking the key.

### 4. Verify in CI

Push and let the CI translation job verify: it exports the current Accent
catalog, projects it onto the POT and validates Polish and Ukrainian, failing on
the first missing value, context, plural form or placeholder. Do not run
`mix check` or Dialyzer locally for this. To inspect one catalog locally,
`ACCENT_API_KEY="$ACCENT_KEY" mix translations.fetch --latest` runs the same
export and validation.

### 5. Rerun CI

- Use **Re-run all jobs**. **Re-run failed jobs** reuses the successful
  translation job and its old PO artifact, so the Gettext job downloads the same
  stale catalog and fails identically.
- The translation job feeds `Build and Test`, the Gettext, Dialyzer and Docker
  jobs, so refreshing only one is not enough.

## Failure modes

| Symptom | Cause | Fix |
| --- | --- | --- |
| `POT/PO identity mismatch ... missing from PO: N` or `missing Ukrainian translation` in the CI translation job | Accent has no value for a new source string | Add it with `scripts/accent_add.exs` (step 3), then **Re-run all jobs** |
| `No published translation snapshot for <sha>` in a deployment build or `mix translations.fetch` | The commit is not on `main`, or its CI did not publish (e.g. a Dependabot push) | Use `mix translations.fetch --latest` locally; production deploys with the next `main` commit |
| `Gettext.PluralFormError: plural form 2 is required for locale "pl"` during compile, extraction, or tests | Accent holds only two forms for that string | See [Damaged plural forms](references/damaged-plurals.md) |
| `missing Polish translation in default: "<msgid>"` | The Accent record exists but is empty, for example after an interrupted run | Run `scripts/accent_add.exs` with that key (step 3) |
| HTTP 401 on a write | A read-only credential was used | Use the Infisical `dev` `/dev` credential |

## Damaged plural forms

A sync can remove Polish's third plural form, and Accent cannot recreate it. The
only recovery is exporting the file, patching the damaged entries, and uploading
it back, which replaces the whole document and is dangerous: never do it without
reading [the procedure](references/damaged-plurals.md) first.