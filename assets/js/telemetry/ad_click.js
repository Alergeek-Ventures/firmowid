import { consentAccepted } from "./consent";
import { readCookie, removeCookie, writeCookie } from "./cookies";

const AD_CLICK_COOKIE = "fw_ad_click";
const AD_CLICK_MAX_AGE_DAYS = 90;
// Google Ads adds one of these to the landing address. gbraid and wbraid replace gclid for
// some iOS traffic.
const AD_CLICK_KEYS = ["gclid", "gbraid", "wbraid"];
const AD_CLICK_ID = /^[\w-]{1,200}$/;

// Remembers the Google Ads click a visitor arrived from, only after they accepted the cookie
// banner, so the account they create can be reported back to Google Ads as a conversion. The
// server reads the cookie when the account is created (see
// FirmowidWeb.Infrastructure.Utilities.PosthogVisitor). Value: "<key>:<id>:<unix seconds>".
export function rememberAdClick() {
  if (!consentAccepted()) return;

  const params = new URLSearchParams(window.location.search);
  const key = AD_CLICK_KEYS.find((name) => AD_CLICK_ID.test(params.get(name) || ""));
  if (!key) return;

  const clickedAt = Math.floor(Date.now() / 1000);
  writeCookie(AD_CLICK_COOKIE, `${key}:${params.get(key)}:${clickedAt}`, AD_CLICK_MAX_AGE_DAYS);
}

export function forgetAdClick() {
  if (readCookie(AD_CLICK_COOKIE)) removeCookie(AD_CLICK_COOKIE);
}
