import { consentAccepted } from "./consent.js";
import { telemetryConfig, telemetryContextProperties } from "./config.js";
import { sanitizeTelemetryUrl } from "./privacy.js";

// Click identifiers posthog-js stores as campaign params. UTM parameters stay.
const AD_CLICK_KEYS = [
  "gad_source", "mc_cid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "fbclid",
  "msclkid", "twclid", "li_fat_id", "igshid", "ttclid", "rdt_cid", "epik", "qclid",
  "sccid", "oppref", "bfcid", "irclid", "_kx",
];

const URL_PROPERTY_KEY = /(?:url|href|pathname|referrer)$/i;
const PATHNAME_PROPERTY_KEY = /pathname$/i;
const ABSOLUTE_URL = /^https?:\/\//i;
// Web-vitals attribution carries element selectors. A selector is free-form page markup and may
// quote an address (`a[href="…"]`), so it is dropped instead of being rewritten.
const FREE_FORM_ATTRIBUTION_KEYS = new Set(["target", "interactionTarget"]);
const PERSON_PROPERTIES = ["$set", "$set_once"];
const EMAIL_KEYS = new Set(["email", "email_domain", "$email", "$email_domain"]);
const REMOVED_KEYS = new Set([
  ...EMAIL_KEYS,
  "$el_text", "$selected_content", "title", "$search_keyword", "ph_keyword",
  "$session_entry_ph_keyword",
  "$sdk_debug_error_capturing_properties",
  "$exception_message", "$exception_values", "$exception_steps", "$issue_name", "$issue_description",
]);
// A rejected plain object gives its own `name` as the type, so only names of error classes pass.
const EXCEPTION_TYPE = /^(?:[A-Za-z]{0,60}(?:Error|Exception)|UnhandledRejection)$/;
const FUNCTION_NAME = /^[\w$.<>? ]{1,100}$/;
// Sentry's SDK ignores both messages by default; PostHog's does not.
// - ResizeObserver: the browser delivers the skipped notifications in the next frame, so nothing breaks.
// - "Script error.": all the browser says about an error in a script from another origin. Our pages
//   load their scripts from our own origin, so something else added that one, such as an extension.
const NOISE = /^(?:Uncaught )?(?:ResizeObserver loop |Script error\.?$)/;

function plainObject(value) {
  if (value === null || typeof value !== "object") return false;
  const prototype = Object.getPrototypeOf(value);
  return prototype === Object.prototype || prototype === null;
}

function clone(value) {
  if (Array.isArray(value)) return value.map(clone);
  if (plainObject(value)) return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, clone(item)]));
  if (value instanceof Date) return new Date(value.getTime());
  return value;
}

function sanitizeString(value, key) {
  if (URL_PROPERTY_KEY.test(key)) {
    return sanitizeTelemetryUrl(value, { output: PATHNAME_PROPERTY_KEY.test(key) ? "pathname" : "absolute" });
  }
  if (ABSOLUTE_URL.test(value)) return sanitizeTelemetryUrl(value, { output: "absolute" });
  return value;
}

// One rule for the whole payload: every address-carrying key and every absolute address at any
// depth is rewritten by sanitizeTelemetryUrl, and a value it cannot sanitize is dropped. Known
// event fields are not listed here, so a new SDK field cannot slip through by omission.
function sanitizeNested(value, key, insideAttribution = false) {
  if (Array.isArray(value)) {
    return value
      .map((item) => sanitizeNested(item, key, insideAttribution))
      .filter((item) => item !== undefined);
  }
  if (!plainObject(value)) {
    return typeof value === "string" ? sanitizeString(value, key) : clone(value);
  }

  const result = {};
  for (const [childKey, item] of Object.entries(value)) {
    if (childKey !== "token" && (REMOVED_KEYS.has(childKey) || childKey.startsWith("attr__"))) continue;
    if (insideAttribution && FREE_FORM_ATTRIBUTION_KEYS.has(childKey)) continue;
    const sanitized = sanitizeNested(item, childKey, childKey === "attribution");
    if (sanitized !== undefined) result[childKey] = sanitized;
  }
  return result;
}

// Heatmaps store their points under the page address as an object key, so they need their own
// rebuild: sanitize each key, merge points of addresses that collapse to the same value, and drop
// an address that cannot be sanitized.
function sanitizeHeatmapData(data) {
  if (!plainObject(data)) return undefined;

  const result = {};
  for (const [address, points] of Object.entries(data)) {
    const url = sanitizeTelemetryUrl(address, { output: "absolute" });
    if (url === undefined) continue;
    const sanitizedPoints = sanitizeNested(Array.isArray(points) ? points : [], "$heatmap_data");
    result[url] = (result[url] || []).concat(sanitizedPoints);
  }
  return result;
}

function scalar(value) {
  return typeof value === "string" || typeof value === "boolean" ||
    (typeof value === "number" && Number.isFinite(value));
}

function sanitizePersonProperties(properties) {
  if (!plainObject(properties)) return null;
  const result = {};
  for (const key of ["organization_id", "role", "plan"]) {
    if (scalar(properties[key])) result[key] = properties[key];
  }
  return result;
}

function sanitizePersonLocation(properties, key) {
  if (!(key in properties)) return;
  const personProperties = sanitizePersonProperties(properties[key]);
  if (personProperties === null) delete properties[key];
  else properties[key] = personProperties;
}

