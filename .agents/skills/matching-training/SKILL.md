---
name: matching-training
description: Use when retraining or changing the model that matches invoices to bank transactions, adding or removing one of its features, changing the automatic threshold, or when asked why matching misses or wrongly links some kind of payment.
---

# Training the matching model

A logistic regression scores each pair of an invoice and a transaction. From
the automatic threshold the pair is linked without asking, unless
`Matching.Certainty` finds a contradiction; from
`RecommendationThresholds.high_threshold/0` the inbox proposes it.

| What                                 | Where, under `lib/firmowid/invoicing/matching/` |
| ------------------------------------ | ----------------------------------------------- |
| Features, for matching and training  | `parametrized_result.ex`                        |
| Weights and the automatic threshold  | `model.json`, compiled into the application     |
| What a database teaches (the labels) | `training/decisions.ex`                         |
| Folds, threshold, right and wrong    | `training/evaluation.ex`                        |

`mix matching.train` is the only way to train. It labels nothing by hand: links
that stood and pairs people refused are the labels.

## When

- A feature changed. The weights belong to the features they were trained with, so
  both change in one commit.
- A kind of payment is missed or wrongly linked, and people have decided about it
  dozens of times since the last training.
- Not for a single wrong pair. Read its features first: a contradiction no score
  should outweigh belongs in `Certainty`, a wrong value in `parametrized_result.ex`.

## The data

Having access to data is not permission to use it. There are two permissions, and
the owner gives both:

- **To learn from** (`--learn-from`): the weights, the bias and any choice of a
  feature made by looking at results.
- **To check on** (`--check-on`): a company held out entirely, which tells how the
  model does where it has not learned.

A check can only stop a change or raise the threshold. Changing the features after
a check and checking again is learning from it: do it once at most, and tell the
owner that you did.

Which organizations gave which permission is private and never written in this
repository. The list is on the page "Dane do uczenia modelu dopasowań" of the
team's wiki; without access to it, ask the owner. The seeds only prove that the
command works; their weights are worthless.

1. The copy holds the allowed organizations only, limited at the source. Delete
   anything else you find in it before you use it.
2. Keep the copy outside the repository, in a directory only you can read, and
   restore it to a database of its own on the same host.
3. **Never start the application against it** (`mix dev.up`, `mix phx.server`,
   `iex -S mix`). The copy holds waiting jobs, which would send e-mails and
   invoices to KSeF. The training task starts none and only reads.
4. A copy older than your branch lacks columns the code reads. Migrate it without
   starting the application:

   ```bash
   devenv shell -- mix run --no-start -e '
     Application.ensure_all_started(:ash_postgres)
     Firmowid.Repo.start_link(url: "<url of the copy>")
     Ecto.Migrator.run(Firmowid.Repo, :up, all: true)'
   ```

5. Payments in a foreign currency are converted with the rates the copy holds, or
   those of the nearest day it has. Do not judge a model by such pairs alone.
6. Delete the copy when the work is done.

## Steps

1. Report first, without changing anything:

   ```bash
   devenv shell -- mix matching.train --learn-from <id> --database-url <url of the copy>
   ```

   "By invoice" and "newest" (fitted to the older invoices, judged by the newest
   fifth) tell how the model does in the companies it learned from. With two or more,
   as long as the others still have both matches and wrong pairs, "by organization"
   fits it to the others and judges it by the one left out: that is
   how it does in a company it has never seen.

2. Open the listed wrong pairs in the copy. A pair that a person would call a match
   is a wrong label: find why `decisions.ex` produced it before you trust the
   report. A copy of the same invoice or transfer is one no model can tell apart.
   "Unsafe" pairs are wrong ones above the threshold of the model in use. They are
   linked whenever the right pair is not there yet, although "linked" shows none:
   tell the owner what they are. A trained model has none by construction, so compare
   its "worst wrong" and the right pairs it links.
3. For a new feature, compare the report with and without it. Keep the feature only
   when it helps by invoice, in the newest decisions and by organization, if the
   report has it, and ask why it would hold in any company. Before you remove or
   rename a feature, save the report: the model in use cannot score without it.
4. When the features are settled, run it once more with `--check-on <id>`. The rows
   "checked" tell how the model does where it learned nothing. When neither they nor
   "by organization" are there, tell the owner that nobody measured that. If the
   checked company gets worse, drop the change. A listed wrong pair marked "checked"
   may show a wrong label too, but correcting anything because of it is the one
   round of learning from a check.
5. Write the weights with the same command and `--write`: without `--check-on` the
   threshold would ignore the checked company's wrong pairs. Then run the tests of
   `lib/firmowid/invoicing`. A test that fails shows a pair the model now decides
   differently: decide whether the test or the model is right.

## Before a weight changes

- A wrong automatic link is the costly mistake: it spoils matching and is hard to
  undo. When in doubt, link less: keep the weights in use when the new ones need a
  threshold that leaves fewer right pairs linked.
- "linked" shows no wrong pair by construction: the threshold is set above the
  worst one, those of the checked companies included. What tells a good model is how
  many right pairs are still linked at its own threshold, against the model in use at
  its own, and how far "worst wrong" stays below each.
- "best first", "proposed" and "linked" are not worse than those of the model in
  use, for each kind: `card`, `cost` and `sales`. The model in use may have learned
  from some of the same decisions, so its numbers flatter it.
- Scores moved, so check what is compared with a fixed number:
  `RecommendationThresholds`, `@uploaded_invoice_link_threshold` in
  `invoice_matching.ex` and the prompt of `history_reconciliation.ex`.
- The automatic threshold comes from the report: above the worst wrong pair, with a
  margin. The one in use belongs to the old weights and tells nothing about new ones,
  whose scores are on another scale. When the new one is lower, show the owner both
  models side by side, each at its own threshold: right pairs linked, wrong pairs
  linked and the worst wrong pair. Do not lower it by hand to link more.

## What never goes to the repository

It is public. The weights, the bias and the threshold may be committed. Never
commit, or write in a pull request, a commit message or a task: the copy or any
part of it, record ids, labelled pairs, the report, or counts and rates measured
on production. The pull request says "evaluated on held-out real decisions,
numbers shared privately", never which or how many companies were used, and the
owner gets the numbers in the conversation.
