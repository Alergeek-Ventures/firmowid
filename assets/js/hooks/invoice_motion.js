// Motion of the single invoice page.
//
// `MotionCard` sits on a card (a panel) and plays the change whenever its
// data-motion-key changes, whatever changed it (a click, another tab, a reconnect):
// the white card stays and resizes, the old content fades out over the new one, and
// the settlement status (`data-motion-anchor`) glides from its old place to the new one.
//
// `InvoiceMotion` sits on "Skip" and on its undo. The status first changes in place
// (Figma "Płatność / Status rozliczenia"): on Skip the tile grows and turns "settled"
// while the button shrinks to its icon, on undo the other way round. Only then does
// it send its `phx-click` event.
//
// Under reduced motion the click goes straight to LiveView and the card only fades.

const EASE_OUT = "cubic-bezier(0.23, 1, 0.32, 1)";
const EASE_IN_OUT = "cubic-bezier(0.77, 0, 0.175, 1)";
const SKIP_TIME = 300;
// The panel resizes once the cross-fade is under way, quickly at first and settling
// softly, so it reads as folding up rather than being cut.
const MORPH = 400;
const MORPH_DELAY = 100;
const SETTLE = "cubic-bezier(0.32, 0.72, 0, 1)";
// The old content stays until the new one is nearly there: never an empty card.
const FADE_OUT = 180;
const ARRIVE = 200;
// How long after a change the card keeps following content that is still being drawn.
const FOLLOW_TIME = 3000;

const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

// What cross-fades when the panel changes: everything but the settlement status, which
// moves across the change instead.
const fadeTargets = (root) =>
  [...root.children].flatMap((child) => {
    if (child.hasAttribute("data-motion-anchor")) return [];
    return child.querySelector("[data-motion-anchor]") ? fadeTargets(child) : [child];
  });

const textOf = (node) => node.textContent.replace(/\s+/g, " ").trim();

const offsetIn = (node, box) => {
  const rect = node.getBoundingClientRect();
  return { x: rect.left - box.left, y: rect.top - box.top, width: rect.width };
};

// A picture of the old content, laid over the new one while it fades: no moment of an
// empty card. It is only looked at: no ids, hooks or events.
const ghostOf = (card) => {
  const ghost = card.cloneNode(true);
  [ghost, ...ghost.querySelectorAll("[id], [phx-hook]")].forEach((node) => {
    node.removeAttribute("id");
    node.removeAttribute("phx-hook");
  });
  ghost.querySelectorAll("[data-motion-anchor]").forEach((node) => (node.style.visibility = "hidden"));
  ghost.setAttribute("aria-hidden", "true");
  ghost.inert = true;
  return ghost;
};

export const InvoiceMotion = {
  mounted() {
    this.onClick = (event) => {
      if (reducedMotion() || this.el.disabled) return;
      // Ahead of LiveView's own click handler on window: the event is pushed below.
      event.preventDefault();
      event.stopPropagation();
      if (this.busy) return;
      this.busy = true;
      this.play().finally(() => (this.busy = false));
    };
    this.el.addEventListener("click", this.onClick);
  },

  destroyed() {
    this.el.removeEventListener("click", this.onClick);
  },

  async play() {
    // First the status changes in place; the panel then changes around it (MotionCard).
    const group = this.el.closest("[data-skip-group]");
    group?.setAttribute("data-skipping", "");
    await new Promise((resolve) => setTimeout(resolve, SKIP_TIME));

    const pushed = this.pushEvent(this.el.getAttribute("phx-click"), {});
    // When the server answers without changing the panel (an error, no permission),
    // the status goes back.
    Promise.resolve(pushed)
      .catch(() => {})
      .then(() => new Promise((resolve) => setTimeout(resolve, 300)))
      .then(() => {
        if (group?.isConnected) group.removeAttribute("data-skipping");
      });
  },
};

