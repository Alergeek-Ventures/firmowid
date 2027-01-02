---
name: Firmowid
description: Application UI for running a small Polish company's invoices, money and team in one place.
colors:
  white: "#FFFFFF"
  black: "#000000"
  transparent: "transparent"
  grey-50: "#FAFAFA"
  grey-100: "#F5F5F5"
  grey-200: "#E4E4E4"
  grey-300: "#D1D1D1"
  grey-400: "#B7B7B7"
  grey-500: "#949494"
  grey-600: "#707070"
  grey-700: "#4E4E4E"
  grey-800: "#303030"
  grey-900: "#1A1A1A"
  grey-950: "#121212"
  rust-50: "#FEF9F7"
  rust-100: "#F0EAE6"
  rust-200: "#E6D7CE"
  rust-300: "#D5B8A8"
  rust-400: "#C39A83"
  rust-500: "#B17C5F"
  rust-600: "#9E5E3B"
  rust-700: "#8B3F13"
  rust-800: "#5E2807"
  rust-900: "#351301"
  rust-950: "#220900"
  teal-50: "#F6FBFB"
  teal-100: "#EDF5F5"
  teal-200: "#CEE6E6"
  teal-300: "#AFCCCC"
  teal-400: "#91B3B3"
  teal-500: "#749B9B"
  teal-600: "#578383"
  teal-700: "#455E5E"
  teal-800: "#2F4343"
  teal-900: "#122323"
  teal-950: "#051515"
  moss-50: "#F6FCF5"
  moss-100: "#ECF5EB"
  moss-200: "#D0E6CE"
  moss-300: "#B3C9B1"
  moss-400: "#96AD94"
  moss-500: "#7B9279"
  moss-600: "#60775E"
  moss-700: "#475E45"
  moss-800: "#2D3F2B"
  moss-900: "#152214"
  moss-950: "#0A1509"
  brick-50: "#FEF9F8"
  brick-100: "#FBF4F4"
  brick-200: "#E6CECE"
  brick-300: "#DBAEAE"
  brick-400: "#CF8F8D"
  brick-500: "#C26F6D"
  brick-600: "#B34F4C"
  brick-700: "#A22A2A"
  brick-800: "#6F1618"
  brick-900: "#400407"
  brick-950: "#2A0002"
  amber-50: "#FFF9F3"
  amber-100: "#FCEEE0"
  amber-200: "#FAD9B9"
  amber-300: "#EFBF91"
  amber-400: "#E5A45F"
  amber-500: "#D08B3D"
  amber-600: "#B4711C"
  amber-700: "#8E5400"
  amber-800: "#5B3400"
  amber-900: "#2E1801"
  amber-950: "#1B0D01"
typography:
  caps-sm:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 500
    lineHeight: "16px"
  xs:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 500
    lineHeight: "16px"
  sm:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: "20px"
  base:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: "24px"
  h5:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "18px"
    fontWeight: 500
    lineHeight: "26px"
  lg:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: "28px"
  xl:
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "23px"
    lineHeight: "28px"
  "2xl":
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "27px"
    fontWeight: 600
    lineHeight: "32px"
  "3xl":
    fontFamily: "Geist, ui-sans-serif, system-ui, sans-serif"
    fontSize: "40px"
    fontWeight: 600
    lineHeight: "48px"
    letterSpacing: "-0.5px"
rounded:
  xs: "0.125rem"
  sm: "0.25rem"
  md: "0.25rem"
  lg: "0.25rem"
  xl: "0.25rem"
  2xl: "0.25rem"
components:
  account-menu:
    rounded: "0.5rem"
  button-primary-cost:
    backgroundColor: "{colors.rust-700}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-primary-cost-hover:
    backgroundColor: "{colors.rust-800}"
  button-primary-sales:
    backgroundColor: "{colors.teal-700}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-primary-sales-hover:
    backgroundColor: "{colors.teal-800}"
  button-tertiary-cost:
    backgroundColor: "{colors.rust-200}"
    textColor: "{colors.rust-900}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-tertiary-sales:
    backgroundColor: "{colors.teal-200}"
    textColor: "{colors.teal-900}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-neutral-special:
    backgroundColor: "{colors.black}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-neutral-special-hover:
    backgroundColor: "{colors.rust-700}"
  button-neutral-secondary:
    backgroundColor: "{colors.grey-700}"
    textColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-neutral-tertiary:
    backgroundColor: "{colors.grey-200}"
    textColor: "{colors.grey-900}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-outline:
    backgroundColor: "{colors.transparent}"
    textColor: "{colors.grey-900}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-outline-hover:
    backgroundColor: "{colors.grey-200}"
  button-destructive:
    backgroundColor: "{colors.brick-200}"
    textColor: "{colors.brick-800}"
    rounded: "{rounded.sm}"
    padding: "6px 10px"
    height: "36px"
  button-small:
    rounded: "{rounded.sm}"
    padding: "6px 8px"
    height: "30px"
    typography: "{typography.sm}"
  filter-chip:
    backgroundColor: "{colors.grey-100}"
    textColor: "{colors.grey-700}"
    rounded: "9999px"
    padding: "6px 16px"
    height: "32px"
    typography: "{typography.sm}"
  filter-chip-active:
    backgroundColor: "{colors.grey-700}"
    textColor: "{colors.white}"
  input-field:
    backgroundColor: "{colors.white}"
    textColor: "{colors.grey-900}"
    rounded: "{rounded.sm}"
    padding: "6px 12px"
    typography: "{typography.base}"
  select-field:
    backgroundColor: "{colors.grey-50}"
    textColor: "{colors.grey-900}"
    rounded: "{rounded.sm}"
    padding: "6px 12px"
    typography: "{typography.base}"
  card:
    backgroundColor: "{colors.white}"
    rounded: "{rounded.sm}"
    padding: "24px"
  sidebar:
    backgroundColor: "{colors.black}"
    textColor: "{colors.white}"
    width: "256px"
  navbar:
    backgroundColor: "{colors.black}"
    textColor: "{colors.white}"
    height: "56px"
---

# Design System: Firmowid

**Scope: invoices.** The invoice document (what a customer previews, prints or downloads: the
preview, the public link, the PDF, the pro forma) is outside this file, and its styling does not
change. The invoice screens in the app keep their present look too. No rule here is a reason to
restyle either of them.

## Overview

**Creative North Star: "The Craftsman's Ledger"**

Firmowid is a well-kept account book on a craftsman's workbench. It is orderly
and dependable, but made by people for people. Surfaces are friendly rather
than clinical. The greys are true neutrals (chroma 0) on a soft grey canvas; the
warmth of the brand comes from the accents (rust, teal, moss, brick, amber) and the
type, not from tinted greys.

Components are warm and tactile, and a heavy black sidebar frames the workspace
like the spine of a ledger.

This document covers the application UI only (see Outside this file, at the end).

The app has a light theme only; there are no dark variants.

The frontmatter is the source of truth for colours, the text size scale and
radii. Its keys are the Tailwind token names (`rust-700` is `bg-rust-700`,
`sm` under typography is `text-sm`). After editing it, run `mix design.tokens`
to regenerate `assets/css/design-tokens.css`; CI fails while that file is out
of date. Fonts, spacing and animations live in `assets/css/theme.css`.

## Colors

An earthy ledger palette: two directional accents on a neutral grey field, plus
moss and brick for outcomes and amber for what is only partly done. The greys are true neutrals (chroma 0); the warmth
comes from the accents, never from the greys.

Six palettes (`grey`, `rust`, `teal`, `moss`, `brick`, `amber`) share one step naming,
50–950. The anchor steps (100, 200, 700 and the widely used ones) are the
colours the product was designed with; the other steps are spaced between them,
and 50 and 950 extend each scale (an OKLCH extrapolation) for washes and deepest text. Step
700 is the brand anchor of each palette. Use 50–300 for tints and washes,
600–950 for text and hover/active states.

### Primary
- **Burnt Rust** (`rust-700`): the colour of costs and purchases, and of who or what deals with spending and taxes (see the Two Sides rule). Cost-invoice headers and accents, cost amounts in entry tables, the `primary` buttons that keep this side (see Buttons, Rank on a screen), and cost search results. Darker steps (`rust-800`, `rust-900`) serve hover, active and the text on rust tints.
- **Rust Tint / Rust Wash** (`rust-200`, `rust-100`): pastel backgrounds for cost-side tertiary buttons, cost invoice source badges, cost amount cells and cost invoice detail headers.

### Secondary
- **Deep Sea Teal** (`teal-700`): the colour of sales and revenue, and of who or what brings money in (see the Two Sides rule). Sales-invoice accents, income rows, the `primary` buttons that keep this side (see Buttons, Rank on a screen), and date-picker selection. Deeper steps handle hover, active and text on teal tints.
- **Sea Teal Tint / Wash** (`teal-200`, `teal-100`): pastel backgrounds for sales-side tertiary buttons, sales and KSeF source badges, and income cells. `teal-100` is also the band of a pro forma's page: it announces income but is no sale, so it stays lighter than an invoice's `teal-200` band (`InvoicePage.band` with `pale`).

### Tertiary
- **Moss** (`moss-700` on `moss-200`): positive outcomes such as matched transactions and success states and buttons.
- **Brick** (`brick-700` on `brick-200`): errors, destructive actions and validation. Destructive buttons are a brick-tint fill with brick text, never a solid red block.
- **Amber** (`amber-700` on `amber-200`): something begun and still waiting for the rest, such as an invoice paid in part. Not an error (brick) and not a cost: amber is yellower and brighter than rust, which stays on the cost side. One exception: on the assistant's approval card an `amber-100` note with a triangle marks how a transfer differs from the invoice, a doubt to settle before approving, while a refusal stays brick.

### Neutral
- **Ink** (`black`): the sidebar and the phone top bar, the neutral "special" button and the back-link disc. Names of records
  and values are not black but `grey-900` (the Three Greys Rule).
- **Charcoal** (`grey-900`): headings, names of records and values on light surfaces (the Three Greys Rule).
- **Graphite** (`grey-700`): running text and descriptions (the Three Greys Rule), neutral secondary buttons, active filter chips and icon buttons.
- **Slate** (`grey-600`): labels, column headers and meta text (the Three Greys Rule): captions, counters (the number pill in bars has its own colours, see Counts in bars), help text and the date or detail that only annotates a row (4.95:1 on white). The blank stamp fields' names and step captions on the onboarding company card use it too; the field's ring stays as pale as print.
- **Pebble** (`grey-500`): placeholders, disabled states and decorative icons only. Never the colour of text that has to be read.
- **Stone Line** (`grey-200`): the default 1px border on inputs, outline buttons, and tiles and cards on a white page, the neutral tertiary fill, and outline-button hover.
- **Field Paper** (`grey-50`): select backgrounds only, so a select reads as slightly recessed paper on a white card. Text inputs stay white.
- **Canvas** (`grey-100`): the application background behind all content.
- **Surface** (`white`): cards, modals, popovers and tables.

