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

function truncateTarget(el) {
  const selector = el.dataset.tippyTruncateSelector;

  if (!selector) return el;

  return el.querySelector(selector) ?? el;
}

function mountTippy(el, { onlyWhenTruncated = false } = {}) {
  el._tippy?.destroy();

  const target = truncateTarget(el);

  if (onlyWhenTruncated && target.scrollWidth <= target.clientWidth) {
    return;
  }

  // focusin keeps tooltips on wrappers visible when a nested control gets keyboard focus.
  tippy(el, { arrow: false, trigger: "mouseenter focusin", ...motionProps });
}

function truncatedHook() {
  return {
    mounted() {
      this.resizeObserver = new ResizeObserver(() => {
        mountTippy(this.el, { onlyWhenTruncated: true });
      });

      this.resizeObserver.observe(this.el);

      const target = truncateTarget(this.el);

      if (target !== this.el) {
        this.resizeObserver.observe(target);
      }

      mountTippy(this.el, { onlyWhenTruncated: true });
    },

    updated() {
      mountTippy(this.el, { onlyWhenTruncated: true });
    },

    destroyed() {
      this.resizeObserver?.disconnect();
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
