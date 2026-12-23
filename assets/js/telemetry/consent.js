import { readCookie, writeCookie } from "./cookies.js";

const CONSENT_COOKIE = "cookie_consent";
const CONSENT_MAX_AGE_DAYS = 365;

export function consentStatus() {
  return readCookie(CONSENT_COOKIE);
}

export function consentAccepted() {
  return consentStatus() === "accepted";
}

export function consentRejected() {
  return consentStatus() === "rejected";
}

export function acceptConsent() {
  writeCookie(CONSENT_COOKIE, "accepted", CONSENT_MAX_AGE_DAYS);
}

export function rejectConsent() {
  writeCookie(CONSENT_COOKIE, "rejected", CONSENT_MAX_AGE_DAYS);
}
