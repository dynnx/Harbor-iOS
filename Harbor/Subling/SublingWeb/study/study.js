/* Subling — Study: a word or a saved line with every word tappable, like subtitles.
 * study.html#s=<line>&t=<translation>&w=<word to open>&l=<lang>&title=<video title>&url=<video url>&time=<s>
 * (only one of s / w is needed). The iPhone app opens it from Words and Bookmarks. */
(async function () {
  const SL = globalThis.SL;
  const $ = (id) => document.getElementById(id);
  if (globalThis.__slShim && !globalThis.__slShim.mac) document.documentElement.classList.add('sl-app');
  let S = await SL.loadSettings();
  SL.S = S;

  const q = new URLSearchParams(location.hash.slice(1));
  const word = (q.get('w') || '').trim();
  const line = (q.get('s') || '').trim();
  const text = line || word;
  const lang = SL.normLang(q.get('l') || S.targetLang);
  const title = q.get('title') || '';
  const url = q.get('url') || '';
  const time = q.get('time');
  if (!text) {
    $('body').textContent = 'Nothing to study.';
    $('hint').hidden = true;
    return;
  }

  const meta = [];
  meta.push(`${SL.flagHTML ? SL.flagHTML(lang) : ''}<span>${SL.esc(SL.langName(lang))}</span>`);
  if (title) meta.push(`<i class="dot t"></i><span class="t">${SL.esc(title)}</span>`);
  if (time != null && time !== '' && isFinite(+time)) meta.push(`<i class="dot"></i><span>${SL.esc(SL.fmtTime ? SL.fmtTime(+time) : String(Math.round(+time)) + ' s')}</span>`);
  $('meta').innerHTML = meta.join('');
  const tr = (q.get('t') || '').trim();
  if (tr) {
    $('tr').textContent = tr;
    $('tr').hidden = false;
  }

  await SL.Words.use(lang);
  const tokens = SL.tokenize(text, lang);
  const CLS = ['st-new', 'st-learning', 'st-known', 'st-ignored'];
  const body = $('body');

  function render() {
    body.className = 'body hl-' + (S.highlightStyle || 'underline') + (S.colorWords === false ? ' nocolor' : '') + (line ? '' : ' single');
    body.style.setProperty('--sl-new', S.colorNew);
    body.style.setProperty('--sl-learning', S.colorLearning);
    body.lang = lang;
    body.dir = SL.langInfo(lang).rtl ? 'rtl' : 'auto';
    body.innerHTML = tokens
      .map((t, i) => (t.w ? `<span class="w ${CLS[SL.Words.status(t.k)] || 'st-new'}" data-i="${i}">${SL.esc(t.t)}</span>` : SL.esc(t.t)))
      .join('');
  }

  let openEl = null;
  function openAt(i) {
    const t = tokens[i];
    const el = body.querySelector(`.w[data-i="${i}"]`);
    if (!t || !el) return;
    if (openEl) openEl.classList.remove('open');
    openEl = el;
    el.classList.add('open');
    SL.Card.open({
      word: t.t,
      lang,
      native: S.nativeLang,
      sentence: line || '',
      tokens: line ? tokens : [t],
      index: line ? i : 0,
      // Under the line and its translation: the card takes the rest of the screen.
      rect: $('top').getBoundingClientRect(),
      title: title || 'Subling',
      url: url || location.href,
      onClose: () => {
        el.classList.remove('open');
        if (openEl === el) openEl = null;
      },
    });
  }

  body.addEventListener('click', (e) => {
    const el = e.target.closest('.w');
    if (el) openAt(+el.dataset.i);
  });
  document.addEventListener('mousedown', (e) => {
    if (SL.Card.isOpen() && !e.target.closest('.w') && !SL.isOurs(e.target)) SL.Card.close();
  });
  SL.Words.on(() => {
    for (const el of body.querySelectorAll('.w')) {
      const want = CLS[SL.Words.status(tokens[+el.dataset.i].k)] || 'st-new';
      if (!el.classList.contains(want)) {
        CLS.forEach((c) => el.classList.remove(c));
        el.classList.add(want);
      }
    }
  });
  SL.watchSettings &&
    SL.watchSettings(async () => {
      S = SL.S = await SL.loadSettings();
      render();
    });

  render();
  // Open the asked-for word (or the only word) straight away.
  const key = word ? SL.normWord(word, lang) : '';
  let first = tokens.findIndex((t) => t.w && key && (t.k === key || SL.normWord(t.t, lang) === key));
  if (first < 0 && !line) first = tokens.findIndex((t) => t.w);
  if (first >= 0) openAt(first);
})();
