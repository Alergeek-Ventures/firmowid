(() => {
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;

  /* ---------- content stays visible without JavaScript; the script turns on the scroll reveal.
     If the page has already been painted, what is on screen stays put instead of blinking. ---------- */
  if (performance.getEntriesByType('paint').length) {
    $$('.reveal').forEach(el => { if (el.getBoundingClientRect().top < innerHeight) el.classList.add('in'); });
  }
  document.documentElement.classList.add('js');

  /* ---------- texts in the page language (<html lang>) ---------- */
  const TEXTS = {
    pl: {
      num: 'pl-PL', cur: 'zł', dec: ',',
      months: ['Sty', 'Lut', 'Mar', 'Kwi', 'Maj', 'Cze', 'Lip', 'Sie', 'Wrz', 'Paź', 'Lis', 'Gru'],
      whole: 'Cała firma', show: 'Pokaż: ', left: n => `zostało ${n} zł`,
      qa: [
        ['Który miesiąc był najsłabszy i dlaczego?', '<b>Lipiec: strata 4 210 zł.</b> Przychody spadły o 31%, a koszt podwykonawców został bez zmian.'],
        ['Na co idzie najwięcej moich pieniędzy?', '<b>Wynagrodzenia i ZUS: 41 zł</b> z każdych 100 zł przychodu. Dalej podwykonawcy, 18 zł.'],
        ['Które koszty odbiegają od zwykłych?', '<b>Oprogramowanie i IT: 7 200 zł</b>, zwykle 5 100 zł (+41%). Doszły licencje dla dwóch osób.'],
      ],
      cmp: ['Październik · 7 200 zł', 'Zwykle · 5 100 zł'],
    },
    en: {
      num: 'en-US', cur: 'PLN', dec: '.',
      months: ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
      whole: 'Whole company', show: 'Show: ', left: n => `${n} PLN left`,
      qa: [
        ['Which month was the weakest and why?', '<b>July: a loss of 4,210 PLN.</b> Revenue fell by 31%, while subcontractor costs stayed the same.'],
        ['Where does most of my money go?', '<b>Salaries and ZUS: 41 PLN</b> of every 100 PLN of revenue. Next come subcontractors, 18 PLN.'],
        ['Which costs are out of the ordinary?', '<b>Software and IT: 7,200 PLN</b>, usually 5,100 PLN (+41%). Licences for two more people were added.'],
      ],
      cmp: ['October · 7,200 PLN', 'Usually · 5,100 PLN'],
    },
    uk: {
      num: 'uk-UA', cur: 'зл', dec: ',',
      months: ['Січ', 'Лют', 'Бер', 'Кві', 'Тра', 'Чер', 'Лип', 'Сер', 'Вер', 'Жов', 'Лис', 'Гру'],
      whole: 'Уся фірма', show: 'Показати: ', left: n => `залишилося ${n} зл`,
      qa: [
        ['Який місяць був найслабшим і чому?', '<b>Липень: збиток 4 210 зл.</b> Доходи впали на 31%, а витрати на субпідрядників не змінилися.'],
        ['На що йде найбільше моїх грошей?', '<b>Зарплати і ZUS: 41 зл</b> з кожних 100 зл доходу. Далі субпідрядники, 18 зл.'],
        ['Які витрати відрізняються від звичайних?', '<b>Софт і IT: 7 200 зл</b>, зазвичай 5 100 зл (+41%). Додалися ліцензії для двох осіб.'],
      ],
      cmp: ['Жовтень · 7 200 зл', 'Зазвичай · 5 100 зл'],
    },
  };
  const T = TEXTS[document.documentElement.lang] || TEXTS.pl;
  const fmt = n => Math.round(n).toLocaleString(T.num, { useGrouping: 'always' }).replace(/ | /g, ' ');

  function tween(el, from, to, ms = 900, format = fmt) {
    if (reduce || document.hidden) { el.textContent = format(to); return; }
    const t0 = performance.now();
    const step = t => {
      const p = Math.min(1, (t - t0) / ms), e = 1 - Math.pow(1 - p, 3);
      el.textContent = format(from + (to - from) * e);
      if (p < 1) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  }

  /* ---------- header menus: close on a click outside or on a page link ---------- */
  document.addEventListener('click', e => $$('details.lang[open], details.menu[open]').forEach(d => { if (!d.contains(e.target) || e.target.closest('a')) d.open = false; }));

  /* ---------- reveal + counters + bars ---------- */
  const io = new IntersectionObserver(es => es.forEach(e => {
    if (!e.isIntersecting) return;
    const el = e.target;
    el.classList.add('in');
    $$('.bar100', el).forEach(b => b.classList.add('go'));
    $$('[data-count]', el).forEach(c => tween(c, 0, +c.dataset.count, 1200, c.dataset.dec ? n => n.toFixed(1).replace('.', T.dec) : fmt));
    if (el.id === 'chat') startChat();
    if (el.id === 'tabs') startTabs();
    io.unobserve(el);
  }), { threshold: 0.18 });
  $$('.reveal').forEach(el => io.observe(el));

  /* ---------- steps: the step nearest the middle of the screen is the active one,
     and the pinned picture follows it ---------- */
  const steps = $$('.step'), bar = $('.stepbar'), gos = $$('.stepbar__go');
  if (steps.length) {
    let active = -1, queued = false;
    gos.forEach((g, i) => g.addEventListener('click', () => {
      const r = steps[i].getBoundingClientRect();
      scrollTo({ top: scrollY + r.top - (innerHeight - r.height) / 2, behavior: reduce ? 'auto' : 'smooth' });
    }));
    const pick = () => {
      queued = false;
      const mid = innerHeight * (innerWidth <= 860 ? 0.62 : 0.5);
      let best = 0, gap = Infinity;
      steps.forEach((s, i) => {
        const r = s.getBoundingClientRect(), d = Math.abs((r.top + r.bottom) / 2 - mid);
        if (d < gap) { gap = d; best = i; }
      });
      if (bar) {
        const box = $('.steps__list').getBoundingClientRect(), consent = $('.consent');
        const head = steps[0].querySelector('h3').getBoundingClientRect();
        bar.classList.toggle('in', head.bottom < innerHeight - bar.offsetHeight - 48 && box.bottom > innerHeight * 0.45);
        const p = Math.min(1, Math.max(0, (mid - box.top) / box.height)).toFixed(3);
        bar.style.setProperty('--p', p);
        bar.style.setProperty('--stepbar-lift', consent && !consent.hidden ? consent.offsetHeight + 8 + 'px' : '0px');
        gos.forEach((g, i) => { g.classList.toggle('on', i === best); g.classList.toggle('done', i < best); });
      }
      if (best === active) return;
      active = best;
      steps.forEach((s, i) => s.classList.toggle('on', i === best));
    };
    addEventListener('scroll', () => { if (!queued) { queued = true; requestAnimationFrame(pick); } }, { passive: true });
    addEventListener('resize', pick);
    pick();
  }

  /* ---------- timers ---------- */
  function tick(el, start) {
    let s = start;
    const draw = () => {
      const h = String(Math.floor(s / 3600)).padStart(2, '0'), m = String(Math.floor(s / 60) % 60).padStart(2, '0'), x = String(s % 60).padStart(2, '0');
      el.textContent = `${h}:${m}:${x}`;
    };
    draw(); setInterval(() => { s++; draw(); }, 1000);
  }

  /* ---------- charts ---------- */
  const LABS = T.months;
  function buildChart(root) {
    root.innerHTML = LABS.map(l => `<div class="col"><div class="col__area"><span class="col__val"></span><span class="col__bar"></span></div><div class="col__lab">${l}</div></div>`).join('');
    return $$('.col', root);
  }
  // values in thousands PLN; null = month not closed yet / no data
  function drawChart(cols, vals, delay = 60) {
    const maxP = Math.max(1, ...vals.filter(v => v > 0)), maxN = Math.max(0, ...vals.filter(v => v < 0).map(v => -v));
    const unit = Math.max(maxP / 62, maxN / 24);
    cols.forEach((c, i) => {
      const bar = $('.col__bar', c), val = $('.col__val', c), v = vals[i];
      bar.style.transitionDelay = val.style.transitionDelay = (i * delay) + 'ms';
      bar.className = 'col__bar';
      val.style.opacity = 0;
      if (v == null) { if (i === 10) { bar.classList.add('open'); bar.style.height = '22%'; } else bar.style.height = 0; val.textContent = ''; return; }
      const h = Math.abs(v) / unit;
      if (v < 0) bar.classList.add('neg');
      bar.style.height = h + '%';
      val.textContent = (v > 0 ? '' : '−') + String(Math.abs(v)).replace('.', T.dec);
      val.style.top = val.style.bottom = '';
      if (v < 0) val.style.top = `calc(${70 + h}% + 4px)`; else val.style.bottom = `calc(${30 + h}% + 4px)`;
      val.style.opacity = 1;
    });
  }
  function zeroChart(cols) { cols.forEach(c => { const b = $('.col__bar', c); b.style.transitionDelay = '0ms'; b.style.height = 0; $('.col__val', c).style.opacity = 0; }); }

  const firm = [12.4, 9.8, 15.1, 6.2, 11.9, 14.3, -4.2, 10.6, 21.6, 18.4, null, null];

  const projects = [
    { name: 'CODEXA', v: [7.1, 6.4, 8.8, 5.2, 7.9, 9.6, 2.1, 6.8, 11.2, 9.8, null, null], rev: 214000, cost: 139100, keep: 35 },
    { name: 'QUBIQ', v: [3.9, 2.2, 4.8, -1.4, 2.6, 3.1, -5.2, 1.9, 6.3, 4.4, null, null], rev: 151000, cost: 128400, keep: 15 },
    { name: T.whole, v: firm, rev: 742000, cost: 625900, keep: 16 },
  ];
  const c2 = buildChart($('#chart2'));
  let pj = 0, pjTimer, pjPrev = { rev: 0, cost: 0 };
  function showProject(i, first) {
    const p = projects[i];
    $('#projchip').textContent = T.show + p.name;
    drawChart(c2, p.v, first ? 60 : 0);
    const z = n => fmt(n) + ' ' + T.cur;
    tween($('#pj-rev'), pjPrev.rev, p.rev, 700, z);
    tween($('#pj-cost'), pjPrev.cost, p.cost, 700, z);
    tween($('#pj-res'), pjPrev.rev - pjPrev.cost, p.rev - p.cost, 700, z);
    $('#pj-keep').textContent = T.left(p.keep);
    pjPrev = p;
  }

  /* ---------- inbox matching ---------- */
  let inboxT = [];
  function playInbox() {
    const hit = $('#duehit'), wire = $('#wire'), cnt = $('#duecount');
    inboxT.forEach(clearTimeout);
    hit.className = 'due'; wire.className = 'wire'; cnt.textContent = '3';
    const at = (ms, fn) => inboxT.push(setTimeout(fn, ms));
    at(900, () => wire.classList.add('go'));
    at(2200, () => { hit.classList.add('hit'); wire.classList.add('done'); });
    at(4300, () => { hit.classList.add('gone'); cnt.textContent = '2'; });
  }

  /* ---------- invoices: one goes to KSeF, a cost invoice comes in ---------- */
  let invoicesT = [];
  function playInvoices() {
    const sent = $('#invhit'), cost = $('#costnew');
    invoicesT.forEach(clearTimeout);
    sent.className = 'due'; cost.className = 'due hit gone';
    invoicesT = [setTimeout(() => sent.classList.add('hit'), 1300), setTimeout(() => cost.classList.remove('gone'), 2900)];
  }

  /* ---------- auto tabs ---------- */
  const tabs = $$('.tab'), panels = $$('.panel'), side = $$('.app__side li');
  let cur = -1, tabsOn = false, advanceTimer;
  function go(i) {
    clearTimeout(advanceTimer);
    cur = i;
    tabs.forEach((t, k) => { t.classList.remove('on'); if (k === i) { void t.offsetWidth; t.classList.add('on'); } t.setAttribute('aria-selected', k === i); });
    panels.forEach((p, k) => p.classList.toggle('on', k === i));
    side.forEach(li => li.classList.toggle('act', (li.dataset.m || '').includes(String(i))));
    clearInterval(pjTimer);
    if (i === 2) { pj = 0; pjPrev = { rev: 0, cost: 0 }; zeroChart(c2); setTimeout(() => showProject(0, true), 60);
      if (!reduce) pjTimer = setInterval(() => { pj = (pj + 1) % projects.length; showProject(pj); }, 2300); }
    if (i === 0) playInvoices();
    if (i === 1) playInbox();
    if (i === 3) setTimeout(() => { if (cur === 3) point($('.panel.on .bar100--app .seg--keep')); }, 1500);
    if (i === 0) setTimeout(() => { if (cur === 0) point($('#invhit .due__ok')); }, 1700);
    if (i === 1) setTimeout(() => { if (cur === 1) point($('#duehit .due__ok')); }, 2600);
  }

  /* cursor that "uses" the app between tabs */
  const cursor = $('#cursor'), appEl = $('.app');
  function point(el, click) {
    if (!cursor || !el || !el.offsetParent || reduce) return false;
    const r = el.getBoundingClientRect(), R = appEl.getBoundingClientRect();
    cursor.style.opacity = 1;
    cursor.style.transform = `translate(${r.left - R.left + r.width / 2}px, ${r.top - R.top + r.height / 2}px)`;
    if (click) setTimeout(() => { cursor.classList.add('click'); setTimeout(() => cursor.classList.remove('click'), 260); }, 620);
    return true;
  }
  // what the cursor clicks to get to panel n
  const clickFor = n => [
    () => side.find(li => li.dataset.m === '0'),
    () => side.find(li => li.dataset.m === '1'),
    () => side.find(li => li.dataset.m === '23'),
    () => $('.panel.on .pill'),
  ][n]();
  function advance(n) {
    if (point(clickFor(n), true)) advanceTimer = setTimeout(() => go(n), 820); else go(n);
  }
  tabs.forEach((t, i) => {
    t.addEventListener('click', () => go(i));
    $('i', t).addEventListener('animationend', () => { if (!reduce && tabsOn && cur === i) advance((i + 1) % tabs.length); });
  });
  function startTabs() { tabsOn = true; go(0); }
  side.forEach(li => li.classList.toggle('act', (li.dataset.m || '').includes('0')));

  /* ---------- assistant chat ---------- */
  const QA = [
    { q: T.qa[0][0], a: T.qa[0][1],
      mini: el => { el.className = 'mini'; el.innerHTML = firm.slice(0, 10).map(v => `<span class="${v < 0 ? 'neg' : ''}" data-h="${Math.abs(v) / 21.6 * 100}"></span>`).join(''); setTimeout(() => $$('span', el).forEach((s, i) => { s.style.transitionDelay = i * 40 + 'ms'; s.style.height = s.dataset.h + '%'; }), 60); } },
    { q: T.qa[1][0], a: T.qa[1][1],
      mini: el => { el.className = 'mini bar'; const c = ['#D2936D', '#E9C3AC', '#E6D7CE', '#666', '#5f8f4f'], w = [41, 18, 9, 9, 23]; el.innerHTML = w.map((_, i) => `<span style="background:${c[i]}"></span>`).join(''); setTimeout(() => $$('span', el).forEach((s, i) => { s.style.transitionDelay = i * 90 + 'ms'; s.style.width = `calc(${w[i]}% - 2px)`; }), 60); } },
    { q: T.qa[2][0], a: T.qa[2][1],
      mini: el => { el.className = 'mini cmp2'; el.innerHTML = `<span style="background:#D2936D;color:#000">${T.cmp[0]}</span><span style="background:#555">${T.cmp[1]}</span>`; setTimeout(() => { const s = $$('span', el); s[0].style.width = '92%'; s[1].style.width = '65%'; }, 60); } },
  ];
  const cq = $('#chat-q'), ca = $('#chat-a'), ct = $('#chat-text'), cm = $('#chat-mini'), chips = $$('#chat-chips button');
  let chatT = [], chatI = 0, chatStarted = false;
  function ask(i, instant) {
    chatT.forEach(clearTimeout); chatT = []; chatI = i;
    const { q, a, mini } = QA[i];
    chips.forEach((c, k) => c.classList.toggle('on', k === i));
    ca.classList.add('dim'); cq.textContent = '';
    const speed = reduce ? 0 : 32;
    if (instant) cq.textContent = q;
    else [...q].forEach((ch, k) => chatT.push(setTimeout(() => { cq.textContent += ch; }, 300 + k * speed)));
    const done = instant ? 0 : 300 + q.length * speed + 500;
    chatT.push(setTimeout(() => { ct.innerHTML = a; cm.innerHTML = ''; ca.classList.remove('dim'); ca.classList.add('show'); mini(cm); }, done));
    if (!reduce) chatT.push(setTimeout(() => ask((i + 1) % QA.length), done + 5200));
  }
  function startChat() { if (chatStarted) return; chatStarted = true; ask(0, true); }
  chips.forEach((c, i) => c.addEventListener('click', () => ask(i)));
  startChat();

  /* ---------- pricing toggle ---------- */
  $$('#billing button').forEach(b => b.addEventListener('click', () => {
    $$('#billing button').forEach(x => { x.classList.toggle('on', x === b); x.setAttribute('aria-pressed', x === b); });
    $('.plans').classList.toggle('yearly', b.dataset.b === 'y');
    $$('.plan__price b[data-m]').forEach(p => tween(p, +p.textContent, +p.dataset[b.dataset.b], 450));
  }));

  /* ---------- cookie consent: the banner stays until the visitor chooses, and "Cookie settings" in
     the footer opens it again with the current choice marked. The choice is the same cookie the
     rest of the site reads, and the telemetry script hears it as an event. ---------- */
  const consent = $('#consent');
  if (consent) {
    const stored = () => document.cookie.match(/(?:^| )cookie_consent=([^;]*)/)?.[1];
    consent.hidden = !!stored();
    consent.addEventListener('click', e => {
      const choice = e.target.closest('[data-consent]')?.dataset.consent;
      if (!choice) return;
      const secure = location.protocol === 'https:' ? ';Secure' : '';
      document.cookie = `cookie_consent=${choice};path=/;max-age=${365 * 24 * 60 * 60};SameSite=Lax${secure}`;
      consent.hidden = true;
      document.dispatchEvent(new CustomEvent('firmowid:consent', { detail: choice }));
    });
    $$('[data-cookie-settings]').forEach(b => b.addEventListener('click', () => {
      $$('[data-consent]', consent).forEach(c => c.setAttribute('aria-pressed', c.dataset.consent === stored()));
      consent.hidden = false;
      $('[data-consent="accepted"]', consent).focus();
    }));
  }
})();
