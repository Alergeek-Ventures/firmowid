// Browser check: opens pages of the running release in headless Chrome and fails on what a
// browser sees and the server-side tests cannot: console errors, uncaught exceptions, failed or
// 4xx/5xx requests, content security policy violations, a LiveSocket that is not connected two
// seconds after load, and hooks the markup names that the bundle does not register.
//
// The assertions are generic and no selector names an element of a page, so the check needs
// upkeep only when a listed path disappears. A finding that is accepted for now goes into
// known.tsv with its reason; anything else fails the job. run.sh starts it.
//
// Environment: BASE_URL, OUT_DIR, PW_DIR (where playwright-core is installed), CHROME_BIN,
// SEED_EMAIL, SEED_WORD, KNOWN_FILE, LOOPS (default 1),
// FAIL_ON_FINDINGS (1 exits 1 on a finding that is not known), PUBLIC_PAGES, APP_PAGES, CHROME_ARGS.
// Without SEED_EMAIL it opens the public pages only, which is the form for a run against production.
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";

const require = createRequire(path.join(process.env.PW_DIR || process.cwd(), "package.json"));
const { chromium } = require("playwright-core");

const BASE = (process.env.BASE_URL || "http://localhost:4000").replace(/\/$/, "");
const OUT = process.env.OUT_DIR || ".";
const LOOPS = Number(process.env.LOOPS || 1);
const SETTLE_MS = Number(process.env.SETTLE_MS || 2000);
const list = (name, fallback) => (process.env[name] || fallback).split(",").map((s) => s.trim()).filter(Boolean);
const PUBLIC_PAGES = list("PUBLIC_PAGES", "/,/cennik,/funkcje,/poradnik,/pomoc,/kontakt,/faq,/zaloguj,/rejestracja");
const APP_PAGES = list(
  "APP_PAGES",
  "/skrzynka,/fakturowanie,/analiza,/sprzedazowe,/czasosledz,/czasosledz/ewidencja,/ustawienia,/ustawienia/firma," +
    "/zarzadzanie/kontrahenci,/zarzadzanie/kontrahenci/dodaj,/zarzadzanie/projekty,/zarzadzanie/projekty/dodaj," +
    "/zarzadzanie/pracownicy,/delegacje/dodaj,/asystent",
);
// Links found on visited pages that match one of these are visited too (first match of each).
const FOLLOW = [/^\/sprzedazowe\/[0-9a-f-]{36}$/, /^\/kosztowe\/[0-9a-f-]{36}$/, /^\/zarzadzanie\/projekty\/[0-9a-f-]{36}$/, /^\/zarzadzanie\/pracownicy\/[0-9a-f-]{36}$/];

