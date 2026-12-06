---
name: polish-quantity
description: Maintain legacy PolishQuantity.quantity/4 count labels. New or changed Gettext user-facing text uses ngettext and Accent; consult user-facing-text.
---

# Polish Quantity Labels

This skill documents the existing `PolishQuantity.quantity/4` utility for legacy
Polish quantity labels. For new or changed user-facing labels, follow
`user-facing-text`: use Gettext `ngettext` and translate through Accent rather
than hardcoding Polish forms with this utility.

## Shared Utility

For legacy labels that still use the utility, call
`FirmowidWeb.Infrastructure.Utilities.PolishQuantity.quantity/4`:

```elixir
alias FirmowidWeb.Infrastructure.Utilities.PolishQuantity

PolishQuantity.quantity(count, "transakcja", "transakcje", "transakcji")
```

The arguments are, in order:

1. integer quantity
2. singular noun form
3. paucal noun form
4. plural noun form

The function returns the number and correctly declined noun as one string.

## Constraints

The implementation and its colocated tests are authoritative for the declension
rules and examples. Pass an integer and the three forms for the specific phrase;
do not duplicate pluralization logic at the call site. Keep surrounding label text
outside the utility result, for example
`"#{PolishQuantity.quantity(count, ...)} / mies."`.
