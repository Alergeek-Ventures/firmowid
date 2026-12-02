import { readCookie, writeCookie, removeCookie } from "./cookies";

const INTERNAL_COOKIE = "fw_internal";
const LEGACY_STORAGE_KEY = "fw_internal";
const INTERNAL_MAX_AGE_DAYS = 365;

// Team members mark their browser with ?internal=1 (and clear it with ?internal=0) so their
// own visits can be filtered out of dashboards via is_internal. The marker lives in a first-party
// cookie, so a server-side event can carry it too.
export function internalTraffic() {
  try {
    const flag = new URLSearchParams(window.location.search).get("internal");
    if (flag === "1") writeCookie(INTERNAL_COOKIE, "1", INTERNAL_MAX_AGE_DAYS);
    if (flag === "0") {
      removeCookie(INTERNAL_COOKIE);
      window.localStorage.removeItem(LEGACY_STORAGE_KEY);
      return false;
    }

    migrateLegacyMarker();

    if (readCookie(INTERNAL_COOKIE) === "1") {
      // Safari caps script-written cookies at seven days, so every visit renews the marker
      // of a browser that is already marked. Nothing is written for anyone else.
      writeCookie(INTERNAL_COOKIE, "1", INTERNAL_MAX_AGE_DAYS);
      return true;
    }

    return false;
  } catch (_error) {
    return false;
  }
}

// The marker used to live only in localStorage, which the server cannot read. Move it once.
function migrateLegacyMarker() {
  const legacyMarker = window.localStorage.getItem(LEGACY_STORAGE_KEY);
  if (legacyMarker === null) return;

  if (legacyMarker === "1" && !readCookie(INTERNAL_COOKIE)) {
    writeCookie(INTERNAL_COOKIE, "1", INTERNAL_MAX_AGE_DAYS);
  }

  window.localStorage.removeItem(LEGACY_STORAGE_KEY);
}
