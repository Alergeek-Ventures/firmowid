// The segment after each of these identifies something private: a password reset,
// e-mail confirmation or sign-in code token, a shared invoice's token, or a counterparty's
// website domain. A guest's pro forma is in its address whole.
const SENSITIVE_ROUTES = new Set([
  "resetuj-haslo",
  "potwierdz-email",
  "zaloguj-kodem",
  "faktura",
  "logotypy",
  "pro-forma-bez-konta",
]);
const DELEGATION_ROUTE = "delegacje";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const HEX_ID = /^[0-9a-f]{32}$/i;

function redactPathname(pathname) {
  const segments = pathname.split("/");
  let redactNext = null;

  return segments.map((segment) => {
    const decodedSegment = decodeURIComponent(segment);
    const normalizedSegment = decodedSegment.toLowerCase();
    if (redactNext === "token" && segment !== "") {
      redactNext = null;
      return ":redacted";
    }
    if (redactNext === "delegation" && segment !== "") {
      redactNext = null;
      // /delegacje/dodaj is the fixed form address; every other reference identifies the employee.
      return normalizedSegment === "dodaj" ? segment : ":redacted";
    }
    if (SENSITIVE_ROUTES.has(normalizedSegment)) {
      redactNext = "token";
      return segment;
    }
    if (normalizedSegment === DELEGATION_ROUTE) {
      redactNext = "delegation";
      return segment;
    }
    return UUID.test(decodedSegment) || HEX_ID.test(decodedSegment) ? ":id" : segment;
  }).join("/");
}

/** Return a query- and hash-free URL safe for telemetry. */
export function sanitizeTelemetryUrl(value, { output = "default" } = {}) {
  if (typeof value !== "string" || (!value.startsWith("/") && !/^https?:\/\//i.test(value))) {
    return undefined;
  }

  try {
    const parsed = new URL(value, window.location.origin);
    if (!/^https?:$/.test(parsed.protocol)) return undefined;
    if (value.startsWith("/") && parsed.origin !== window.location.origin) return undefined;
    if (parsed.username || parsed.password) return undefined;
    parsed.search = "";
    parsed.hash = "";
    parsed.pathname = redactPathname(parsed.pathname);
    if (output === "pathname") return parsed.pathname;
    return output === "absolute" || parsed.origin !== window.location.origin ? parsed.href : parsed.pathname;
  } catch (_error) {
    return undefined;
  }
}