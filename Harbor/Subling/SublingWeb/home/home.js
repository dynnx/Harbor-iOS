/* Subling — home base: what to do today (cards, practice, Anki), continue watching, then progress
 * and the year's activity; recent lookups, bookmarks and what's new at the side. A new user sees how
 * to start instead. Every background call has a fallback that
 * reads storage directly or shows an empty state, so the page works on its own. */
(async function () {
  const SL = globalThis.SL;
  const api = SL.api;
  const $ = (id) => document.getElementById(id);
  const phone = !!globalThis.__slShim && !globalThis.__slShim.mac; // inside the iPhone/iPad app (the Mac app has the sidebar, as in a browser)
  if (phone) document.documentElement.classList.add('sl-app');
  const esc = SL.esc;
  const nf = (n) => Math.round(n || 0).toLocaleString();
  let S = await SL.getSettings();
  const lang = () => SL.normLang(S.targetLang);
  /** A flag only where the language isn't the one being learned: the same flag on every row says nothing. */
  const otherFlag = (l) => (l && l !== lang() ? SL.flagHTML(l) : '');
  /** In a list of several languages every row has its flag; in a list of one, only another language's has. */
  const flagsFor = (list) => {
    const mixed = new Set(list.map((x) => (x.lang ? SL.normLang(x.lang) : '')).filter(Boolean)).size > 1;
    return (l) => (mixed && l ? SL.flagHTML(l) : otherFlag(l));
  };
  const shortName = (l) => (SL.LangSheet ? SL.LangSheet.shortName(l) : SL.langName(l));

  // ---------------------------------------------------------------- dates (local days)
  const pad = (n) => String(n).padStart(2, '0');
  const ymd = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
  const addDays = (d, n) => {
    const x = new Date(d.getFullYear(), d.getMonth(), d.getDate());
    x.setDate(x.getDate() + n);
    return x;
  };
  const today0 = () => {
    const n = new Date();
    return new Date(n.getFullYear(), n.getMonth(), n.getDate());
  };
  const dayLabel = (d) => d.toLocaleDateString(undefined, { day: 'numeric', month: 'short' });

  function toast(text) {
    const t = $('toast');
    t.textContent = text;
    t.classList.add('show');
    clearTimeout(toast.t);
    toast.t = setTimeout(() => t.classList.remove('show'), 2600);
  }

  // ---------------------------------------------------------------- data (message, then fallback)
  const FIELDS = ['watch', 'lines', 'lookups', 'cards', 'known', 'learning', 'reviews'];
  const zero = () => Object.fromEntries(FIELDS.map((f) => [f, 0]));
  const active = (c) => !!c && ((c.watch || 0) >= 30 || c.lookups > 0 || c.cards > 0 || c.lines > 0 || c.known > 0 || c.learning > 0 || c.reviews > 0);

  function runs(days) {
    // days: { ymd: counts } -> { streak, best }
    let best = 0;
    let cur = 0;
    let d = addDays(today0(), -400);
    const end = today0();
    for (; d <= end; d = addDays(d, 1)) {
      if (active(days[ymd(d)])) best = Math.max(best, ++cur);
      else cur = 0;
    }
    let streak = 0;
    let t = today0();
    if (!active(days[ymd(t)])) t = addDays(t, -1); // today not done yet: the streak still counts
    while (active(days[ymd(t)])) {
      streak++;
      t = addDays(t, -1);
    }
    return { streak, best };
  }

  /** The last 7 days in the language being learned: the progress panel is about that one. */
  async function getWeek() {
    const l = lang();
    try {
      const r = await SL.send('activity.get', { days: 7, lang: l });
      if (r && r.week) return { week: r.week, today: r.today || zero() };
    } catch {}
    const raw = (await api.storage.local.get('activity')).activity || {};
    const of = (d) => (raw[ymd(d)] || {})[l] || {};
    const week = zero();
    for (let i = 0; i < 7; i++) for (const f of FIELDS) week[f] += Number(of(addDays(today0(), -i))[f]) || 0;
    return { week, today: Object.assign(zero(), of(today0())) };
  }

  async function getActivity() {
    try {
      const r = await SL.send('activity.get', { days: 371 });
      if (r && r.days) return r;
    } catch {}
    // Fallback: storage.local.activity = { ymd: { lang: counts } }
    const raw = (await api.storage.local.get('activity')).activity || {};
    const days = {};
    for (const [day, byLang] of Object.entries(raw)) {
      const c = zero();
      for (const v of Object.values(byLang || {})) for (const f of FIELDS) c[f] += Number(v && v[f]) || 0;
      days[day] = c;
    }
    const today = days[ymd(today0())] || zero();
    const week = zero();
    for (let i = 0; i < 7; i++) {
      const c = days[ymd(addDays(today0(), -i))];
      if (c) for (const f of FIELDS) week[f] += c[f] || 0;
    }
    return Object.assign({ days, today, week }, runs(days));
  }

  async function getWordStats() {
    try {
      const r = await SL.send('stats.words', { lang: lang() });
      if (r && typeof r.known === 'number') return r;
    } catch {}
    const l = lang();
    const got = await api.storage.local.get(['w:' + l, 'wt:' + l]);
    const w = got['w:' + l] || {};
    const wt = SL.wordMap(got['wt:' + l]);
    const out = { lang: l, known: 0, learning: 0, ignored: 0, total: 0, byDay: {} };
    for (const [k, s] of Object.entries(w)) {
      out.total++;
      const name = s === 2 ? 'known' : s === 1 ? 'learning' : s === 3 ? 'ignored' : '';
      if (!name) continue;
      out[name]++;
      if (wt[k] && name !== 'ignored') {
        const day = ymd(new Date(wt[k]));
        const b = (out.byDay[day] = out.byDay[day] || { known: 0, learning: 0 });
        b[name]++;
      }
    }
    return out;
  }

  async function getRecent() {
    try {
      const r = await SL.send('recent.list', {});
      if (Array.isArray(r)) return r;
    } catch {}
    const r = (await api.storage.local.get('recent')).recent;
    return Array.isArray(r) ? r.filter((x) => x && x.used) : [];
  }

  async function getBookmarks() {
    try {
      const r = await SL.send('bookmarks.list', {});
      if (Array.isArray(r)) return r.filter((b) => b && !b.deleted && b.id);
    } catch {}
    const raw = (await api.storage.local.get('bookmarks')).bookmarks || {};
    return Object.values(raw)
      .filter((b) => b && !b.deleted && b.id)
      .sort((a, b) => (b.ts || 0) - (a.ts || 0));
  }

  const getHistory = async () => {
    const h = (await api.storage.local.get('history')).history;
    return Array.isArray(h) ? h : [];
  };
  const safe = (p, dflt) => p.catch(() => dflt);

  // ---------------------------------------------------------------- header
  function renderHeader(act, ws) {
    const h = new Date().getHours();
    if (document.body.classList.contains('first')) $('greet').textContent = 'Welcome to Subling';
    else $('greet').textContent = h < 5 ? 'Good evening' : h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
    const l = lang();
    $('heroFlag').innerHTML = SL.flagHTML(l);
    $('heroLangText').innerHTML = `Learning <b>${esc(shortName(l))}</b>${ws && ws.known ? ` · <span class="num">${nf(ws.known)}</span> words known` : ''}`;
    if (act) {
      $('streakN').textContent = nf(act.streak);
      $('streakL').textContent = act.streak === 1 ? 'day in a row' : 'days in a row';
      const best = Math.max(act.best || 0, act.streak || 0);
      $('bestN').textContent = nf(best);
      $('bestBox').hidden = best <= act.streak; // only while there is a longer run to beat
      $('streak').classList.toggle('lit', act.streak > 0);
      $('week').innerHTML = Array.from({ length: 7 }, (_, i) => {
        const d = addDays(today0(), i - 6);
        const on = active((act.days || {})[ymd(d)]);
        const name = d.toLocaleDateString(undefined, { weekday: 'long' });
        return `<li class="${on ? 'on' : ''}${i === 6 ? ' now' : ''}" title="${esc(name)}: ${on ? 'practised' : i === 6 ? 'nothing yet' : 'nothing'}"><i></i><span aria-hidden="true">${esc(d.toLocaleDateString(undefined, { weekday: 'narrow' }))}</span><span class="sr">${esc(name)}: ${on ? 'practised' : 'nothing'}</span></li>`;
      }).join('');
      $('streak').title = act.today && active(act.today) ? 'You practised today' : act.streak ? 'Watch or look something up today to keep it going' : '';
      renderGoal(act);
    }
  }
  // Daily goal (settings.goalMinutes): minutes watched today, as a ring.
  let goalAct = null;
  function renderGoal(act) {
    goalAct = act;
    const goal = Math.round(+S.goalMinutes || 0);
    $('goal').hidden = $('goalSep').hidden = !goal;
    if (!goal) return;
    const min = Math.floor(((act && act.today && +act.today.watch) || 0) / 60);
    const done = min >= goal;
    $('goalN').textContent = nf(min);
    $('goalL').textContent = done ? `min today · goal ${nf(goal)} reached` : `of ${nf(goal)} min today`;
    $('goal').classList.toggle('done', done);
    $('goalArc').style.strokeDashoffset = String(106.8 * (1 - Math.min(1, min / goal)));
    $('goal').title = done ? 'Daily goal reached' : `${nf(goal - min)} more minute${goal - min === 1 ? '' : 's'} of watching to reach today’s goal (change it in Settings → Play modes)`;
  }
  $('heroLang').onclick = () => SL.LangSheet.open({ onChange: onLang });

  // ---------------------------------------------------------------- progress tiles
  function renderTiles(act, ws) {
    const wk = Object.assign(zero(), act && act.week);
    // Counted from the words as they are now, so a word marked and unmarked isn't “+1” next to 0.
    for (const f of ['known', 'learning']) {
      wk[f] = 0;
      for (let i = 0; i < 7; i++) wk[f] += Number(((ws.byDay || {})[ymd(addDays(today0(), -i))] || {})[f]) || 0;
    }
    const mins = Math.round((wk.watch || 0) / 60);
    const todayMin = Math.floor(((act && act.today && act.today.watch) || 0) / 60);
    const plus = (n, what) => (n > 0 ? `<span class="up">+${nf(n)}</span> ${what}` : `None ${what}`);
    const T = [
      ['Known words', nf(ws.known), plus(wk.known, 'this week'), 'var(--known)'],
      ['Learning', nf(ws.learning), plus(wk.learning, 'this week'), 'var(--learning)'],
      ['Watched', `${nf(mins)}<small> min</small>`, todayMin ? `${nf(todayMin)} min today` : 'Last 7 days', ''],
      ['Cards made', nf(wk.cards), 'Last 7 days', ''],
      ['Lookups', nf(wk.lookups), 'Last 7 days', ''],
    ];
    $('tiles').innerHTML = T.map(
      ([l, v, s, dot]) => `<div class="tile"><span class="tl">${dot ? `<i style="background:${dot}"></i>` : ''}${esc(l)}</span><span class="tv">${v}</span><span class="ts">${s}</span></div>`
    ).join('');
  }

  // ---------------------------------------------------------------- known words over time
  let chartRange = 90;
  let lastWS = null;
  function renderChart(ws) {
    lastWS = ws;
    const el = $('chart');
    const N = chartRange;
    const t0 = today0();
    const byDay = ws.byDay || {};
    const start = addDays(t0, -(N - 1));
    const startKey = ymd(start);
    // Words known before the window (or with no date) are the base line.
    let inWindow = 0;
    for (const [d, c] of Object.entries(byDay)) if (d >= startKey) inWindow += c.known || 0;
    let v = Math.max(0, (ws.known || 0) - inWindow);
    const pts = [];
    for (let i = 0; i < N; i++) {
      const d = addDays(start, i);
      const add = (byDay[ymd(d)] || {}).known || 0;
      v += add;
      pts.push({ d, v, add });
    }
    $('chartBig').textContent = nf(ws.known);
    const gained = inWindow;
    $('chartSub').innerHTML = gained ? `<span class="up">+${nf(gained)}</span> in the last ${N === 365 ? 'year' : N + ' days'}` : `No new known words in the last ${N === 365 ? 'year' : N + ' days'}`;
    el.classList.toggle('none', !ws.known);
    $('rangeSeg').hidden = $('chartSub').hidden = !ws.known; // nothing to choose a range of yet
    if (!ws.known) {
      el.innerHTML = `<div class="chart-empty"><span>Mark words Known while you watch or read, and your progress shows here.</span><span>Know some ${esc(SL.langName(lang()))} already? <a href="../library/library.html#level" id="chartLevel">Set your level</a></span></div>`;
      return;
    }
    const W = Math.max(300, Math.round(el.clientWidth || 640));
    const H = 180;
    const padL = 2;
    const padR = 48;
    const padT = 10;
    const padB = 26;
    const lo0 = Math.min(...pts.map((p) => p.v));
    const hi0 = Math.max(...pts.map((p) => p.v));
    // Round numbers on the axis: steps of 1, 2 or 5 × 10ⁿ, three or four of them.
    const raw = Math.max(3, hi0 - lo0) / 3;
    const mag = 10 ** Math.floor(Math.log10(raw));
    const step = Math.max(1, [1, 2, 5, 10].find((m) => m * mag >= raw) * mag);
    const lo = Math.floor(lo0 / step) * step;
    const hi = Math.max(lo + step, Math.ceil(hi0 / step) * step);
    const x = (i) => padL + (i / (N - 1)) * (W - padL - padR);
    const y = (val) => padT + (1 - (val - lo) / (hi - lo)) * (H - padT - padB);
    const base = H - padB;
    const line = pts.map((p, i) => `${x(i).toFixed(1)},${y(p.v).toFixed(1)}`).join(' ');
    const ticks = [];
    for (let t = lo; t <= hi; t += step) ticks.push(t);
    const fmtD = (d) => d.toLocaleDateString(undefined, { day: 'numeric', month: 'short' });
    const mid = pts[Math.floor((N - 1) / 2)].d;
    el.innerHTML = `<svg width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img" aria-label="Known words over the last ${N} days, from ${nf(pts[0].v)} to ${nf(pts[N - 1].v)}">
      <g class="grid">${ticks.map((t) => `<line x1="${padL}" x2="${W - padR + 6}" y1="${Math.round(y(t)) + 0.5}" y2="${Math.round(y(t)) + 0.5}"/>`).join('')}</g>
      ${ticks.map((t) => `<text class="ax" x="${W}" y="${(y(t) + 3.5).toFixed(1)}" text-anchor="end">${nf(t)}</text>`).join('')}
      <text class="ax" x="${padL}" y="${H - 5}">${esc(fmtD(pts[0].d))}</text>
      <text class="ax" x="${x((N - 1) / 2).toFixed(1)}" y="${H - 5}" text-anchor="middle">${esc(fmtD(mid))}</text>
      <text class="ax" x="${x(N - 1).toFixed(1)}" y="${H - 5}" text-anchor="end">Today</text>
      <polyline class="line" points="${line}"/>
      <circle class="end" cx="${x(N - 1).toFixed(1)}" cy="${y(pts[N - 1].v).toFixed(1)}" r="4"/>
      <g class="cur" visibility="hidden"><line y1="${padT}" y2="${base}"/><circle r="4"/></g>
      <rect x="0" y="0" width="${W - padR}" height="${H}" fill="transparent" class="hit"/>
    </svg>`;
    const svg = el.querySelector('svg');
    const cur = svg.querySelector('.cur');
    const hit = svg.querySelector('.hit');
    hit.addEventListener('mousemove', (e) => {
      const r = svg.getBoundingClientRect();
      const fx = e.clientX - r.left;
      const i = Math.max(0, Math.min(N - 1, Math.round(((fx - padL) / (W - padL - padR)) * (N - 1))));
      const p = pts[i];
      cur.setAttribute('visibility', 'visible');
      const ln = cur.querySelector('line');
      ln.setAttribute('x1', x(i));
      ln.setAttribute('x2', x(i));
      const c = cur.querySelector('circle');
      c.setAttribute('cx', x(i));
      c.setAttribute('cy', y(p.v));
      tip(`${fmtD(p.d)}: ${nf(p.v)} known${p.add ? ` (+${nf(p.add)})` : ''}`, r.left + x(i), r.top + y(p.v) - 4);
    });
    hit.addEventListener('mouseleave', () => {
      cur.setAttribute('visibility', 'hidden');
      tip(null);
    });
  }
  let rz = 0;
  new ResizeObserver(() => {
    clearTimeout(rz);
    rz = setTimeout(() => lastWS && renderChart(lastWS), 80);
  }).observe($('chart'));
  $('rangeSeg').addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    chartRange = +b.dataset.v;
    $('rangeSeg').querySelectorAll('button').forEach((x) => (x.classList.toggle('on', x === b), x.setAttribute('aria-pressed', String(x === b))));
    if (lastWS) renderChart(lastWS);
  });

  function tip(text, cx, cy) {
    const t = $('tip');
    if (!text) {
      t.hidden = true;
      return;
    }
    t.textContent = text;
    t.hidden = false;
    const w = t.offsetWidth / 2 + 6;
    t.style.left = Math.max(w, Math.min(innerWidth - w, cx)) + 'px';
    t.style.top = cy + 'px';
  }

  // ---------------------------------------------------------------- heat map
  let heatMode = 'activity';
  let lastAct = null;
  let ankiReviews = null; // { ymd: n } when Anki answered
  const score = (c) => (c ? Math.round((c.watch || 0) / 60) + (c.lookups || 0) + (c.cards || 0) + (c.known || 0) : 0);
  function describe(c) {
    if (!c) return 'no activity';
    const parts = [];
    const m = Math.round((c.watch || 0) / 60);
    if (m) parts.push(`${nf(m)} min watched`);
    if (c.lookups) parts.push(`${nf(c.lookups)} ${c.lookups === 1 ? 'lookup' : 'lookups'}`);
    if (c.cards) parts.push(`${nf(c.cards)} ${c.cards === 1 ? 'card' : 'cards'}`);
    if (c.known) parts.push(`${nf(c.known)} known`);
    return parts.join(', ') || 'no activity';
  }

  function renderHeat() {
    const anki = heatMode === 'anki' && ankiReviews;
    const days = (lastAct && lastAct.days) || {};
    const val = (k) => (anki ? Number(ankiReviews[k]) || 0 : score(days[k]));
    const t0 = today0();
    const start = addDays(t0, -t0.getDay() - 52 * 7); // a Sunday, 53 columns ago
    const CELL = 11;
    const STEP = 14;
    const L = 30;
    const T = 18;
    const W = L + 53 * STEP;
    const H = T + 7 * STEP;
    const cells = [];
    const vals = [];
    for (let i = 0; i < 53 * 7; i++) {
      const d = addDays(start, i);
      if (d > t0) break;
      const k = ymd(d);
      const v = val(k);
      cells.push({ i, d, k, v });
      if (v > 0) vals.push(v);
    }
    vals.sort((a, b) => a - b);
    const q = (p) => vals[Math.min(vals.length - 1, Math.floor(p * vals.length))] || 0;
    const th = [q(0.25), q(0.5), q(0.75)];
    const level = (v) => (v <= 0 ? 0 : v <= th[0] ? 1 : v <= th[1] ? 2 : v <= th[2] ? 3 : 4);
    let months = '';
    let lastM = -1;
    let lastCol = -9;
    for (let c = 0; c < 53; c++) {
      const d = addDays(start, c * 7);
      const first = d.getDate() <= 7 ? d : null;
      const m = d.getMonth();
      if (m !== lastM && (first || c === 0) && c - lastCol >= 3 && c <= 50) {
        months += `<text class="mo" x="${L + c * STEP}" y="${T - 7}">${esc(d.toLocaleDateString(undefined, { month: 'short' }))}</text>`;
        lastCol = c;
      }
      lastM = m;
    }
    const wdName = (n) => addDays(start, n).toLocaleDateString(undefined, { weekday: 'short' });
    const wds = [1, 3, 5].map((r) => `<text class="wd" x="0" y="${T + r * STEP + CELL - 2}">${esc(wdName(r))}</text>`).join('');
    const todayKey = ymd(t0);
    const rects = cells
      .map(
        (c) =>
          `<rect class="l${level(c.v)}${c.k === todayKey ? ' today' : ''}" data-k="${c.k}" x="${L + Math.floor(c.i / 7) * STEP}" y="${T + (c.i % 7) * STEP}" width="${CELL}" height="${CELL}"/>`
      )
      .join('');
    $('heat').innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${anki ? 'Anki reviews' : 'Activity'} per day over the past year">${months}${wds}${rects}</svg>`;

    // totals: days active + longest run inside the grid
    let activeDays = 0;
    let longest = 0;
    let run = 0;
    let total = 0;
    for (const c of cells) {
      const on = anki ? c.v > 0 : active(days[c.k]);
      if (on) {
        activeDays++;
        longest = Math.max(longest, ++run);
      } else run = 0;
      total += c.v;
    }
    const plural = (n, a, b) => `${nf(n)} ${n === 1 ? a : b}`;
    $('heatTotals').textContent = anki
      ? `${plural(total, 'review', 'reviews')} in the past year · ${plural(activeDays, 'day', 'days')} with reviews · longest streak ${plural(longest, 'day', 'days')}`
      : activeDays
        ? `${plural(activeDays, 'day', 'days')} active in the past year · longest streak ${plural(longest, 'day', 'days')}`
        : 'Watch something with Subling and each day you practise fills a square.';
  }
  $('heat').addEventListener('mouseover', (e) => {
    const r = e.target.closest('rect[data-k]');
    if (!r) return tip(null);
    const k = r.dataset.k;
    const [Y, M, D] = k.split('-').map(Number);
    const d = new Date(Y, M - 1, D);
    const label = d.toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: d.getFullYear() === new Date().getFullYear() ? undefined : 'numeric' });
    let text;
    if (heatMode === 'anki' && ankiReviews) {
      const n = Number(ankiReviews[k]) || 0;
      text = `${label}: ${n ? nf(n) + (n === 1 ? ' review' : ' reviews') : 'no reviews'}`;
    } else text = `${label}: ${describe(((lastAct && lastAct.days) || {})[k])}`;
    const b = r.getBoundingClientRect();
    tip(text, b.left + b.width / 2, b.top);
  });
  $('heat').addEventListener('mouseleave', () => tip(null));
  $('heatSeg').addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    heatMode = b.dataset.v;
    $('heatSeg').querySelectorAll('button').forEach((x) => (x.classList.toggle('on', x === b), x.setAttribute('aria-pressed', String(x === b))));
    renderHeat();
  });

  // ---------------------------------------------------------------- continue watching
  const SITES = { youtube: 'YouTube', netflix: 'Netflix', disney: 'Disney+', prime: 'Prime Video', hulu: 'Hulu', max: 'Max', crunchyroll: 'Crunchyroll' };
  function siteName(r) {
    if (r.site && SITES[r.site]) return SITES[r.site];
    try {
      return new URL(r.url).hostname.replace(/^www\./, '');
    } catch {
      return r.site || 'Video';
    }
  }
  function left(r) {
    const t = Number(r.time) || 0;
    const d = Number(r.duration) || 0;
    if (d > 0) {
      const s = Math.max(0, d - t);
      if (s < 60) return 'Almost done';
      const m = Math.round(s / 60);
      return m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min left` : `${m} min left`;
    }
    return t ? `At ${SL.fmtTime(t)}` : '';
  }
  let recent = [];
  let showAllWatch = false;
  function renderWatch() {
    const list = recent.filter((r) => r && r.url);
    $('watchEmpty').hidden = list.length > 0;
    $('watch').hidden = !list.length;
    const shown = list.slice(0, 24);
    $('watch').classList.toggle('all', showAllWatch);
    $('watch').innerHTML = shown
      .map((r) => {
        const d = Number(r.duration) || 0;
        const pct = d > 0 ? Math.max(2, Math.min(100, ((Number(r.time) || 0) / d) * 100)) : 0;
        const l = r.lang ? SL.normLang(r.lang) : '';
        const known = r.known != null && isFinite(r.known) ? Math.round(r.known) : null;
        const [lv, lvName] = known != null ? SL.levelOf(known) : [];
        const lvTag = known != null ? `<span class="lv" data-lv="${lv}" title="${known}% of its words were known when you last watched it">${lvName} · ${known}%</span>` : '';
        const thumb = /^https:\/\//.test(r.thumb || '') || /^data:image\//.test(r.thumb || '') ? r.thumb : '';
        const name = [r.title || siteName(r), siteName(r), left(r), known != null ? `${lvName}, ${known}% known` : ''].filter(Boolean).join(' · ');
        return `<div class="vc" data-key="${esc(r.key)}" title="${esc(r.title || r.url)}">
          <button class="vo" aria-label="${esc(name)}"></button>
          <div class="th">${thumb ? `<img src="${esc(thumb)}" alt="" loading="lazy">` : `<div class="site"><svg class="icon"><use href="#i-video"/></svg>${esc(siteName(r))}</div>`}
            <div class="pl"><span><svg class="icon"><use href="#i-play"/></svg></span></div>${lvTag}</div>
          <div class="pb"><i style="width:${pct.toFixed(1)}%"></i></div>
          <div class="vb"><div class="vt" dir="auto">${esc(r.title || siteName(r))}</div>
            <div class="vm">${otherFlag(l)}<span class="grow">${esc(siteName(r))}</span><span class="num">${esc(left(r))}</span></div></div>
          <button class="rm" data-rm="${esc(r.key)}" title="Remove from this list" aria-label="Remove ${esc(r.title || siteName(r))} from Continue watching"><svg class="icon"><use href="#i-x"/></svg></button>
        </div>`;
      })
      .join('');
    $('watch').querySelectorAll('img').forEach((img) =>
      img.addEventListener('error', () => {
        const r = recent.find((x) => x.key === img.closest('.vc').dataset.key) || {};
        img.outerHTML = `<div class="site"><svg class="icon"><use href="#i-video"/></svg>${esc(siteName(r))}</div>`;
      })
    );
    fitWatch();
  }
  // Collapsed, the row shows as many cards as fit in one line; "Show all" opens the rest.
  function fitWatch() {
    const el = $('watch');
    const n = Math.min(24, recent.filter((r) => r && r.url).length);
    const cols = getComputedStyle(el).gridTemplateColumns.split(' ').filter(Boolean).length || 1;
    $('watchAll').hidden = n <= cols;
    $('watchAll').textContent = showAllWatch ? 'Show fewer' : `Show all ${n}`;
    [...el.children].forEach((c, i) => (c.inert = !showAllWatch && i >= cols));
  }
  new ResizeObserver(fitWatch).observe($('watch'));
  async function openRecent(key) {
    try {
      await SL.send('recent.open', { key });
    } catch {
      const r = recent.find((x) => x.key === key);
      if (!r) return;
      let url = r.url;
      try {
        const u = new URL(r.url);
        if (/youtube\.com$/.test(u.hostname) && r.time) u.searchParams.set('t', Math.floor(r.time) + 's');
        url = u.href;
      } catch {}
      api.tabs.create({ url }).catch(() => {});
    }
  }
  $('watch').addEventListener('click', async (e) => {
    const rm = e.target.closest('[data-rm]');
    if (rm) {
      e.stopPropagation();
      const key = rm.dataset.rm;
      recent = recent.filter((r) => r.key !== key);
      renderWatch();
      try {
        await SL.send('recent.remove', { key });
      } catch {
        const cur = ((await api.storage.local.get('recent')).recent || []).filter((r) => r.key !== key);
        await api.storage.local.set({ recent: cur });
      }
      return;
    }
    const c = e.target.closest('.vc');
    if (c) openRecent(c.dataset.key);
  });
  $('watchAll').onclick = () => {
    showAllWatch = !showAllWatch;
    renderWatch();
  };
  // Same search as the popup: YouTube in the learning language, filtered to videos with subtitles.
  function renderFind() {
    $('findLabel').textContent = `Find ${shortName(lang())} videos`;
  }
  $('findVideos').onclick = () => {
    const info = SL.langInfo(S.targetLang);
    const q = info.native || info.name;
    api.tabs.create({ url: `https://www.youtube.com/results?search_query=${encodeURIComponent(q)}&sp=EgIoAQ%3D%3D` }).catch(() => {});
  };

  // ---------------------------------------------------------------- Anki
  let ankiDeck = '';
  async function loadAnki() {
    $('ankiDeck').textContent = 'Checking…';
    $('ankiRetry').hidden = true;
    let r;
    try {
      r = await SL.send('anki.stats', { lang: lang() });
    } catch (e) {
      r = { ok: false, error: String((e && e.message) || e) };
    }
    const ok = !!(r && r.ok);
    // Anki is optional: until a card has reached it, the tile offers it rather than reporting it missing.
    const used = ok || S.ankiUse === 'on' || !!(await api.storage.local.get('ankiSeen').catch(() => ({}))).ankiSeen;
    const card = $('ankiCard');
    card.classList.toggle('optional', !used);
    card.classList.toggle('card', used);
    if (used) $('review').append(card);
    else $('newsCard').before(card);
    card.hidden = false;
    $('ankiDot').hidden = !used;
    $('ankiRetry').textContent = used ? 'Check again' : 'Connect';
    $('ankiDot').className = 'dot ' + (ok ? 'ok' : '');
    $('ankiNums').hidden = !ok;
    $('ankiReview').disabled = !ok;
    $('ankiReview').hidden = !ok;
    $('ankiRetry').hidden = ok;
    $('ankiMsg').hidden = ok;
    if (ok) {
      ankiDeck = r.deck || SL.deckFor(S, lang());
      $('ankiDeck').textContent = ankiDeck;
      $('ankiDue').textContent = nf(r.due);
      $('ankiNew').textContent = nf(r.new);
      $('ankiMade').textContent = nf(r.madeBySubling);
      $('ankiReview').textContent = r.due ? `Review ${nf(r.due)} in Anki` : 'Open deck in Anki';
      ankiReviews = r.reviewsByDay && Object.keys(r.reviewsByDay).length ? r.reviewsByDay : r.reviewsByDay || {};
      $('heatAnki').hidden = false;
      $('heatSeg').hidden = false;
    } else {
      $('ankiDeck').textContent = used ? 'Not connected' : '';
      $('ankiMsg').innerHTML = used
        ? 'Open Anki with the AnkiConnect add-on (code <kbd>2055492159</kbd>), then check again.'
        : 'Optional. With the AnkiConnect add-on (code <kbd>2055492159</kbd>) and Anki open, new cards go there too.';
      ankiReviews = null;
      $('heatAnki').hidden = true;
      $('heatSeg').hidden = true;
      if (heatMode === 'anki') {
        heatMode = 'activity';
        $('heatSeg').querySelectorAll('button').forEach((x) => (x.classList.toggle('on', x.dataset.v === 'activity'), x.setAttribute('aria-pressed', String(x.dataset.v === 'activity'))));
      }
    }
    renderHeat();
  }
  $('ankiRetry').onclick = loadAnki;
  $('ankiReview').onclick = async () => {
    try {
      const r = await SL.send('anki.review', { deck: ankiDeck || undefined });
      if (r && r.ok === false) throw new Error(r.error || 'Anki did not answer');
      toast('Opened in Anki');
    } catch (e) {
      toast(e.message || 'Anki did not answer');
    }
  };

  // ---------------------------------------------------------------- Subling's own cards
  // Inside the iPhone app, Cards is a tab of its own: switch to it instead of loading the page here.
  if (phone && globalThis.__slShim.call) {
    for (const a of document.querySelectorAll('#cardsCard a')) {
      a.addEventListener('click', (e) => {
        e.preventDefault();
        globalThis.__slShim.call('app.event', { name: 'tab', tab: 'cards' }).catch(() => {});
      });
    }
  }
  async function loadCards() {
    let q = null;
    try {
      q = await SL.send('cards.queue', { lang: lang() });
    } catch {}
    const c = (q && q.counts) || { fresh: 0, learning: 0, review: 0, due: 0, total: 0 };
    $('hcNew').textContent = nf(c.fresh);
    $('hcLrn').textContent = nf(c.learning);
    $('hcRev').textContent = nf(c.review);
    const b = $('cardsStudy');
    b.textContent = c.due ? `Study ${nf(c.due)} ${c.due === 1 ? 'card' : 'cards'}` : 'Study';
    b.setAttribute('aria-disabled', c.due ? 'false' : 'true');
    b.hidden = $('cardsNums').hidden = !c.due; // nothing due: one line says so instead of three zeros
    $('cardsNone').hidden = $('cardsRead').hidden = !!c.total;
    $('cardsMsg').textContent = !c.total
      ? ''
      : c.due
        ? `${nf(c.total)} in all`
        : q && q.nextDue
          ? `All done. Next card in ${SL.srs ? SL.srs.fmt(Math.max(60e3, q.nextDue - Date.now())) : 'a while'}.`
          : 'All done for now.';
  }

  // ---------------------------------------------------------------- practice (no Anki)
  let pool = { words: [], lines: [] };
  async function buildPool(hist, bms) {
    const l = lang();
    const st = SL.wordMap((await api.storage.local.get('w:' + l))['w:' + l]);
    const seen = new Set();
    const words = [];
    for (const x of hist) {
      if (!x || !x.word || SL.normLang(x.lang) !== l) continue;
      const k = SL.normWord(x.word, l);
      if (!k || seen.has(k)) continue;
      seen.add(k);
      const s = st[k] || 0;
      if (s === 2 || s === 3) continue;
      words.push({ kind: 'word', word: x.word, sentence: x.sentence || '', title: x.title || '', lang: l, status: s });
    }
    // learning words first, then the most recent lookups
    words.sort((a, b) => (b.status === 1) - (a.status === 1));
    const lines = bms
      .filter((b) => b.text && SL.normLang(b.lang) === l)
      .map((b) => ({ kind: 'line', sentence: b.text, translation: b.translation || '', title: b.title || '', lang: l }));
    pool = { words, lines };
    $('pWords').textContent = nf(words.length);
    $('pLines').textContent = nf(lines.length);
    const none = !words.length && !lines.length;
    $('pStart').disabled = $('pStart').hidden = $('pNums').hidden = none;
    $('pStart').title = 'Words you looked up and lines you saved. Grading a word sets its status.';
    $('pMsg').textContent =
      !none
        ? '' // the numbers say it
        : `Look up ${shortName(l)} words in videos or the Reader, and practise them here.`;
  }

  const D = { queue: [], i: 0, total: 0, revealed: false, stats: { again: 0, learning: 0, known: 0 }, open: false, done: false };
  function shuffle(a) {
    for (let i = a.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [a[i], a[j]] = [a[j], a[i]];
    }
    return a;
  }
  function markIn(sentence, word) {
    const s = String(sentence || '');
    // The whole word ("la", not the "la" in "palabra"); languages without spaces fall back to any match.
    let i = -1;
    if (word)
      try {
        const m = new RegExp(`(^|[^\\p{L}\\p{M}])(${String(word).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')})(?=$|[^\\p{L}\\p{M}])`, 'iu').exec(s);
        if (m) i = m.index + m[1].length;
      } catch {}
    if (i < 0 && word) i = s.toLocaleLowerCase().indexOf(String(word).toLocaleLowerCase());
    if (i < 0) return esc(s);
    return esc(s.slice(0, i)) + '<mark>' + esc(s.slice(i, i + word.length)) + '</mark>' + esc(s.slice(i + word.length));
  }
  function startDrill() {
    const words = pool.words.slice(0, 15);
    const lines = shuffle(pool.lines.slice(0, 30)).slice(0, Math.max(3, 20 - words.length));
    D.queue = words.concat(lines).map((x) => Object.assign({}, x));
    if (!D.queue.length) return;
    D.i = 0;
    D.total = D.queue.length;
    D.stats = { again: 0, learning: 0, known: 0 };
    D.done = false;
    D.open = true;
    D.lastFocus = document.activeElement;
    $('drill').hidden = false;
    document.querySelector('.page').inert = true;
    if (SL.nav) SL.nav.el.inert = true;
    renderCard();
  }
  // A video's recap (content/player.js) leaves its looked-up words in storage.local practiceSet
  // and opens home at #practice: the drill starts with exactly those words.
  async function practiceFromVideo() {
    if (location.hash !== '#practice') return;
    try {
      history.replaceState(null, '', location.pathname);
    } catch {}
    const r = (await api.storage.local.get('practiceSet')).practiceSet;
    api.storage.local.remove('practiceSet').catch(() => {});
    if (!r || !Array.isArray(r.words) || Date.now() - (+r.at || 0) > 3600e3) return;
    const l = SL.normLang(r.lang || lang());
    const st = SL.wordMap((await api.storage.local.get('w:' + l))['w:' + l]);
    const words = r.words
      .filter((x) => x && x.word)
      .map((x) => ({ kind: 'word', word: String(x.word), sentence: String(x.sentence || ''), title: String(r.title || ''), lang: l, status: st[SL.normWord(x.word, l)] || 0 }))
      .filter((x) => x.status !== 3);
    if (!words.length) return;
    pool = { words, lines: [] };
    startDrill();
  }
  window.addEventListener('hashchange', () => practiceFromVideo().catch(() => {}));

  function closeDrill() {
    D.open = false;
    $('drill').hidden = true;
    document.querySelector('.page').inert = false;
    if (SL.nav) SL.nav.el.inert = false;
    if (D.lastFocus && D.lastFocus.focus) D.lastFocus.focus();
    refreshPractice();
  }
  async function translateOnce(it) {
    if (it.tr || it.trErr) return;
    const tl = S.nativeLang || 'en';
    const jobs = [];
    if (it.kind === 'word') jobs.push(SL.send('translate', { text: it.word, sl: it.lang, tl }).then((r) => (it.wordTr = (r && r.text) || '')));
    if (it.sentence && !it.translation) jobs.push(SL.send('translate', { text: it.sentence, sl: it.lang, tl }).then((r) => (it.translation = (r && r.text) || '')));
    try {
      await Promise.all(jobs);
      it.tr = true;
    } catch {
      it.trErr = true;
    }
  }
  function renderCard() {
    const it = D.queue[D.i];
    const done = D.total - D.queue.length + D.i;
    $('dProg').style.width = ((Math.min(D.i, D.queue.length) / Math.max(1, D.queue.length)) * 100).toFixed(1) + '%';
    if (!it) return renderSummary();
    $('dCount').textContent = `${D.i + 1} of ${D.queue.length}`;
    void done;
    const word = it.kind === 'word';
    $('dBody').innerHTML = `${word ? `<div class="d-word" lang="${esc(it.lang)}" dir="auto">${esc(it.word)}</div>` : `<span class="d-tag">Saved line</span><div class="d-line" lang="${esc(it.lang)}" dir="auto">${esc(it.sentence)}</div>`}
      ${word && it.sentence ? `<div class="d-sent" lang="${esc(it.lang)}" dir="auto">${markIn(it.sentence, it.word)}</div>` : ''}
      ${it.title ? `<div class="d-src" dir="auto">${esc(it.title)}</div>` : ''}
      <div class="d-ans" id="dAns" hidden></div>`;
    D.revealed = false;
    $('dFoot').innerHTML = `<button class="btn primary" id="dReveal">Show answer <kbd>Space</kbd></button>`;
    $('dReveal').onclick = reveal;
    $('dReveal').focus();
    translateOnce(it); // start early: usually ready by the time the answer is shown
  }
  async function reveal() {
    if (D.revealed) return;
    D.revealed = true;
    const it = D.queue[D.i];
    const ans = $('dAns');
    ans.hidden = false;
    ans.innerHTML = '<span class="small muted">Translating…</span>';
    const word = it.kind === 'word';
    $('dFoot').innerHTML = word
      ? `<button class="btn g-again" data-g="again">Again <kbd>1</kbd></button><button class="btn" data-g="learning">Learning <kbd>2</kbd></button><button class="btn primary" data-g="known">Known <kbd>3</kbd></button>`
      : `<button class="btn g-again" data-g="again">Again <kbd>1</kbd></button><button class="btn primary" data-g="good">Got it <kbd>3</kbd></button>`;
    await translateOnce(it);
    if (D.queue[D.i] !== it) return;
    if (it.trErr && !it.translation) ans.innerHTML = '<span class="small muted">No translation right now. Check the connection or the translator in Settings.</span>';
    else ans.innerHTML = `${word && it.wordTr ? `<div class="d-tr">${esc(it.wordTr)}</div>` : ''}${it.translation ? `<div class="d-st">${esc(it.translation)}</div>` : ''}`;
  }
  async function grade(g) {
    const it = D.queue[D.i];
    if (!it || !D.revealed) return;
    if (it.kind === 'word' && g !== 'good') {
      const status = g === 'known' ? 2 : 1;
      SL.send('words.set', { lang: it.lang, words: [it.word], status }).catch((e) => toast(e.message));
    }
    if (g === 'again') {
      D.stats.again++;
      // once more at the end of this round (not forever)
      if (!it.requeued) D.queue.push(Object.assign({}, it, { requeued: true }));
    } else if (g === 'known' || g === 'good') D.stats.known++;
    else D.stats.learning++;
    D.i++;
    renderCard();
  }
  function renderSummary() {
    D.done = true;
    $('dCount').textContent = 'Done';
    $('dProg').style.width = '100%';
    $('dBody').innerHTML = `<div class="d-word">Nice work</div><div class="d-sent">You went through ${nf(D.total)} ${D.total === 1 ? 'card' : 'cards'}.</div>
      <div class="d-sum"><div><b class="num">${nf(D.stats.known)}</b><span>known</span></div><div><b class="num">${nf(D.stats.learning)}</b><span>learning</span></div><div><b class="num">${nf(D.stats.again)}</b><span>again</span></div></div>`;
    $('dFoot').innerHTML = `<button class="btn" id="dDone">Close</button><button class="btn primary" id="dMore">Practise again</button>`;
    $('dDone').onclick = closeDrill;
    $('dMore').onclick = async () => {
      await refreshPractice();
      startDrill();
    };
    $('dMore').focus();
  }
  $('dFoot').addEventListener('click', (e) => {
    const b = e.target.closest('[data-g]');
    if (b) grade(b.dataset.g);
  });
  $('dClose').onclick = closeDrill;
  $('drill').addEventListener('click', (e) => {
    if (e.target === $('drill')) closeDrill();
  });
  document.addEventListener('keydown', (e) => {
    if (!D.open || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key === 'Escape') return closeDrill();
    if (D.done) return;
    if (e.key === ' ' || e.key === 'Enter') {
      if (!D.revealed) {
        e.preventDefault();
        reveal();
      }
      return;
    }
    const word = (D.queue[D.i] || {}).kind === 'word';
    const map = word ? { 1: 'again', 2: 'learning', 3: 'known' } : { 1: 'again', 3: 'good', 2: 'good' };
    if (map[e.key] && D.revealed) {
      e.preventDefault();
      grade(map[e.key]);
    }
  });
  $('pStart').onclick = startDrill;

  // ---------------------------------------------------------------- right column
  function ago(ts) {
    const d = (Date.now() - ts) / 1000;
    if (d < 60) return 'now';
    if (d < 3600) return Math.round(d / 60) + ' min';
    if (d < 86400) return Math.round(d / 3600) + ' h';
    if (d < 7 * 86400) return Math.round(d / 86400) + ' d';
    return new Date(ts).toLocaleDateString(undefined, { day: 'numeric', month: 'short' });
  }
  function renderLookups(hist) {
    const list = hist.filter((x) => x && x.word).slice(0, 7);
    const flag = flagsFor(list);
    $('lookups').innerHTML = list.length
      ? list
          .map((x) => {
            const l = SL.normLang(x.lang);
            return `<a class="row-i" href="../library/library.html#history"><span class="rw">${flag(l)}<b lang="${esc(l)}" dir="auto">${esc(x.word)}</b><span class="when">${x.at ? esc(ago(x.at)) : ''}</span></span>${
              x.sentence ? `<span class="rs" lang="${esc(l)}" dir="auto">${markIn(x.sentence, x.word)}</span>` : ''
            }</a>`;
          })
          .join('')
      : '<div class="rows-empty">Words you look up show up here.</div>';
  }
  function renderBookmarks(bms) {
    const list = bms.slice(0, 4);
    const flag = flagsFor(list);
    $('bookmarks').innerHTML = list.length
      ? list
          .map((b) => {
            const l = b.lang ? SL.normLang(b.lang) : '';
            return `<button class="row-i" data-bm="${esc(b.id)}" title="Open the video at ${esc(SL.fmtTime(b.time || 0))}"><span class="rl" dir="auto" ${l ? `lang="${esc(l)}"` : ''}>${esc(b.text || '')}</span><span class="rw">${flag(l)}<span class="rs" dir="auto">${esc(b.title || 'Video')}</span><span class="when">${esc(SL.fmtTime(b.time || 0))}</span></span></button>`;
          })
          .join('')
      : '<div class="rows-empty">Press <kbd>B</kbd> while a video plays to save the line on screen.</div>';
  }
  $('bookmarks').addEventListener('click', async (e) => {
    const b = e.target.closest('[data-bm]');
    if (!b) return;
    try {
      await SL.send('bookmarks.open', { id: b.dataset.bm });
    } catch (err) {
      toast(err.message);
    }
  });

  function renderNews() {
    const log = Array.isArray(SL.CHANGELOG) ? SL.CHANGELOG : [];
    $('newsCard').hidden = !log.length;
    if (!log.length) return;
    const [first, ...rest] = log;
    const block = (v) =>
      `<div class="news-v"><b>${esc(v.version)}</b><span class="small muted num">${v.date ? esc(new Date(v.date + 'T12:00').toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' })) : ''}</span></div><ul>${(v.items || [])
        .slice(0, 8)
        .map((i) => `<li>${esc(i)}</li>`)
        .join('')}</ul>`;
    $('newsVer').textContent = first.version;
    $('news').innerHTML = block(first) + (rest.length ? `<details><summary>Earlier versions</summary>${rest.slice(0, 4).map(block).join('')}</details>` : '');
  }

  async function renderUpdate() {
    let u = null;
    try {
      u = await SL.send('updates.get', {});
    } catch {}
    const el = $('update');
    // The iPhone app updates through the App Store, not from GitHub releases.
    if (!u || !u.available || !u.latest || globalThis.__slShim) {
      el.hidden = true;
      return;
    }
    // Only a "Load unpacked" install updates by hand. Firefox's add-on store leaves update_url out
    // of the manifest, so ask the browser how Subling was installed.
    let unpacked = false;
    try {
      unpacked = (await api.management.getSelf()).installType === 'development';
    } catch {
      unpacked = !('update_url' in api.runtime.getManifest()) && !/Firefox\//.test(navigator.userAgent);
    }
    let link = 'https://github.com/dynnx/subling/releases/latest';
    try {
      const x = new URL(u.url || link);
      if (x.protocol === 'https:') link = x.href;
    } catch {}
    el.hidden = false;
    el.innerHTML = `<div class="uh"><span class="ui"><svg class="icon"><use href="#i-arrow-up"/></svg></span><div class="grow"><b>Subling ${esc(u.latest)} is out</b><div class="small muted num">You have ${esc(u.current || api.runtime.getManifest().version)}</div></div></div>
      ${unpacked ? '<p class="small muted">Run <code>npm run install:local</code> or download the zip from the release, then reload Subling.</p>' : '<p class="small muted">Your browser installs it on its own within a day.</p>'}
      <div><a class="btn sm primary" href="${esc(link)}" target="_blank" rel="noopener">See the release <svg class="icon" style="width:13px;height:13px"><use href="#i-ext"/></svg></a></div>`;
  }

  async function renderSync() {
    const els = [...document.querySelectorAll('.sync-state')];
    const el = { set innerHTML(h) { for (const x of els) x.innerHTML = h; } };
    try {
      const s = await SL.send('sync.status', {});
      if (!s || !s.connected) el.innerHTML = 'off';
      else if (s.lastError) el.innerHTML = '<span class="dot warn"></span> needs a look';
      else el.innerHTML = `<span class="dot ok"></span> ${s.lastSync ? (ago(s.lastSync) === 'now' ? 'just now' : esc(ago(s.lastSync)) + ' ago') : 'on'}`;
    } catch {
      el.innerHTML = 'unknown';
    }
  }

  // ---------------------------------------------------------------- load
  let hist = [];
  let bms = [];
  async function refreshPractice() {
    hist = await getHistory();
    await buildPool(hist, bms);
  }
  async function loadAll() {
    document.body.classList.add('loading');
    const [act, ws, rec, h, b, wk] = await Promise.all([
      safe(getActivity(), null),
      safe(getWordStats(), { known: 0, learning: 0, byDay: {} }),
      safe(getRecent(), []),
      safe(getHistory(), []),
      safe(getBookmarks(), []),
      safe(getWeek(), null),
    ]);
    lastAct = act;
    recent = rec;
    hist = h;
    bms = b;
    // Nothing watched, looked up or saved yet: how to start, instead of empty panels.
    const fresh = !Object.keys((act && act.days) || {}).length && !rec.length && !h.length && !b.length && !(ws.known || ws.learning || ws.total);
    document.body.classList.toggle('first', fresh);
    $('hWatch').textContent = fresh ? 'Start here' : 'Continue watching';
    renderHeader(act, ws);
    renderTiles(wk, ws);
    renderChart(ws);
    renderHeat();
    renderWatch();
    renderFind();
    renderLookups(hist);
    renderBookmarks(bms);
    await buildPool(hist, bms);
    $('lnWords').textContent = ws.total ? nf(ws.total) : '';
    document.body.classList.remove('loading', 'boot');
  }

  function onLang(next) {
    S = next;
    loadAll();
    loadCards();
    loadAnki();
  }
  window.addEventListener('sl:langchange', (e) => onLang(e.detail));
  SL.onSettings((next) => {
    const changed = SL.normLang(next.targetLang) !== lang() || next.nativeLang !== S.nativeLang;
    const goalChanged = +next.goalMinutes !== +S.goalMinutes;
    S = next;
    if (changed) onLang(next);
    else if (goalChanged && goalAct) renderGoal(goalAct);
  });

  // Live: a video in another tab adds activity, a lookup, a bookmark.
  let lt = 0;
  api.storage.onChanged.addListener((changes, area) => {
    if (area !== 'local' || D.open) return;
    const keys = Object.keys(changes);
    if (keys.includes('deck')) loadCards();
    if (!keys.some((k) => k === 'activity' || k === 'recent' || k === 'history' || k === 'bookmarks' || k === 'w:' + lang())) return;
    clearTimeout(lt);
    lt = setTimeout(loadAll, 600);
  });
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && !D.open) loadAll();
  });

  $('ver').textContent = 'Subling ' + api.runtime.getManifest().version;
  renderHeader(null, null);
  renderNews();
  await loadAll();
  practiceFromVideo().catch(() => {});
  loadCards();
  loadAnki();
  renderUpdate();
  renderSync();
})();
