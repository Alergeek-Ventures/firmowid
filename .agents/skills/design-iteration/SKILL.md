---
name: design-iteration
description: Use when exploring a new solution, preparing prototypes or variants of a screen or flow, iterating on a design with the user in rounds, or working on Doop, the design canvas. Covers where each round happens (a feature canvas on Doop, then the app), choosing fidelity, presenting variants, the handoff to code and carrying decisions into the design docs.
---

# Design iteration

Every new solution starts from the design system and the product, then gets
explored in rounds until the user picks a direction. Exploration happens on a
Doop canvas first, composed from the design system's components; the final,
interactive prototype is built in the app.

In this repository this skill decides the process: how rounds run, where they
are shown and how decisions are kept. From the impeccable skill take the craft
rules (layout, hierarchy, copy, critique, polish), not its own choice pages,
briefs or DESIGN.md replacement. The design system stays; a new solution builds
on it.

## Before the first round

- Read `PRODUCT.md` and the parts of `DESIGN.md` the screen touches, and open
  the storybook at `/development/storybook` to see the primitives you will
  compose and their variants.
- Write down, in a few lines for the user: the problem, who has it (owner or
  employee, desk or phone), what they must see or do, and the constraints
  (KSeF, statutory rules, existing flows). Ask only what these files and the
  code cannot answer.
- Look at the current screen in the running app, if one exists. A redesign
  starts from what is there.
- When the screen or a component is re-reviewed, `git grep -n "TODO(design-review)"`
  lists the provisional decisions waiting for the designer's call there.

## Rounds

Each round answers one question, such as "how should the month close be
structured" or "which of these two tables reads faster". Name the question
when you present the round.

- An exploring round has 3 to 5 variants that differ in structure: layout,
  order of information, flow, what is primary. Colour or spacing tweaks of one
  layout are not separate variants.
- A refining round works on the variants marked keep or change, often a
  single one, and changes details, states and behaviour; a change verdict
  says what to fix.
- Show all variants of a round in one place where the user can compare them,
  never as loose files sent one at a time.
- Use realistic, made-up Polish data in the shape the product really has (long
  counterparty names, many invoices, empty months, amounts in PLN). Never use
  production data.
- Keep text to what the user of the screen would read. No explanatory
  paragraphs inside a variant; put your reasoning in one line per variant in
  the message.
- Before showing a round, critique it yourself with impeccable and fix what
  looks generic or noisy.
- Ask the user for a verdict per variant (keep, change, drop) and for the
  direction: on track, refine, or rethink. On "rethink", change the structure,
  not the polish. On "refine", narrow to the variants marked keep or change.

## Fidelity

Fidelity is a choice made per round, not a fixed stage. Pick the lowest one
that answers the round's question and say which one you chose:

- **Structure:** boxes, real labels and real data shapes, no styling decisions,
  on the feature canvas. For flows, information order and big pivots, where
  code would slow the turn.
- **Composed:** the library's components arranged as the real screen on the
  feature canvas. For choosing between directions that already work
  structurally.
- **Real:** the running app with real behaviour (loading, errors, empty states,
  phone width). For interaction, motion and the final decision.

Even at low fidelity, use the components the design system has, simplified if
needed, instead of drawing new ones. A lower fidelity has fewer details, not
different components.

## On Doop

Doop is the team's self-hosted design canvas at https://doop.alergeek.cloud. Use
it through Doop's MCP tools. If they are not available in your session, say so
instead of improvising, for example with static HTML files or screenshots of
mock-ups.

- **The library canvas** holds static components generated from the code,
  one per story in `storybook/components/`. `mix doop.sync` writes them and
  `mix doop.check` verifies that they match the app's render pixel for pixel
  in every combination it renders (the defaults, each prop value alone, small
  cross-products of them, and a changed text), at the checked width. Nobody
  edits the library canvas by hand, and you add nothing to it. An automation
  that syncs it after every change on `main` is planned but not running yet,
  so the library can be behind `main`.
- Both tasks take `--canvas CANVAS_ID`; the check also needs Chromium and
  writes `Doop check: <Name>` frames on that canvas. Do not run them against
  the library canvas: they are for the sync automation, and for testing a
  story on a scratch canvas.
- **One canvas per feature.** Compose the screens there from library
  components (`<doop-use>`), with the variants of a round side by side as
  frames named `A – short idea`, `B – …`.
- **Proposals.** Anything the system lacks is drawn as a local component named
  `Proposal/<Name>` on the feature canvas. It never goes into the library. Say
  in the round which proposals a variant needs, so they get built in code if
  the direction wins.
- **An existing primitive missing from the library** (no story yet, or a
  story not synced yet) is not a proposal and is not redrawn as one. If it has
  no story, add the story in code so the sync brings it, and say so in the
  round. Until it is in the library, draw it locally as `Existing/<Name>`,
  named after the real component, so the handoff maps it to that component
  instead of a new one.
- Use the DESIGN.md tokens for any colour, size or radius you set by hand.
- Give the user the link to the feature canvas and the frames to compare.

## Handoff to code

Once the user accepts a frame:

- `mix doop.heex FRAME_ID` turns its library instances into HEEx calls of the
  real components. It marks every other instance, such as a proposal or an
  `Existing/` stand-in, as not a design-system component. It needs `DOOP_KEY`,
  a Doop agent key, in the Mix environment; `DOOP_URL` is optional, defaults to
  https://doop.alergeek.cloud and must point at the Doop instance your MCP tools
  use.
- The printed HEEx carries the stories' sample values. Adapt form fields, ids,
  names and the like when you paste it into the real screen: it is a starting
  point, not final code.
- `Existing/<Name>` stand-ins become calls of the components they name.
- Proposals become real components in code: a primitive with its story and
  DESIGN.md row (see "Carrying decisions into the system"), or a component in
  the feature when only it uses one.
- The final, interactive prototype is built in code, on the running app, never
  on Doop.

## In the app

Build the chosen direction with the real primitives and seed data.

- While more than one variant is still in play, render them on a
  development-only page under `/development`, like
  `FirmowidWeb.Development.Views.InboxScenarios`, with the variant in the URL
  and a switch between them.
- Give the user a link to the running page and screenshots of each variant and
  state (empty, many items, error, phone), placed next to each other in the
  message so they can be compared without switching.
- When the decision is made, keep the chosen variant in the feature and remove
  the others and their development page.

## Carrying decisions into the system

- The design system grows only through code. A new or changed primitive, its
  story in `storybook/components/<name>.story.exs` (the convention is in
  `FirmowidWeb.Development.Doop`) and its DESIGN.md row go in the same commit
  (AGENTS.md, "Design and UI work"). The sync carries it to Doop's library.
- If the user's feedback stated a rule that applies beyond this screen, add it
  to DESIGN.md.
- If the rounds settled something durable about users or the product, update
  PRODUCT.md.
- A new solution that only this feature uses stays in the feature. Not every
  prototype has to change the design system.
