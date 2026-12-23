// What the public pages may report: a fixed list of names.
// Anything outside these lists is dropped before it reaches PostHog.

const LANDING_CTAS = new Set([
  // Pages built from the landing components
  "hero_register",
  "hero_login",
  "navbar_trial",
  "pricing_register",
  "footer_register",
  "footer_demo_booking",
  // Home page and the KSeF pricing page
  "navbar_login",
  "hero_trial",
  "steps_trial",
  "pricing_free",
  "pricing_mini",
  "pricing_przedsiebiorca",
  "pricing_firma",
  "final_trial",
  // KSeF page only
  "steps_register",
  "demo_booking",
  "case_bonobo",
  "github",
  "open_source",
  // Box about Firmowid under a guide
  "guide_register",
  "guide_register_top",
  "guide_feature",
  // Pages of a feature
  "feature_register",
  "feature_plugin",
  "feature_demo_booking",
]);
const LANDING_PLANS = new Set(["free", "mini", "przedsiebiorca", "firma"]);
const LANDING_BILLING_PERIODS = new Set(["monthly", "yearly"]);

/** Properties of `landing_cta_clicked` for an element's dataset, or null when it is not a known CTA. */
export function landingCtaProperties(dataset) {
  const cta = dataset?.landingCta;
  if (!LANDING_CTAS.has(cta)) return null;

  const properties = { cta };
  if (cta === "pricing_register") {
    if (!LANDING_PLANS.has(dataset.landingPlan) ||
      !LANDING_BILLING_PERIODS.has(dataset.landingBillingPeriod)) return null;
    properties.plan = dataset.landingPlan;
    properties.billing_period = dataset.landingBillingPeriod;
  }
  return properties;
}
