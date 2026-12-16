/* Subling — live chat with words that can be looked up (settings.chatLookup): Twitch (also the chat
 * beside a past broadcast), Kick and YouTube Live.
 *
 * The chat's own elements are never changed (React would trip over it): the word is found from the
 * pointer's place, as in page text (reader.js), and marked with the CSS Highlight API. Messages in
 * other languages are left alone. With “Colour words on pages” on, new and learning words in the chat
 * get their underline too: each message is read once, when it arrives.
 * Nothing in the chat is kept or sent, except the word or message someone asked about.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  // list: holds the messages; text: what a person wrote, without names, emotes, mentions and links.
  const SITES = [
    {
      host: /(^|\.)twitch\.tv$/,
      list: '.chat-scrollable-area__message-container,.video-chat__message-list-wrapper ul,.seventv-chat-list',
      line: '.chat-line__message,.vod-message,.seventv-message,.user-notice-line',
      text: '[data-a-target="chat-message-text"],.seventv-chat-message-body .text-token',
    },
    { host: /(^|\.)kick\.com$/, list: '#chatroom-messages > div', line: '[data-index]', text: 'span.font-normal' },
    { host: /(^|\.)youtube\.com$/, path: /^\/live_chat/, list: 'yt-live-chat-item-list-renderer #items', line: 'yt-live-chat-text-message-renderer,yt-live-chat-paid-message-renderer', text: '#message' },
  ];
  const SKIP = 'a,button,input,textarea,[contenteditable=true],.mention-fragment,.mention';
  const HAS_HL = typeof CSS !== 'undefined' && CSS.highlights && typeof Highlight !== 'undefined';
  const MOST = 40; // messages kept coloured
  const SLICE = 4; // milliseconds of colouring in one go

  // ------------------------------------------------------------------ which language is a message in? (pure)
  const SCRIPT = {
    ja: /[぀-ヿ㐀-鿿]/g, ko: /[가-힯ᄀ-ᇿ㄰-㆏]/g, zh: /[㐀-鿿]/g, yue: /[㐀-鿿]/g, th: /[฀-๿]/g, ru: /[Ѐ-ӿ]/g,
    uk: /[Ѐ-ӿ]/g, bg: /[Ѐ-ӿ]/g, sr: /[Ѐ-ӿA-Za-z]/g, be: /[Ѐ-ӿ]/g, mk: /[Ѐ-ӿ]/g, kk: /[Ѐ-ӿ]/g, ar: /[؀-ۿ]/g,
    fa: /[؀-ۿ]/g, ur: /[؀-ۿ]/g, he: /[֐-׿]/g, hi: /[ऀ-ॿ]/g, mr: /[ऀ-ॿ]/g, ne: /[ऀ-ॿ]/g, el: /[Ͱ-Ͽ]/g,
    ka: /[Ⴀ-ჿ]/g, hy: /[԰-֏]/g, ta: /[஀-௿]/g, te: /[ఀ-౿]/g, bn: /[ঀ-৿]/g, my: /[က-႟]/g, km: /[ក-៿]/g, lo: /[຀-໿]/g,
  };
  // Small words, and how people write in chat. Chat messages are too short for a real detector.
  const COMMON = Object.fromEntries(
    Object.entries({
      en: 'the a and is are was you your i im i’m it its it’s this that what who how why when he she they we not no yes yeah my me of to in on for with just do dont don’t does did can cant can’t will be been have has so but if or at get got like good bad lets let’s please thanks thank there here now from all about out up bro dude guys why’s would should more one know think want really very right time game play see look again never always he’s she’s they’re you’re',
      fr: 'le la les un une des du de et est es c’est cest ça ca je j’ai jai tu il elle on nous vous ils pas ne que qui quoi mais ou où dans sur pour avec sans plus très tres trop bien non oui ouais mdr ptdr tg bonjour salut merci comme tout tous fait faire va vas aller j’suis jsuis suis sont était ont as ai moi toi lui leur mon ton son mes tes ses ce cette ces quand pourquoi comment alors même meme encore jamais toujours rien vraiment y’a ya wesh frère frere quel quelle après apres là déjà deja être etre peut faut veut sais si au aux en par',
      es: 'el la los las un una unos unas de del y es son está esta están que qué quien quién cómo como pero no sí si por para con sin más mas muy yo tú tu él ella nosotros ustedes vosotros me te se lo le les mi mis su sus al en hola gracias buenas bueno buena jaja jajaja jajajaja xd cuando cuándo donde dónde porque porqué ya también tambien todo todos nada siempre nunca hay ser hace hacer tiene tengo eres soy va vamos bien mal eso esto ese este esa ahora aquí aqui hoy wey tío tio',
      pt: 'o a os as um uma de do da dos das e é são está estão que quem como mas não nao sim por para pra com sem mais muito eu você voce vc ele ela nós me te se lo meu minha seu sua no na nos nas em oi obrigado obrigada boa bom kkk kkkk kkkkk quando onde porque já também tambem tudo nada sempre nunca tem ser fazer vai vamos bem mal isso isto esse este agora aqui hoje mano cara tá ta né',
      de: 'der die das ein eine einen dem den des und ist sind war nicht kein keine ich du er sie es wir ihr mich dich mir dir was wer wie wo warum wann aber oder doch ja nein mit ohne für auf aus bei von zu zum zur im in am an auch noch nur schon sehr mehr so wenn dass hab habe hat haben bin bist wird werden kann gut schlecht danke hallo moin digga alter alle alles immer nie mal jetzt hier heute mein dein sein',
      it: 'il lo la i gli le un una uno di del della dei e è sono sei non che chi cosa come ma sì si per con senza più piu molto io tu lui lei noi voi loro mi ti ci vi se mio tuo suo al alla in nel nella ciao grazie bene male quando dove perché perche già anche tutto tutti niente sempre mai c’è ce ho hai ha abbiamo fare va questo quello questa adesso qui oggi bello raga dai',
      nl: 'de het een en is zijn was niet geen ik je jij hij zij ze wij we jullie u mij me wat wie hoe waar waarom maar of ja nee met zonder voor op uit bij van te naar in aan ook nog maar wel heel meer als dat dit die deze heb hebt heeft ben bent wordt kan goed slecht dank bedankt hallo hoi alles altijd nooit nu hier vandaag mijn jouw',
      pl: 'i w z na do się sie nie tak jest są to co kto jak ale czy dla od po za przez ja ty on ona my wy oni mnie mi ci go jego jej mój moj twój dzięki dzieki cześć czesc siema dobra dobrze bardzo już juz tylko też tez jeszcze zawsze nigdy tu teraz dzisiaj ma mam masz być byc był było gdzie kiedy dlaczego bo że ze żeby ten ta te',
      tr: 've bir bu şu o ben sen biz siz onlar mi mı mu mü değil degil evet hayır hayir yok var ne kim nasıl nasil neden ama çok cok da de için icin ile gibi kadar daha en iyi kötü teşekkürler merhaba selam abi reis kanka şimdi simdi bugün burada her hiç hep zaman olur oldu',
      sv: 'och att det som en ett är på för med av till den har inte jag du han hon vi ni de mig dig sig vad vem hur var varför när men eller ja nej från om så mycket mer bra dålig tack hej alla allt alltid aldrig nu här idag min din sin kan ska vill',
      id: 'yang dan di ke dari ini itu aku saya kamu dia kita kami mereka tidak gak nggak ga ya apa siapa kenapa bagaimana gimana tapi atau dengan untuk ada bisa sudah udah belum lagi sangat banget juga semua selalu makasih terima kasih halo bang kak mas',
      vi: 'và là của có không tôi bạn anh em chị nó chúng mình cái này kia gì ai sao thế nào nhưng hay với cho được đã đang sẽ rồi rất quá cũng tất cả luôn cảm ơn chào ơi nhé',
    }).map(([l, s]) => [l, new Set(s.split(' ').map((w) => w.replace(/’/g, "'")))])
  );

  /**
   * 'yes': written in `lang`; 'maybe': nothing says otherwise (a name, “gg”, “mdr”); 'no'.
   * home: the language spoken on the stream, when it is known; it settles the doubtful ones.
   */
  function chatLang(text, lang, home) {
    const base = String(lang || '').toLowerCase().split('-')[0];
    const clean = String(text).replace(/https?:\/\/\S+|\bwww\.\S+|[@!]\S+/g, ' ');
    const letters = (clean.match(/\p{L}/gu) || []).length;
    if (!letters) return 'no';
    const script = SCRIPT[base];
    if (script) {
      const own = (clean.match(script) || []).length;
      // A game's name or “lol” inside it is fine: a quarter of it is enough.
      if (!own || own < letters / 4) return 'no';
      const kana = (clean.match(/[぀-ヿ]/g) || []).length;
      if (base === 'zh' || base === 'yue') return kana ? 'no' : 'yes';
      if (base === 'ja') return kana ? 'yes' : home && SL.sameLang(home, lang) ? 'yes' : 'no';
      return 'yes';
    }
    const latin = (clean.match(/\p{Script=Latin}/gu) || []).length;
    if (latin < letters * 0.6) return 'no';
    const words = clean.toLowerCase().replace(/’/g, "'").match(/[\p{L}']+/gu) || [];
    const mine = COMMON[base];
    let own = 0;
    let best = 0;
    const others = {};
    for (const w of words) {
      const m = mine && mine.has(w);
      if (m) own++;
      for (const l in COMMON) if (l !== base && COMMON[l].has(w)) best = Math.max(best, (others[l] = (others[l] || 0) + 1));
    }
    if (best > own) return 'no';
    if (own && own > best) return 'yes';
    // As many small words of both, or none of either.
    if (home) return SL.sameLang(home, lang) ? 'yes' : own ? 'maybe' : 'no';
    return 'maybe';
  }

  // ------------------------------------------------------------------ state
  let site = null;
  let on = false;
  let watching = false; // following the settings
  let langs = new WeakMap(); // message → [its text, the answer]
  let overTimer = null;
  let moved = null; // the last pointer move not looked at yet
  let down = null;
  let hoverRange = null;
  let button = null; // “translate this message”
  let bubble = null;
  let timer = null;
  let list = null;
  let observer = null;
  let colored = new Map(); // message → its ranges
  let queue = [];
  let busy = 0;

  const home = () => {
    const i = SL.Stream && SL.Stream.info();
    return (i && i.lang) || '';
  };
  const enabled = () => !!(site && !SL.dead && SL.S.enabled && SL.S.chatLookup !== false && !(SL.S.disabledSites || []).includes(location.hostname));
  const colors = () => !!(HAS_HL && enabled() && SL.S.pageHighlight && SL.S.renderMode !== 'light');

  /** The text parts of a message, in order. */
  const partsOf = (line) => [...line.querySelectorAll(site.text)].filter((x) => !x.parentElement.closest(site.text));
  const textNodes = (el) => {
    const out = [];
    const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    let n;
    while ((n = w.nextNode())) if (n.data.trim() && !(n.parentElement !== el && n.parentElement.closest(SKIP))) out.push(n);
    return out;
  };
  /** What was written, and where in it `node` begins. */
  function messageOf(line, node) {
    let text = '';
    let offset = 0;
    for (const p of partsOf(line)) {
      for (const n of textNodes(p)) {
        if (text && !/\s$/.test(text) && !/^\s/.test(n.data)) text += ' ';
        if (n === node) offset = text.length;
        text += n.data;
      }
    }
    return { text, offset };
  }

  function langOf(line) {
    const { text } = messageOf(line);
    const key = SL.S.targetLang + '|' + home() + '|' + text;
    const had = langs.get(line);
    if (had && had[0] === key) return had[1];
    const r = chatLang(text, SL.S.targetLang, home());
    langs.set(line, [key, r]);
    return r;
  }

  /** The message under an event, when it is one to read: { line, part }. */
  function at(target) {
    if (!target || !target.closest) return null;
    const line = target.closest(site.line);
    if (!line || !line.closest(site.list)) return null;
    const part = target.closest(SKIP) ? null : target.closest(site.text);
    return { line, part };
  }

  // ------------------------------------------------------------------ pointing and clicking
  function setHover(w) {
    const same = w && hoverRange && w.range.startContainer === hoverRange.startContainer && w.range.startOffset === hoverRange.startOffset;
    if (same) return;
    hoverRange = w ? w.range : null;
    if (HAS_HL) {
      if (w) {
        SL.Reader.style();
        CSS.highlights.set('subling-chat-hover', new Highlight(w.range));
      } else CSS.highlights.delete('subling-chat-hover');
    }
    document.documentElement.toggleAttribute('data-subling-word', !!w); // the pointer's shape (reader.js's style)
  }

  function wordIn(hit, x, y) {
    if (!hit || !hit.part || langOf(hit.line) === 'no') return null;
    const w = SL.Reader.wordUnder(x, y);
    return w && hit.part.contains(w.node) ? w : null;
  }

  function look(hit, w) {
    const { text, offset } = messageOf(hit.line, w.node);
    setHover(null);
    SL.Reader.openFor(w, { text, offset });
  }

  function onMove(e) {
    moved = e;
    if (overTimer) return;
    overTimer = setTimeout(() => {
      overTimer = null;
      const m = moved;
      moved = null;
      if (!on || !m) return;
      over(m);
    }, 60);
  }

  let dwell = null;
  function over(e) {
    if (SL.isOurs(e.target)) return setHover(null); // on the button or the translation: they stay
    const hit = e.buttons ? null : at(e.target);
    const w = wordIn(hit, e.clientX, e.clientY);
    const before = hoverRange;
    setHover(w);
    if (hit && langOf(hit.line) !== 'no') showButton(hit.line);
    else hideButton();
    if (hoverRange === before && w) return;
    clearTimeout(dwell);
    if (!w || !(SL.S.hoverLookup || SL.S.lookupTrigger === 'hover')) return;
    if (SL.S.hoverLookupUnknownOnly) {
      const s = SL.Words.status(w.hit.token.k);
      if (s === SL.Words.KNOWN || s === SL.Words.IGNORED) return;
    }
    const r = hoverRange;
    dwell = setTimeout(() => on && hoverRange === r && hit.line.isConnected && look(hit, w), 250);
  }

  // The chat moves on between pressing and letting go: the word is the one that was pressed.
  function onDown(e) {
    down = null;
    if (e.button !== 0 || e.ctrlKey || e.metaKey || e.altKey || e.shiftKey || !e.isPrimary) return;
    const hit = at(e.target);
    const w = wordIn(hit, e.clientX, e.clientY);
    if (w) down = { hit, w, x: e.clientX, y: e.clientY };
  }
  function onClick(e) {
    const d = down;
    down = null;
    if (!d || !e.isTrusted || e.detail > 1 || Math.abs(e.clientX - d.x) + Math.abs(e.clientY - d.y) > 6) return;
    const s = window.getSelection();
    if (s && !s.isCollapsed && s.toString().trim()) return; // text being selected
    const r = d.w.range;
    if (r.collapsed || !r.startContainer.isConnected) return; // the message is gone
    d.w.rect = r.getBoundingClientRect();
    look(d.hit, d.w);
  }

  // ------------------------------------------------------------------ a whole message
  /** A small button at the end of the message under the pointer. */
  function showButton(line) {
    if (!button) {
      button = document.createElement('button');
      button.className = 'sl-chatbtn';
      button.title = 'Translate this message';
      button.setAttribute('aria-label', 'Translate this message');
      button.innerHTML = SL.icon('translate', 14);
      button.addEventListener('mousedown', (e) => e.preventDefault());
      button.addEventListener('click', (e) => {
        e.stopPropagation();
        if (button.line && button.line.isConnected) translate(button.line);
      });
      button.addEventListener('mouseleave', () => hideButton());
    }
    if (button.parentNode !== SL.root()) SL.root().appendChild(button);
    button.line = line;
    button.hidden = false;
    place();
    follow();
  }
  function hideButton() {
    if (!button || button.hidden) return;
    button.hidden = true;
    button.line = null;
    follow();
  }

  const endOf = (line) => {
    const p = partsOf(line);
    const rs = p.length ? p[p.length - 1].getClientRects() : [];
    return rs.length ? rs[rs.length - 1] : line.getBoundingClientRect();
  };
  /** Button and translation stay with their message while the chat moves. */
  function place() {
    const view = (line) => {
      const l = line.isConnected && line.closest(site.list);
      const box = l && (l.closest('.scrollable-area,[data-simplebar]') || l.parentElement).getBoundingClientRect();
      const r = line.getBoundingClientRect();
      const top = box ? Math.max(0, box.top) : 0;
      const bottom = box && box.height > 40 ? Math.min(innerHeight, box.bottom) : innerHeight;
      return r.height && r.bottom > top && r.top < bottom ? r : null;
    };
    if (button && !button.hidden) {
      const r = view(button.line);
      if (!r) hideButton();
      else {
        const e = endOf(button.line);
        button.style.left = Math.min(e.right + 4, r.right - 24) + 'px';
        button.style.top = e.top + e.height / 2 - 10 + 'px';
      }
    }
    if (bubble) {
      const r = view(bubble.line);
      if (!r) return closeBubble();
      const w = Math.min(Math.max(r.width - 12, 200), 360, innerWidth - 12);
      const h = bubble.el.offsetHeight;
      const s = bubble.el.style;
      s.width = w + 'px';
      s.left = Math.max(6, Math.min(innerWidth - w - 6, r.left + 6)) + 'px';
      s.top = (r.bottom + h + 6 < innerHeight ? r.bottom + 2 : Math.max(6, r.top - h - 2)) + 'px';
    }
  }
  function follow() {
    const want = !!bubble || !!(button && !button.hidden);
    if (want && !timer) timer = setInterval(place, 80);
    else if (!want && timer) timer = clearInterval(timer) || null;
  }

  async function translate(line) {
    if (bubble && bubble.line === line) return closeBubble();
    closeBubble();
    const text = messageOf(line).text.replace(/\s+/g, ' ').trim().slice(0, 600);
    if (!text) return;
    const el = document.createElement('div');
    el.className = 'sl-chattr';
    el.setAttribute('role', 'status');
    el.textContent = 'Translating…';
    const b = (bubble = { line, el });
    SL.root().appendChild(el);
    hideButton();
    place();
    follow();
    let out = '';
    try {
      const r = await SL.send('translate', { text, sl: SL.S.targetLang, tl: SL.S.nativeLang });
      out = (r && r.text) || '';
    } catch {}
    if (bubble !== b) return;
    el.textContent = out || 'The translation didn’t come. Try again in a moment.';
    el.classList.toggle('bad', !out);
    place();
  }
  function closeBubble() {
    if (!bubble) return;
    bubble.el.remove();
    bubble = null;
    follow();
  }
  const onOutside = (e) => bubble && !SL.isOurs(e.target) && closeBubble();
  const onKey = (e) => {
    if (e.key !== 'Escape' || !bubble) return false;
    closeBubble();
    return true;
  };

  // ------------------------------------------------------------------ word colours
  let marks = null; // { new, learning }: the two Highlights
  const Span = typeof StaticRange !== 'undefined' ? StaticRange : null;

  function paint(line) {
    unpaint(line);
    if (!line.isConnected || langOf(line) === 'no') return;
    const ranges = [];
    for (const p of partsOf(line)) {
      for (const n of textNodes(p)) {
        for (const t of SL.tokenize(n.data, SL.S.targetLang)) {
          if (!t.w) continue;
          const s = SL.Words.status(t.k);
          if (s !== SL.Words.NEW && s !== SL.Words.LEARNING) continue;
          const at = { startContainer: n, startOffset: t.i, endContainer: n, endOffset: t.i + t.t.length };
          let r;
          if (Span) r = new Span(at); // unlike a Range, it costs the page nothing when its text changes
          else {
            r = new Range();
            r.setStart(n, at.startOffset);
            r.setEnd(n, at.endOffset);
          }
          const h = s === SL.Words.NEW ? marks.fresh : marks.learning;
          h.add(r);
          ranges.push([h, r]);
        }
      }
    }
    colored.set(line, ranges);
    // The oldest go: they left the screen long ago.
    while (colored.size > MOST) unpaint(colored.keys().next().value);
  }
  function unpaint(line) {
    const had = colored.get(line);
    if (!had) return;
    for (const [h, r] of had) h.delete(r);
    colored.delete(line);
  }

  function work() {
    busy = 0;
    if (!marks) return;
    const t = performance.now();
    if (queue.length > MOST) queue.splice(0, queue.length - MOST); // a flood: only what is still there
    while (queue.length && performance.now() - t < SLICE) paint(queue.shift());
    if (queue.length) later();
  }
  function later() {
    if (!busy) busy = setTimeout(work, 50);
  }
  const linesIn = (n) => (n.nodeType !== 1 ? [] : n.matches(site.line) ? [n] : [...n.querySelectorAll(site.line)]);

  function watchList() {
    if (!colors()) return unwatchList();
    if (!marks) {
      marks = { fresh: new Highlight(), learning: new Highlight() };
      SL.Reader.style();
      CSS.highlights.set('subling-chat-new', marks.fresh);
      CSS.highlights.set('subling-chat-learning', marks.learning);
    }
    const l = document.querySelector(site.list);
    if (l === list) return;
    if (observer) observer.disconnect();
    list = l;
    [...colored.keys()].forEach(unpaint);
    if (!l) return;
    observer = new MutationObserver((ms) => {
      for (const m of ms) {
        for (const n of m.addedNodes) queue.push(...linesIn(n));
        for (const n of m.removedNodes) linesIn(n).forEach(unpaint);
      }
      if (queue.length) later();
    });
    observer.observe(l, { childList: true }); // each message is a child of the list
    again();
  }
  async function again() {
    if (!marks || !list) return;
    await SL.Words.use(SL.S.targetLang);
    if (!marks || !list) return;
    queue = linesIn(list).slice(-MOST);
    later();
  }
  function unwatchList() {
    if (observer) observer.disconnect();
    observer = list = null;
    clearTimeout(busy);
    busy = 0;
    queue = [];
    if (!marks) return;
    marks = null;
    colored.clear();
    CSS.highlights.delete('subling-chat-new');
    CSS.highlights.delete('subling-chat-learning');
  }

  // ------------------------------------------------------------------ on and off
  let offWords = null;
  let offKey = null;
  let offSettings = null;
  let listTimer = null;
  const passive = { capture: true, passive: true };

  function update() {
    if (!enabled()) return off();
    if (!on) {
      on = true;
      document.addEventListener('pointermove', onMove, passive);
      document.addEventListener('pointerdown', onDown, passive);
      document.addEventListener('pointerdown', onOutside, passive);
      document.addEventListener('click', onClick, passive);
      offKey = SL.keys ? SL.keys.add(onKey, 20) : null;
      offWords = SL.Words.on(() => {
        clearTimeout(update.t);
        update.t = setTimeout(again, 250);
      });
      listTimer = setInterval(watchList, 2000); // another channel: another list
    }
    langs = new WeakMap();
    watchList();
    again();
  }
  function off() {
    if (!on) return;
    on = false;
    document.removeEventListener('pointermove', onMove, passive);
    document.removeEventListener('pointerdown', onDown, passive);
    document.removeEventListener('pointerdown', onOutside, passive);
    document.removeEventListener('click', onClick, passive);
    if (offKey) offKey();
    if (offWords) offWords();
    clearInterval(listTimer);
    clearTimeout(dwell);
    clearTimeout(update.t);
    setHover(null);
    hideButton();
    closeBubble();
    unwatchList();
  }

  SL.Chat = {
    start() {
      site = SITES.find((s) => s.host.test(location.hostname) && (!s.path || s.path.test(location.pathname))) || null;
      if (!site || watching) return;
      watching = true;
      offSettings = SL.watchSettings(update);
      if (document.documentElement) update();
    },
    stop() {
      if (offSettings) offSettings();
      watching = false;
      off();
    },
    /** Is this part of the chat? (reader.js leaves it to this file.) */
    owns: (node) => {
      if (!on) return false;
      const el = node && (node.nodeType === 1 ? node : node.parentElement);
      return !!(el && el.closest(site.list));
    },
    langOfText: chatLang,
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
