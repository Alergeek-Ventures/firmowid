"""Opens the views a dependency update can break and fails on what the browser reports.

It needs the running application (mix dev.up) with its seeds and a Playwright browser. Without one,
as in a sandbox, let Nix bring both, outside devenv shell:

    E='with import <nixpkgs> {}; [ (python3.withPackages (p: [p.playwright])) playwright-driver.browsers ]'
    export PLAYWRIGHT_BROWSERS_PATH=$(nix eval --raw --impure \
      --expr 'with import <nixpkgs> {}; playwright-driver.browsers.outPath')
    nix shell --impure --expr "$E" -c python3 scripts/deps_smoke.py /tmp/smoke

It writes a screenshot of each view to the directory. Look at them: a broken layout is no error.
"""

import re
import sys
from pathlib import Path

from playwright.sync_api import Error as PlaywrightError
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
ENV = ROOT / ".env.worktree"
PORT = re.search(r"^PORT=(\d+)", ENV.read_text() if ENV.exists() else "", re.M)
BASE = f"http://localhost:{PORT[1] if PORT else 4000}"
LOG = ROOT / "tmp/phoenix.log"
OUT = Path(sys.argv[1])
# What development always prints: Tidewave's toolbar against the report-only policy, and a
# LiveView, LiveDebugger or reload socket that a navigation closes. That LiveView gets through its WebSocket at
# all is checked by its frames below: without one it falls back to long polling and still works.
EXPECTED = (
    r"Report-Only|tidewave|was interrupted while the page was loading|live_reload/socket"
    r"|can.t establish a connection to the server at ws://\S+/(live|client)/websocket"
)

errors = []
frames = []


def main(page):
    def shot(name):
        page.wait_for_timeout(1500)
        page.screenshot(path=OUT / f"{name}.png")
        print(name, page.url.removeprefix(BASE))

    def view(name, path):
        # Leave the old view first: a navigation closes its socket, and LiveView then reloads it
        # after 5 to 10 seconds, which aborts a new view that is slow on a fresh application.
        page.goto("about:blank")
        page.goto(BASE + path)
        page.wait_for_selector("[data-phx-main].phx-connected")
        shot(name)

    def first(pattern):
        page.wait_for_selector(f"a[href^='{pattern}/']")
        paths = page.eval_on_selector_all("a[href]", "links => links.map((a) => a.getAttribute('href'))")
        return next(path for path in paths if re.match(pattern + r"/[0-9a-f-]{36}", path))

    for _ in range(60):  # mix dev.up returns before Phoenix listens
        try:
            page.goto(BASE + "/zaloguj-haslem")
            break
        except PlaywrightError:
            page.wait_for_timeout(2000)
    page.wait_for_selector("[data-phx-main].phx-connected")
    page.locator("input[type=email]:visible").first.fill("kinga@biurocyfrowe.pl")
    page.locator("input[type=password]:visible").first.fill("kolejka123456")
    page.keyboard.press("Enter")
    page.wait_for_url(lambda url: "zaloguj" not in url)

    view("inbox", "/skrzynka")
    view("invoices", "/fakturowanie?filtr=faktury")
    sales, cost = first("/sprzedazowe"), first("/kosztowe")
    view("sales-invoice", sales)
    view("cost-invoice", cost)
    page.get_by_text("Pokaż fakturę").first.click()
    page.wait_for_selector("[id^=invoice-preview-] canvas")  # pdf.js drew the file
    shot("cost-invoice-pdf")
    view("analysis", "/analiza")
    view("assistant", "/asystent")
    page.goto(BASE + "/poradnik/alternatywa-dla-ifirmy")
    page.wait_for_selector("main h2")
    if re.search(r"\*\*|\]\(", page.locator("main").inner_text()):
        errors.append("guide: Markdown shows as text")
    shot("guide")


OUT.mkdir(parents=True, exist_ok=True)
logged = LOG.stat().st_size if LOG.exists() else 0
with sync_playwright() as playwright:
    tab = playwright.firefox.launch().new_page(viewport={"width": 1440, "height": 900})
    tab.on("console", lambda m: m.type == "error" and errors.append(f"{tab.url}: {m.text[:300]}"))
    tab.on("pageerror", lambda error: errors.append(f"{tab.url}: {str(error)[:300]}"))
    tab.on("response", lambda r: r.status >= 500 and errors.append(f"{r.url}: {r.status}"))
    tab.on("websocket", lambda s: "/live/websocket" in s.url and s.on("framereceived", lambda _: frames.append(s.url)))
    main(tab)
if not frames:
    errors.append("LiveView received nothing through its WebSocket")

errors = [error for error in errors if not re.search(EXPECTED, error)]
# A view that crashes after it connected reports it only here. LiveDebugger then cannot trace it.
with LOG.open() as log:
    log.seek(logged)
    errors += re.findall(r"^.*\[error\](?!.*send tracing).*(?:\n(?!.*\[\w+\]).*){0,3}", log.read(), re.M)
print("\n".join(errors) or "no errors")
sys.exit(bool(errors))
