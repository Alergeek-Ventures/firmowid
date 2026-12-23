import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";

import { landingCtaProperties } from "../js/telemetry/landing-events.js";

test("home page calls to action keep their names", () => {
  for (const cta of ["hero_register", "hero_login", "navbar_trial", "footer_register", "footer_demo_booking"]) {
    assert.deepEqual(landingCtaProperties({ landingCta: cta }), { cta });
  }

  assert.deepEqual(
    landingCtaProperties({
      landingCta: "pricing_register",
      landingPlan: "firma",
      landingBillingPeriod: "yearly",
    }),
    { cta: "pricing_register", plan: "firma", billing_period: "yearly" },
  );
});

test("every call to action of the home page has a name", () => {
  const ctas = [
    "navbar_login", "navbar_trial", "hero_trial", "pricing_free", "pricing_przedsiebiorca",
    "pricing_firma", "final_trial", "demo_booking", "case_bonobo",
    "github", "open_source",
  ];

  for (const cta of ctas) assert.deepEqual(landingCtaProperties({ landingCta: cta }), { cta });
});

test("the KSeF page's sign-up step has a name", () => {
  assert.deepEqual(landingCtaProperties({ landingCta: "steps_register" }), { cta: "steps_register" });
});

test("unknown names and incomplete pricing clicks are not sent", () => {
  assert.equal(landingCtaProperties({ landingCta: "anything_else" }), null);
  assert.equal(landingCtaProperties({}), null);
  assert.equal(landingCtaProperties({ landingCta: "pricing_register", landingPlan: "firma" }), null);
});

test("every call to action in the page sources is on the list", () => {
  const root = new URL("../../", import.meta.url);
  const sources = ["priv/static/landing/", "lib/firmowid_web/"].flatMap((dir) =>
    readdirSync(new URL(dir, root), { recursive: true })
      .filter((file) => /\.(html|ex|heex)$/.test(file))
      .map((file) => readFileSync(new URL(`${dir}${file}`, root), "utf8")));
  const ctas = new Set(sources.flatMap((source) =>
    [...source.matchAll(/data-landing-cta="([^"#{}]+)"/g)].map((match) => match[1])));

  assert.ok(ctas.has("steps_trial") && ctas.has("pricing_register"));
  ctas.delete("pricing_register"); // needs a plan, checked below
  const unlisted = [...ctas].filter((cta) => !landingCtaProperties({ landingCta: cta }));
  assert.deepEqual(unlisted, []);
});

test("every plan on the pricing page is on the list", () => {
  const source = readFileSync(
    new URL("../../lib/firmowid_web/landing/components/pricing.ex", import.meta.url), "utf8");
  const plans = [...source.matchAll(/^\s+key: "([^"]+)",$/gm)].map((match) => match[1]);

  assert.equal(plans.length, 4);
  for (const landingPlan of plans) {
    assert.deepEqual(
      landingCtaProperties({ landingCta: "pricing_register", landingPlan, landingBillingPeriod: "monthly" }),
      { cta: "pricing_register", plan: landingPlan, billing_period: "monthly" },
    );
  }
});

test("every sign-up, login and demo link on the public pages is named", () => {
  const root = new URL("../../", import.meta.url);
  const unnamed = ["priv/static/landing/", "lib/firmowid_web/landing/"].flatMap((dir) =>
    readdirSync(new URL(dir, root), { recursive: true })
      .filter((file) => /\.(html|ex|heex)$/.test(file))
      .flatMap((file) => {
        const source = readFileSync(new URL(`${dir}${file}`, root), "utf8");
        const tags = source.match(/<[a-z.][\w.]*\s(?:[^<>"{]|"[^"]*"|\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\})*>/g) ?? [];
        return tags
          .filter((tag) => /(?:href|navigate|external)=(?:\{~p)?"(?:\/zarejestruj|\/zaloguj|https:\/\/cal\.com\/)/.test(tag))
          .filter((tag) => !tag.includes("data-landing-cta="))
          .map((tag) => `${file}: ${tag}`);
      }));

  assert.deepEqual(unnamed, []);
});
