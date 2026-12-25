/*---
name: Premia od projektu
version: "1.1"
author: Pracownia Modrzew
description: Liczy premię od marży każdego projektu w poprzednim miesiącu. Drobne poprawki.
operations:
  list_analysis_entries: "Przychody i koszty firmy: kwoty, kontrahenci, opisy, także przelewy pensji"
---*/
const PERCENT = 10;

const salaries = await tools.list_salaries({ all: true });
const today = new Date();
const month = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth() - 1, 1))
  .toISOString()
  .slice(0, 10);

const { entries } = await tools.list_analysis_entries({ input: { from: month, to: month } });

// Margins in grosze, because fractions of a zloty lose a grosz when rounded.
const margins = new Map();
for (const { allocation } of entries) {
  for (const { kind, name, amount_pln } of allocation) {
    if (kind !== "project") continue;
    margins.set(name, (margins.get(name) ?? 0) + Math.round(Number(amount_pln) * 100));
  }
}

const zloty = (grosze) => (grosze / 100).toFixed(2).replace(".", ",");

return {
  columns: ["Projekt", "Miesiąc", "Marża (zł)", `Premia ${PERCENT}% (zł)`],
  rows: [...margins]
    .sort(([, one], [, other]) => other - one)
    .map(([name, margin]) => [
      name,
      month.slice(0, 7),
      zloty(margin),
      zloty(Math.round((Math.max(margin, 0) * PERCENT) / 100)),
    ]),
};