function sanitizeElementsChain(chain) {
  if (typeof chain !== "string") return undefined;

  const attribute = /([A-Za-z_$][A-Za-z0-9_$-]*)="([^"]*)"/g;
  const sanitized = chain.replace(attribute, (match, name, value) =>
    ["nth-child", "nth-of-type"].includes(name) && /^\d+$/.test(value) ? match : "",
  );
  const remainder = sanitized.replace(/(?:nth-child|nth-of-type)="\d+"/g, "");
  return /["']/.test(remainder) ? undefined : sanitized;
}

function scalarFields(value, names) {
  if (!plainObject(value)) return {};
  return Object.fromEntries(names.filter((name) => scalar(value[name])).map((name) => [name, value[name]]));
}

function sanitizeExceptionFrame(frame) {
  const result = scalarFields(frame, ["platform", "lineno", "colno", "in_app", "chunk_id"]);
  const filename = sanitizeTelemetryUrl(frame.filename, { output: "absolute" });
  if (filename !== undefined) result.filename = filename;
  if (typeof frame.function === "string" && FUNCTION_NAME.test(frame.function)) result.function = frame.function;
  return result;
}

// An exception keeps its type and where in the code it happened. Its message can quote what the
// page held, for example the text JSON.parse failed on, so it never leaves the browser; PostHog
// requires the field, hence the constant.
function sanitizeExceptionList(list) {
  if (!Array.isArray(list)) return undefined;
  return list.filter(plainObject).map((exception) => {
    const result = {
      type: typeof exception.type === "string" && EXCEPTION_TYPE.test(exception.type) ? exception.type : "Error",
      value: "[removed]",
      mechanism: scalarFields(exception.mechanism, ["type", "handled", "synthetic", "exception_id", "parent_id"]),
    };
    const frames = exception.stacktrace?.frames;
    if (Array.isArray(frames)) {
      result.stacktrace = { type: "raw", frames: frames.filter(plainObject).map(sanitizeExceptionFrame) };
    }
    return result;
  });
}

function sanitizeProperties(properties) {
  if (!plainObject(properties)) return null;
  const result = sanitizeNested(properties);
  // The registered super properties live in storage shared by every open tab, so another tab may
  // have overwritten them. The page itself says which surface it is.
  Object.assign(result, telemetryContextProperties());
  if (!consentAccepted()) {
    for (const key of AD_CLICK_KEYS) {
      delete result[key];
      delete result[`$initial_${key}`];
      delete result[`$session_entry_${key}`];
    }
    // A visitor who has not chosen yet gets no location either, until the server switches
    // geolocation on for everyone (see Firmowid.Analytics.location_and_recordings?/0).
    if (!telemetryConfig.analyticsLocationAndRecordings) result.$geoip_disable = true;
  }
  for (const key of PERSON_PROPERTIES) sanitizePersonLocation(result, key);
  if ("$elements" in result) {
    if (!Array.isArray(result.$elements)) delete result.$elements;
    else result.$elements = result.$elements.filter(plainObject).map((element) => {
      const structural = {};
      if (typeof element.tag_name === "string") structural.tag_name = element.tag_name;
      if (Array.isArray(element.classes) && element.classes.every((value) => typeof value === "string")) {
        structural.classes = [...element.classes];
      }
      for (const field of ["nth_child", "nth_of_type"]) {
        if (Number.isInteger(element[field]) && Number.isFinite(element[field])) structural[field] = element[field];
      }
      return structural;
    });
  }
  if ("$elements_chain" in result) {
    const chain = sanitizeElementsChain(result.$elements_chain);
    if (chain === undefined) delete result.$elements_chain;
    else result.$elements_chain = chain;
  }
  if ("$exception_list" in result) {
    const exceptions = sanitizeExceptionList(result.$exception_list);
    if (exceptions === undefined) delete result.$exception_list;
    else result.$exception_list = exceptions;
  }
  if ("$heatmap_data" in result) {
    const heatmap = sanitizeHeatmapData(result.$heatmap_data);
    if (heatmap === undefined || Object.keys(heatmap).length === 0) delete result.$heatmap_data;
    else result.$heatmap_data = heatmap;
  }
  return result;
}

// Runs before the message is removed: without it this noise looks like a real error.
function knownNoise({ event, properties }) {
  const exceptions = properties.$exception_list;
  return event === "$exception" && Array.isArray(exceptions) && exceptions.length > 0 &&
    exceptions.every((exception) => NOISE.test(exception?.value));
}

/** Clone and sanitize a PostHog event, or return null for malformed events and known noise. */
export function sanitizePosthogEvent(event) {
  try {
    if (!plainObject(event) || typeof event.uuid !== "string" || !event.uuid ||
      typeof event.event !== "string" || !event.event || !plainObject(event.properties) ||
      typeof event.properties.token !== "string" || !event.properties.token ||
      !(event.timestamp instanceof Date) || Number.isNaN(event.timestamp.getTime())) return null;
    if (knownNoise(event)) return null;
    const result = {
      uuid: event.uuid,
      event: event.event,
      properties: sanitizeProperties(event.properties),
      timestamp: new Date(event.timestamp.getTime()),
    };
    if (!result.properties) return null;
    for (const key of PERSON_PROPERTIES) {
      if (key in event) {
        const personProperties = sanitizePersonProperties(event[key]);
        if (personProperties !== null) result[key] = personProperties;
      }
    }
    return result;
  } catch (_error) {
    return null;
  }
}