### Named Rules
**The Three Greys Rule.** Text takes its grey from what it is. Names of records and values (amounts,
dates, identifiers) are `grey-900`, in every column of a list, not only the first. Descriptions and
running text are `grey-700`. Labels, column headers and meta are `grey-600`, and so is a value dimmed
on purpose, such as a zero in Zespół. Ledger and status colours still win, and invoice screens are
outside this rule. Toasts and page messages are an exception: their text takes the colour of their
kind, black on Info (see Toasts). Modal titles and descriptions (see Modals) are black today; that is
not decided. Among others, the counterparty column in Projekty, the identifier in Kontrahenci, category names
in Analiza and the pure black in Transakcje, Analiza amounts and Czasośledź differ today and change
when those screens are next worked on.

**The Slate for Meta Rule.** Meta text is `grey-600`, not `grey-500`. `grey-500` stays for placeholders, disabled states and decorative icons (chevrons, arrows, close crosses). A translucent grey (such as `grey-700/50`) is no better for text that has to be read. The black sidebar and top bar are the exception: their labels (such as the section label above the menu) keep their own greys.

**The Pale Idle Exception.** By the designer's decision two things stay as pale as they are today,
below the 4.5:1 contrast that text needs: the idle timers at 00:00:00, in Skrzynka (`grey-400`, its
seconds `grey-200`) and in Czasośledź (`grey-300` until the session can start), and the placeholders
of fields and search fields (today `grey-500`, `grey-400` or `grey-300`, by the field). It is
deliberate: do not darken them. Text that has to be read stays darker in the same places too:
labels, entered values, a running timer. A new field's placeholder is `grey-500` (Pebble), a search
field's `grey-400`; what a `grey-300` one takes when its screen is redesigned is not decided.

**The Anchored Accent Ramp Rule.** Each accent ramp (`rust`, `teal`, `moss`, `brick`, `amber`) keeps its most-used steps (100, 200, 700 and any step in wide use) as fixed anchors. The steps between anchors are spaced so lightness changes evenly, with no sudden jumps. New colours come from the ramp, never from a raw hex.

**The Even Ramp Rule.** The light greys follow an even lightness ramp: step sizes grow steadily from white to `grey-500` (OKLCH L 100 / 98.5 / 97.0 / 91.9 / 86.1 / 77.9 / 66.7). Do not add in-between steps (no `grey-150`); use the nearest step.

**The Canvas Rule.** Pages sit on the `grey-100` canvas and content lives on white tiles. Grey controls lying on the canvas use `grey-200`, hover `grey-300`, pressed `grey-400`, so a control never blends into the canvas.

**The Two Sides of the Ledger Rule.** Rust and teal follow the money. Rust appears only where the
subject is a cost or purchase, or names who or what deals with spending and taxes; teal only where
it is a sale or revenue, or names who or what brings money in. On an invoice-related screen, the
accent follows the invoice's side (`accent={if(@is_cost_invoice, do: "rust", else: "teal")}`). When
you see rust or teal, it tells you which side of the money you are looking at, from badges to
switches and the focused border of a field (see Focus). Never use rust or teal decoratively, and
never for a status.

For who or what, these uses are recorded; any other needs the designer's decision:

- the admin role is teal (earns the company's money);
- the accounting role is rust (costs and taxes);
- the "Ewidencja" bar in Czasośledź on phones is teal (it brings the employee their pay).

A role has the same colour on every screen, the colours of the labels in the Team table
(`neutral_badge_styles` in `management/components/roles.ex`): admin `teal-200` with `teal-700`,
accounting `rust-200` with `rust-700`, invoicing `grey-200` with `grey-900`, employee `grey-100`
with `grey-700`. The list of generated invites still shows accounting in moss and invoicing in rust
(`role_badge_styles`); it changes when next worked on.

Exceptions:

- The selection in the month and range picker is teal whatever the side, by the designer's Figma (see
  Period Picker), the year picker included.
- A search field's focused border is `teal-300` on every page, the cost side too, by the designer's
  Figma (see `search_field`).
- On the superadmin panel's step icons rust marks an expired connection, next to brick for a
  disconnected one.
- The black `special` button turns `rust-700` on hover and `rust-800` when pressed, although it
  belongs to neither side.
- The Notice toast (see Toasts) is teal: that is the kind's colour, not the sales side.

**The Neutral Action Rule.** Actions that belong to neither side (saving settings, inviting an employee, adding a project) use a neutral button, never rust or teal: the black `special`, the graphite `secondary` or the grey `tertiary`. Which one an action takes follows its rank (see Buttons, Rank on a screen). Note that `<.button variant="primary">` defaults to the rust accent in code, so a neutral action must name its variant.

**The Pastel Before Solid Rule.** Status and secondary emphasis use the tint plus deep-text pair (for example, `moss-200` with `moss-900`, the `success` badge). Solid rust and teal button fills are only for the cases in Buttons, Rank on a screen.

**Status colours.** A default for every status, by `badge` tone:

- **Green** (`success`, moss): done, paid, approved.
- **Red** (`danger`, brick): overdue, error, rejected.
- **Amber** (`partial`): begun and still waiting for the rest, such as an invoice paid in part (the owner's
  decision). What has not begun yet stays grey.
- **Grey** (`neutral`): draft, waiting, in progress, archived.

Rust and teal (`cost`, `sales`) follow the money (see the Two Sides rule) and never name a status
(the recorded exceptions are in that rule). Text always names the status; colour is never the only
sign. A departure needs the designer's consent and is then added here. Screens waiting for a
redesign take these colours when they are redesigned; invoice screens are not covered (see Scope).

Today rust also marks things the Two Sides rule does not cover: the "acting as another user" bar,
the pulsing badge and dot while files are sent, the plan badge and over-limit bar in Settings, and
the step numbers of the KSeF connection. These are not approved exceptions, and new screens don't
copy them.

## Typography

**Display Font:** Geist (with ui-sans-serif, system-ui, sans-serif)
**Body Font:** Geist (same stack)
**Wordmark Font:** Lexend (`font-logo`), for the "Firmowid" wordmark only

**Character:** One plain, compact sans for everything. Geist's narrow,
even letterforms fit more into dense tables and keep amounts, NIP numbers
and forms businesslike, while weight (medium and semibold) carries hierarchy
instead of a second family. Its tabular figures (`tabular-nums`) keep
amounts aligned in columns.
The mono stack (`font-mono`, system monospace) is only for raw identifiers a
user may compare character by character: IBANs, NIPs, OAuth scopes and URIs.

### Hierarchy
The frontmatter `typography` keys are the Tailwind text sizes; `fontSize` and
`lineHeight` become CSS tokens. The weights there are nominal: what weight a role
takes is in the "Text roles" table.

- **Page title** (`page-title`, `grey-900`, 600): the H1 of every page opened from the side menu, and of the full-screen steps without it (onboarding, the plan limit). From 768px it is 40px on a 48px line with tracking -0.5px; below 768px it is 32px on a 38px line with tracking -0.4px. Lines are balanced (`text-wrap: balance`) so a title never ends on a lone word. Onboarding uses the same title (`FirmowidWeb.Organization.Views.Index` step panels, `FirmowidWeb.Organization.Views.FirstSteps`, the `FirmowidWeb.Onboarding` steps). The `page-title` utility in `assets/css/shared.css` carries the whole spec; use it instead of repeating classes. The page's actions sit on the right, aligned to the title's bottom, 12px apart. Exception: in the company inbox, from 768px, the title with items put aside stays on one line and shrinks, with its clock, until it fits; both lists have the same size.
- **Subpage title** (`role-subpage-title`, 27/32 600): pages inside those pages (an employee, a project, a counterparty, a delegation, an integration, a transaction, a form) keep this smaller title.
- **Not the page title:** invoice pages are the exception and keep their own title (`text-3xl/tight font-bold`, 27px below 1024px). The log-in form's title and the sign-up form's first step (`FirmowidWeb.Auth.Components.AuthPage`) are not this role: they are `text-2xl` (27/32, 600) in `black`. The screens of the sign-up flow's account step (email and password) use the page title.
- **Everything below the page title** takes its size, line height and weight from one role in the "Text roles" table; that table is the only place that states them.
- **Sizes without a role:** `text-base` (16px) for form controls (text fields set it tight) and big buttons, `text-sm` (14/20) for small buttons, `text-xs` (12/16) for meta and tooltip text, and modal titles (see Modals).
- **Caps** (`text-caps-sm`, 11px, 500): on new screens, uppercase only for small section labels, the kind the app has today in the tiles beside the Skrzynka queue (such as "This month" and "Today at the company"), in the day headings in Czasośledź and as the sidebar's layer heading. The same size, not in capitals, also sets the digits of the count pill in bars (see Counts in bars). Column headers, field labels, statuses and buttons are in sentence case. So are the queue's own section headings (see Lists). Other places that use capitals today change when they are redesigned. Invoice screens keep their own headers.
- `text-xl` (23px) and `text-3xl` (40px) are larger steps. Page titles use the `page-title` style (600), not a bare `text-3xl`; big figures at 40px are set in 700.

One exception to the scale: the counter in the collapsed menu and the organization initials are 10px.

**One line height per size.** Every text size carries its line height as a token, so
`text-sm` is 14/20 with no suffix. The scale is caps-sm 11/16, xs 12/16, sm 14/20, base 16/24,
h5 18/26, lg 20/28, xl 23/28, 2xl 27/32 and 3xl 40/48 (the page title is 40/48 on desktop and
32/38 on phones). Do not write `text-sm/snug`, `text-sm/[1.35]` or a `leading-*` beside a size; the
exceptions are `leading-none` on icons, badges and fixed-height pills, row controls whose line is
their height, modal titles and descriptions (see Modals), figures, and sizes outside the scale. Today
text fields also set their 16px tight, menu items set 14px at 1.35 and the rows of the account menu
14/18. The
invoice document (preview and PDF), emails and the landing page keep their own line heights.

### Text roles
One `role-*` utility per role (`assets/css/shared.css`); use it instead of size, weight and grey classes. Colour and weight of the grey are set with zero specificity, so ledger and status colours always win. The grey gives way only to a colour class on the same element, not to a colour inherited from a parent.

| Role | Utility | Style |
| --- | --- | --- |
| Title of a subpage (see Page title above) | `role-subpage-title` | 27/32 600 grey-900 |
| Section heading on the page background | `role-section` | 20/28 600 grey-900 |
| Heading of a white tile or panel | `role-tile-title` | 18/26 500 grey-900, on every width |
| Subheading inside a card | `role-subsection` | 14/20 600 grey-900 |
| Card or list-item title | `role-card-title` | 16/24 500 grey-900 |
| Title or list heading in a dense card | `role-card-title-dense` | 14/20 500 grey-900 |
| Lead: the intro paragraph directly under a page title or greeting, and the full sentences of the Analiza first review | `role-lead` | 16/24 400, in the paragraph's own colour |
| Conversation: a question and the reply to it | `role-conversation` | 16/24 400; tables, tiles and meta lines inside a reply keep their own roles |
| Body | `role-body` | 14/20 400; no colour of its own, so give the text its grey by the Three Greys Rule |
| Secondary (meta, not descriptions) | `role-secondary` | the element's size (14/20 or 12/16), 400 grey-600 |
| Label | `role-label` | 14/20 500 grey-600; 400 where 500 would wrap more |
| Column header of a list or table | `role-table-header` | 14/20 400 grey-600, sentence case |
| Small section label (see Caps) | `role-caps` | 11/16 500 caps grey-600 |
| Inline amount | `role-amount` | 14/20 500 tabular figures |
| Figure in a small tile | `role-figure` | 20/28 500 tabular figures |
| Main figure of a screen or panel, plan price | `role-figure-main` | 27/32 600 tabular figures; a price written with words adds `tracking-tight` |
| Big figure | `role-big-figure` | 40/48 700 tabular figures |