export const MotionCard = {
  mounted() {
    this.key = this.el.dataset.motionKey;
  },

  beforeUpdate() {
    // What the card looked like, to change from instead of jumping.
    const box = this.el.getBoundingClientRect();
    const anchor = this.el.querySelector("[data-motion-anchor]");
    this.before = {
      height: box.height,
      width: box.width,
      anchor: anchor && offsetIn(anchor, box),
      ghost: ghostOf(this.el),
    };
  },

  destroyed() {
    this.stopFollowing();
  },

  stopFollowing() {
    this.watch?.disconnect();
    clearTimeout(this.watchTimer);
  },

  // A preview reaches its full size after this update (hooks draw the PDF pages and the
  // KSeF document, and scale the HTML invoice), so the height measured above can be far
  // too short. While the content settles, the card glides on to its real height instead
  // of stopping short and snapping.
  followContent(card, ghost, morph, target) {
    this.stopFollowing();
    let animation = morph;
    let goal = target;
    // The old content's picture is laid over the card and must not count as content.
    const natural = () =>
      [...card.children].reduce(
        (bottom, child) =>
          child === ghost ? bottom : Math.max(bottom, child.offsetTop + child.offsetHeight),
        0
      ) + parseFloat(getComputedStyle(card).paddingBottom);

    this.watch = new ResizeObserver(() => {
      const next = natural();
      if (Math.abs(next - goal) < 2) return;
      const from = animation.playState === "running" ? card.getBoundingClientRect().height : goal;
      goal = next;
      animation.cancel();
      animation = card.animate(
        [
          { height: `${from}px`, overflow: "clip" },
          { height: `${next}px`, overflow: "clip" },
        ],
        { duration: MORPH, easing: SETTLE }
      );
    });
    [...card.children].forEach((child) => child !== ghost && this.watch.observe(child));
    this.watchTimer = setTimeout(() => this.watch.disconnect(), FOLLOW_TIME);
  },

  updated() {
    const key = this.el.dataset.motionKey;
    const before = this.before;
    this.before = null;
    if (key === this.key) return;
    this.key = key;

    const card = this.el;
    if (reducedMotion()) {
      card.animate([{ opacity: 0 }, { opacity: 1 }], { duration: ARRIVE, easing: EASE_OUT });
      return;
    }
    const box = card.getBoundingClientRect();
    // A new state: the white card stays and resizes; the old content fades out over the
    // new one fading in, and the settlement status glides to its new place.
    const options = { duration: MORPH, delay: MORPH_DELAY, easing: SETTLE, fill: "backwards" };
    // The card is `relative` (InvoicePage.panel), so the ghost below lies on it.
    const morph = card.animate(
      [
        { height: `${before.height}px`, overflow: "clip" },
        { height: `${box.height}px`, overflow: "clip" },
      ],
      options
    );
    // Only the invoice panel's preview arrives late; other cards (the summary band) settle at once.
    if (card.hasAttribute("data-motion-follow")) this.followContent(card, before.ghost, morph, box.height);

    const ghost = before.ghost;
    // Only what changed cross-fades: a part that reads the same stays still.
    const kept = new Set();
    [...card.children].forEach((child, index) => {
      const old = ghost.children[index];
      if (old && textOf(old) === textOf(child) && old.className === child.className) {
        old.style.visibility = "hidden";
        kept.add(child);
      }
    });
    // Taken before the ghost joins the card, which must not fade in with them.
    const arriving = fadeTargets(card).filter((child) => !kept.has(child));
    Object.assign(ghost.style, {
      position: "absolute",
      inset: "0 auto auto 0",
      width: `${before.width}px`,
      height: `${before.height}px`,
      margin: "0",
      background: "transparent",
      pointerEvents: "none",
    });
    card.appendChild(ghost);
    ghost
      .animate([{ opacity: 1 }, { opacity: 0 }], {
        duration: FADE_OUT,
        easing: EASE_IN_OUT,
        fill: "forwards",
      })
      .finished.catch(() => {})
      .finally(() => ghost.remove());

    const anchor = card.querySelector("[data-motion-anchor]");
    const now = anchor && offsetIn(anchor, box);
    const moves =
      now &&
      before.anchor &&
      (Math.abs(before.anchor.x - now.x) > 1 || Math.abs(before.anchor.y - now.y) > 1);

    // New content on the status's way appears once it has passed, the rest at once.
    const path = moves && {
      top: Math.min(before.anchor.y, now.y),
      bottom: Math.max(before.anchor.y, now.y) + anchor.offsetHeight,
      left: Math.min(before.anchor.x, now.x),
      right: Math.max(before.anchor.x, now.x) + now.width,
    };
    const onPath = (node) => {
      if (!path) return false;
      const rect = offsetIn(node, box);
      return (
        rect.x < path.right &&
        rect.x + rect.width > path.left &&
        rect.y < path.bottom &&
        rect.y + node.getBoundingClientRect().height > path.top
      );
    };
    arriving.forEach((child) => {
      child.animate([{ opacity: 0 }, { opacity: 1 }], {
        duration: ARRIVE,
        delay: onPath(child) ? MORPH_DELAY + MORPH * 0.5 : 100,
        easing: EASE_OUT,
        fill: "backwards",
      });
    });

    if (moves) {
      anchor.animate(
        [
          { transform: `translate(${before.anchor.x - now.x}px, ${before.anchor.y - now.y}px)` },
          { transform: "translate(0, 0)" },
        ],
        options
      );
    }
  },
};