const norm = (text) =>
  String(text)
    .replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g, "<uuid>")
    .replace(/-[0-9a-f]{32}\./g, "-<digest>.")
    .replace(/phx-[A-Za-z0-9_-]{8,}/g, "phx-<id>")
    .replace(/\?vsn=d/g, "")
    .replace(/[?&](X-Amz-[A-Za-z-]+|token|_csrf_token)=[^&\s"']+/g, "")
    .replace(/nonce-[A-Za-z0-9+/=]+/g, "nonce-<n>")
    .replace(/\b\d{5,}\b/g, "<n>")
    .replace(/\s*\n\s*/g, " | ")
    .slice(0, 400);
// known.tsv: kind, page (regular expression), detail (regular expression), reason.
const KNOWN = (process.env.KNOWN_FILE && fs.existsSync(process.env.KNOWN_FILE) ? fs.readFileSync(process.env.KNOWN_FILE, "utf8") : "")
  .split("\n")
  .filter((line) => line.trim() && !line.startsWith("#"))
  .map((line) => {
    const [kind, page, detail, reason] = line.split("\t");
    return { kind, page: new RegExp(page || ""), detail: new RegExp(detail || ""), reason: reason || "", used: 0 };
  });
const knownFor = (page, kind, detail) => KNOWN.find((k) => k.kind === kind && k.page.test(page) && k.detail.test(detail));
const pathOf = (url) => {
  try {
    const u = new URL(url);
    return (u.origin === new URL(BASE).origin ? "" : u.origin) + u.pathname;
  } catch (_e) {
    return String(url).slice(0, 120);
  }
};

async function visit(context, target, opts = {}) {
  const page = await context.newPage();
  const findings = [];
  const info = { warnings: [], external: {}, requests: 0, bytes: 0, redirects: [] };
  const add = (kind, detail) => findings.push({ kind, detail: norm(detail) });
  let collecting = true;
  page.on("console", (msg) => {
    if (!collecting) return;
    if (msg.type() === "error") add("console-error", msg.text());
    else if (msg.type() === "warning") info.warnings.push(norm(msg.text()));
  });
  page.on("pageerror", (error) => collecting && add("uncaught-exception", (error && (error.stack || error.message)) || String(error)));
  page.on("requestfailed", (request) => {
    if (!collecting) return;
    const reason = (request.failure() && request.failure().errorText) || "failed";
    add(reason === "net::ERR_ABORTED" ? "request-aborted" : "request-failed", request.method() + " " + pathOf(request.url()) + " " + reason);
  });
  page.on("response", (response) => {
    if (!collecting) return;
    info.requests += 1;
    const url = response.url();
    if (!url.startsWith(BASE)) {
      const host = pathOf(url).replace(/^(https?:\/\/[^/]+).*/, "$1");
      info.external[host] = (info.external[host] || 0) + 1;
    }
    if (response.status() >= 400) add("http-" + (response.status() >= 500 ? "5xx" : "4xx"), response.request().method() + " " + pathOf(url) + " " + response.status());
  });
  await page.addInitScript(() => {
    window.__d1 = { csp: [], rejections: [] };
    document.addEventListener("securitypolicyviolation", (e) => {
      window.__d1.csp.push({ directive: e.effectiveDirective, blocked: e.blockedURI, disposition: e.disposition, source: e.sourceFile, line: e.lineNumber });
    });
    window.addEventListener("unhandledrejection", (e) => {
      window.__d1.rejections.push(String((e.reason && (e.reason.stack || e.reason.message)) || e.reason).slice(0, 300));
    });
  });

  const result = { path: target, findings, info };
  const started = Date.now();
  try {
    const response = await page.goto(BASE + target, { waitUntil: "load", timeout: 30000 });
    result.status = response ? response.status() : null;
    result.loadMs = Date.now() - started;
    result.finalPath = pathOf(page.url());
    if (result.finalPath !== target.split("?")[0]) info.redirects.push(result.finalPath);
    if (/^\/zaloguj/.test(result.finalPath) && opts.signedIn) add("lost-session", target + " ended on " + result.finalPath);
    await page.waitForTimeout(SETTLE_MS);
    const state = await page.evaluate(() => {
      const socket = window.liveSocket;
      const views = document.querySelectorAll("[data-phx-session]").length;
      const main = document.querySelector("[data-phx-main]");
      const names = [...new Set([...document.querySelectorAll("[phx-hook]")].map((el) => el.getAttribute("phx-hook")))];
      let unregistered = [];
      if (socket && typeof socket.getHookDefinition === "function") unregistered = names.filter((name) => !socket.getHookDefinition(name));
      else if (socket && socket.hooks) unregistered = names.filter((name) => !name.startsWith("Phoenix.") && !socket.hooks[name]);
      let transport = null;
      try {
        transport = socket && socket.socket && socket.socket.transport === window.WebSocket ? "websocket" : socket && socket.socket && socket.socket.transport ? "other" : null;
      } catch (_e) {
        transport = "unknown";
      }
      return {
        hasLiveSocket: !!socket,
        views,
        connected: !!(socket && socket.isConnected && socket.isConnected()),
        mainJoined: main ? main.classList.contains("phx-connected") : null,
        mainError: main ? main.classList.contains("phx-error") : null,
        transport,
        hooks: names,
        registered: socket && socket.hooks ? Object.keys(socket.hooks).length : null,
        unregistered,
        scripts: [...document.querySelectorAll("script[src]")].map((s) => new URL(s.src).pathname),
        // Rows often navigate with a JS command instead of an anchor, so paths are taken from the markup.
        links: [...new Set(document.documentElement.outerHTML.match(/\/[a-z][a-z\/-]*\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?=["'&\\?])/g) || [])].slice(0, 400),
        title: document.title,
        d1: window.__d1 || null,
      };
    });
    result.state = { ...state, links: undefined, d1: undefined };
    result.links = state.links;
    if (state.views > 0) {
      if (!state.hasLiveSocket) add("no-livesocket", "the page has LiveViews and no window.liveSocket");
      else if (!state.connected) add("livesocket-not-connected", "not connected " + SETTLE_MS + " ms after load");
      else if (state.mainJoined === false) add("main-view-not-joined", "main LiveView lacks phx-connected" + (state.mainError ? " and has phx-error" : ""));
      if (state.transport && state.transport !== "websocket") add("livesocket-fallback-transport", "transport is " + state.transport);
    }
    for (const name of state.unregistered) add("hook-not-registered", name);
    if (state.d1) {
      for (const v of state.d1.csp) add("csp-" + v.disposition, v.directive + " blocked " + (v.blocked || "") + " at " + pathOf(v.source || "") + ":" + v.line);
      for (const r of state.d1.rejections) add("unhandled-rejection", r);
    }
    if (opts.screenshot) await page.screenshot({ path: opts.screenshot, type: "jpeg", quality: 45 }).catch(() => {});
  } catch (error) {
    add("check-error", String((error && error.message) || error).split("\n")[0]);
  }
  result.totalMs = Date.now() - started;
  collecting = false;
  await page.close().catch(() => {});
  // The same event often arrives twice (console and network): keep one of each signature.
  const seen = new Set();
  result.findings = findings.filter((f) => {
    const key = f.kind + " " + f.detail;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
  return result;
}

async function signIn(context) {
  const page = await context.newPage();
  const steps = [];
  try {
    await page.goto(BASE + "/zaloguj-haslem", { waitUntil: "load", timeout: 30000 });
    steps.push("opened " + pathOf(page.url()));
    const email = page.locator("#login_form input[type=email], #login_form input[name*=email]").first();
    const word = page.locator("#login_form input[type=password]").first();
    await email.fill(process.env.SEED_EMAIL || "", { timeout: 8000 });
    await word.fill(process.env.SEED_WORD || "", { timeout: 8000 });
    await Promise.all([page.waitForNavigation({ timeout: 20000 }).catch(() => {}), word.press("Enter")]);
    await page.waitForLoadState("load").catch(() => {});
    steps.push("after the form: " + pathOf(page.url()));
  } catch (error) {
    steps.push("form sign-in failed: " + String(error.message).split("\n")[0]);
  }
  let ok = !/^\/zaloguj/.test(pathOf(page.url())) && pathOf(page.url()) !== "about:blank";
  if (!ok) {
    // Second way in: post the form the page would post.
    try {
      const html = await (await context.request.get(BASE + "/zaloguj-haslem")).text();
      const csrf = (html.match(/name="csrf-token" content="([^"]+)"/) || html.match(/content="([^"]+)" name="csrf-token"/) || [])[1] || "";
      const response = await context.request.post(BASE + "/auth/user/password/sign_in", {
        form: { _csrf_token: csrf, "user[email]": process.env.SEED_EMAIL || "", "user[password]": process.env.SEED_WORD || "" },
      });
      steps.push("posted the form: " + response.status() + " " + pathOf(response.url()));
      ok = response.ok() && !/^\/zaloguj/.test(pathOf(response.url()));
    } catch (error) {
      steps.push("post sign-in failed: " + String(error.message).split("\n")[0]);
    }
  }
  await page.close().catch(() => {});
  return { ok, steps };
}

const report = { base: BASE, startedAt: new Date().toISOString(), loops: [], phases: {} };
const timed = async (name, fn) => {
  const t = Date.now();
  try {
    return await fn();
  } finally {
    report.phases[name] = (report.phases[name] || 0) + Date.now() - t;
  }
};
const write = () => fs.writeFileSync(path.join(OUT, "browser-check.json"), JSON.stringify(report, null, 1));

let browser;
// CHROME_ARGS: extra flags, separated by ";;" (run.sh maps the storage host to its container).
const EXTRA_ARGS = (process.env.CHROME_ARGS || "").split(";;").filter(Boolean);
const candidates = [process.env.CHROME_BIN, "/usr/bin/google-chrome", "/usr/bin/chromium-browser", "/usr/bin/chromium"].filter(Boolean);
await timed("launch", async () => {
  for (const executablePath of candidates) {
    try {
      browser = await chromium.launch({ executablePath, headless: true, args: ["--no-sandbox", "--disable-gpu", "--disable-dev-shm-usage", ...EXTRA_ARGS] });
      report.browser = executablePath + " " + browser.version();
      break;
    } catch (error) {
      report.launchErrors = (report.launchErrors || []).concat(executablePath + ": " + String(error.message).split("\n")[0]);
    }
  }
});
if (!browser) {
  write();
  console.log("BROWSER could not start: " + JSON.stringify(report.launchErrors));
  process.exit(2);
}
console.log("BROWSER " + report.browser);
fs.mkdirSync(path.join(OUT, "shots"), { recursive: true });
const shot = (loop, p) => (loop === 1 ? path.join(OUT, "shots", (p === "/" ? "home" : p.replace(/^\//, "").replace(/[^a-z0-9]+/gi, "_")).slice(0, 60) + ".jpg") : null);

for (let loop = 1; loop <= LOOPS; loop++) {
  const entry = { loop, pages: [] };
  const t0 = Date.now();
  // A fresh profile per loop: no cache, no cookies, as a first visit.
  const guest = await browser.newContext({ locale: "pl-PL", viewport: { width: 1366, height: 900 } });
  await timed("public_pages", async () => {
    for (const p of PUBLIC_PAGES) entry.pages.push({ group: "public", ...(await visit(guest, p, { screenshot: shot(loop, p) })) });
  });
  await guest.close();
  const user = await browser.newContext({ locale: "pl-PL", viewport: { width: 1366, height: 900 } });
  // Without an account (after a deploy, against production) only the public pages are opened.
  entry.signIn = process.env.SEED_EMAIL ? await timed("sign_in", () => signIn(user)) : { ok: true, skipped: true, steps: ["no account given: public pages only"] };
  if (entry.signIn.ok && !entry.signIn.skipped) {
    const follow = [];
    await timed("app_pages", async () => {
      for (const p of APP_PAGES) {
        const r = await visit(user, p, { signedIn: true, screenshot: shot(loop, p) });
        entry.pages.push({ group: "app", ...r });
        for (const pattern of FOLLOW) {
          const hit = (r.links || []).find((href) => pattern.test(href));
          if (hit && !follow.some((f) => pattern.test(f))) follow.push(hit);
        }
      }
      for (const p of follow) {
        const r = await visit(user, p, { signedIn: true, screenshot: shot(loop, norm(p)) });
        entry.pages.push({ group: "app-followed", ...r, path: norm(p) });
      }
    });
  }
  await user.close();
  for (const page of entry.pages) delete page.links;
  entry.ms = Date.now() - t0;
  report.loops.push(entry);
  write();
}
await browser.close();

// Summary: one line per page of the first loop, then every finding with the loops it appeared in.
const bySignature = new Map();
for (const loop of report.loops)
  for (const page of loop.pages)
    for (const f of page.findings) {
      const key = [page.path, f.kind, f.detail].join("\t");
      bySignature.set(key, (bySignature.get(key) || []).concat(loop.loop));
    }
report.findings = [];
report.known = [];
for (const [key, loops] of bySignature) {
  const [page, kind, detail] = key.split("\t");
  const known = knownFor(page, kind, detail);
  if (known) {
    known.used += 1;
    report.known.push({ key, loops, reason: known.reason });
  } else report.findings.push({ key, loops });
}
report.unstable = report.findings.filter((f) => f.loops.length !== LOOPS).length;
write();
for (const loop of report.loops) {
  console.log("LOOP " + loop.loop + " " + loop.ms + " ms, " + loop.pages.length + " pages, sign-in " + (loop.signIn.ok ? "ok" : "FAILED") + " (" + loop.signIn.steps.join("; ") + ")");
}
for (const page of report.loops[0].pages) {
  const s = page.state || {};
  console.log(
    ["PAGE", page.group, page.path, page.status, "final " + page.finalPath, "load " + page.loadMs + " ms", "views " + s.views, "connected " + s.connected,
      "transport " + s.transport, "hooks " + (s.hooks || []).length + "/" + s.registered, "requests " + page.info.requests, "findings " + page.findings.length,
      "warnings " + page.info.warnings.length, "external " + JSON.stringify(page.info.external)].join("\t"),
  );
}
for (const f of report.findings) console.log("FINDING\tloops " + f.loops.join(",") + "\t" + f.key);
console.log("KNOWN " + report.known.length + " findings matched known.tsv; entries that matched nothing: " + (KNOWN.filter((k) => !k.used).map((k) => k.kind + " " + k.detail.source).join("; ") || "none"));
const kinds = {};
for (const f of report.findings) kinds[f.key.split("\t")[1]] = (kinds[f.key.split("\t")[1]] || 0) + 1;
console.log("FINDINGS " + report.findings.length + " distinct, " + report.unstable + " not in every loop, by kind " + JSON.stringify(kinds));
const hooksSeen = new Set();
for (const page of report.loops[0].pages) for (const h of (page.state && page.state.hooks) || []) hooksSeen.add(h);
console.log("HOOKS mounted on the visited pages: " + hooksSeen.size + " " + [...hooksSeen].sort().join(","));
console.log("PHASES_MS " + JSON.stringify(report.phases));
const bad = report.findings.length + report.loops.filter((l) => !l.signIn.ok).length;
process.exit(process.env.FAIL_ON_FINDINGS === "1" && bad > 0 ? 1 : 0);
