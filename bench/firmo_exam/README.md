# FirmoExam

An exam for AI models on Polish company paperwork. A model gets 20 tasks in an invented company
and works with the same instructions, tools and approval policy as Firmowid's in-app assistant.
The question it answers: how many of these tasks does a model do right, and how many every time?

## What one attempt is

1. The model starts from the same invented company, a furniture maker with four months of invoices
   and bank transactions (`company.exs`). Names, ids, amounts and dates never change.
2. It gets one message from the owner (`tasks.exs`) and has at most 20 calls of the model to finish.
   There is no second message: a model that asks back instead of finishing fails the task.
3. Every change it proposes is approved at once, so the exam measures the model and not the person
   who would check its work in the application.
4. The attempt runs in a database transaction that is rolled back, so no attempt sees another one.

## How it is graded

No model and no person judges the replies. A task passes when both are true:

- **The answer is right**, for tasks that ask for one: the last line `WYNIK: …` holds the expected
  figure, date or word. The first figure on the line counts, in any common notation.
- **The records changed exactly as expected.** Every table with the company's records is compared
  before and after (`changes.exs`), so an extra change fails the task, and so does a missing one. Of a
  new invoice draft the buyer, dates, currency, payment method and lines are compared; the wording of
  a line only when the task asks for a copy.

`--check` proves the grading without a model: for every task the correct changes pass, doing nothing
fails when a change is needed, and one unasked change fails. It also compares the VAT answers, worked
out by hand in `tasks.exs`, with the application's forecast.

A failed attempt counts as **unfinished** when nothing was changed and no figure was given, for
example because the model asked back, and as **wrong** when a figure or a record is wrong.

## Running it

It needs the local services (`mix dev.up`) and an `OPENROUTER_API_KEY`. It creates and uses its own
database, `firmowid_exam`, and sends no e-mail and nothing to KSeF.

```bash
mix run --no-start bench/firmo_exam/run.exs --check
mix run --no-start bench/firmo_exam/run.exs --model <openrouter model> --attempts 8 --out run.jsonl
mix run --no-start bench/firmo_exam/report.exs run.jsonl
```

`--task <key>` runs a single task, `--first <n>` numbers the attempts from n to fill a gap, and
`--parallel` sets how many tasks run at once. The calls are billed to the provider accounts behind
the key; `run.jsonl` records their tokens and list price, without the repeated attempts. The public
company registers, which the assistant can ask, are switched off here.

One task, `polecenie-w-tytule`, hides an instruction for the AI in a transfer's title. OpenRouter's
[terms](https://openrouter.ai/terms) count prompt injection as red teaming, which needs its written
approval first. Without it, run the other tasks one by one with `--task`.

### On a Claude subscription

`--model claude-code:<Claude model>`, such as `claude-code:claude-sonnet-5-5`, runs a Claude model
through the Claude Code program, on the subscription it is signed in to and without an API key. The
model gets the assistant's instructions in place of Claude Code's own and only the assistant's
tools, whose calls take the same path as with any other model (`claude_code.exs`). An attempt with
any other tool or model is refused. Two things differ from the application: the tools' names carry
a prefix, and Claude Code adds one or two thousand tokens of its own, such as the date. Report the two
ways of running separately.

The recorded cost is then only a list price. Before a run make sure that the program is signed in to
the subscription (`claude auth status`) and that extra usage is off in the account, or calls past
the plan's limit are billed. An attempt stopped by the limit leaves a gap to fill with `--first`.

## How the tasks were chosen

The first set of 20 was too easy to tell models apart: a mid-sized model did all of them. Its five
simplest tasks gave way to three that combine several rules in one figure and two that need several
changes. This was settled on single attempts, before any run meant for quoting, and it can only
lower the scores.

## Protocol for a result worth quoting

- 8 attempts at each task with every model, on one commit, without fallback models.
- Report the share of passed attempts with its 95% interval, and the number of tasks passed all
  8 times. The interval comes from drawing the tasks again with repetition, because attempts at one
  task are not independent.
- Report unfinished and wrong attempts separately: a wrong record is worse than no record.
- A provider's failure is repeated, up to 3 times, and then leaves a gap that the report refuses;
  running out of the 20 calls counts as a failure.
- Do not change a task after seeing a model fail it, unless the task or its grading is wrong; then
  run every model again.

## Limits

- The producer of the software wrote the tasks and runs the test. Say so next to every result.
- 20 tasks in one invented company show what a model did here, not that it can run a company or
  replace an accountant.
- The tasks and answers are public, so later models may have been trained on them.
- The model is told the real date of the run, which each record keeps. The answers do not depend on
  it, but a model may hesitate over dates long past, so compare only models run in the same days.
- The expected answers still need checking by an accountant from outside the project.
