import tippy from "tippy.js";

// The first tooltip waits for its delay so a passing pointer opens nothing;
// while one is open, or shortly after it closed, the next opens at once and
// without animation, so moving along a row of controls reads them off.
const WARM_MS = 400;
const SHOW_MS = 150;
const HIDE_MS = 100;
let warmUntil = 0;

const warmProps = { delay: 0, duration: 0 };

const anyOpen = () => document.querySelector("[data-tippy-root] > .tippy-box[data-state='visible']") !== null;

const motionProps = {
  duration: [SHOW_MS, HIDE_MS],
  onCreate(instance) {
    instance.coldProps = { delay: instance.props.delay, duration: instance.props.duration };
  },
  onTrigger(instance) {
    const warm = anyOpen() || performance.now() < warmUntil;
    instance.setProps(warm ? warmProps : instance.coldProps);
  },
  onHide() {
    warmUntil = performance.now() + WARM_MS;
  }
};

// Every element the selector matches: the tooltip shows when any of them is cut.
function truncateTargets(el) {
  const selector = el.dataset.tippyTruncateSelector;
  const targets = selector ? [...el.querySelectorAll(selector)] : [];

  return targets.length > 0 ? targets : [el];
}

// With data-tippy-focus-within, keyboard focus anywhere inside that ancestor shows
// the tooltip too: the text itself takes no tab stop.
function followFocus(el, instance) {
  const ancestor = el.dataset.tippyFocusWithin && el.closest(el.dataset.tippyFocusWithin);

  if (!ancestor) return;

  el._tippyFocus = new AbortController();
  const { signal } = el._tippyFocus;

  ancestor.addEventListener("focusin", (event) => event.target.matches(":focus-visible") && instance.show(), { signal });
  ancestor.addEventListener("focusout", () => instance.hide(), { signal });
}

function mountTippy(el, { onlyWhenTruncated = false } = {}) {
  el._tippyFocus?.abort();
  el._tippy?.destroy();

  if (onlyWhenTruncated && truncateTargets(el).every((target) => target.scrollWidth <= target.clientWidth)) {
    return;
  }

  // focusin keeps tooltips on wrappers visible when a nested control gets keyboard focus.
  followFocus(el, tippy(el, { arrow: false, trigger: "mouseenter focusin", ...motionProps }));
}

function truncatedHook() {
  return {
    mounted() {
      this.resizeObserver = new ResizeObserver(() => {
        mountTippy(this.el, { onlyWhenTruncated: true });
      });

      this.resizeObserver.observe(this.el);

      truncateTargets(this.el)
        .filter((target) => target !== this.el)
        .forEach((target) => this.resizeObserver.observe(target));

      mountTippy(this.el, { onlyWhenTruncated: true });
    },

    updated() {
      mountTippy(this.el, { onlyWhenTruncated: true });
    },

    destroyed() {
      this.resizeObserver?.disconnect();
      this.el._tippyFocus?.abort();
      this.el._tippy?.destroy();
    }
  };
}

export const Tippy = {
  mounted() {
    mountTippy(this.el);
  },

  // Refreshing the content in place keeps an open tooltip open while LiveView
  // patches its element, for example during a live-saved rename.
  updated() {
    if (this.el._tippy) {
      this.el._tippy.setContent(this.el.dataset.tippyContent);
    } else {
      mountTippy(this.el);
    }
  },

  destroyed() {
    this.el._tippy?.destroy();
  }
};

export const TippyWhenTruncated = truncatedHook();
