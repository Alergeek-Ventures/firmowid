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

const margins = new Map();
for (const { allocation } of entries) {
  for (const { kind, name, amount_pln } of allocation) {
    if (kind === "project") margins.set(name, (margins.get(name) ?? 0) + Number(amount_pln));
  }
}

const zloty = (amount) => (Math.round(amount * 100) / 100).toFixed(2).replace(".", ",");

return {
  columns: ["Projekt", "Miesiąc", "Marża (zł)", `Premia ${PERCENT}% (zł)`],
  rows: [...margins]
    .sort(([, one], [, other]) => other - one)
    .map(([name, margin]) => [
      name,
      month.slice(0, 7),
      zloty(margin),
      zloty((Math.max(margin, 0) * PERCENT) / 100),
    ]),
};
