// Draws a chart of a guide (`/poradnik/:slug`) from the data in its Markdown file. The keys are
// documented in FirmowidWeb.Landing.Utilities.GuideMarkdown.charts/1; colours are the classes
// `.guide-chart__<name>` in assets/css/landing.css. The chart is drawn at the width of its column,
// so its text keeps the size set in CSS on a phone too.

const NARROW = 560;
const SVG = "http://www.w3.org/2000/svg";

const svgElement = (tag, attributes = {}, text) => {
  const element = document.createElementNS(SVG, tag);
  for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, value);
  if (text != null) element.textContent = text;
  return element;
};

const scale = (from, to, start, end) => (value) =>
  start + ((value - from) / (to - from)) * (end - start);

const text = (svg, x, y, content, { anchor = "middle", strong = false } = {}) =>
  svg.append(
    svgElement(
      "text",
      { x, y, "text-anchor": anchor, class: strong ? "guide-chart__label" : "guide-chart__axis" },
      content,
    ),
  );

const line = (svg, x1, y1, x2, y2) => {
  const element = svgElement("line", { x1, y1, x2, y2, class: "guide-chart__line" });
  svg.append(element);
  return element;
};

// Each drawing returns { svg, point(x, y) => index, highlight(index | null) }.
const drawings = {
  lines(chart, width) {
    const narrow = width < NARROW;
    const height = narrow ? 260 : 320;
    const right = width - (narrow ? 78 : 130);
    const svg = svgElement("svg", { width, height });
    const x = scale(0, chart.points.length - 1, 12, right);
    const y = scale(chart.min, chart.max, height - 28, 28);
    const last = chart.points.length - 1;

    if (chart.baseline != null) line(svg, 12, y(chart.baseline), right, y(chart.baseline));
    const cursor = line(svg, 0, 12, 0, height - 28);
    cursor.setAttribute("opacity", 0);

    const ticks = chart.points.map((point, index) => ({ point, index })).filter((p) => p.point.x);
    ticks.forEach(({ point, index }, position) => {
      if (!narrow || position % 2 === 0) text(svg, x(index), height - 6, point.x);
    });

    // Two lines that end close to each other push their labels apart.
    const ends = chart.series.map((_, s) => y(chart.points[last].y[s]));
    const spread = Math.max(0, 36 - Math.abs(ends[0] - ends[1])) / 2 || 0;

    const dots = chart.series.map((series, s) => {
      const upper = ends[s] === Math.min(...ends);
      const label = ends[s] + (upper ? -spread : spread);
      const value = (index) => chart.points[index].y[s];
      const path = (from, to) =>
        chart.points
          .slice(from, to + 1)
          .map((_, i) => `${i ? "L" : "M"}${x(from + i)},${y(value(from + i))}`)
          .join("");
      const stroke = { class: `guide-chart__stroke guide-chart__${series.color}` };

      svg.append(svgElement("path", { d: path(0, series.estimate ? last - 1 : last), ...stroke }));
      if (series.estimate) {
        svg.append(svgElement("path", { d: path(last - 1, last), "stroke-dasharray": "2 6", ...stroke }));
      }
      const end = `guide-chart__${series.estimate ? "ring" : "dot"} guide-chart__${series.color}`;
      svg.append(svgElement("circle", { cx: x(last), cy: y(value(last)), r: 5, class: end }));
      text(svg, x(last) + 11, label - 2, series.end, { anchor: "start", strong: true });
      text(svg, x(last) + 11, label + 13, series.name, { anchor: "start" });
      if (series.start) {
        text(svg, x(0), y(value(0)) + (upper ? -16 : 24), series.start, { anchor: "start", strong: true });
      }

      const dot = svgElement("circle", {
        r: 5,
        opacity: 0,
        class: `guide-chart__dot guide-chart__${series.color}`,
      });
      svg.append(dot);
      return { dot, value };
    });

    return {
      svg,
      point: (px) => Math.round(((px - 12) / (right - 12)) * last),
      highlight(index) {
        cursor.setAttribute("opacity", index == null ? 0 : 1);
        for (const { dot, value } of dots) {
          dot.setAttribute("opacity", index == null ? 0 : 1);
          if (index == null) continue;
          dot.setAttribute("cx", x(index));
          dot.setAttribute("cy", y(value(index)));
        }
        if (index != null) {
          cursor.setAttribute("x1", x(index));
          cursor.setAttribute("x2", x(index));
        }
      },
    };
  },

  bars(chart, width) {
    const height = chart.height || (width < NARROW ? 230 : 280);
    const svg = svgElement("svg", { width, height });
    const step = width / chart.points.length;
    const bar = Math.min(step * 0.74, 54);
    const y = scale(chart.min, chart.max, height - 26, 20);

    const bars = chart.points.map((point, index) => {
      const center = step * (index + 0.5);
      const top = Math.min(y(point.y), y(0));
      const rect = svgElement("rect", {
        x: center - bar / 2,
        y: top,
        width: bar,
        height: Math.max(1.5, Math.abs(y(point.y) - y(0))),
        rx: 3,
        class: `guide-chart__${point.color || chart.color}`,
      });
      svg.append(rect);
      return rect;
    });

    line(svg, 0, y(0), width, y(0));
    chart.points.forEach((point, index) => {
      const center = step * (index + 0.5);
      const start = { start: center - bar / 2, end: center + bar / 2 }[point.anchor] ?? center;
      if (point.x) text(svg, start, height - 6, point.x, { anchor: point.anchor });
      if (point.label) {
        text(svg, center, y(point.y) + (point.y < 0 ? 16 : -7), point.label, { strong: true });
      }
    });

    return { svg, point: (px) => Math.floor(px / step), highlight: dim(bars) };
  },

  rows(chart, width) {
    const row = 21;
    const height = chart.points.length * row + 4;
    const svg = svgElement("svg", { width, height });
    const x = scale(chart.min, chart.max, 126, width - 44);

    const bars = chart.points.map((point, index) => {
      const top = index * row + 2;
      const strong = Boolean(point.color);
      const rect = svgElement("rect", {
        x: Math.min(x(0), x(point.y)),
        y: top + 3,
        width: Math.max(1.5, Math.abs(x(point.y) - x(0))),
        height: row - 7,
        rx: 3,
        class: `guide-chart__${point.color || chart.color}`,
      });
      svg.append(rect);
      text(svg, 116, top + 14, point.x, { anchor: "end", strong });
      if (point.label) {
        const left = point.y < 0;
        const at = x(point.y) + (left ? -6 : 6);
        text(svg, at, top + 14, point.label, { anchor: left ? "end" : "start", strong: true });
      }
      return rect;
    });
    line(svg, x(0), 0, x(0), height);

    return { svg, point: (_px, py) => Math.floor((py - 2) / row), highlight: dim(bars) };
  },
};