A caption above a short list on a start page ("Back to a conversation") is a `role-subsection`.

Which heading: one that sits straight on the page background ("Aktualny plan") is `role-section`; one inside a white tile or panel ("Szczegóły", "Faktury") is `role-tile-title`. The tiles beside the Skrzynka queue are an exception: they head themselves
with `role-caps` (see Caps). So are the group headings in Skrzynka's queue: they stay small (14/20 500) although they lie on the page background. Modal titles are not tiles and keep their own style.

Three rules stand behind the exceptions: tight places go one step smaller; 700 is only for the big 40 px figure; toggles and selectors have their own styles and take no role. Button text follows the button variant. The amounts in Skrzynka's "This month" card are 14px from 768px and 20px semibold on phones. Invoices are excluded.

### Invoices
Invoices have their own typography: the list, sales and cost details, creator, edit, summary, preview, PDF and invoice-only modals. Do not apply the app's type scale or text roles to them, and do not restyle them when the app's text tokens change. Their `--text-*` values are pinned in `assets/css/app.css` under `[data-invoice-screen]` (set on the layout's `<main>`, the shared invoice page and the issuance widget in the assistant and ChatGPT) and `.document-lines` (the A4 page and PDF body), with no line height per size. A component shared with the rest of the app keeps its invoice look through that scope. The sidebar and top bar belong to the app.

### Named Rules
**The Weight Carries Hierarchy Rule.** Emphasis comes from medium (500) and semibold (600) Geist, not from colour or a second typeface. Bold (700) is only for the big 40 px figure (`role-big-figure`); page titles are 600, except on invoice pages.

**The Wordmark Only Rule.** In the app, Lexend (`font-logo`) sets the "Firmowid" wordmark and nothing else: the sidebar head, the navbar logo, and the landing navigation and footer. The app has no second typeface: headings, empty states and modals stay in Geist.

## Layout

The app is a black sidebar on the left and the content on the grey canvas. The
sidebar is 256px wide and collapses to a 56px column of icons; `main` keeps its
left margin in step with it. Onboarding pages (`focused`) have no sidebar. Forms and
dialogs use narrow columns (`max-w-md` to `max-w-3xl`).

The width of the content on the redesigned screens: Skrzynka, Transakcje, Zespół, Projekty and
Kontrahenci take the full width, with no cap; Analiza caps at 1280px (`max-w-7xl`), today's value,
which may change and is not an example for new screens; Czasośledź caps at 1152px (`max-w-6xl`). The
width of the pages waiting for a redesign is decided when they are redesigned.

Spacing is in multiples of 4px. One deliberate exception: a field's label sits 6px above its field.

- **Page:** 32px above the content from 768px. On phones 24px under the top bar, and 16px in Skrzynka,
  where a small grey line (company and date) stands above the title; a single transaction's coloured
  header starts right under the bar. Skrzynka (12px today), Czasośledź (16px), Asystent (17px),
  Analiza and the transaction list (32px) differ today and change when next worked on; invoice screens
  are outside this. 16px from the screen edges on
  phones (24px on the log-in and sign-up forms). Full-width lists may run edge
  to edge on phones.
- **Side padding on desktop** follows the content. Pages with a lot of it (wide
  tables, two columns, a record beside its document: the transaction list and a
  single transaction, Analiza) take 32px, the layout's default (`lg:px-8`; it
  gives 24px from 640px to 1023px). Simpler pages (Skrzynka, Zespół, Projekty,
  Kontrahenci) take 40px (`md:px-10`). A list and the record opened from it may
  differ only when their content does. Czasośledź has 48px today. Invoice
  screens keep what they have and are not an example here.
