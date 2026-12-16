/* Subling — reading mode for any web page:
 *  - hold Shift (configurable) and point at a word to look it up
 *  - right-click a selection → "Look up" / "Add card"
 *  - optional: colour new / learning words in page text (CSS Custom Highlight API, no DOM changes)
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const HAS_HL = typeof CSS !== 'undefined' && CSS.highlights && typeof Highlight !== 'undefined';

  let pageStyle = null;
  function ensurePageStyle() {
    if (pageStyle && pageStyle.isConnected) return;
    pageStyle = document.createElement('style');
    pageStyle.id = 'subling-highlights';
    // The colours come from settings (synced, or a restored backup): only a colour goes into the
    // page's style sheet, never more CSS.
    const color = (c, d) => (/^#[0-9a-f]{3,8}$|^[a-z]{3,20}$|^(rgb|hsl)a?\([\d\s.,%/]{1,40}\)$/i.test(String(c || '').trim()) ? String(c).trim() : d);
    pageStyle.textContent = `
      ::highlight(subling-hover),::highlight(subling-chat-hover){background-color:rgba(255,214,10,.45);color:inherit}
      html[data-subling-word] :is([data-a-target=chat-message-text],.text-token,#chatroom-messages .font-normal,yt-live-chat-text-message-renderer #message){cursor:pointer!important}
      ::highlight(subling-new),::highlight(subling-chat-new){text-decoration:underline 2px ${color(SL.S.colorNew, '#4ea1ff')};text-underline-offset:3px}
      ::highlight(subling-learning),::highlight(subling-chat-learning){text-decoration:underline 2px ${color(SL.S.colorLearning, '#ffb02e')};text-underline-offset:3px}`;
    (document.head || document.documentElement).appendChild(pageStyle);
  }

  function caretAt(x, y) {
    try {
      if (document.caretPositionFromPoint) {
        const p = document.caretPositionFromPoint(x, y);
        if (p && p.offsetNode) return { node: p.offsetNode, offset: p.offset };
      }
      if (document.caretRangeFromPoint) {
        const r = document.caretRangeFromPoint(x, y);
        if (r) return { node: r.startContainer, offset: r.startOffset };
      }
    } catch {}
    return null;
  }

  const BLOCK = 'p,li,td,th,dd,dt,h1,h2,h3,h4,h5,h6,blockquote,figcaption,article,section,pre,div';

  function blockText(node) {
    const block = (node.parentElement && node.parentElement.closest(BLOCK)) || node.parentElement;
    if (!block) return { text: node.data, offset: 0 };
    let offset = 0;
    let text = '';
    const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
    let n;
    while ((n = walker.nextNode())) {
      if (n === node) offset = text.length;
      text += n.data;
      if (text.length > 6000) break;
    }
    return { text, offset };
  }

  function pageLang() {
    return SL.S.targetLang;
  }

  let lastKey = '';
  let hoverTimer = null;

  function wordUnder(x, y) {
    const c = caretAt(x, y);
    if (!c || !c.node || c.node.nodeType !== 3) return null;
    if (SL.isOurs(c.node.parentNode)) return null;
    const parent = c.node.parentElement;
    if (parent && parent.closest('input,textarea,select,[contenteditable=""],[contenteditable=true]')) return null;
    const lang = pageLang();
    const text = c.node.data;
    let pos = c.offset;
    if (pos >= text.length) pos = text.length - 1;
    const hit = SL.wordAt(text, pos, lang) || (pos > 0 ? SL.wordAt(text, pos - 1, lang) : null);
    if (!hit) return null;
    const range = document.createRange();
    range.setStart(c.node, hit.token.i);
    range.setEnd(c.node, hit.token.i + hit.token.t.length);
    const rect = range.getBoundingClientRect();
    // caret APIs return the nearest text even when the pointer is in empty space
    if (x < rect.left - 2 || x > rect.right + 2 || y < rect.top - 2 || y > rect.bottom + 2) return null;
    return { node: c.node, hit, range, rect, lang };
  }

  /** block: the text around the word and where its node begins in it, when the caller knows better (chat.js). */
  function openFor(w, block) {
    const { text, offset } = block || blockText(w.node);
    const sent = SL.sentenceAt(text, offset + w.hit.token.i, w.lang);
    if (HAS_HL) {
      ensurePageStyle();
      CSS.highlights.set('subling-hover', new Highlight(w.range));
    }
    SL.Card.open({
      word: w.hit.token.t,
      lang: w.lang,
      native: SL.S.nativeLang,
      sentence: sent.text,
      tokens: w.hit.tokens,
      index: w.hit.index,
      rect: w.rect,
      title: document.title,
      url: location.href,
      onClose: () => {
        if (HAS_HL) CSS.highlights.delete('subling-hover');
        lastKey = '';
      },
    });
  }

  function modifierHeld(e) {
    const k = SL.S.pageLookupKey || 'Shift';
    return k === 'Shift' ? e.shiftKey : k === 'Alt' ? e.altKey : k === 'Control' ? e.ctrlKey : false;
  }

  function onMove(e) {
    if (SL.dead || !SL.S.enabled || !SL.S.pageLookup || !modifierHeld(e)) return;
    if (SL.isOurs(e.target)) return;
    clearTimeout(hoverTimer);
    const x = e.clientX;
    const y = e.clientY;
    hoverTimer = setTimeout(() => {
      const w = wordUnder(x, y);
      if (!w) return;
      const key = w.node.data.length + ':' + w.hit.token.i + ':' + w.hit.token.t;
      if (key === lastKey && SL.Card.isOpen()) return;
      lastKey = key;
      openFor(w);
    }, 60);
  }

  function selectionContext() {
    const sel = window.getSelection();
    if (!sel || !sel.rangeCount) return null;
    const range = sel.getRangeAt(0);
    const text = sel.toString().trim();
    if (!text) return null;
    const node = range.startContainer.nodeType === 3 ? range.startContainer : null;
    let sentence = text;
    if (node) {
      const bt = blockText(node);
      sentence = SL.sentenceAt(bt.text, bt.offset + range.startOffset, pageLang()).text || text;
    }
    return { text, sentence, rect: range.getBoundingClientRect() };
  }

  function lookupSelection(text, autoAdd) {
    const ctx = selectionContext() || { text, sentence: text, rect: null };
    SL.Card.open({
      word: (text || ctx.text).trim().slice(0, 120),
      lang: pageLang(),
      native: SL.S.nativeLang,
      sentence: ctx.sentence,
      rect: ctx.rect,
      title: document.title,
      url: location.href,
    });
    if (autoAdd) setTimeout(() => SL.Card.addToAnki && SL.Card.addToAnki(), 1500);
  }

  // ---------------- page highlighting ----------------
  let hlTimer = null;
  let observer = null;
  const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEXTAREA', 'INPUT', 'SELECT', 'CODE', 'PRE', 'SVG', 'MATH', 'SUBLING-UI', 'IFRAME', 'CANVAS', 'VIDEO']);
  const blockLang = new WeakMap();

  async function langOk(node, lang) {
    const block = (node.parentElement && node.parentElement.closest(BLOCK)) || node.parentElement;
    if (!block) return false;
    if (blockLang.has(block)) return blockLang.get(block);
    const text = (block.innerText || block.textContent || '').slice(0, 1500);
    const target = SL.langInfo(lang);
    let ok;
    const guess = SL.scriptGuess(text);
    if (target.unspaced || ['ru', 'uk', 'ar', 'he', 'hi', 'el', 'ko', 'th'].includes(lang)) ok = guess && SL.sameLang(guess, lang) ? true : guess === 'zh-CN' && lang.startsWith('zh');
    else {
      const det = await SL.detectLang(text);
      ok = !!(det && SL.sameLang(det.lang, lang));
    }
    blockLang.set(block, !!ok);
    return !!ok;
  }

  // Light mode (settings.renderMode) leaves page text alone: no colouring, no page scans.
  const wantHighlight = () => !!(SL.S.enabled && SL.S.pageHighlight && SL.S.renderMode !== 'light');

  async function highlightPage() {
    if (!HAS_HL || SL.dead) return;
    if (!wantHighlight()) {
      CSS.highlights.delete('subling-new');
      CSS.highlights.delete('subling-learning');
      return;
    }
    ensurePageStyle();
    const lang = pageLang();
    await SL.Words.use(lang);
    const hNew = new Highlight();
    const hLearn = new Highlight();
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode(n) {
        let p = n.parentElement;
        if (!p || !n.data.trim()) return NodeFilter.FILTER_REJECT;
        if (SKIP.has(p.tagName) || p.isContentEditable) return NodeFilter.FILTER_REJECT;
        if (p.closest('script,style,noscript,textarea,code,pre,svg,subling-ui')) return NodeFilter.FILTER_REJECT;
        if (SL.Chat && SL.Chat.owns && SL.Chat.owns(p)) return NodeFilter.FILTER_REJECT; // chat.js reads it message by message
        return NodeFilter.FILTER_ACCEPT;
      },
    });
    let n;
    let words = 0;
    let nodes = 0;
    while ((n = walker.nextNode()) && words < 40000 && nodes < 8000) {
      nodes++;
      if (!(await langOk(n, lang))) continue;
      for (const t of SL.tokenize(n.data, lang)) {
        if (!t.w) continue;
        words++;
        const s = SL.Words.status(t.k);
        if (s !== SL.Words.NEW && s !== SL.Words.LEARNING) continue;
        const r = new Range();
        r.setStart(n, t.i);
        r.setEnd(n, t.i + t.t.length);
        (s === SL.Words.NEW ? hNew : hLearn).add(r);
      }
    }
    if (SL.dead) return; // retired while reading: the new copy colours the page
    if (!wantHighlight()) {
      // Switched off (or to light mode) while the page was being read.
      CSS.highlights.delete('subling-new');
      CSS.highlights.delete('subling-learning');
      return;
    }
    CSS.highlights.set('subling-new', hNew);
    CSS.highlights.set('subling-learning', hLearn);
  }

  function scheduleHighlight(ms = 400) {
    clearTimeout(hlTimer);
    hlTimer = setTimeout(highlightPage, ms);
  }

  function setupHighlight() {
    if (!HAS_HL) return;
    if (wantHighlight()) {
      scheduleHighlight(300);
      if (!observer) {
        observer = new MutationObserver((muts) => {
          if (muts.some((m) => !SL.isOurs(m.target) && !(SL.Chat && SL.Chat.owns && SL.Chat.owns(m.target)))) scheduleHighlight(1200);
        });
        observer.observe(document.body, { childList: true, subtree: true, characterData: true });
      }
    } else {
      if (observer) observer.disconnect();
      observer = null;
      highlightPage();
    }
  }

  function init() {
    document.addEventListener('mousemove', onMove, { passive: true, capture: true });
    // Escape closes a lookup card opened from page text (lowest priority on the shared hub).
    const onEsc = (e) => {
      if (e.key !== 'Escape' || e.ctrlKey || e.metaKey || e.altKey || !SL.Card.isOpen()) return false;
      SL.Card.close();
      return true;
    };
    if (SL.keys) SL.keys.add(onEsc, 10);
    else
      document.addEventListener(
        'keydown',
        (e) => {
          if (!SL.isTyping(e) && onEsc(e)) e.stopImmediatePropagation();
        },
        true
      );
    SL.Words.on(() => wantHighlight() && scheduleHighlight(200));
    SL.watchSettings(() => {
      if (pageStyle) {
        pageStyle.remove();
        pageStyle = null;
      }
      setupHighlight();
    });
    if (document.body) setupHighlight();
    else document.addEventListener('DOMContentLoaded', setupHighlight, { once: true });
  }

  /** This copy is retired (Subling updated): the new copy looks words up and colours the page from
   *  now on; this one would colour it with the words as they were. */
  function stop() {
    clearTimeout(hlTimer);
    clearTimeout(hoverTimer);
    if (observer) observer.disconnect();
    observer = null;
    document.removeEventListener('mousemove', onMove, { passive: true, capture: true });
  }

  SL.Reader = { init, stop, lookupSelection, highlightPage: scheduleHighlight, wordUnder, openFor, style: ensurePageStyle };
})(typeof globalThis !== 'undefined' ? globalThis : self);