const dim = (bars) => (index) =>
  bars.forEach((bar, i) => bar.setAttribute("opacity", index == null || i === index ? 1 : 0.45));

export const GuideChart = {
  mounted() {
    this.chart = JSON.parse(this.el.dataset.chart);
    this.tip = document.createElement("div");
    this.tip.className = "guide-chart__tip";
    this.tip.hidden = true;
    this.hide = () => this.show(null);

    this.el.addEventListener("pointermove", (event) => this.move(event));
    this.el.addEventListener("pointerdown", (event) => this.move(event));
    this.el.addEventListener("pointerleave", this.hide);
    window.addEventListener("scroll", this.hide, { passive: true });

    // Drawn at once, because a background tab reports no sizes; the observer handles a new width.
    this.draw();
    this.observer = new ResizeObserver(() => this.draw());
    this.observer.observe(this.el);
  },

  destroyed() {
    this.observer.disconnect();
    window.removeEventListener("scroll", this.hide);
  },

  draw() {
    const width = Math.floor(this.el.clientWidth);
    if (!width || width === this.width) return;

    this.width = width;
    this.drawing = drawings[this.chart.type](this.chart, width);
    this.drawing.svg.setAttribute("role", "img");
    this.drawing.svg.setAttribute("aria-label", this.chart.alt);
    this.el.replaceChildren(this.drawing.svg, this.tip);
    this.hide();
  },

  move(event) {
    const box = this.drawing.svg.getBoundingClientRect();
    const index = this.drawing.point(event.clientX - box.left, event.clientY - box.top);
    this.show(Math.max(0, Math.min(this.chart.points.length - 1, index)), event);
  },

  // The first line of a tip is its heading.
  show(index, event) {
    this.drawing?.highlight(index);
    this.tip.hidden = index == null;
    if (index == null) return;

    const [heading, ...lines] = this.chart.points[index].tip.split("|");
    const title = document.createElement("b");
    title.textContent = heading;
    this.tip.replaceChildren(
      title,
      ...lines.map((content) => Object.assign(document.createElement("span"), { textContent: content })),
    );

    const { offsetWidth: width, offsetHeight: height } = this.tip;
    const left = Math.min(event.clientX + 14, window.innerWidth - width - 8);
    const above = event.clientY - height - 14;
    this.tip.style.left = `${Math.max(8, left)}px`;
    this.tip.style.top = `${above < 8 ? event.clientY + 18 : above}px`;
  },
};