- **Page title to content:** 24px (16px under an invoice's header band).
- **Under a heading above a list**, at every width: 8px under a small one (Skrzynka's group headings,
  day headings in Czasośledź), as today, and 16px under a large one (`role-section`) that lies on
  the page above a list or cards. Analiza ("Koszty", "Przychody", "Miesiąc po miesiącu") has 12px
  today, on phones too, and changes when next worked on. Invoice screens are outside this.
- **Between sections of a page**, at every width: 32px above a section with a small heading (14/20 500,
  the size of `role-card-title-dense`, such as "Dziś i po terminie" in Skrzynka) and 40px above one
  with a large heading (`role-section`, 20/28 600, such as "Koszty" in Analiza). Czasośledź is an
  exception and keeps its own space between days: 40px from 768px and 16px on phones. Today Skrzynka has
  28px from 768px and 24px on phones, and Analiza has 32px above "Przychody" while its columns
  stand one under another; they change when next worked on. Invoice screens are outside this.
- **Cards:** 24px inside; 24px between cards from 768px, and on phones 16px between cards that stand one
  under another, as on a single transaction and in Analiza (invoice screens are outside this). A card
  title sits 12px above its text or field. One exception: the Assistant's approval cards have 20px inside
  and 16px under the title, because the chat window is narrow.
- **Small boxes** (a box inside a card, a clickable suggestion): 12px top and
  bottom, 16px on the sides.
- **List rows as separate tiles:** 56px high, 8px apart, 16px side padding.
  Skrzynka rows are the exception: at least 44px high (see Lists).
  Label and value rows inside a card have 8px above and below.
- **Forms:** 16px from one field to the next, and 6px from a field's label to its field, on every
  form and width, as log-in, password reset and e-mail sign-up have today. The shared field has 8px
  today and changes when the forms are next worked on; invoice screens keep what they have.

A value not listed here is still open and is decided when the next screen is designed.

Pages waiting for a redesign (listed under Components) get these rules when they
are redesigned.

Below 768px the sidebar is hidden and a sticky black top bar, 56px tall, shows
the wordmark and a menu (hamburger) button, which slides the sidebar in over
the page at full width. Page content must fit 390px without horizontal
scrolling, because any overflow widens the layout viewport and pushes the menu
button off-screen. Employee-facing flows (time tracking,
leave, delegations) must be fully usable at phone widths.

## Elevation & Depth

The app is flat by default. The canvas is `grey-100`, content sits on white
surfaces, and selects recede slightly with `grey-50` field paper.

**Words for surfaces.** A *surface* is any white ground. A *tile* or *panel* is a white block on a
page. A *card* is a tile that holds one self-contained record or settings group (the `card`
component). A *box* sits inside a card. A *frame* is a block outlined by a `grey-200` line.

**Tiles and cards.** On the grey canvas a tile or card is white without a border; on a white page it
has a 1px `grey-200` border. None has a shadow, the card with one record included: by the designer's
decision this replaces the card shadow, also where their Figma Foundations still give one ("Cień
Card tylko dla karty z jednym rekordem"). Skrzynka's own lines stay: the two around its calendar on
phones, and the border of an opened or pointed-at row of the company inbox (see Lists). Departures
today, among others: the person page, the counterparty page and the merging of counterparties, the
delegation pages and the admin settlement panels (shadow), the first-steps panels of onboarding and
the plan-limit page (a border on the grey canvas), and the tiles of the hours record, "Moja
ewidencja" (`grey-100` border). The company card of onboarding is a drawing of a sheet of paper
(`shadow-paper`); whether this covers it is not decided. Existing screens change when next worked
on; invoice screens are outside this.

### Shadow Vocabulary
No shadow is the default. Each name below is a token in `assets/css/theme.css`; do not write other
shadows, and write the token, not its value.

- **Card** (`shadow-card`): for nothing new, as no tile or card has a shadow. Only the departures
  above and the storybook samples of the token and the card use it today, no invoice screen does;
  the token can go when the last of them is redone.
- **Overlay** (`shadow-small`, `0 1px 6px` black at 2%, with a 1px `grey-200` border): menus,
  dropdowns, small popovers, the chart bubble, project suggestions, the expense
  menu, "back to top". Modals in the old default size and toasts have a faint border (`grey-700` at
  10%) instead; a `size="large"` modal has neither shadow nor border (see Modals). The sidebar's
  account menu is the dark form of a menu: `grey-950` with a 1px `grey-800` ring and `shadow-small`.
- **Floating window** (`shadow-floating`): the Assistant's window, history and button (also the
  round one in Skrzynka on phones), the disconnect confirmations of KSeF and Stripe (an older pattern until
  Settings is redesigned: a new confirmation is a modal), the
  recording bar and the "acting as another user" bar. The light windows (the Assistant's window on
  desktop, the disconnect confirmations) have a 1px `grey-200` border; dark floating elements take
  the floating shadow and no border.
- **Bottom panel** (`shadow-sheet`, `0 -4px 24px` black at 12%): panels drawn up from the bottom
  of a phone screen (when a phone uses one: see Modals). Today only the company card's sheet has it.
- **Paper** (`shadow-paper`): the company card of onboarding only
  (`FirmowidWeb.Organization.Components.CompanyCard`), which reads as a sheet of paper.

Inset lines that mark a focused field or a selected row are borders, not elevation.

**Shared with invoice screens.** These show on invoice screens too, which keep their present look,
so they stay as they are everywhere: the searchable select's list
(`shadow-lg`), the floating "+" on phones (`shadow-lg`), the field error bubble of invoice screens
(`0 2px 8px` black at 15%) and tooltips (`0 2px 8px` black at 8%). Invoice screens keep their own shadows.

**Exceptions.** The cookie banner keeps `shadow-2xl`, because it also shows on the landing page. The
black strip under the cookie banner on the sign-in pages is painted with a shadow
(`FirmowidWeb.Auth.Components.AuthPage`); it is a fill, not elevation.

### Named Rules
**The Flat by Default Rule.** A surface at rest has no shadow: lists, tables, forms, toolbars, page
sections, tiles, cards, notices such as the "archived" bar, bordered frames, tabs and switches.
Separate them by tone or a `grey-200` line. Reach for a card only when the content is one
self-contained record, and never nest cards.

**The Paper on Canvas Rule.** A surface rises by being whiter than what is under it. A shadow is
only for what floats above the page; the onboarding company card's paper is the open case above.

## Motion

Motion is short and only confirms what the user just did: something opened,
appeared or changed. The rules follow Emil Kowalski's timing, easing and polish;
the inventory lists what the app animates today.

### When to move
- **Every animation has a job**: feedback on a press, where something came from
  or went, or a change of state. Nothing moves for decoration, and nothing loops
  or moves on its own except signs of work or life: loading spinners, the
  placeholder shimmer and pulse, typing dots, the running session's dot and the
  "just added" ping.
- **Frequency decides motion.** What a user does dozens of times a day (moving
  through the inbox queue, selecting rows, switching tabs, filters and periods,
  typing) changes at once, or with a colour change only. Exception: the company
  calendar's periods move sideways when changed by pointer or touch, because the
  motion says which way in time the view went; its weeks look alike from one month
  to the next.
- **Keyboard actions get no motion.** Arrow-key navigation and shortcuts
  change state at once; motion would make them feel delayed.

### Easing
- **Never `ease-in`.** Starting slow makes the app feel laggy exactly while the
  user watches. `theme.css` removes the `ease-in` utility.
- **`ease-out`** for everything that enters, leaves or answers a press;
  **`ease-in-out`** only for something already on screen that moves or
  resizes (an accordion, the sidebar collapsing, the layer switch's pill).
- Both are strong curves set in `theme.css`: `ease-out` is
  `cubic-bezier(0.23, 1, 0.32, 1)`, `ease-in-out` is
  `cubic-bezier(0.77, 0, 0.175, 1)`, and a bare `transition` uses `ease-out`.
  Write the utility, not a raw `cubic-bezier` (keyframe tokens and JS keep theirs).
- **Link exception.** The colour of a `link` button's text and icon fades on hover for
  100ms both ways with the standard `cubic-bezier(0.4, 0, 0.2, 1)`, because with
  `ease-out` the return to the resting colour reads as a jump.

### Duration
- **At most 300ms** for anything that answers the user, matched to its size:
  colour changes and presses 100–150ms; tooltips 150ms in and 100ms out;
  dropdowns, menus and popovers 150ms in and 100–150ms out; modals 200ms in
  and 150ms out; sheets and panels sliding or resizing 200–300ms. Exits are
  shorter than entrances.
- The spinner turns once every 750ms (`animate-spin`, set in `theme.css`); a
  faster loader makes the same wait feel shorter.
- **Tooltips**: the first waits 300ms (`tooltip/1`), so a pointer passing over
  controls opens nothing. While one is open, and for 400ms after it closes, the
  next opens at once and without animation (the `Tippy` hook).
- **Exceptions** are rare moments, not standard UI, and never block the next
  action: the onboarding stamp, highlighter, the way back turning in
  (`swap-in`, from 60%) and the company card's slow pending ring (2.8s a
  turn), the paper plane after an invoice is sent (which accelerates away, the
  one `ease-in`), the changed number, and a new inbox item's arrival highlight.

### Physics
- **Nothing grows from nothing.** An element that scales in starts at 95%
  (`starting:scale-95`) together with opacity 0, never from `scale-0` or `scale-50`.
  A bar that shows a value may grow from zero along its axis (`scale-x-0`, the
  first review's chart), since its length is the information.
- **Buttons give under the finger**: every button primitive (`button`,
  `Link.link kind="button"`, `icon_button`, `status_button`) shrinks to 97%
  while pressed (`active:scale-97`). A class that names its own transition
  properties on a button keeps `scale` in the list.
- **Popovers and dropdowns scale from their trigger** (`origin-top`,
  `origin-top-right`, `origin-bottom`); modals stay centred and scale from
  their centre.
- **A crossfade that reads as two things** (digits, a label swapping text)
  gets a 2px blur on the arriving state, so the two merge into one change, as
  in the changed number.

### Interruption
- Anything the user can reverse midway (open and close, toggles)
  uses CSS transitions, which retarget from where they are. Keyframes restart
  from zero, so keep them for one-shot entrances.
- During a drag, set `transform` on the dragged element only; never update a
  CSS variable on a parent, which recalculates every child's styles.

### Performance
- Animate `transform` (`translate`, `scale`, `rotate`) and `opacity`; colour
  and shadow changes are fine (one exception: the right margin of a cut row text in the company
  Skrzynka, see Lists, as the "…" has to follow the edge). Name the properties (`transition-[opacity,scale]`,
  `transition-colors`); never `transition-all`.
- Size properties (`width`, `grid-template-rows`, padding) animate only where an
  element really resizes in place and a transform would distort its content:
  the sidebar collapse, the search field widening, accordions, sticky headers.

### Edge cases
- **Hover is for a mouse.** `shared.css` redefines Tailwind's `hover:` (with
  `group-hover:` and `peer-hover:`) as `(hover: hover) and (pointer: fine)`, so
  a tap never leaves a hover style stuck. Raw `:hover` CSS goes inside the same
  media query.
- **Reduced motion cuts travel, not fades.** Under `prefers-reduced-motion`, a
  base rule in `shared.css` limits every transition to colour, opacity and
  shadow: movement, scaling and resizing snap, while fades still show the
  change. Keyframe animations need `motion-safe:` (or `motion-reduce:animate-none`),
  and hooks check the preference themselves. Bouncing typing dots pulse
  instead (`motion-reduce:animate-pulse`); a spinner may keep turning in place,
  since it is the only sign that work goes on.
- **Toasts pause while the tab is hidden** (and while hovered or focused), so
  one never runs out unseen (`assets/patches/live_toast.patch`).

### Checking motion
Play new motion at 2–5× slow motion (DevTools, Animations panel) to see its
curve and origin, and look at it again the next day before calling it done.

### Inventory
- **Colour change** (100ms): hover and press states of buttons and of every
  navigation row (sidebar links, layer switch, collapse button, account menu items), and
  menu and dropdown items, with the neutral badge of an item fading in step with its fill.
- **Press** (100ms): button primitives scale to 97% while held.
- **Dropdown entrance** (in `dropdown_panel_styles/0` and the menu; the session
  edit popover uses `dropdown_styles/0` in `FirmowidWeb.Timetracker.Components.Session`): 150ms ease-out, scale 95% to
  100% and opacity 0 to 1 through `@starting-style` (`starting:`), so it plays
  every time the element is shown, whatever shows it. Set the origin to the side
  it unfolds from (`origin-top`, `origin-top-right`). Used by the project, work
  mode and workplace lists, the session edit popover and the sidebar's account
  menu (`origin-bottom`, it unfolds upwards from the account button).
- **Dropdown exit** (`account_menu_out/0` in `FirmowidWeb.Inbox.Components.Sidebar`,
  and `hide_popover/2`): 100ms ease-out, the entrance reversed (opacity 1 to 0,
  scale 100% to 95%), played before the element is hidden. The account menu and
  `menu` close this way; the older `CoreComponents.dropdown/1` scales in from its
  top right corner and fades out in 150ms, and the dropdowns of select fields
  close without animation.
- **Modal** (`show_modal/2`, `hide_modal/2` in `CoreComponents`): the scrim
  fades in over 200ms while the panel scales from 95% from its centre; closing,
  both only fade, in 150ms.
- **Period picker** (air-datepicker, in `assets/css/shared.css`): the same
  entrance and exit, scaling from the corner at its trigger, through the
  library's `-active-` class; its cells, arrows and "Ten rok" change colour in
  100ms, so the range band follows the pointer smoothly. Behaviour of the trigger: see Period Picker.
- **View switch** (the "cross-fade" event in `assets/js/live_socket.js`, pushed by
  the inbox): 250ms ease-out, the whole page before the switch dissolving into the
  page after it as a browser view transition, while the switch's own highlight
  slides. The header and the top of what follows it keep their places. Below, the
  calendar takes the full width, its legend starting where the queue's filter does;
  the two need not be equally tall. A press during it ends it and still counts.
- **Calendar period** (the `CompanyCalendar` hook, ease-out): the old weeks fade
  out in 150ms moving 24px against the direction of time while the new ones fade in
  over 250ms from 24px ahead, clipped by the grid's frame, whose height glides in the
  same 250ms. The dates crossfade in 150ms with a 2px blur. "Dzisiaj" enters in 150ms
  from 95% scale and opacity 0 and fades out in 100ms; an old button or range that
  would cross the new one goes at once. Keyboard and browser history change at once,
  reduced motion keeps only the fades, and a press ends the motion and still counts.
- **Calendar bars:** colour in 100ms; the fade of the other kinds under the legend in
  150ms.
- **Revealed fields** (`list_enter/0` in `FirmowidWeb.Timetracker.Views.Index`):
  200ms ease-out, rising 8px from opacity 0, for content that opens in place,
  such as the manual time fields. It leaves no classes behind, as a lingering
  translate would anchor sticky headers and popovers.
- **State colour** (300ms ease-out): a value changing meaning, such as the
  time tracker's idle counter darkening from `grey-300` to `grey-600` once the
  form can start.
- **Changed number** (`t-digit-pop-in` in `assets/css/shared.css`, played by the
  `NumberPopIn` hook): 500ms, each digit rising 8px out of a 2px blur with a
  slight overshoot, 70ms apart. With `data-changed-only` only the digits that
  differ from the previous value move, which marks what a save changed (the
  session time in the time tracker list); without it all digits play (landing
  pricing).

## Focus

Every focusable element shows the same keyboard focus: a 2px solid outline,
offset 2px, in `--focus-ring` (`grey-900`). This is one base rule in
`assets/css/shared.css`; components do not add their own focus colours. Dark
surfaces (the sidebar with its account menu, the phone top bar, the cookie
banner) set `[--focus-ring:var(--color-white)]` so the outline stays visible.
Text fields signal focus with their border instead of an outline: 2px, `rust-300` where the place is
about costs or purchases, `teal-300` where it is about sales or revenue, and `grey-400` everywhere
else (settings, team, time tracking, forms of neither side); a place about both sides is not
decided. Only the focused border takes the colour, and the field keeps its height: at rest it stays
1px `grey-200`. An error stays `brick-700` whatever the side; its thickness while focused is not
decided. Search fields are `teal-300` on every page (see the Two Sides rule). Existing fields have a
1px `grey-700` border while focused today and change when their screens are next worked on; invoice
screens are not changed by this.

**The One Focus Rule.** Never remove focus (`outline-none`, `focus:ring-0`) without the replacement
above. The keyboard outline of everything else (buttons, links, rows) stays `grey-900` and is never
coloured by side.

## Control Sizes

- **Big** (36px, `h-9`): the default button size and page-level actions; 10px side padding, 16px medium text, 20px icon, 6px between icon and text.
- **Small** (30px, `h-7.5`): toolbar, table, card and row actions; 8px side padding, 14px medium text, 16px icon, 6px between icon and text. Exception: from 768px the view switch in the company Skrzynka's header ("Sprawy | Kalendarz") is 30px, not `segment_bar`'s 36px, level with the search button and "Zapytaj Firmowida".
- **Icon only**: a 36px or 30px square with the icon centred (`icon_button`). In the big one the
  icon is 24px today.
- Heights are fixed, not grown from padding. On phones a control keeps its size unless a taller one is written down: Skrzynka's row buttons (`phone_size_styles/0`; in the company inbox only on the stacked phone card), `toggle_bar`, and text fields and selects (below) are 48px. Which other phone screens draw taller controls is open; how large a control is to the touch is the next rule.
- **Touch targets on phones:** every control reacts to touch on at least 44×44px. Its look does not
  change, only the invisible area grows. Two areas never overlap: where they would, the space
  between the controls or their layout changes. A link inside a sentence is exempt, since a taller
  area would cover the lines around it. The `link` button already has it. Known departures today,
  among others: 30px and 36px buttons, the 34px segments of a view switch (`segment_bar`, 36px with
  its border), and the 16×16px arrows and 24px names in the lists of Zespół and Projekty. The
  session row in Czasośledź, where the areas of the title, project and work mode would overlap, is
  settled when that screen is next worked on. Existing screens change when next worked on; invoice
  screens are outside this.
- **Chip** (24px, `h-6`): badges and compact toggles.
- **Text fields and selects** are 34px tall, and 48px below 768px, by the designer's Figma
  ("Formularze", "Text input and select (48px) / mobile"). The 48px field has 12px side padding,
  16px text on a 24px line, 4px corners, a 16px icon, a 1px border and 2px while typing. At 48px a
  field already meets the 44px touch target. Departures today: the shared field, select and
  `searchable_select` have no phone height, so the forms built on them are 34px on phones; log-in
  and the onboarding company details have their own 34px fields; fields of 44 to 46px (the new
  session form in Czasośledź) are departures too; they change when next worked on, and invoice
  screens are outside this. `search_field` is a separate component and is not covered. From 768px a
  field in a row with buttons matches the button size explicitly; on phones it stays 48px, and how
  tall a button beside it is drawn is not decided.

## Shapes

Radii are multiples of 4: 4px by default, 8px for the account menu panel, 16px for Assistant
bubbles, and full pills. 2px is the one exception, for very small elements and rows inside a 4px
container.

- **4px** everywhere: buttons, inputs, checkboxes, selects, cards, tiles, menus, modals, tooltips,
  status and tag labels (`badge`). Every `rounded` token (`sm` to `2xl`) is 4px, so write
  `rounded-sm`.
- **2px** (`rounded-xs`) only for very small elements (chart bars, legend marks, the icon tiles of
  Skrzynka rows, the bank badges) and
  for rows and segments inside a 4px container (switches). The rows of the sidebar and of the
  account menu are 2px too; in the collapsed sidebar they are 4px.
- **8px** (`rounded-[8px]`) for the panel of the account menu only.
- **16px** (`rounded-[1rem]`) for the Assistant's message bubbles.
- **Full pills** (`rounded-full`) for toggle switches, avatars, round counters, filter chips and
  floating buttons and bars (the floating "+", the recording bar, "back to top"). Never for status
  or tag labels.

The invoice source and bank badges keep their 2.286px and 2px corners, on invoice screens and
everywhere else they appear.

Do not add other radii. The marketing landing page keeps its own scaled radii.

Borders are 1px `grey-200`. Dashed borders mark drop zones, empty
placeholders, and list entries that are not final documents: drafts, expected
transactions and pro formas.

## Icons

The icon set lives in the app. Take an icon from it first: `figma_icon` (`<.figma_icon
name="czasosledz" class="size-4.5" />`, `FirmowidUI.Components.FigmaIcon`). When it
has no fitting icon, take one from [Lucide](https://lucide.dev) through the `lucide_icons` package
(`<Lucideicons.calendar_days />`). An icon the designer supplies is added to `figma_icon` from its
SVG export, never redrawn by eye.

**A Lucide icon is matched to the size and stroke weight the app's own icons have at that size, and
the agent names it in its report to the designer.** Both sets are drawn on a 24px grid with a stroke
of 2 that scales with the icon and follows `currentColor`, so at the same size a Lucide icon left at
its default weight matches:

| Icon size | 14px | 16px | 18px | 20px | 24px |
| --- | --- | --- | --- | --- | --- |
| Stroke on screen | 1.17px | 1.33px | 1.5px | 1.67px | 2px |

Some icons differ today: `faktury` and `ewidencja` are drawn at 1.75 (on the 24px grid), the dots
inside `chat_bubble_left_ellipsis` at 1.5, `card`, `check_box` and `invoice_full` are filled shapes,
and the 14px plus of "Add organization" in the account menu and the lens of the search button are
thickened. Beside one of these, match the weight that shows (`stroke-width` on the Lucide icon). The
set has no icon above 24px, so the weight of a larger one is not decided.

Heroicons (`<.icon name="hero-…" />`) are the oldest set and remain only in
existing code until it is touched; do not add new ones.

Sizes: 20px in big buttons (24px when the icon is all a big button holds), 16px
in small ones, 18px in sidebar rows; in empty states 40px, 24px in the small one. An icon that is the only content of a control needs an
accessible label (`icon_button` requires one).

## Components

Every primitive below is imported in all web views. Those with a story in
`storybook/components/` are shown with their variants in the storybook at
`/development/storybook` (development only). Reach for these before writing markup by hand; a hand-rolled
copy of one of them is drift.

Pages waiting for a redesign keep their old components until then: the single counterparty,
employee and project pages, settings, and the user's own area except Czasośledź and its timesheet.

### Where components live

- **Web only:** `FirmowidWeb.DesignSystem.Components.*`
  (`lib/firmowid_web/design_system/components/`). Modules start with
  `use FirmowidUI, :html` (the web `:html` entrypoint imports them, which would
  be circular) and are imported for all views in `FirmowidWeb.html_helpers/0`.
- **Web and MCP:** when a feature is shown both in the browser and in an MCP
  widget, its shared UI is the common denominator and lives in
  `FirmowidUI.Components.*` (`lib/firmowid_ui/`), like `Button`, `Link` and
  `Inputs`. `FirmowidUI` never depends on `FirmowidWeb` or `FirmowidMcp`; move a
  web primitive there when its first MCP consumer appears.
- **Feature-specific UI** stays in the feature (`components/` next to its
  views) until a second feature needs the same thing.

### Adding a primitive

1. Extract only what repeats with the same intent (three or more hand-written
   copies), and only the variants those copies actually use.
2. Write it with `use FirmowidUI.Primitive`: each design variant is a
   `variant` (the attr with its values and default) and its classes a
   `styles` map, never a class expression that reads the variant. The root
   carries the marker class `fw-<component>` and `data-<variant>={@<variant>}`;
   the compiler checks both and writes the rules to
   `assets/css/primitives.css`, which is committed. A caller's plain class then
   beats a variant's resting style, and a variant's hover beats a caller's
   resting class. Controls that share styles take them `from:` one module
   (`ButtonStyles`). Keep the class format Credo enforces for the rest: one
   literal first, then conditionals and assigns. Accessible names and visible
   text come from attributes the caller fills with `gettext`; primitives
   contain no copy.
3. Add its story (`storybook/components/<name>.story.exs`, the convention is in
   `FirmowidWeb.Development.Doop`) and a row to the table below, then migrate
   the existing copies.

| Need | Primitive | Notes |
|---|---|---|
| Action | `FirmowidUI.Components.Button.button` / `Link.link kind="button"` | Variants and sizes below. |
| Text link | `Link.link kind="text"` | Geist Medium, small 14/20 or big 16/24, `grey-700`, `grey-900` on hover, `rust-700` while pressed; a 16px icon 4px after the text. When to use it: see Links. |
| Icon-only action | `icon_button` | `label` is required (accessible name and tooltip); a square, small 30px, big 36px. |
| Row or record actions | `menu` + `menu_item` | Kebab trigger by default; `tone="danger"` for destructive items. With `trigger_text` the trigger is a button with text and a chevron ("Wypłaty"). Two variants, list and dropdown (see Menus and Dropdowns). |
| Status | `badge` | Every status and tag label: 24px high with 4px corners, never a full pill; tones `neutral`, `success`, `partial`, `danger`, `cost`, `sales` (which status takes which: see Status colours). |
| Inline notice | `alert` | Tones `neutral`, `success`, `danger`; `danger` uses `role="alert"`. Look: see Page messages; when to use it: see Toast or page message. With `placement="end"` a short notice with a single button has it on the right, in line with the text, from 1024px (`lg`); below that the button sits under the text. Other notices keep the default `placement="below"`, with the button under the text. Toasts stay for transient feedback. |
| Message in a form | `notice` | A toast that sits in the page: between the fields, or above the button it blocks (the transfer batch over the bank's limit). Full width of its container. Without `dismiss` or an action it stays as long as its reason does. The caller keeps it in a live region that is already on the page. |
| Nothing to show | `empty_state` | Dashed placeholder: icon, title, one sentence, the action that fills it; `small` (24px icon, 14px text) inside panels and lists. Every empty list or panel uses it, never a bare sentence, a grey box or a hand-made dashed frame. Also a section that fails to load (see Loading and failure). Text: see Messages. |
| Sibling views of a page | `tabs` | Underline links; the selected view lives in the URL. No raised card tabs in redesigned views. |
| View or filter of a list | `segment_bar` | The bar above the invoices and the transactions: 36px, a 1px `grey-200` border with 4px corners, 14px medium names, and a `grey-200` highlight that slides under the chosen one in 300ms. Links when the choice lives in the URL, else buttons; it fills the row on phones, and with `fill` everywhere, as in the window that chooses an invoice. It scrolls sideways when it does not fit. An optional `count` follows the name (see Counts in bars). One choice out of a few. It is the only look for switching the view or filter of a list; no pills and no small raised switches in redesigned views. |
| Several filters on at once | `toggle_bar` | Looks like `segment_bar`, but any number can be on, each a `grey-200` cell with an X that a second click turns off, so nothing slides; none on means everything. An optional count follows the name (see Counts in bars). It scrolls sideways when it does not fit. The categories above Skrzynka and the kinds of results in the shared search. On phones it is 48px tall (`segment_bar` stays 36px). "Osoby prywatne" and "Firmy i organizacje" on the Kontrahenci list stay on `filter_pills` for now. |
| Search across the app | `SearchButton`, `Search.Views.Palette` | "Szukaj" in the side menu (Ctrl K, ⌘K) searches the whole app, in one window over the page with every kind of record; a search on a page narrows that page's list instead (`search_field`). The window appears at once, without motion. |
| Settings of the older screens | `segmented_control` | Dark pills, one active. Older screens only. |
| One of a few options that shape a form | `radio_group` | Names side by side, `grey-600`, the chosen one black with a 2px `grey-900` underline; `medium` (20px) in forms, `big` (27px) for the invoice's type. An optional icon (20px or 24px) 8px before the name. |
| Label with value or control | `field_row` | `stacked` for forms, `inline` for detail and settings panels. |
| Search | `search_field` | Grey field with a leading magnifier (`search_icon`, its own lens, not Lucide's `search`); small 32px (20px icon), medium 36px (20px icon, beside big buttons) or big 40px (24px icon); 1px grey-200 border, 4px corners, 14px grey-700 text, 8px between icon and text; 6px before the icon in small and 8px in the others; the placeholder is grey-400 (by Figma, see The Pale Idle Exception), grey-500 on hover, and nothing else changes on hover. A 2px teal-300 border while focused, on every page whatever the side (Figma "Search bar", see the Two Sides rule). On a page it narrows that page's list; when nothing matches, the list shows `empty_state`. A short list may hide it behind a square tertiary button that widens (300ms) into a 240px medium field with focus, and narrows back when left empty. In a page toolbar use medium (or the square button that widens into it); small only inside a panel header. |
| Supplementary hint | `tooltip` | Tippy: the first waits 300ms, the next opens at once (see Motion); never the only place for essential information. A list goes one item per line (a newline in `text`). Brick text that opens one has a solid 1px `brick-300` underline, offset 4px, where there is a pointer; on hover it takes the text's colour (100ms). |
| One self-contained record | `card` + `card_header` | Flat, see Elevation & Depth; never nested. |
| Dialog or confirmation | `modal` + `modal_heading` + `modal_footer` | `size="large"`, see Modals. |
| Transient feedback | `FirmowidWeb.Core.Toast` | See Toasts. |
| On or off | `switch` | `rust`, `teal` or `black`, see Inputs. |
| Ticking a box | `input type="checkbox"` | See Inputs. |
| Month or range | `month_picker`, `month_range_picker` | See Period Picker, also for which periods can be opened. |
| Year | `year_picker` | Small outline button by default, with the calendar library of the period picker. Cells and which years can be opened: see Period Picker. |
| A long list of options to type into | `searchable_select` | A select field that narrows its options as the user types. `clearable` adds a button that removes the choice, for a field that may stay empty. |
| Files | `file_upload`, `upload_badge`, `upload_error_messages` | A dashed drop area (its frame and text are rust today); the pulsing badge on a control while files are sent or read; the errors of an upload. |
| A page's primary actions | `page_actions` | A row on wide screens; on phones a 56px round button in the bottom corner, a "+" that opens the actions when there are several. |
| Header of an older form page | `header` | Older screens only. Its title is `text-lg`; a page takes `page-title`, a subpage `role-subpage-title`. |
| Way back | `back` | A 24px black disc with a chevron, then the label. `quiet` (the transfer batch pages): a bare 14px chevron and a 12px medium label, both `grey-700` and `grey-900` on hover, 4px above the title, the chevron in line with its left edge; its tap area is 24px high, on phones 44px. |
| A person or organization | `avatar`, `avatar_image`, `avatar_fallback` | Round; the picture fades in over its placeholder. |
| Bank, expected transaction | `bank_badge`, `expected_transaction_badge` | Small tiles; they also show on invoice screens. |

### Links
- **Underlined link:** `grey-900`, Geist Medium, the size of the text around it, always underlined
  with the browser's default offset, `grey-700` on hover, no icon. It stands in a sentence or is a
  quiet side action ("Forgot password?", "Compare and merge", "Open the conversation"). On a
  coloured page message it takes the text's colour and on hover goes one step darker (`brick-800`
  on Error, as the toast's action does, `moss-800` on Success); on Info it is black (see Toasts)
  and its hover there is not decided. There is no shared primitive for it yet. The `link` button
  (see Buttons) is a separate control; how the two divide the work is not decided.
- **Text link with an icon** (`Link.link kind="text"`, see the table above): the main way on from a
  card or section, and the action of a toast (see Toasts).
- **Underlined only on hover** (names in lists, conversation titles, a "Wróć" written as a text link
  as in Analiza's breakdown, and similar, where the place itself says it can be opened): the text
  keeps its own role and colour, and on hover it gets the browser's default underline and nothing
  else changes. A "Wróć" button in a modal and the `back` primitive are not these links. A link inside
  a sentence is not one either: it is always underlined (above), so "Dodaj sesję ręcznie" in
  Czasośledź breaks this rule today and changes when Czasośledź is next worked on. Today there are
  eight looks by colour and weight; they change when their screens are next worked on. Invoice
  screens are outside these rules.

Today's always underlined links have over thirty looks and change when their screens are next worked
on. Invoice screens are outside these rules.

### Badges
**Status and tag labels** are the `badge` primitive: 24px high, 4px corners, on every screen but the
invoice ones. The badges those share with the rest of the app (invoice source, bank, project tags)
stay as they are. Project tags, the category selector's own chips, look like a badge: 24px high,
4px corners, a `grey-200` fill and 12px medium `grey-700` text.

### Counts in bars
A number beside a name in `segment_bar`, `toggle_bar` and `scope_switch` (the switch above Zespół,
Projekty and Kontrahenci, in `Management.Components.ListToolbar`) has one look everywhere, whether
one item has it or all of them: a light grey pill 18px high (`h-4.5`), at least 18px wide,
`rounded-full`, `grey-200` with `grey-900` text in 11px Medium (`text-caps-sm/none font-medium`),
5px at the sides (`px-1.25`), tabular figures, 6px after the name. In a chosen segment, whose fill
is `grey-200`, the pill is white, and so it is in a cell under the pointer where the cell fills
`grey-200` (in `toggle_bar`).

Departures today: the dark pill in Kontrahenci and Transakcje, and the plain grey number in Skrzynka
and the search window; they change when next worked on. The invoice list keeps its dark pill,
because invoice styling is not changed; it shares its bar with Transakcje, so the code has to tell
the two apart.

Open: on a 390px phone these pills make Skrzynka's bar end right after its third item, so nothing
shows that it scrolls. How to show it is not decided.

### Status buttons
On one screen every status is equally wide: 164px when "Mark as paid" is among them, 128px
otherwise. In the list they are 24px high with 11px capitals; on the page of an invoice or a
transaction 30px high, 140px wide, with 14px text in sentence case.

The status column says where an invoice or a transaction stands and lets the user change it. It
holds information alone ("Draft version"), a button alone ("Mark as paid"), or a pair: information
with a button beside it ("Paid" and the undo arrow). In a pair only the button can be clicked. The
exception is "Complete" in the list of transactions, which itself opens the window with the match.

### Buttons
Warm and tactile: flat fills, no gradients, quick 100ms colour transitions, and a press that shrinks the button to 97%.
- **Shape:** 4px corners and fixed heights (see Control Sizes).
- **Disabled:** see Control states.
- **Primary (directional):** a solid rust or teal fill with white text; hover and active step to the deeper shades. It is not the main button of a screen: see Rank on a screen for the only place a new screen takes it.
- **Tertiary:** a pastel tint with deepest-shade text (rust or teal), or a grey (`grey-200`) fill for neutral.
- **Special / Secondary (neutral):** `special` is a black fill (`rust-700` on hover, `rust-800` when pressed, the exception to rust meaning costs), `secondary` a graphite fill (hover `grey-800`), both with white text. Use these, or the grey tertiary, for actions that belong to neither ledger side; `special` is also the main button where the subject is a cost or a sale (see Rank on a screen).
- **Exception, Skrzynka rows:** the grey button in an inbox row is one shade lighter than elsewhere: a `grey-100` fill with `grey-900` text, hover `grey-200`, pressed `grey-300`. It lies on a white tile, where a whole column of `grey-200` buttons is too heavy. The size stays the small button (30px, 14px text). All buttons in the rows of the company inbox are 96px wide, so they line up down the page ("Ty" still has at least 92px); only on the stacked phone card (up to 27.5rem) do they take the card's width. An unpaid sales invoice has no button in its row: "Skopiuj przypomnienie dla klienta" lies in the opened row, as "Przypomnij" elsewhere sends an e-mail and this one only copies a text. Several rows may each have a black button (see Rank on a screen): a black one there settles the item with that one click or repairs what stopped working; the grey ones open what has to be done today; items that can wait get the outline. Do not use the lighter grey on other screens. In "Ty" the buttons of these rows are 48px tall with 16px text on phones. In the company inbox they are so only on the stacked phone card below 768px; a wider row below 768px keeps the desktop button, with a tap area 44px high.
- **Outline / Ghost:** grey-200 border or no border, no fill at rest, with charcoal text and a grey-200 hover fill. Ghost inverts to a graphite fill on press. Ghost stays for the actions in a page header and the company calendar's arrows.
- **Link:** no fill and no border in any state, `grey-900` text with its icon. Hover changes only the text colour: today `rust-700` on every screen for a link with no accent, also where nothing is a cost, and `teal-600` with the teal accent on sales (pressed `rust-800` / `teal-700`), fading as in the Easing section's link exception. Focus is the shared outline. Its touch area on phones: see Control Sizes. Use it for secondary actions in panels ("Show invoice") where the ghost fill is too heavy.
- **Plain:** `plain` has no fill, no border and no hover or pressed style of its own; the caller's classes colour it (one link in Settings today).
- **Destructive / Success:** a brick-tint or moss-tint fill with deep (800) text, not solid red or green.
- **Loading:** buttons dim to 75% opacity during LiveView click and submit loading.

**Rank on a screen.** A default, not a hard rule: a screen normally has one black button (`special`),
for its main action, on every screen: settings, delegations, leave, forms and plan limits included,
also where the subject is a cost or a sale. Other actions are grey (`tertiary` grey); "Anuluj" (in a modal also "Wróć" or
"Zamknij") and what can wait take `outline`. Three exceptions: in a list of matters, such as
Skrzynka, several rows may each have a black button; the main button of a destructive action is
`destructive`, not black; and on a transaction's page the actions that match or settle it ("Dopasuj",
"Rozlicz", "Potwierdź") keep the colour of its side (`primary`, rust for money out, teal for money
in). Any other departure needs the designer's consent and is then added here. Invoice screens are not
covered (see Scope), and the invoice and pro forma cards in the Assistant's chat, which concern
invoices, stay as they are today. Other screens take this rank when they are redesigned.

### Control states
Hover and pressed are what the button primitives do today (rest is described above). Disabled is the
rule: a disabled button keeps its rank, only paler.

| Variant | Hover | Pressed | Disabled |
| --- | --- | --- | --- |
| `special` | rust-700 | rust-800 | grey-500 fill, white text and icon |
| `primary` rust / teal | 800 | 900 | 500 fill, 200 text |
| `secondary` | grey-800 | grey-900 | grey-400 fill, white text and icon |
| `tertiary` grey | grey-300 | grey-400 | grey-200 fill, grey-500 text and icon |
| `tertiary` rust / teal | 300 | 400 | 100 fill, 400 text and icon |
| `outline` | grey-200 | grey-300 | its border, no fill, grey-500 text |
| `ghost` | grey-200 | grey-700, white text | no fill, grey-500 text and icon |
| `link` | see Buttons | see Buttons | no fill, grey-500 text |
| `destructive` / `success` | 300 | 400 | 500 text |
| `plain` | none | none | none |

Disabled, beyond the table:
- A grey icon-only button and the month picker's button look like the grey `tertiary`.
- A button without a fill (`plain` aside) has `grey-500` text and icon and no fill, also when it is
  an icon only.
- The grey button in a Skrzynka row keeps its `grey-100` fill, with `grey-500` text.
- A month or year that cannot be opened in a period picker is `grey-400`, without transparency
  (which ones: see Period Picker).
- A menu option has grey-500 text and icon and no fill.
- A text field and a select have a `grey-100` fill, keep their `grey-200` border and show the value in
  `grey-600`, so it can still be read.
- A checkbox (50% opacity) and the switch (see Inputs) stay as they are; no other control named here
  uses transparency.

Apart from `primary`, `destructive` and `success`, the components and existing screens don't look like
this yet and change when they are redesigned.
Invoice screens are outside this. Read-only fields have no style of their own; that is open. Skrzynka
rows fill `grey-50` on hover (the company inbox frames them instead, see Lists); a shared hover for
other clickable rows and tiles is open.

### Loading and failure
- **A list that loads** today shows blank rows where the real ones will be, with a soft band passing
  across them (`animate-shimmer`; under reduced motion they pulse). The search window pulses its
  blank rows.
- **Work in progress** after an action, such as reading a file, today shows a spinning icon beside a
  few words; a list that loads more rows shows a 24px spinner at its edge.
- **A section that fails to load** is not red: it isn't serious enough for the Error look. In the
  place of the missing content stands the quiet dashed frame (`empty_state`), saying what could not
  be loaded and what to do next; the rest of the page works (for the words see Messages). The
  sign-up's bank step shows such a frame today, made by hand; it changes when next worked on.
  Whether the frame holds a retry button is not decided.

### Lists
Skrzynka and the list of transactions agree that a row is a white tile of its own on the canvas, with
no rules between rows (the rows of a group in the company Skrzynka are an exception, below), the amount at the right and aligned right, and, on wide screens, the name on
one line, cut with "…". Skrzynka's rows are at least 44px high and 8px apart; the transaction rows
are 56px high and 12px apart. They also differ, and it is open, in the
amount's fill (transactions tint its cell by side), hover (a `grey-50` row or an
underlined link; the company Skrzynka frames the row), how more rows arrive (a button or loading on scroll) and the phone layout.

In the company Skrzynka an opened row or group stays white and takes a 1px `grey-300` border around
the whole tile (4px corners, no shift in the layout), with no line under its title row: the title
and what opens under it read as one block. A closed row or group takes the same border under a mouse
pointer and stays white; rows inside an opened group fill `grey-50` instead, as only the outermost
tile is framed. The rows of a group keep an 8px indent, lie with no gap and are separated by lines
of the same length, also from the group's note. Only the outermost tile is framed: an item opened
inside a group gets no border of its own. "Ty" still opens rows on a `grey-50` panel without a
border.

Skrzynka's section headings are 14px medium `grey-900` in sentence case (see Caps), with the count in
`grey-600`; the heading of "Do naprawy" is `brick-700`, its count `grey-600` in the company
inbox too ("Ty" keeps a red one).

In the company Skrzynka the row texts end at one edge down the page, also where a row has no date or
amount. Under a mouse pointer a cut text eases into those columns (200ms `ease-in-out`, after 100ms,
so that passing over the list moves nothing) while a date and amount fade out, and back on leaving;
the button and chevron stay. In an opened row without a date the text takes the empty columns.
Without motion (`prefers-reduced-motion`) the text switches without easing, after the same pause.
Rows of its put-aside list do not open, so a cut title or name shows in full in a tooltip, on hover,
tap and keyboard focus within the row.

In "Dziś i po terminie" the items one click settles come first, then the rest from the longest overdue, where costs that reached Firmowid long overdue share one row in the place of the oldest; the other sections go by deadline and category alone.

The lists of invoices and transactions follow the room beside the sidebar, not the width of the
window. A list narrower than 680px shows tiles, as on phones, instead of the table. When the bar
above it does not fit, the filters move to a second line; when they do not fit there either, they
scroll sideways.

### Chips (filters)
The pills of older screens (`filter_pills`, `segmented_control`).
- **Style:** pill-shaped, 32px high, canvas fill, grey-200 border, graphite medium 14px text.
- **State:** active chips invert to a graphite fill with white text. Hover deepens the fill to grey-200.

### Invoice Source Badge (signature)
A small rounded tile (36×24 with a 2.286px radius, or 48×32 with 4px) whose fill names the ledger
side (rust tint for costs, teal tint for sales and KSeF sales) and whose icon
names the source (KSeF, external, drafted in Firmowid) or, on a pro forma, that
the document waits for a payment (a page with a clock). This is the clearest
expression of the Two Sides of the Ledger Rule.

### Cards / Containers
- **When:** only for a self-contained record or settings group that must read as one object, such as the panels on management detail pages and admin settlement panels; everything else goes without a card (see Elevation & Depth).
- **Component:** `FirmowidWeb.DesignSystem.Components.Card` (`rounded-md bg-white p-6`) with `card_header`. It has no shadow by rule; today the component still draws `shadow-card`.
- **Background:** white; no border on the canvas, a 1px `grey-200` border on a white page; no shadow.
- **Internal Padding:** 24px; a small box inside a card has 12px by 16px (see Layout).

### Messages
The text of every message in the app follows these rules: toasts, field errors, confirmations, empty
states, notices and tooltips.
- Full sentences end with a full stop.
- A title (of a window, a heading, an empty state or a toast), a field error of one short phrase and a
  bare name or file name have none.
- Something that failed starts with "Could not…" ("Nie udało się…") and says what to do next when there
  is something to do. A refusal ("Nie można…") is not a failure and keeps its own opening.
- No "successfully" ("pomyślnie") and no exclamation marks.

Existing texts change when their screens are redesigned. Invoices and e-mails are outside these rules.

### Toast or page message
- **Toast:** the result of what the person just did.
- **Page message:** a state that lasts, or something to put right in this place before going on.
- **Exceptions that stay:** sign-up and log-in show their messages by the form; the lost connection
  stays a toast, because it concerns the whole app; the Notice toast announces a new matter (see
  Toasts).
- **Today** the "Send us a message" window shows its result inside; when next worked on, it closes and a
  toast says that the message was sent, that the answer comes within 24 hours and to which address.
  Something to correct is also shown as a toast today (a missing country, a wrong month, no file
  chosen).

### Toasts
- **When:** see Toast or page message.
- **Component:** `FirmowidWeb.Core.Toast` styles LiveToast. All shapes and every message in the app are on `/development/toasty` (development only).
- **One layout:** 384px wide in the bottom right corner (phones: see below), a 1px `grey-700` border at 10%, 4px radius, the small shadow (`shadow-small`). 52px tall with one line and 76px with a title, the border included; 16px at the sides; 12px between the icon, the text and what is at the right end. A 16px icon and the message (14/20). A title (Geist Medium 14/20, 4px above the message) is only for a message that needs a subject, such as a file name; a Phoenix flash has none.
- **On phones** a toast is the width of the screen less 16px on each side and stands 16px above
  whatever is fixed at the bottom there (the round "+" button, the button in Skrzynka, Czasośledź's
  bottom bar), so it never covers it; with nothing fixed, 16px from the bottom.
- **Kinds:**

  | Kind | Fill | Text, icon and cross | Icon | When |
  |---|---|---|---|---|
  | Info | `grey-100` or white | black | "i" | something is under way or there is nothing to do |
  | Success | `moss-200` | `moss-700` | circle check | what the user did is done, also a removal |
  | Notice | `teal-200` | `teal-800` | inbox | only when a new matter lands in Skrzynka |
  | Error | `brick-200` | `brick-700` | alert circle | it failed |

- **Info's fill** is the opposite of what it lies on: `grey-100` on a white background, white on the
  grey page, for toasts and page messages alike. For a toast the
  page's background counts, not the tiles it happens to cover: it is `grey-100` on a white page,
  such as most settings pages (Company details, KSeF and Bank accounts are on grey), the
  timesheet or Czasośledź on desktop, and white on the grey page, also over the black panel of the log-in and
  sign-up pages.
  The other kinds keep their fills on any background.
- **Right end:** the action or the close button (a 16px cross, at the top right), never both.
- **Action:** a small text link (Geist Medium 14/20 with a 16px icon, `grey-700`, `grey-900` on hover, `brick-700` and `brick-800` on error) on the line of a short message, under a longer one: "Undo" with the return arrow (`Toast.undo_action/1`) after a step that can be undone, "View" with a chevron (`Toast.view_action/1`) for a record the toast reports, or with its own `label` for the next step of a series, such as "Next cost".
- **Lost connection:** the toast has neither a cross nor an action; it goes when the connection is back.
- **Time:** 6 seconds; 20 for an error or a toast with an action. `assets/js/hooks/live_toast.js` decides it, so a sender passes no `duration`. The time stops while the toast is hovered or focused and while the tab is hidden.
- **Today** the app's Info toast has a `grey-700` icon and is white on the white pages too, there is no Notice kind, a toast with an action also has the cross, and toasts are 2px taller (54px with one line). On phones they lie over the button or bar at the
  bottom. All of this changes when toasts are next worked on.
- **Text:** see Messages.

### Page messages
A message that stays on the page has one look, whether it is an `alert`, the sign-up form's
`FirmowidWeb.DesignSystem.Components.Notice` or made by hand: a toast (see Toasts for layout, kinds and
icons) without the cross and without a shadow. When to use one: see Toast or page message. The teal Notice kind (see Toasts) is not used for page
messages.

- **Not for a section that fails to load**, which is not an Error message (see Loading and failure).
- **Width:** that of the form or card it concerns, never of the whole page.
- **Action:** it may hold a link or a button. A link is the underlined link (see Links), 14/20.
- **Info:** its fill follows what it lies on (see Toasts), so the sign-up's bank and NIP steps show it
  in white.
- **Warnings** have no kind of their own: a warning before something that cannot be undone takes the
  Error look, and something to check takes Info, with its "i" icon rather than a triangle. The amber
  note on the Assistant's approval card (see Colors) is a recorded exception and stays.
- **Small messages** may be text only, with no fill or border, such as the red text under a field (see
  Error under Inputs / Fields).

Existing messages change when their screens are redesigned; invoice screens are outside these rules.

### Inputs / Fields
- **Style:** one style for every field (`FirmowidUI.Components.Inputs.input/1`): 1px grey-200 border, white background on text inputs, 4px radius, 16px text set tight, 6px by 12px padding (34px tall; 48px on phones, see Control Sizes). Only selects fill with `grey-50`, so they read as recessed paper; a text input never does. Placeholders and selects showing their prompt use pale grey text. Disabled: see Control states.
- **Focus:** a 2px border in `rust-300`, `teal-300` or `grey-400`, by what the place is about (see
  Focus). A select is not coloured: while open its border is 2px `grey-200`, on both sides. What a
  closed select shows under keyboard focus, and whether `searchable_select` takes the field colour,
  is not decided (today both have the `grey-700` border).
- **Hover:** by the designer's Figma ("Formularze"), and not in the app today: a text input takes a
  2px `grey-200` border, a select a `grey-100` fill with its 1px border, a textarea a 1px `grey-400`
  border.
- **Error:** (text: see Messages) under the field, never a bubble over it: a line 4px below the field with a 16px outlined exclamation-circle icon (1.33px stroke, the one of the Error toast), 6px, and the text (14/20, regular), both `brick-600`. The icon starts at the field's left edge and is centred on the first line of the text. The border of a text field, textarea, select or `searchable_select` also turns 1px `brick-700`. The line appears only with the error and what is below moves down: `<.error>`, the default of `input/1` and `searchable_select`. At least 12px stay between the error and the next field, so that it reads as belonging to the field above. Fields that keep the line all the time (`reserve_error`, or `error_slot/1` under the field) change when their screen is redesigned; a line that also holds a hint or a status taking turns with the error is not decided. The bubble (`is_tooltip`, a brick fill with an "i" icon) stays only on invoice screens, which this document does not cover; the counterparty form, the one other place that still has it, changes when it is redesigned.
- **Checkbox / Radio:** 16px squares with a 4px radius and graphite stroke. A radio never shows a tick; a choice that shapes the whole form is a `radio_group` instead.
- **Switch:** a 49×26 `grey-200` track with a 20px white knob 3px in. On, the track fills rust or teal by the side it controls, or black for neutral settings. Disabled, the track drops to 40% opacity and its label turns `grey-400`.

### Menus and Dropdowns
One primitive (`FirmowidWeb.DesignSystem.Components.Menu`) in two variants. On phones, see "Window or
sheet on phones" under Modals.
- **Shared:** 1px grey-200 border, 4px radius, the overlay shadow (`shadow-small`), 4px padding. Items are 36px tall with 12px side padding and 14px text; hover fills them grey-200. Disabled: see Control states. A neutral `badge` in an item turns grey-300 while the item is hovered, focused from the keyboard or pressed, so that it stays visible on the fill.
- **List** (`menu` + `menu_item`, actions from a button): white, at least 192px wide and wider when its content needs it, 4px under the button.
- **Dropdown** (`dropdown_panel_styles/0` + `dropdown_option/1`, options of a select field): grey-50 like the select, 4px under its trigger. Under a full-width field it is as wide as the field (the project in the time tracker form); under a compact trigger it is as wide as its longest option. The selected option (`aria-selected`) has a check on the right.

### Period Picker
The month and range picker is air-datepicker, themed in `assets/css/shared.css`
through its `--adp-*` variables plus a few overrides.
- **Trigger:** `month_picker` as is: a `tertiary` (grey fill) big button, 36px, with a calendar icon before the month. `size="small"` only in a row of small buttons.
- **Shape:** a popover: white, 1px `grey-200` border, 4px radius, the overlay shadow (`shadow-small`). 248px content width and 4px padding; the header and footer are separated by 1px `grey-200` lines.
- **Navigation:** 32px arrow buttons with a `grey-500` chevron and the year in Geist Medium 14, `grey-700`. Hover `grey-200`, pressed `grey-300`.
- **Month cells:** three columns of 80×42, by the designer's assembled picker in Figma, with 14px
  `grey-700` text, 4px between rows and no gap between columns. Hover `grey-200`. The current month
  is `grey-900` Medium, never an accent colour; months that cannot be opened are `grey-400` without
  transparency, see Control states. Cells have a 4px radius. Today they are 40px high and
  unavailable ones are at 30% opacity.
- **Year cells** (`year_picker`): as the month cells: three columns of 80×42, 4px corners, 14px `grey-700` text, hover `grey-200`, the chosen year filled `teal-700` with white text, years that cannot be opened `grey-400` without transparency, the current year `grey-900` Medium. Today they are four columns of 56px cells with unavailable ones at 30% opacity.
- **Selection:** `teal-700` with white Medium text (hover `teal-800`). A range is a `teal-100` band with `teal-900` text (hover `teal-200`). Each row is its own segment, like a text selection: the start rounds its left side, the end its right, and a band cell in the first or last column rounds that side too. While a range is being chosen, the previewed end is `teal-100` with a 1px `teal-600` border.
- **Footer action:** "Ten rok", a full-width text button in `grey-700` Medium, hover `grey-200`, which selects this whole year.
- **Below 768px:** the picker opens as a centred window over a black/30 scrim, 320px wide, with 48px
  cells (months and years) and 16px text, and closes once a month (or both ends of a range) is
  picked.
- **Behaviour:** the trigger names each click at once, worded like the server's label ("Marzec
  2026", then "Marzec – Czerwiec 2026"), and eases to the new label's width in 200ms ease-out as the
  text fades in (the `AirDatepicker` hook). The picker stays open; "Ten rok" selects January to
  December the same way, and closing the picker on a half-chosen range returns to the period in use.

#### Which periods can be opened
This is for the pickers that browse a page's data. A year or month with no data at all cannot be
opened. The current year and the current month can always be opened, also when empty. Once that year
or month has ended and nothing was added to it, it becomes unavailable, as there is nothing to come
back to. So a chosen period never looks unavailable (the open case at the end of this section
aside).

An empty current period shows `empty_state` (words: see Messages): the title names the period and
what is missing, with "jeszcze" ("W 2027 roku nie ma jeszcze żadnych urlopów"), and the action that
fills it is there only where the person can add such a thing on that page.

Departures today: the leaves on a person's page, where the current year is chosen but unavailable
while it has no decided request, and the list says "Brak pozostałych wniosków." in a plain grey box;
the month pickers of Zespół, Projekty, a person's page, a project's page and the payouts' transfer
batch, where the current month is unavailable until a session is in it; and Analiza's range picker,
where every month opens, an empty past one too. They change when next worked on.

Not covered: a picker that enters a value in a form, such as the billing month in the delegation
form and on a delegation's page, and date fields. Invoice screens are outside this.

Not decided: what the picker and the page show when an empty past period is open anyway, which a
link can do, and so can the year that the leaves tab takes from the month of the person's projects;
how a range treats an empty month at its end, such as the December that "Ten rok" ends on; and how
the year view draws the years of the neighbouring decades.

### Search window
A `dialog` over a black/60 scrim: up to 768px wide, at most 608px or 76% of the screen high, 12% from
the top, 4px corners, no shadow. Below 768px it fills the screen. It does not animate.

### Company calendar
The calendar takes the full width, without the queue's side column. It opens on five weeks from the
current one. The arrows replace that with a full month, in the weeks it touches, and never make the
view longer; months go from a year back to thirteen ahead. The dates shown, "Dzisiaj" and the arrows
share the legend's row where it holds both (from 960px of content), else they take a row of their own
under the legend; when the queue has no filter row, the legend goes below the calendar. "Dzisiaj" is a small grey `tertiary` button, there only away from the start view;
the arrows are small ghost icon buttons.

Bars are 24px high with 4px ends: an accepted absence `grey-300` with `grey-900` text (not moss: moss
means a positive outcome and an absence is not one), a pending one white with a dashed `grey-500`
border, a birthday `grey-200`, taxes and ZUS `rust-200` with `rust-900` (money going out: the ledger
side, not a status), a paid one marked with a check. The current day is a black disc.
The icons in the entries are 14px from the Figma set ("tort" for a birthday, "konta_bankowe" for a tax, "check" once paid).

Hover or keyboard focus lights every week of an entry, and a press goes one shade further, without
scaling: accepted `grey-400` and `grey-500`, pending `grey-200` and `grey-300`, birthday `grey-300` and
`grey-400`, taxes and ZUS `rust-300` and `rust-400`. A `tooltip` gives the name and the details.

The legend's marks are 24×20px with 2px corners. It always shows all four kinds, whatever is in
view; hovering one with a mouse fades the bars of the other kinds to 40%, if its own kind is in view.

### Chart colours
Projects in the analysis charts take one of twelve fixed colours that are not from the ramps
(`FirmowidWeb.Analysis.Utilities.CategoryColors`, with its own greys for company, taxes and
unassigned). Whether that stays is open.

### Navigation
- **Sidebar:** a black column with the "Firmowid" wordmark and the collapse button on top, then the layer switch (company or the member's own), the inbox and the places of the current layer. Rows are 32px tall with an 18px icon and the label in `grey-300`; the current page sits on a `grey-900` fill. Collapsed, only the icons stay and a label shows as a tooltip.
- **Labels:** the member's own layer names its places in the first person ("Moja ewidencja", "Moje konto"); the footer row is "Feedback".
- **Layer switch:** two 116px halves with no gap under one white pill with 4px corners; collapsed, two 28px buttons on a `grey-900` tray.
- **Account:** feedback and the account button sit at the bottom; the account button opens a `grey-950` menu (8px radius, 1px `grey-800` ring, `shadow-small`) with the organization switcher, settings and logging out, whose items highlight with a `grey-900` fill.
- **Mobile:** below 768px the sticky top bar's menu button slides the sidebar in over the page at full width (see Layout).

### Modals
A white surface over a black/60 scrim (`<.modal size="large">`). The default size (4px radius, 40px padding, overlay
shadow plus a faint border, a low-contrast close "×" top right) is outdated: new
and changed modals use `size="large"`.

**Window or sheet on phones.** Confirmations and short forms open in a window: this modal. A panel
from the bottom (sheet) is for changing something about a list row, with the list behind it: editing
an entry in Czasośledź, putting a matter aside in Skrzynka. Exception: the company card while setting
up a company or signing up stays a sheet, because it slides out of a bar that is always at the bottom
of the screen. Menus open at their button (the options for putting a matter aside come up in a sheet),
and the period picker opens as a centred window.

- **Panel:** 4px radius, 32px padding, up to `max-w-172` (688px with the
  scrim's 24px margin on each side, so the panel itself is about 640px), no shadow and no ring.
- **Confirmations:** a confirmation is the same `size="large"` modal. Do not use the browser's
  confirm window (`data-confirm`) or a popover without a scrim in redesigned views.
- **Header:** the title and the description sit in one box beside the close
  "×", which is a 24px `grey-500` cross in the title's row. The title is
  `text-xl/[1.3]` (23px) `font-medium` black, the description `text-base/[1.35]`
  (16px) black, 8px under the title. 24px between the header and the content.
- **Footer:** 24px under the content, the buttons to the right, Small size, 8px
  apart: the secondary one ("Wróć", "Zamknij") on the left, the main one on the
  right, with variants as in Buttons, Rank on a screen. `destructive` is for
  cancelling or deleting an invoice and turning off a link. A modal that only shows
  something and closes with its cross has no footer.
- **Parts:** `modal_heading` fills the `:header` slot and `modal_footer` lays out the buttons.
- **Mobile:** the panel keeps the full width and the
  same margins; the footer buttons stay in one row while they fit and otherwise
  stack in a column, the main one on top.

## Do's and Don'ts

### Do:
- **Do** build a new view from the components of Skrzynka and the transactions: those screens carry the current design. From the invoice screens take only shared components (`segment_bar`, the modal, the search window), never their type or spacing. Before copying from another screen, check that these do not have the component already.

### Don't:
- **Don't** use gradients, in the app or on the marketing pages. A surface is one flat colour, and two sections of different colours meet at a straight edge, without a fade between them. Patterns with hard edges (hatching, the highlighter behind a word) are not gradients, even when CSS draws them with a gradient function.
- **Don't** use the pills of the older screens in a new view: the dark `segmented_control`, `filter_tabs` or `filter_pills`. Those screens wait for a redesign (`filter_tabs` is on none today); switch views and filters with `segment_bar`.
- **Don't** give a tile or card a shadow; shadows are for what floats above the page.
- **Don't** introduce new zinc, gray or rose Tailwind palettes. Legacy fields still use them; new work uses the grey, brick and moss scales from this file's frontmatter.
- **Don't** edit `assets/css/design-tokens.css` by hand.
- **Don't** put a dash and an arrow in front of a value that had none before: in a list of changes such a row shows only the new value, "before → after" is for changes, a removed value is only struck through, and a value that stays the same has no marks at all (`values/1` in `lib/firmowid_web/assistant/components/records.ex`).

## Outside this file

The marketing landing page is an expressive surface with its own hand-drawn vocabulary and is
deliberately out of scope, except for the no-gradients rule under Don't, which covers it too. It is set in Lexend (`font-landing`); only its previews of real product
screens switch back to Geist (`font-sans`), so they look like the app. Lexend and the handwriting
face (`font-hand`), which belongs to the landing page only, have no Cyrillic, so the Ukrainian
landing pages set everything except the wordmark and code in Geist. Inline code on its feature, help
and guide pages is plain mono in the size, weight and colour of the text around it, without
backticks.

E-mails are outside this document too. Every e-mail, also one to a client, is built with
`Firmowid.Mailer.Letter`. E-mails keep their own line heights and set the title of their header band
in Lexend (Geist in Ukrainian ones, as Lexend has no Cyrillic).
