---
name: assistant-knowledge
description: Check and correct the in-app assistant's knowledge files (priv/assistant/skills) after the application changed. Use when a PR changes what a customer sees, for the weekly check, when asked whether the assistant describes the application correctly, and when writing or editing one of these files.
---

# The assistant's knowledge files

The assistant in the application reads `priv/assistant/skills/*.md` before it
answers a customer and repeats what they say as fact. A wrong sentence does
more harm than a missing one. The files are written from code, and each lists
that code in `sources` in its front matter.

A PR that changes what a customer sees corrects the files that name the changed
code; see "In your PR". Once a week an automation on the coordinator starts a
separate run, the "Weekly check", for the rest: code no file names, and what the
PRs missed.

## In your PR

List the files that name the code your branch changes, each with the source that
matched:

```bash
git diff --name-only --no-renames --merge-base origin/main | grep -rF -f - priv/assistant/skills
```

In those files correct every sentence your change makes wrong, in the same PR and
by the "Rules for the text". When it makes none wrong, leave them as they are.

The test of the files (`lib/firmowid/assistant/skills_test.exs`) fails when an
operation was added, renamed or removed, or a file from `sources` is gone: then
correct the files whatever the command lists.

## Weekly check

The git ref `refs/assistant-knowledge/checked` on `origin` is the last commit of
`main` the files were checked against. It moves only at the end, so a check that
failed is repeated by the next one. A moved ref is the proof that a check was
completed, also when it found nothing to correct.

1. Fetch, then look for an open PR of this check
   (`gh pr list --head docs/assistant-knowledge`):

   ```bash
   git fetch origin main +refs/assistant-knowledge/checked:refs/assistant-knowledge/checked
   ```

   - **Open and in the merge queue:** stop here, because a push would throw it
     out, and leave the rest to the next check.
   - **Open:** continue on its branch, rebased onto `origin/main`, and add to its
     table.
   - **None:** start the branch anew. In a sandbox with one checkout, as on the
     coordinator, run `git switch -C docs/assistant-knowledge origin/main`. It
     drops what a broken check left there: first stash uncommitted changes, and
     put unpushed commits on a branch of their own to take over what still holds.
     Elsewhere create a worktree and work in the directory it prints. Skip the
     hooks, which would build and start the whole application: the check only
     reads code and edits text. If a merged PR left its worktree and local branch
     behind, remove them first (`wt remove -D docs/assistant-knowledge`).

     ```bash
     wt switch --yes --no-hooks --create docs/assistant-knowledge --base origin/main
     ```

2. In that checkout fetch the Polish translations, which are not in git, and see
   what changed. CI publishes the translations a few minutes after a merge; until
   then the export takes those of the previous commit.

   ```bash
   head=$(git rev-parse origin/main)
   devenv shell -- elixir scripts/accent.exs export --version "$head" --fallback-version "$(git rev-parse origin/main~1)" > /dev/null 2>&1 &&
     .agents/skills/assistant-knowledge/changed.sh refs/assistant-knowledge/checked "$head"
   ```

   No output means that the export failed. Run both again, and stop the check if
   it fails again: a checkout used before still has the old translations. Note
   the commit in `head`, which step 8 needs. A file with nothing under it needs
   no action in step 3.

3. For every file with changed sources read the diff of its sources and correct each sentence
   the change made wrong. Start from what a customer sees differently (a
   button, a label, a rule, a number, who may do it), then search **all** the
   files for it: one fact is often stated in several sections and files.
4. Go through the code no file names. Most of it changes nothing a customer
   would ask about. When it does, correct the files, describe a new feature, and
   add the source.
5. Look at the texts not found. Most are inflected („Kategorię”) or name a
   section or a template („Kup plan Mini”), and stay. The others were renamed in the application or in Accent:
   find the current text.
6. Have the edited files checked by an agent on another model than yours, with
   the brief below. Judge its findings against the code.
7. When a file changed, commit (`docs(assistant): …`), push, and open a PR with a
   table: what the file said, what it says now, and the `path:line` that decides.
   Merge it as AGENTS.md says; the texts state what the code does, so they hold
   no decision of the owner. CI runs the test of the files, so there is no need
   to run it. Once CI is green, confirm that the PR is in the merge queue
   (`isInMergeQueue`): auto-merge alone has left green PRs outside it, and then
   the GraphQL mutation `enqueuePullRequest` adds them. A feature PR may correct
   the same file meanwhile: on a conflict keep its text and add only what it
   lacks. When nothing was wrong, open no PR.
8. Move the ref to the commit from step 2, not to a newer one:

   ```bash
   git push origin "${head:?}:refs/assistant-knowledge/checked"
   ```

   Never force it, and never push with an empty `head`, which would delete the
   ref. A rejected push means that another check has moved the ref further: leave
   it there.

If the code looks wrong rather than the text, describe what the code does and
create a Kaneo task for the defect.

## Rules for the text

- The running code decides, not comments, guides in `priv/guides` or tool
  descriptions. For "the application does not do X" search for X under several
  names first.
- Correct or delete; never soften a wrong sentence into a vague one. Leave
  correct sentences as they are, so the diff shows only what changed.
- Plain Polish, full sentences with a named subject, at most two facts in a
  bullet. Outside „Jak odpowiadać” use no word a customer does not know.
- Write what a customer would ask about, not every state of the screen.
- Keep the section headings. About 2000 words in a file, 2200 at most by `wc -w`, because
  the assistant reads it whole: for a longer addition cut what matters least.
  When you edit a file that already has more than 2200, leave it shorter than on
  `origin/main`, even if still over the limit: merge repeated facts first, then
  drop what customers are least likely to ask about.
- „Jak odpowiadać” names only operations the assistant has. In
  `lib/firmowid/ai_tools.ex`, scripts call `(@shared -- @not_in_scripts) ++
  @script_only`; the direct tools are `@shared ++ @assistant_and_mcp ++ @assistant_only`. A write is
  always a direct tool and waits for the user's approval on a card. Name only
  fields the operation returns (`select` and `load` of the tool in its domain
  module).
- No data of real customers, as everywhere in this repository.

## Brief for the second agent

```text
You check knowledge files that the in-app assistant of Firmowid (Polish
invoicing and company management) repeats to paying customers as fact. Another
agent has just edited them; assume the edits contain errors and find them.
Read only: do not edit, commit or start anything.

Checkout: <path>. Read .agents/skills/assistant-knowledge/SKILL.md, "Rules for
the text", then `git diff <last commit before the edits> -- priv/assistant/skills`.

1. For every added or changed sentence open the code that decides it: number,
   role, path, button, label, order, "only", "does not".
2. In the edited files, look for sentences that contradict the changed ones or
   that the same code changes made wrong: <commits or range>.
3. Polish labels are msgstr in priv/gettext/pl/LC_MESSAGES/default.po; find the
   msgid and the place in lib/firmowid_web that shows it.

Reply with a table: file, sentence, what the code does, path:line. List only
what is wrong, then what you could not settle.
```
