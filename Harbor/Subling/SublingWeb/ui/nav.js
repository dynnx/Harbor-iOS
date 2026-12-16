/* Subling — the app sidebar shared by every extension page (home, cards, library, reader, settings).
 * Load after shared/*.js and ui/langsheet.js. It puts <nav class="sl-nav"> first in <body> and
 * marks the current page. <html data-sl-nav="slim"> shows icons only (the settings page, which
 * has its own section list next to it); narrow windows go slim on their own (nav.css).
 *
 * The iPhone app has its own tab bar instead; the Mac app has this sidebar, with Browse Music in it.
 *
 * The flag circle at the bottom opens the "I want to learn" sheet. After a change the page gets
 * window event 'sl:langchange' with the new settings in e.detail.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const doc = g.document;
  // Inside the iPhone/iPad app (ios/web/shim.js) the app's own tab bar is the navigation.
  const mac = !!(g.__slShim && g.__slShim.mac);
  if (g.__slShim && !mac) {
    if (doc) doc.documentElement.classList.add('sl-app');
    return;
  }
  if (!doc || doc.querySelector('.sl-nav')) return;

  const P = (d) => `<svg class="sl-nav-ic" viewBox="0 0 24 24" aria-hidden="true">${d}</svg>`;
  const IC = {
    search: P('<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>'),
    home: P('<path d="M3.5 10.5 12 4l8.5 6.5"/><path d="M5.5 9v10.5h13V9"/><path d="M10 19.5v-5h4v5"/>'),
    cards: P('<rect x="3.5" y="6.5" width="13" height="14" rx="2"/><path d="M7.5 3.5h11a2 2 0 0 1 2 2v12"/>'),
    words: P('<path d="M2 4.5h6a4 4 0 0 1 4 4V20a3 3 0 0 0-3-3H2z"/><path d="M22 4.5h-6a4 4 0 0 0-4 4V20a3 3 0 0 1 3-3h7z"/>'),
    bookmarks: P('<path d="M18 21l-6-4-6 4V5a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2z"/>'),
    history: P('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'),
    music: P('<path d="M9 18V5.5l11-2V16"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="17.5" cy="16" r="2.5"/>'),
    reader: P('<path d="M5 3.5h10l4 4V20a.5.5 0 0 1-.5.5h-13A.5.5 0 0 1 5 20z"/><path d="M8.5 10h7M8.5 13.5h7M8.5 17h4.5"/>'),
    settings: P(
      '<path d="M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z"/><circle cx="12" cy="12" r="3"/>'
    ),
  };

  // id, label, href (pages all live one folder deep, so ../ works everywhere)
  const ITEMS = [
    ['home', 'Home', '../home/home.html'],
    ['cards', 'Cards', '../cards/cards.html'],
    ['sec', 'Library'],
    ['words', 'Words', '../library/library.html#words'],
    ['bookmarks', 'Bookmarks', '../library/library.html#bookmarks'],
    ['history', 'History', '../library/library.html#history'],
    ['sec', 'Tools'],
    ['reader', 'Reader', '../reader/reader.html'],
    ...(mac ? [['music', 'Browse Music', '']] : []), // a window of the app, not a page
    ['settings', 'Settings', '../options/options.html'],
  ];

  function current() {
    const p = location.pathname;
    if (p.endsWith('/home/home.html')) return 'home';
    if (p.endsWith('/cards/cards.html')) return 'cards';
    if (p.endsWith('/reader/reader.html')) return 'reader';
    if (p.endsWith('/options/options.html')) return 'settings';
    if (p.endsWith('/library/library.html')) {
      const tab = location.hash.slice(1).split('/')[0];
      if (tab === 'level') return 'words'; // the level check is on the words page
      return ['words', 'bookmarks', 'history'].includes(tab) ? tab : 'bookmarks';
    }
    return '';
  }

  const esc = SL.esc || ((s) => String(s));
  const nav = doc.createElement('nav');
  nav.className = 'sl-nav';
  nav.setAttribute('aria-label', 'Subling');
  nav.innerHTML =
    `<a class="sl-nav-brand" href="../home/home.html" title="Subling home"><img src="../icons/icon-48.png" width="22" height="22" alt=""><span class="sl-nav-t">Subling</span></a>` +
    (SL.Palette ? `<button class="sl-nav-item sl-nav-find" type="button" title="Search everything" aria-label="Search everything">${IC.search}<span class="sl-nav-t">Search</span><kbd class="sl-nav-t">${SL.Palette.keyHint}</kbd></button>` : '') +
    `<div class="sl-nav-list">` +
    ITEMS.map(([id, label, href]) =>
      id === 'sec'
        ? `<div class="sl-nav-sec"><span class="sl-nav-t">${esc(label)}</span></div>`
        : !href
        ? `<button class="sl-nav-item sl-nav-act" type="button" data-act="${id}" title="${esc(label)}">${IC[id]}<span class="sl-nav-t">${esc(label)}</span></button>`
        : `<a class="sl-nav-item" data-nav-id="${id}" href="${href}" title="${esc(label)}">${IC[id]}<span class="sl-nav-t">${esc(label)}</span>${id === 'cards' ? '<span class="sl-nav-n sl-nav-t" id="slNavDue"></span>' : ''}</a>`
    ).join('') +
    `</div>` +
    `<button class="sl-nav-lang" type="button" title="Change the language you learn" aria-haspopup="dialog"><span class="sl-nav-flag"></span><span class="sl-nav-t sl-nav-ln"><b></b><small>Learning</small></span></button>`;

  function mark() {
    const cur = current();
    nav.querySelectorAll('.sl-nav-item').forEach((a) => {
      const on = a.dataset.navId === cur;
      a.classList.toggle('on', on);
      if (on) a.setAttribute('aria-current', 'page');
      else a.removeAttribute('aria-current');
    });
  }

  function renderLang(S) {
    const l = SL.normLang ? SL.normLang(S.targetLang) : S.targetLang;
    const name = SL.LangSheet && SL.LangSheet.shortName ? SL.LangSheet.shortName(l) : SL.langName ? SL.langName(l) : l;
    nav.querySelector('.sl-nav-flag').innerHTML = SL.flagHTML ? SL.flagHTML(l) : '';
    nav.querySelector('.sl-nav-ln b').textContent = name;
    if (navLang !== l) {
      navLang = l;
      renderDue();
    }
    nav.querySelector('.sl-nav-lang').setAttribute('aria-label', `Learning ${name}. Change language`);
  }

  // How many cards are due, next to Cards.
  let navLang = '';
  function renderDue() {
    if (!SL.send || !navLang) return;
    const l = navLang;
    SL.send('cards.queue', { lang: l }).then(
      (q) => {
        const n = (q && q.counts && q.counts.due) || 0;
        if (l !== navLang) return;
        const el = nav.querySelector('.sl-nav-n');
        el.textContent = n ? (n > 999 ? '999+' : String(n)) : '';
        el.title = n ? `${n} ${n === 1 ? 'card' : 'cards'} to study today` : '';
      },
      () => {}
    );
  }
  let dueT = 0;
  if (SL.api && SL.api.storage && SL.api.storage.onChanged)
    SL.api.storage.onChanged.addListener((c, area) => {
      if (area !== 'local' || !c.deck) return;
      clearTimeout(dueT);
      dueT = setTimeout(renderDue, 400);
    });

  nav.querySelector('.sl-nav-lang').addEventListener('click', () => {
    if (!SL.LangSheet) return;
    SL.LangSheet.open({
      showNative: true,
      showLevel: true,
      onGraph: () => (location.href = '../library/library.html#level'),
      onChange: (S) => {
        renderLang(S);
        g.dispatchEvent(new CustomEvent('sl:langchange', { detail: S }));
      },
    });
  });

  const music = nav.querySelector('[data-act=music]');
  if (music) music.addEventListener('click', () => g.__slShim.call('app.event', { name: 'music' }).catch(() => {}));

  const find = nav.querySelector('.sl-nav-find');
  if (find) find.addEventListener('click', () => SL.Palette.open());

  // Same-page links (library tabs) only change the hash: no reload, the page's own router runs.
  nav.addEventListener('click', (e) => {
    const a = e.target.closest('a.sl-nav-item');
    if (!a || e.metaKey || e.ctrlKey || e.shiftKey || e.button) return;
    const url = new URL(a.href);
    if (url.pathname === location.pathname && url.hash) {
      e.preventDefault();
      if (location.hash !== url.hash) location.hash = url.hash;
    }
  });

  doc.body.prepend(nav);
  doc.documentElement.classList.add('sl-has-nav');
  if (mac) {
    doc.documentElement.classList.add('sl-mac');
    // The window's title bar takes the sidebar's colour (mac PageWindows.swift reads theme-color).
    const meta = doc.createElement('meta');
    meta.name = 'theme-color';
    const tint = () => (meta.content = getComputedStyle(nav).backgroundColor);
    tint();
    doc.head.append(meta);
    g.addEventListener('load', tint);
    matchMedia('(prefers-color-scheme:dark)').addEventListener('change', tint);
    new MutationObserver(tint).observe(doc.documentElement, { attributeFilter: ['data-theme'] });
  }
  mark();
  g.addEventListener('hashchange', mark);
  if (SL.getSettings) SL.getSettings().then(renderLang, () => {});
  if (SL.onSettings) SL.onSettings(renderLang);
  SL.nav = { mark, el: nav };
})(globalThis);
