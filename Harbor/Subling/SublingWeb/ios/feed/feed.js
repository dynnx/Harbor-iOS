/* Subling for iPhone — the Shorts feed's brain, run in the engine (after content/parse.js and
 * content/tokenize.js). The app's native Shorts tab (ios/Subling/Shorts) asks it for:
 *
 *   feed.next      { lang, count, exclude, topic, recent }
 *                  → { items: [{ id, source, channel, channelName, title, at, kind, topic, liked, duration? }], channels, again, more }
 *                    topic: 'all' (For You) | 'mine' | 'learn' | an interest id (see INTERESTS)
 *   feed.captions  { lang, text }                   → { cues: [{ s, e, text, words: [{ t, k, i, at }] }], pct, total }
 *   feed.signal    { lang, id, channel, what, pct, topic? } → remembers what was watched, skipped, liked…
 *   feed.channels  { lang }                         → the channels, with on / off / more / less
 *   feed.channel.set / .add / .remove               → change them (add takes a link, @name or id)
 *   feed.saved     { lang }                         → liked clips, newest first
 *   feed.quiz      { lang, words }                  → multiple-choice questions from words just met
 *   feed.interests {}                               → { likes: [ids], hides: [ids], set }  (for every language)
 *   feed.interests.set { likes, hides }             → true
 *   feed.topics    { lang }                         → interest ids that have something in this language
 *   feed.seenIds   { lang, prefix }                 → ids seen lately that start with prefix ('tt:' or 'tw:')
 *   feed.twitch.clip { slug }                       → { url, duration }: an MP4 the app can play
 *
 * Clips come from three places, none needing a key or an account:
 * - the public RSS feed of a channel's Shorts (the built-in channels and the person's own);
 * - YouTube's Shorts search, for each interest the person likes, in the language learned (new
 *   creators every time, not the same few);
 * - Twitch clips of the games behind those interests (Twitch's public GraphQL, as its site uses).
 * YouTube clips need subtitles in the language and are checked first; Twitch clips have none and
 * the app writes them on the phone. Ids: YouTube's 11 characters, 'tw:<slug>' (Twitch) and
 * 'tt:<digits>' (TikTok, found by the app itself); channels: 'UC…', 'tw:<login>', 'tt:<name>'.
 * Kept in storage.local only: feed:<lang> (choices, what was seen), feed:interests (likes and
 * hides, for every language), feedCache:<lang> (RSS, 1 h), feedSearch:<lang> and
 * feedTwitch:<lang> (search and Twitch answers, 1 h).
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const HOUR = 3600e3;
  const CACHE_MS = HOUR;
  const SEEN_MAX = 3000;
  const ID = /^[\w-]{11}$/;
  const UC = /^UC[\w-]{22}$/;
  // Clips and channels from elsewhere: Twitch (slug, login) and TikTok (numeric id, @name).
  const TW_ID = /^tw:[A-Za-z0-9_-]{3,100}$/;
  const TT_ID = /^tt:\d{6,25}$/;
  const TW_CH = /^tw:[A-Za-z0-9_]{2,25}$/;
  const TT_CH = /^tt:[\w.]{2,30}$/;
  const clipId = (s) => typeof s === 'string' && (ID.test(s) || TW_ID.test(s) || TT_ID.test(s));
  const channelId = (s) => typeof s === 'string' && (UC.test(s) || TW_CH.test(s) || TT_CH.test(s));

  // ------------------------------------------------------------------------------ interests
  /**
   * What people can say they like. q: what to search YouTube's Shorts for, per language (a list
   * is taken one after the other, an hour each); twitch: the Twitch games whose clips fit.
   * The app has the same ids for their names and icons. 'learn' = made for learners;
   * 'news' covers politics too.
   */
  const INTERESTS = [
    { id: 'gaming', twitch: ['Grand Theft Auto V', 'Fortnite', 'Minecraft', 'Counter-Strike'],
      q: { es: ['gaming español', 'videojuegos'], en: ['gaming', 'gaming moments'], fr: ['gaming français', 'jeux vidéo'], de: ['gaming deutsch', 'zocken'], pt: ['gameplay br', 'jogos'], it: ['gaming italiano', 'videogiochi'], ja: ['ゲーム実況', 'ゲーム'], ko: ['게임', '게임 하이라이트'], ru: ['игры', 'летсплей'], zh: ['游戏', '遊戲'] } },
    { id: 'valorant', twitch: ['VALORANT'],
      q: { es: 'valorant español', en: 'valorant', fr: 'valorant fr', de: 'valorant deutsch', pt: 'valorant br', it: 'valorant ita', ja: 'ヴァロラント', ko: '발로란트', ru: 'валорант', zh: '无畏契约' } },
    { id: 'cs2', twitch: ['Counter-Strike'],
      q: { es: 'cs2 español', en: 'cs2', fr: 'cs2 fr', de: 'cs2 deutsch', pt: 'cs2 br', it: 'cs2 ita', ja: 'CS2 日本', ko: '카스2', ru: 'кс2', zh: 'CS2 反恐精英' } },
    { id: 'fortnite', twitch: ['Fortnite'],
      q: { es: 'fortnite español', en: 'fortnite', fr: 'fortnite fr', de: 'fortnite deutsch', pt: 'fortnite br', it: 'fortnite ita', ja: 'フォートナイト', ko: '포트나이트', ru: 'фортнайт', zh: '堡垒之夜' } },
    { id: 'minecraft', twitch: ['Minecraft'],
      q: { es: 'minecraft español', en: 'minecraft', fr: 'minecraft fr', de: 'minecraft deutsch', pt: 'minecraft português', it: 'minecraft ita', ja: 'マイクラ', ko: '마인크래프트', ru: 'майнкрафт', zh: '我的世界' } },
    { id: 'lol', twitch: ['League of Legends'],
      q: { es: 'league of legends español', en: 'league of legends', fr: 'league of legends fr', de: 'league of legends deutsch', pt: 'lol br', it: 'league of legends ita', ja: 'LoL 日本', ko: '롤 하이라이트', ru: 'лига легенд', zh: '英雄联盟' } },
    { id: 'apex', twitch: ['Apex Legends'],
      q: { es: 'apex legends español', en: 'apex legends', fr: 'apex legends fr', de: 'apex legends deutsch', pt: 'apex legends br', it: 'apex legends ita', ja: 'エーペックス', ko: '에이펙스', ru: 'апекс легендс', zh: 'Apex英雄' } },
    { id: 'streamers', twitch: ['Just Chatting', 'Grand Theft Auto V', 'VALORANT'],
      q: { es: ['clips streamers español', 'mejores momentos stream'], en: ['streamer clips', 'twitch moments'], fr: ['clips streamers fr', 'meilleurs moments twitch'], de: ['streamer clips deutsch', 'twitch momente'], pt: ['clips streamers br', 'melhores momentos live'], it: ['clip streamer ita', 'momenti twitch'], ja: ['配信 切り抜き', '切り抜き'], ko: ['스트리머 클립', '방송 하이라이트'], ru: ['нарезки стримеров', 'моменты со стрима'], zh: ['主播 切片', '直播 精彩'] } },
    { id: 'sports',
      q: { es: 'deportes', en: 'sports', fr: 'sport', de: 'sport', pt: 'esportes', it: 'sport', ja: 'スポーツ', ko: '스포츠', ru: 'спорт', zh: '体育' } },
    { id: 'soccer',
      q: { es: 'fútbol', en: 'football soccer', fr: 'football', de: 'fußball', pt: 'futebol', it: 'calcio', ja: 'サッカー', ko: '축구', ru: 'футбол', zh: '足球' } },
    { id: 'basketball',
      q: { es: 'baloncesto nba', en: 'nba', fr: 'basket nba', de: 'basketball nba', pt: 'nba basquete', it: 'basket nba', ja: 'バスケ', ko: '농구', ru: 'баскетбол', zh: '篮球' } },
    { id: 'cars',
      q: { es: 'coches', en: 'cars', fr: 'voitures', de: 'autos', pt: 'carros', it: 'auto motori', ja: '車', ko: '자동차', ru: 'машины', zh: '汽车' } },
    { id: 'tech',
      q: { es: 'tecnología', en: 'tech', fr: 'tech high-tech', de: 'technik', pt: 'tecnologia', it: 'tecnologia', ja: 'ガジェット', ko: '테크', ru: 'технологии', zh: '科技' } },
    { id: 'anime',
      q: { es: 'anime español', en: 'anime', fr: 'anime fr', de: 'anime deutsch', pt: 'anime br', it: 'anime ita', ja: 'アニメ', ko: '애니', ru: 'аниме', zh: '动漫' } },
    { id: 'music',
      q: { es: 'música', en: 'music', fr: 'musique', de: 'musik', pt: 'música', it: 'musica', ja: '音楽', ko: '음악', ru: 'музыка', zh: '音乐' } },
    { id: 'comedy',
      q: { es: 'humor', en: 'comedy', fr: 'humour', de: 'comedy deutsch', pt: 'humor', it: 'comicità', ja: 'お笑い', ko: '웃긴 영상', ru: 'юмор', zh: '搞笑' } },
    { id: 'food',
      q: { es: 'recetas', en: 'recipe', fr: 'recette', de: 'rezept', pt: 'receita', it: 'ricetta', ja: '料理', ko: '요리', ru: 'рецепт', zh: '美食' } },
    { id: 'travel',
      q: { es: 'viajes', en: 'travel', fr: 'voyage', de: 'reisen', pt: 'viagem', it: 'viaggio', ja: '旅行', ko: '여행', ru: 'путешествия', zh: '旅行' } },
    { id: 'science',
      q: { es: 'ciencia', en: 'science', fr: 'science', de: 'wissenschaft', pt: 'ciência', it: 'scienza', ja: '科学', ko: '과학', ru: 'наука', zh: '科学' } },
    { id: 'learn',
      q: { es: 'aprender español', en: 'learn english', fr: 'apprendre le français', de: 'deutsch lernen', pt: 'aprender português', it: 'imparare italiano', ja: '日本語 勉強', ko: '한국어 배우기', ru: 'учить русский язык', zh: '学中文' } },
    { id: 'language',
      q: { es: 'curiosidades del español', en: 'english words', fr: 'langue française', de: 'deutsche sprache', pt: 'língua portuguesa', it: 'lingua italiana', ja: '日本語', ko: '한국어', ru: 'русский язык', zh: '汉语' } },
    { id: 'culture',
      q: { es: 'cultura historia', en: 'history', fr: 'culture histoire', de: 'kultur geschichte', pt: 'cultura história', it: 'cultura storia', ja: '文化', ko: '문화', ru: 'культура история', zh: '文化' } },
    { id: 'news',
      q: { es: 'noticias', en: 'news', fr: 'actualités', de: 'nachrichten', pt: 'notícias', it: 'notizie', ja: 'ニュース', ko: '뉴스', ru: 'новости', zh: '新闻' } },
  ];
  const INTEREST_IDS = INTERESTS.map((x) => x.id);
  const isInterest = (id) => typeof id === 'string' && INTEREST_IDS.includes(id);
  /** A game or a sport belongs to a wider one: liking the one lifts the other a little. */
  const PARENT = { valorant: 'gaming', cs2: 'gaming', fortnite: 'gaming', minecraft: 'gaming', lol: 'gaming', apex: 'gaming', streamers: 'gaming', soccer: 'sports', basketball: 'sports' };
  const GAMING = new Set(['gaming', 'valorant', 'cs2', 'fortnite', 'minecraft', 'lol', 'apex', 'streamers']);

  const base = (lang) => String(lang || '').toLowerCase().split('-')[0];
  /** The search phrase for an interest in a language, a different one each hour when there are several (pure). */
  function phraseFor(interest, lang, now) {
    const it = INTERESTS.find((x) => x.id === interest);
    if (!it) return '';
    const has = (k) => Object.prototype.hasOwnProperty.call(it.q, k);
    const q = has(lang) ? it.q[lang] : has(base(lang)) ? it.q[base(lang)] : '';
    if (!Array.isArray(q)) return q || '';
    return q[Math.floor((now == null ? Date.now() : now) / HOUR) % q.length];
  }

  /** Stored likes and hides → only known ids, each in one list, likes winning (pure). */
  function cleanInterests(v) {
    const o = v && typeof v === 'object' ? v : {};
    const list = (a) => [...new Set((Array.isArray(a) ? a : []).filter(isInterest))];
    const likes = list(o.likes);
    const hides = list(o.hides).filter((x) => !likes.includes(x));
    return { likes, hides, set: !!o.set };
  }

  /** Whether a topic is hidden: itself, or the wider one it belongs to (pure). */
  const isHidden = (topic, hides) => !!topic && (hides.includes(topic) || (!!PARENT[topic] && hides.includes(PARENT[topic])));

  // Words that give politics away, for people who hide the news: a game clip about an election isn't one.
  const POLITICS = /(?<![\p{L}\p{N}])(?:politi\p{L}*|polític\p{L}*|elecci\p{L}*|election\p{L}*|élection\p{L}*|wahl(?:en|kampf)|presiden\p{L}*|président\p{L}*|präsident\p{L}*|trump|biden|putin|milei|macron|bolsonaro|zelensk\p{L}*|gobierno|government|gouvernement|regierung|governo|congres\p{L}*|senad\p{L}*|senate|parlament\p{L}*|parliament|bundestag|политик\p{L}*|выборы|президент\p{L}*)(?![\p{L}\p{N}])|政治|選挙|总统|정치|대통령/iu;
  const looksPolitical = (title) => POLITICS.test(String(title || ''));

  /** Clips left once hidden topics are gone, and political titles too when news is hidden; the
   *  person's own channels ('mine') always stay (pure). */
  function visible(pool, hides) {
    const h = Array.isArray(hides) ? hides : [];
    if (!h.length) return pool.slice();
    const noNews = h.includes('news');
    return pool.filter((x) => x.topic === 'mine' || (!isHidden(x.topic, h) && !(noNews && looksPolitical(x.title))));
  }

  // ------------------------------------------------------------------------------ RSS
  const ENT = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
  const unescapeXml = (s) =>
    String(s || '').replace(/&(?:#x([0-9a-f]+)|#(\d+)|(\w+));/gi, (m, h, d, n) => {
      try {
        return h ? String.fromCodePoint(parseInt(h, 16)) : d ? String.fromCodePoint(+d) : ENT[n] || m;
      } catch {
        return m;
      }
    });
  const pick = (xml, re) => unescapeXml((xml.match(re) || [])[1] || '').trim();

  /** A channel's Shorts feed → { name, items: [{ id, title, at }] } (pure). */
  function parseRSS(xml) {
    const parts = String(xml || '').split('<entry>');
    const items = [];
    for (const e of parts.slice(1)) {
      const id = pick(e, /<yt:videoId>([^<]+)/);
      if (!ID.test(id)) continue;
      items.push({ id, title: pick(e, /<title>([^<]*)/).slice(0, 200), at: Date.parse(pick(e, /<published>([^<]+)/)) || 0 });
    }
    return { name: pick(parts[0], /<author>[\s\S]*?<name>([^<]*)/) || pick(parts[0], /<title>([^<]*)/), items };
  }

  // ------------------------------------------------------------------------------ order
  /** How well a channel's usual share of known words suits: best at 90 %, the "just a bit new" spot. */
  const fit = (pct) => (pct == null ? 0 : Math.max(-1, 1 - Math.abs(pct - 90) / 22));
  const clamp = (n, lo, hi) => Math.max(lo, Math.min(hi, n));

  /** How much a topic suits the person: what they said they like, then what they watched (pure). */
  function topicScore(topic, likes, topics) {
    if (!topic) return 0;
    let s = 0;
    if (likes.length) {
      if (likes.includes(topic)) s += 2.4;
      else if (PARENT[topic] && likes.includes(PARENT[topic])) s += 1.4; // likes gaming: a Valorant clip
      else if (likes.some((l) => PARENT[l] === topic)) s += 0.8; // likes Valorant: a gaming clip
      else s -= 0.4;
    }
    const t = topics && Object.prototype.hasOwnProperty.call(topics, topic) ? topics[topic] : 0;
    return s + clamp((t || 0) * 0.3, -2, 2);
  }

  /**
   * The feed's order (pure). pool: clips with their channel's facts; st: the stored choices
   * ({ ch: channel → { score, pct }, topics: topic → score }). opts: { now, random, known (words
   * known), recent (channels just played), likes / hides (interest ids), batch (clips asked for at
   * a time), twitch (share of Twitch clips wanted, 0–1), limit }.
   * Liked interests and channels come more often, skipped ones less, newer clips first. Variety:
   * never the same channel within the last 4 clips while there is another, at most 2 of a channel
   * in a batch while others are left, and Twitch clips mixed in at the share asked for.
   */
  function rank(pool, st, opts) {
    const o = opts || {};
    const now = o.now || Date.now();
    const rnd = o.random || Math.random;
    const known = o.known == null ? null : o.known;
    const likes = Array.isArray(o.likes) ? o.likes : [];
    const batch = Math.max(1, o.batch | 0 || 8);
    const share = clamp(+o.twitch || 0, 0, 1);
    const scored = visible(pool, o.hides).map((x) => {
      const c = (st.ch && SL.own(st.ch, x.channel)) || {};
      // A clip found by search has no date: as if ten days old, and a little ahead for being someone new.
      const days = x.at ? Math.max(0, (now - x.at) / 86400e3) : 10;
      let s = 1.2 * Math.exp(-days / 60) + (x.found === 'search' && !c.score ? 0.25 : 0);
      s += clamp((c.score || 0) * 0.25, -1.5, 1.5);
      s += fit(c.pct) * 0.8;
      // Nobody's words are known yet on a first visit: clips made for learners lead.
      if (c.pct == null && known != null && known < 1000) s += x.kind === 'learn' ? 0.9 : -0.2;
      s += topicScore(x.topic, likes, st.topics);
      return { x, s: s + rnd() * 0.9 };
    });
    scored.sort((a, b) => b.s - a.s);
    const rest = scored.map((r) => r.x);
    const limit = Math.min(rest.length, o.limit > 0 ? o.limit : rest.length);
    const gap = Math.min(4, new Set(rest.map((x) => x.channel)).size - 1);
    // Where each channel last played: the clips just before this batch count, as -1, -2…
    const lastAt = new Map();
    (o.recent || []).filter((c) => typeof c === 'string').slice(-4).forEach((c, i, a) => lastAt.set(c, i - a.length));
    const out = [];
    let inBatch = new Map(); // channel → clips in this batch
    let twitchSoFar = 0;
    while (out.length < limit) {
      if (out.length % batch === 0) inBatch = new Map();
      const n = out.length;
      const ago = (x) => (lastAt.has(x.channel) ? n - lastAt.get(x.channel) : Infinity);
      // Twitch's turn when its share says so (1 in 3: the 3rd, 6th…), YouTube's otherwise.
      const want = share > 0 ? (Math.floor((n + 1) * share) > twitchSoFar ? 'twitch' : 'youtube') : '';
      const rules = [
        (x) => ago(x) > gap,
        (x) => (inBatch.get(x.channel) || 0) < 2,
        (x) => !want || (x.source === 'twitch') === (want === 'twitch'),
      ];
      // All rules if a clip keeps them, else the source rule goes first, then the batch one; when
      // every channel left played just now, the one that played longest ago.
      let i = -1;
      for (let k = rules.length; k >= 1 && i < 0; k--) i = rest.findIndex((x) => rules.slice(0, k).every((r) => r(x)));
      if (i < 0) {
        i = 0;
        for (let j = 1; j < rest.length; j++) if (ago(rest[j]) > ago(rest[i])) i = j;
      }
      const x = rest.splice(i, 1)[0];
      out.push(x);
      if (x.source === 'twitch') twitchSoFar++;
      inBatch.set(x.channel, (inBatch.get(x.channel) || 0) + 1);
      lastAt.set(x.channel, n);
    }
    return out;
  }

  // ------------------------------------------------------------------------------ captions
  /** json3 → lines with each piece's own time (auto captions time every word), else null (pure). */
  function timedLines(text) {
    let j;
    try {
      j = JSON.parse(text);
    } catch {
      return null;
    }
    if (!j || !Array.isArray(j.events)) return null;
    const lines = [];
    for (const ev of j.events) {
      if (!ev || !Array.isArray(ev.segs)) continue;
      const t0 = (ev.tStartMs || 0) / 1000;
      let s = '';
      const marks = []; // [offset in s, time]
      for (const seg of ev.segs) {
        const u = String((seg && seg.utf8) || '').replace(/[\n​‎‏﻿]/g, (c) => (c === '\n' ? ' ' : ''));
        if (!u) continue;
        if (seg.tOffsetMs != null || !marks.length) marks.push([s.length, t0 + (seg.tOffsetMs || 0) / 1000]);
        s += u;
      }
      if (!s.trim()) continue;
      lines.push({ s: t0, e: t0 + (ev.dDurationMs || 0) / 1000, text: s, marks });
    }
    lines.sort((a, b) => a.s - b.s);
    for (let i = 0; i < lines.length - 1; i++) if (lines[i].e > lines[i + 1].s) lines[i].e = Math.max(lines[i].s + 0.2, lines[i + 1].s);
    return lines;
  }

  const NOISE = /\[[^\]]*\]|♪|♫|>>/g;

  const SENTENCE_END = /[.!?…。？！؟۔](?=["'”’»」』)\]]*(\s|$))|[。？！]/;
  const OPENING = /[¿¡«“‘([「『"']+$/;
  const NO_SPACES = /^(ja|zh|th|lo|km|my)\b/;
  const PAUSE = 1.5; // seconds from one word to the next: a new line
  const r2 = (n) => Math.round(n * 100) / 100;

  /**
   * Automatic captions come cut wherever the line was full ("es? Nivel de español"); with a time for
   * every word they can be lines again: one sentence each, long ones split near a comma, a pause or
   * the middle, and a word or two on their own kept with their neighbour (pure).
   */
  function regroup(lines, lang, guessed) {
    const max = NO_SPACES.test(lang) ? 22 : guessed ? 56 : 52;
    // Words with what stands before and after them.
    const units = [];
    let before = '';
    for (const l of lines) {
      if (units.length && !NO_SPACES.test(lang)) units[units.length - 1].after += ' ';
      for (const w of l.words) {
        if (w.k) {
          units.push({ before, w: { ...w, at: w.at == null ? l.s : w.at }, after: '', end: l.e });
          before = '';
        } else if (!units.length) before += w.t;
        else {
          const u = units[units.length - 1];
          const open = (w.t.match(OPENING) || [''])[0];
          // An apostrophe or quote that closes belongs to the word before it.
          if (open && (open !== w.t || /[¿¡«“([「『]/.test(open) || /\s$/.test(u.after))) {
            u.after += w.t.slice(0, w.t.length - open.length);
            before = open;
          } else u.after += w.t;
        }
      }
    }
    const size = (g) => g.reduce((n, u) => n + u.before.length + u.w.t.length + u.after.length, 0);
    const gap = (a, b) => b.w.at - a.w.at;
    // Sentences, and runs between pauses.
    let groups = [];
    let g = [];
    units.forEach((u, i) => {
      g.push(u);
      const next = units[i + 1];
      if (!next || SENTENCE_END.test(u.after) || gap(u, next) >= PAUSE) {
        groups.push(g);
        g = [];
      }
    });
    // Too long: in two, again and again.
    const split = (x) => {
      const n = size(x);
      if (n <= max || x.length < 2) return [x];
      let best = 1;
      let bestScore = Infinity;
      let at = 0;
      for (let i = 1; i < x.length; i++) {
        at += size([x[i - 1]]);
        const score = Math.abs(at / n - 0.5) - (/[,;:、，；：،]/.test(x[i - 1].after) ? 0.22 : 0) - 0.15 * Math.min(1, gap(x[i - 1], x[i]));
        if (score < bestScore) {
          bestScore = score;
          best = i;
        }
      }
      return split(x.slice(0, best)).concat(split(x.slice(best)));
    };
    groups = groups.flatMap(split);
    // Tiny ones stay with a neighbour.
    const out = [];
    for (const x of groups) {
      const p = out[out.length - 1];
      if (p && Math.min(size(p), size(x)) <= max / 4 && size(p) + size(x) <= max && gap(p[p.length - 1], x[0]) < PAUSE) p.push(...x);
      else out.push(x.slice());
    }
    return out.map((x, i) => {
      const words = [];
      const mark = (t) => {
        const last = words[words.length - 1];
        if (!t) return;
        if (last && !last.k) last.t = (last.t + t).replace(/\s+/g, ' ');
        else words.push({ t: t.replace(/\s+/g, ' '), k: '', at: null });
      };
      x.forEach((u, j) => {
        mark(u.before);
        words.push(guessed ? { ...u.w, at: null } : u.w);
        mark(j === x.length - 1 ? u.after.trimEnd() : u.after);
      });
      const next = out[i + 1];
      return { s: r2(x[0].w.at), e: r2(Math.min(x[x.length - 1].end, next ? next[0].w.at : Infinity)), text: words.map((w) => w.t).join('').trim(), words };
    });
  }

  /** A subtitle file → cues with words for tapping (pure but for SL.tokenize). */
  function buildCues(text, lang) {
    let lines = timedLines(text);
    if (!lines) lines = SL.parse.parseAny(text).map((c) => ({ s: c.start, e: c.end, text: c.text, marks: [] }));
    const cues = [];
    for (const l of lines) {
      // Sound notes ([Música]) go, at their own length, so the words' times still line up.
      const clean = l.text.replace(NOISE, (m) => ' '.repeat(m.length)).replace(/\n/g, ' ');
      if (!/[\p{L}\p{N}]/u.test(clean)) continue;
      const words = [];
      let mi = -1;
      for (const tk of SL.tokenize(clean, lang)) {
        while (mi + 1 < l.marks.length && l.marks[mi + 1][0] <= tk.i + (tk.w ? Math.max(0, tk.t.length - 1) : 0)) mi++;
        const last = words[words.length - 1];
        const t = tk.t.replace(/\s+/g, ' ');
        if (!tk.w && !t) continue;
        if (!tk.w && last && !last.k) last.t = (last.t + t).replace(/\s+/g, ' ');
        else words.push(tk.w ? { t, k: tk.k, at: l.marks.length > 1 && mi >= 0 ? Math.round(l.marks[mi][1] * 100) / 100 : null } : { t, k: '', at: null });
      }
      if (words.length && !words[0].k) words[0].t = words[0].t.trimStart();
      if (words.length && !words[words.length - 1].k) words[words.length - 1].t = words[words.length - 1].t.trimEnd();
      const kept = words.filter((w) => w.t);
      cues.push({ s: Math.round(l.s * 100) / 100, e: Math.round(l.e * 100) / 100, text: clean.replace(/\s+/g, ' ').trim(), words: kept });
    }
    const timed = cues.filter((c) => c.words.some((w) => w.at != null)).length;
    if (timed && timed * 2 >= cues.length) return regroup(cues, lang);
    // Written by people: their lines stay, but one too long for a phone is cut up, its words' times
    // taken from how far into the line they are.
    const long = NO_SPACES.test(lang) ? 30 : 64;
    return cues.flatMap((c) => {
      if (c.text.length <= long) return [c];
      let at = 0;
      const total = c.words.reduce((n, w) => n + w.t.length, 0);
      const words = c.words.map((w) => {
        const t = c.s + ((c.e - c.s) * at) / total;
        at += w.t.length;
        return { ...w, at: w.k ? t : null };
      });
      return regroup([{ ...c, words }], lang, true);
    });
  }

  /** Share of a clip's different words already known (0–100), null without words (pure). */
  function knownShare(cues, statusOf) {
    const all = new Map();
    for (const c of cues) for (const w of c.words) if (w.k && !all.has(w.k)) all.set(w.k, statusOf(w.k));
    let n = 0;
    let known = 0;
    for (const s of all.values()) {
      if (s === 3) continue;
      n++;
      if (s === 2) known++;
    }
    return { pct: n ? Math.round((100 * known) / n) : null, total: n };
  }

  /** Word → status as subtitles show it: its own, else its family's, else the word level's. */
  async function statusResolver(lang) {
    const got = await SL.api.storage.local.get(['w:' + lang, 'wt:' + lang]);
    const map = SL.wordMap(got['w:' + lang]);
    const times = SL.wordMap(got['wt:' + lang]);
    const S = await SL.getSettings();
    const n = SL.levelWords(S, lang);
    const quick = (p, d) => Promise.race([p.catch(() => d), new Promise((r) => setTimeout(() => r(d), 6000))]);
    const [top, fam] = await Promise.all([n ? quick(SL.dict.topWords(lang, n), []) : [], S.wordFamilies === false ? null : quick(SL.dict.familyMap(lang), null)]);
    const level = new Set(top);
    const family = fam && fam.size ? SL.familyResolver(map, fam, times) : () => null;
    return (k) => {
      const own = SL.own(map, k);
      if (own) return own;
      if (SL.hasOwn(times, k)) return 0;
      const f = family(k);
      if (f) return f.status;
      return level.has(k) ? 2 : 0;
    };
  }

  // ------------------------------------------------------------------------------ quiz
  const shuffle = (a, rnd) => {
    a = a.slice();
    for (let i = a.length - 1; i > 0; i--) {
      const j = Math.floor(rnd() * (i + 1));
      [a[i], a[j]] = [a[j], a[i]];
    }
    return a;
  };
  const same = (a, b) => String(a).trim().toLocaleLowerCase() === String(b).trim().toLocaleLowerCase();

  /** words: [{ k, t, line, gloss }], spare: other meanings → questions with up to 4 choices (pure). */
  function makeQuiz(words, spare, rnd) {
    rnd = rnd || Math.random;
    const usable = words.filter((w) => w.gloss && !same(w.gloss, w.t) && !same(w.gloss, w.k));
    const out = [];
    for (const w of usable) {
      const wrong = [];
      for (const x of shuffle(usable.map((u) => u.gloss), rnd).concat(shuffle(spare || [], rnd))) {
        if (wrong.length >= 3) break;
        if (x && !same(x, w.gloss) && !same(x, w.t) && !wrong.some((y) => same(x, y))) wrong.push(x);
      }
      if (wrong.length < 2) continue;
      out.push({ k: w.k, t: w.t, line: w.line || '', answer: w.gloss, choices: shuffle(wrong.concat(w.gloss), rnd) });
    }
    return out;
  }

  // ------------------------------------------------------------------------------ channel links
  /** A YouTube link, @name or id → { video } | { channel } | { handle } | null (pure). */
  function parseLink(input) {
    const s = String(input || '').trim();
    if (UC.test(s)) return { channel: s };
    if (/^@[\p{L}\p{N}._·-]{2,60}$/u.test(s)) return { handle: s };
    let u;
    try {
      u = new URL(/^https?:\/\//i.test(s) ? s : 'https://' + s);
    } catch {
      return null;
    }
    const h = u.hostname.replace(/^(www|m)\./, '');
    if (h === 'youtu.be') return ID.test(u.pathname.slice(1)) ? { video: u.pathname.slice(1) } : null;
    if (h !== 'youtube.com') return null;
    const p = decodeURIComponent(u.pathname).split('/').filter(Boolean);
    if (p[0] === 'channel' && UC.test(p[1] || '')) return { channel: p[1] };
    if (p[0] && p[0][0] === '@') return { handle: p[0] };
    const v = p[0] === 'watch' ? u.searchParams.get('v') : ['shorts', 'embed', 'live'].includes(p[0]) ? p[1] : '';
    return ID.test(v || '') ? { video: v } : null;
  }

  // ------------------------------------------------------------------------------ YouTube search
  /** YouTube's filter for Shorts only (Type: Shorts). */
  const SHORTS_SP = 'EgIQCQ%3D%3D';
  const searchUrl = (q, lang) => 'https://www.youtube.com/results?search_query=' + encodeURIComponent(q) + '&sp=' + SHORTS_SP + '&hl=' + encodeURIComponent(lang);

  /** The JSON a YouTube page starts from (ytInitialData), wherever that page put it, else null (pure). */
  function initialData(html) {
    const s = String(html || '');
    const tryParse = (t) => {
      try {
        return JSON.parse(t);
      } catch {
        return null;
      }
    };
    // m.youtube.com (what an iPhone gets): <script id="yt-initial-data" type="application/json">{…}</script>
    let i = s.indexOf('id="yt-initial-data"');
    if (i >= 0) {
      const a = s.indexOf('>', i) + 1;
      const b = s.indexOf('</script>', a);
      const j = a > 0 && b > a ? tryParse(s.slice(a, b)) : null;
      if (j) return j;
    }
    // www.youtube.com: var ytInitialData = {…};</script>  (older mobile pages: a '\x7b…' string)
    const m = s.match(/(?:var ytInitialData|window\["ytInitialData"\]|window\['ytInitialData'\])\s*=\s*/);
    if (!m) return null;
    i = m.index + m[0].length;
    if (s[i] === "'") {
      const b = s.indexOf("';", i + 1);
      if (b < 0) return null;
      // A JavaScript string: \x7b, é, \n, \\ … as JavaScript reads them, in one go.
      const ESC = { n: '\n', r: '\r', t: '\t', b: '\b', f: '\f', v: '\v', 0: '\0' };
      const str = s.slice(i + 1, b).replace(/\\(x[0-9a-f]{2}|u[0-9a-f]{4}|[\s\S])/gi, (x, e) =>
        e.length > 1 ? String.fromCharCode(parseInt(e.slice(1), 16)) : Object.prototype.hasOwnProperty.call(ESC, e) ? ESC[e] : e
      );
      return tryParse(str);
    }
    const b = s.indexOf(';</script>', i);
    return b > i ? tryParse(s.slice(i, b)) : null;
  }

  /** A channel id hidden in a Short's base64 player params (desktop pages name no channel), else '' (pure). */
  function channelInParams(p) {
    try {
      let t = decodeURIComponent(String(p || '')).replace(/-/g, '+').replace(/_/g, '/');
      while (t.length % 4) t += '=';
      return (atob(t).match(/UC[\w-]{22}/) || [''])[0];
    } catch {
      return '';
    }
  }

  const text = (t) => (!t ? '' : typeof t === 'string' ? t : t.content || t.simpleText || (Array.isArray(t.runs) ? t.runs.map((r) => r.text || '').join('') : ''));

  /** One search result → { id, title, channel, channelName } or null (pure). */
  function searchItem(kind, v) {
    if (!v || typeof v !== 'object') return null;
    const json = JSON.stringify(v);
    let id = '';
    let title = '';
    let channelName = '';
    let channel = '';
    if (kind === 'shortsLockupViewModel') {
      const ep = (v.onTap && v.onTap.innertubeCommand && v.onTap.innertubeCommand.reelWatchEndpoint) || {};
      id = ep.videoId || String(v.entityId || '').replace(/^shorts-shelf-item-/, '');
      title = text(v.overlayMetadata && v.overlayMetadata.primaryText);
      channelName = text(v.belowThumbnailMetadata && v.belowThumbnailMetadata.primaryText);
      channel = channelInParams(ep.params);
    } else if (kind === 'reelItemRenderer') {
      const ep = (v.navigationEndpoint && v.navigationEndpoint.reelWatchEndpoint) || {};
      id = v.videoId || ep.videoId || '';
      title = text(v.headline);
      channel = channelInParams(ep.params);
    } else if (kind === 'videoRenderer') {
      // A plain result: only a Short (it opens in the Shorts player) will do.
      const ep = (v.navigationEndpoint && v.navigationEndpoint.reelWatchEndpoint) || null;
      if (!ep) return null;
      id = v.videoId || ep.videoId || '';
      title = text(v.title);
      const owner = (v.ownerText || v.shortBylineText || {}).runs || [];
      channelName = (owner[0] && owner[0].text) || '';
    }
    if (!channel) channel = (json.match(/"browseId":"(UC[\w-]{22})"/) || [])[1] || '';
    if (!ID.test(id) || !UC.test(channel)) return null;
    return { id, title: title.trim().slice(0, 200), channel, channelName: channelName.trim().slice(0, 80) };
  }

  /** A YouTube search page → its Shorts: [{ id, title, channel, channelName }], in order, once each (pure). */
  function parseSearch(html) {
    const data = initialData(html);
    const out = [];
    const ids = new Set();
    const KINDS = ['shortsLockupViewModel', 'reelItemRenderer', 'videoRenderer'];
    const walk = (o, depth) => {
      if (!o || typeof o !== 'object' || depth > 40) return;
      if (Array.isArray(o)) {
        for (const x of o) walk(x, depth + 1);
        return;
      }
      for (const k of Object.keys(o)) {
        if (KINDS.includes(k)) {
          const it = searchItem(k, o[k]);
          if (it && !ids.has(it.id)) {
            ids.add(it.id);
            out.push(it);
          }
        } else walk(o[k], depth + 1);
      }
    };
    walk(data, 0);
    return out;
  }

  // ------------------------------------------------------------------------------ Twitch
  const TWITCH_GQL = 'https://gql.twitch.tv/gql';
  const TWITCH_CLIENT = 'kimne78kx3ncx6brgo4mv6wki5h1ko'; // the public id twitch.tv itself uses
  const TWITCH_MAX_S = 60;
  /** Learned language → Twitch's language name; null when Twitch has none (pure). */
  const TWITCH_LANGS = { es: 'ES', en: 'EN', fr: 'FR', de: 'DE', pt: 'PT', it: 'IT', ja: 'JA', ko: 'KO', ru: 'RU', zh: 'ZH', nl: 'NL', tr: 'TR', pl: 'PL', ar: 'AR', sv: 'SV', no: 'NO', da: 'DA', fi: 'FI', cs: 'CS', hu: 'HU', el: 'EL', ro: 'RO', bg: 'BG', sk: 'SK', uk: 'UK', hi: 'HI', id: 'ID', vi: 'VI', th: 'TH', ca: 'CA', tl: 'TL', fil: 'TL' };
  const twitchLang = (lang) => TWITCH_LANGS[base(lang)] || null;
  const BIG_ON_TWITCH = new Set(['ES', 'EN', 'FR', 'DE', 'PT', 'IT', 'JA', 'KO', 'RU', 'ZH']);
  const CLIP_FIELDS = 'slug title createdAt durationSeconds language broadcaster{ login displayName } thumbnailURL';

  /** One GraphQL question for the clips of several games: wants = [{ key, game, first }] (pure). */
  function twitchClipsQuery(wants, lang) {
    const tl = twitchLang(lang);
    if (!tl || !wants.length) return '';
    const period = BIG_ON_TWITCH.has(tl) ? 'LAST_WEEK' : 'LAST_MONTH';
    const parts = wants.map(
      (w, i) => `g${i}: game(name:${JSON.stringify(String(w.game))}){ clips(first:${Math.max(1, Math.min(50, w.first | 0 || 20))}, criteria:{period:${period}, languages:[${tl}]}){ edges{ node{ ${CLIP_FIELDS} } } } }`
    );
    return '{ ' + parts.join(' ') + ' }';
  }

  /** Twitch's answer → per want, its clips as feed items (only short ones, well formed) (pure). */
  function parseTwitchClips(json, wants) {
    const data = (json && json.data) || {};
    return wants.map((w, i) => {
      const g = data['g' + i];
      const edges = (g && g.clips && Array.isArray(g.clips.edges) && g.clips.edges) || [];
      const items = [];
      for (const e of edges) {
        const n = e && e.node;
        if (!n || !n.broadcaster) continue;
        const id = 'tw:' + n.slug;
        const channel = 'tw:' + String(n.broadcaster.login || '').toLowerCase();
        const duration = +n.durationSeconds || 0;
        if (!TW_ID.test(id) || !TW_CH.test(channel) || !duration || duration > TWITCH_MAX_S) continue;
        items.push({
          id,
          source: 'twitch',
          channel,
          channelName: String(n.broadcaster.displayName || n.broadcaster.login).slice(0, 80),
          title: String(n.title || '').trim().slice(0, 200),
          at: Date.parse(n.createdAt) || 0,
          topic: w.topic,
          kind: 'native',
          duration,
          thumb: /^https:\/\/[\w.-]+\.(?:jtvnw\.net|twitch\.tv)\//.test(n.thumbnailURL || '') ? n.thumbnailURL : '',
        });
      }
      return items;
    });
  }

  /** The GraphQL question for a clip's video files and the token to play them (pure). */
  const twitchClipQuery = (slug) =>
    `{ clip(slug:${JSON.stringify(slug)}){ durationSeconds videoQualities{ quality sourceURL } playbackAccessToken(params:{platform:"web",playerBackend:"mediaplayer",playerType:"site"}){ signature value } } }`;

  /** Twitch's answer for a clip → { url, duration } (720p when there is, else the best), or null (pure). */
  function twitchClipUrl(json) {
    const c = json && json.data && json.data.clip;
    if (!c || !Array.isArray(c.videoQualities) || !c.playbackAccessToken) return null;
    const { signature, value } = c.playbackAccessToken;
    if (!signature || !value) return null;
    const q = c.videoQualities.filter((v) => v && /^https:\/\//.test(v.sourceURL || '')).sort((a, b) => (parseInt(b.quality) || 0) - (parseInt(a.quality) || 0));
    const pick = q.find((v) => (parseInt(v.quality) || 0) <= 720) || q[0];
    if (!pick) return null;
    const sep = pick.sourceURL.includes('?') ? '&' : '?';
    return { url: pick.sourceURL + sep + 'sig=' + encodeURIComponent(signature) + '&token=' + encodeURIComponent(value), duration: +c.durationSeconds || 0 };
  }

  /** The games whose Twitch clips suit an interest, at most `n` clips in all (pure). */
  function twitchWants(interests, total) {
    const wants = [];
    for (const id of interests) {
      const it = INTERESTS.find((x) => x.id === id);
      if (!it || !it.twitch) continue;
      const each = Math.max(5, Math.round((total || 20) / it.twitch.length));
      for (const game of it.twitch) wants.push({ key: id, topic: id, game, first: each });
    }
    return wants;
  }

  // ------------------------------------------------------------------------------ subtitles, ahead of time
  /** What a video's page says → the languages it has subtitles in; [] when it can't be played in the
   *  app or has none; null when the page doesn't tell (YouTube asked for a sign-in, say) (pure). */
  function subtitleLangs(html) {
    const s = String(html || '');
    const status = (s.match(/"playabilityStatus":\{"status":"([A-Z_]+)"/) || [])[1];
    if (status === 'ERROR' || status === 'UNPLAYABLE' || /"playableInEmbed":false/.test(s)) return [];
    if (status !== 'OK') return null;
    const i = s.indexOf('"captionTracks":[');
    if (i < 0) return [];
    // The list ends where the dubs or the languages to translate into begin: those aren't its own.
    const ends = ['"audioTracks":', '"translationLanguages":', '"defaultAudioTrackIndex":'].map((k) => s.indexOf(k, i)).filter((x) => x > 0);
    const list = s.slice(i, ends.length ? Math.min(...ends) : i + 20000);
    return [...new Set([...list.matchAll(/"languageCode":"([\w-]+)"/g)].map((m) => m[1]))];
  }

  /** The first `count` of the clips that pass `check` (async; true, false or null = can't tell, which
   *  passes), in their order. Looks at `max` at most, a few at a time. */
  async function pickGood(list, count, check, max = 40, width = 5) {
    const ok = [];
    const bad = [];
    let i = 0;
    while (i < list.length && i < max && ok.length < count) {
      const some = list.slice(i, Math.min(i + width, max));
      i += some.length;
      const r = await Promise.all(some.map((x) => Promise.resolve(check(x)).catch(() => null)));
      some.forEach((x, j) => (r[j] === false ? bad : ok).push(x));
    }
    return { ok: ok.slice(0, count), bad, left: Math.max(0, list.length - i) };
  }

  SL.FEED_INTERESTS = INTERESTS;
  SL.feed = {
    subtitleLangs, pickGood, parseRSS, rank, timedLines, buildCues, knownShare, makeQuiz, parseLink, fit,
    clipId, channelId, phraseFor, cleanInterests, isHidden, visible, looksPolitical, topicScore,
    initialData, parseSearch, channelInParams, searchUrl, twitchLang, twitchClipsQuery, parseTwitchClips, twitchClipQuery, twitchClipUrl, twitchWants,
    INTEREST_IDS, PARENT,
  };
  if (!SL.api || !SL.api.runtime || !SL.api.storage) return; // tests

  // ============================================================================== engine
  const local = SL.api.storage.local;
  let chain = Promise.resolve();
  /** Changes to the stored choices, one after the other. */
  function change(lang, fn) {
    const run = chain.then(async () => {
      const st = await read(lang);
      const r = await fn(st);
      await local.set({ ['feed:' + lang]: st });
      return r;
    });
    chain = run.catch(() => {});
    return run;
  }
  async function read(lang) {
    const key = 'feed:' + lang;
    const v = (await local.get(key))[key];
    const st = v && typeof v === 'object' ? v : {};
    return { seen: st.seen || {}, bad: st.bad || {}, ch: st.ch || {}, own: st.own || [], saved: st.saved || [], topics: st.topics || {} };
  }

  // What the person likes and hides, the same for every language.
  const INTERESTS_KEY = 'feed:interests';
  async function readInterests() {
    return cleanInterests((await local.get(INTERESTS_KEY))[INTERESTS_KEY]);
  }

  const builtIn = (lang) => ((SL.FEED_CHANNELS || {})[lang] || (SL.FEED_CHANNELS || {})[lang.split('-')[0]] || []).map(([id, name, kind, topic]) => ({ id, name, kind, topic }));
  function channelsOf(lang, st) {
    const own = st.own.map((c) => ({ id: c.id, name: c.name, kind: 'native', topic: 'mine', own: true }));
    const ids = new Set(own.map((c) => c.id));
    return own.concat(builtIn(lang).filter((c) => !ids.has(c.id)));
  }

  const rssUrl = (id) => 'https://www.youtube.com/feeds/videos.xml?playlist_id=UUSH' + id.slice(2);
  async function fetchRSS(id) {
    const res = await SL.net.fetchT(rssUrl(id), { credentials: 'omit' }, 12000);
    if (res.status === 404) return { name: '', items: [] }; // a channel without Shorts
    if (!res.ok) throw new Error('YouTube answered ' + res.status);
    return parseRSS(await res.text());
  }

  const pools = new Map(); // lang → { [channel]: { at, items } }
  async function poolFor(lang, chans) {
    const key = 'feedCache:' + lang;
    let cache = pools.get(lang);
    if (!cache) pools.set(lang, (cache = (await local.get(key))[key] || {}));
    const now = Date.now();
    const stale = chans.filter((c) => !cache[c.id] || now - cache[c.id].at > CACHE_MS);
    let failed = 0;
    let lastError = '';
    const q = stale.slice();
    await Promise.all(
      Array.from({ length: 5 }, async () => {
        while (q.length) {
          const c = q.shift();
          try {
            cache[c.id] = { at: now, items: (await fetchRSS(c.id)).items };
          } catch (e) {
            failed++;
            lastError = String((e && e.message) || e);
          }
        }
      })
    );
    if (stale.length > failed) await local.set({ [key]: cache });
    const out = [];
    for (const c of chans) for (const it of (cache[c.id] && cache[c.id].items) || []) out.push({ ...it, source: 'youtube', channel: c.id, channelName: c.name, kind: c.kind, topic: c.topic });
    if (!out.length && failed) throw new Error("Couldn't reach YouTube. " + lastError);
    return out;
  }

  // Whether a clip has subtitles, asked before it is in the feed: nobody swipes to one that hasn't.
  const BAD_MS = 7 * 24 * HOUR; // (automatic subtitles can come days after the video)
  const checked = new Map(); // id → its subtitle languages
  async function hasSubtitles(id, lang) {
    let langs = checked.get(id);
    if (!langs) {
      const res = await SL.net.fetchT('https://www.youtube.com/watch?v=' + id, { credentials: 'omit' }, 10000);
      if (!res.ok) return null;
      langs = subtitleLangs(await res.text());
      if (!langs) return null;
      checked.set(id, langs);
    }
    const base = (l) => String(l).toLowerCase().split('-')[0];
    return langs.some((l) => base(l) === base(lang));
  }

  // ------------------------------------------------------------------------------ search and Twitch, cached
  const SEARCH_KEEP = 30; // results kept per interest
  const DAY = 24 * HOUR;
  /** A cache in storage.local with a copy in memory: key → { [interest]: { at, items } }. */
  const caches = new Map();
  async function cacheOf(key) {
    let c = caches.get(key);
    if (!c) {
      const v = (await local.get(key))[key];
      caches.set(key, (c = v && typeof v === 'object' ? v : {}));
    }
    return c;
  }
  /** Saves it, without what nobody asked for in a day. */
  async function keep(key, cache) {
    const now = Date.now();
    for (const k of Object.keys(cache)) if (!cache[k] || now - cache[k].at > DAY) delete cache[k];
    await local.set({ [key]: cache });
  }

  /**
   * YouTube's Shorts for these interests in this language, each search kept for an hour. Asks
   * YouTube for at most `fresh` of them per call; the others give what they had.
   */
  async function searchFor(lang, interests, fresh) {
    const key = 'feedSearch:' + lang;
    const cache = await cacheOf(key);
    const now = Date.now();
    const stale = interests.filter((id) => !cache[id] || now - cache[id].at > CACHE_MS).slice(0, fresh == null ? 3 : fresh);
    let lastError = null;
    let got = 0;
    await Promise.all(
      stale.map(async (id) => {
        const q = phraseFor(id, lang, now);
        if (!q) return;
        try {
          const res = await SL.net.fetchT(searchUrl(q, lang), { credentials: 'omit' }, 12000);
          if (!res.ok) throw new Error('YouTube answered ' + res.status);
          const items = parseSearch(await res.text()).slice(0, SEARCH_KEEP);
          cache[id] = { at: now, items: items.map((x) => ({ id: x.id, title: x.title.slice(0, 120), channel: x.channel, channelName: x.channelName })) };
          got++;
        } catch (e) {
          lastError = e;
        }
      })
    );
    if (got) await keep(key, cache);
    const out = [];
    for (const id of interests)
      for (const x of (cache[id] && cache[id].items) || []) out.push({ ...x, at: 0, kind: id === 'learn' ? 'learn' : 'native', topic: id, source: 'youtube', found: 'search' });
    if (!out.length && lastError) throw lastError;
    return out;
  }

  /** POST to Twitch's public GraphQL, as twitch.tv itself does. */
  async function twitchGQL(query) {
    const res = await SL.net.fetchT(
      TWITCH_GQL,
      { method: 'POST', credentials: 'omit', headers: { 'Client-Id': TWITCH_CLIENT, 'Content-Type': 'application/json' }, body: JSON.stringify({ query }) },
      12000
    );
    if (!res.ok) throw new Error('Twitch answered ' + res.status);
    const json = await res.json();
    if (!json || (!json.data && json.errors)) throw new Error('Twitch: ' + String((json.errors[0] && json.errors[0].message) || 'no answer'));
    return json;
  }

  /** Twitch clips (a minute or less) for these interests in this language, kept for an hour. */
  async function twitchFor(lang, interests) {
    if (!twitchLang(lang)) return [];
    const ids = interests.filter((id) => (INTERESTS.find((x) => x.id === id) || {}).twitch);
    if (!ids.length) return [];
    const key = 'feedTwitch:' + lang;
    const cache = await cacheOf(key);
    const now = Date.now();
    const stale = ids.filter((id) => !cache[id] || now - cache[id].at > CACHE_MS);
    let failed = null;
    if (stale.length) {
      const wants = twitchWants(stale, 30);
      try {
        const per = parseTwitchClips(await twitchGQL(twitchClipsQuery(wants, lang)), wants);
        const fresh = {};
        wants.forEach((w, i) => (fresh[w.key] = (fresh[w.key] || []).concat(per[i])));
        for (const id of stale) {
          const seen = new Set();
          // Kept small: what the feed shows of them, the newest 30.
          const items = (fresh[id] || []).filter((x) => !seen.has(x.id) && seen.add(x.id)).sort((a, b) => b.at - a.at);
          cache[id] = { at: now, items: items.slice(0, 30).map(({ source: _s, kind: _k, topic: _t, ...x }) => x) };
        }
        await keep(key, cache);
      } catch (e) {
        failed = e;
      }
    }
    const out = ids.flatMap((id) => ((cache[id] && cache[id].items) || []).map((x) => ({ ...x, source: 'twitch', kind: 'native', topic: id })));
    if (!out.length && failed) throw failed;
    return out;
  }

  /** Each clip's topic, as served: a signal without one still teaches what the person likes. */
  const served = new Map();
  const remember = (items) => {
    for (const x of items) if (x.topic) served.set(x.id, x.topic);
    while (served.size > 3000) served.delete(served.keys().next().value);
  };

  const handlers = {
    async 'feed.next'(m) {
      const lang = SL.normLang(m.lang);
      const [st, ints] = await Promise.all([read(lang), readInterests()]);
      const topic = typeof m.topic === 'string' && m.topic ? m.topic : 'all';
      const forYou = topic === 'all';
      const off = (id) => !!(SL.own(st.ch, id) || {}).off;
      const all = channelsOf(lang, st).filter((c) => !off(c.id));
      // The person's own channels always; a topic's (and the games under gaming) for a topic.
      const chans =
        forYou ? all.filter((c) => c.own || !isHidden(c.topic, ints.hides))
        : topic === 'mine' ? all.filter((c) => c.own)
        : topic === 'learn' ? all.filter((c) => c.kind === 'learn')
        : all.filter((c) => c.topic === topic || PARENT[c.topic] === topic);
      // New creators: YouTube's search and Twitch, for what the person likes (or the topic asked for).
      const look = forYou ? ints.likes.filter((id) => !isHidden(id, ints.hides)) : isInterest(topic) ? [topic] : [];
      const searchIds = shuffle(look.filter((id) => phraseFor(id, lang)), Math.random);
      const twitchIds = look.filter((id) => GAMING.has(id));
      const sources = chans.length + searchIds.length + (twitchLang(lang) ? twitchIds.length : 0);
      if (!sources) return { items: [], channels: 0 };
      const errors = [];
      const soft = (p) => p.catch((e) => (errors.push(e), []));
      const [rss, found, clips] = await Promise.all([
        chans.length ? soft(poolFor(lang, chans)) : [],
        searchIds.length ? soft(searchFor(lang, searchIds, forYou ? 3 : 1)) : [],
        twitchIds.length ? soft(twitchFor(lang, twitchIds)) : [],
      ]);
      // One of each clip (a channel's own feed first), none from a channel switched off.
      const ids = new Set();
      let pool = [];
      for (const x of rss.concat(found, clips)) {
        if (ids.has(x.id) || off(x.channel)) continue;
        ids.add(x.id);
        pool.push(x);
      }
      // Hidden topics go, except the one asked for.
      pool = visible(pool, ints.hides.filter((h) => h !== topic && h !== PARENT[topic]));
      if (!pool.length && errors.length) throw new Error("Couldn't reach YouTube. " + String((errors[0] && errors[0].message) || errors[0]));
      const skip = new Set(Array.isArray(m.exclude) ? m.exclude : []);
      const now = Date.now();
      const open = pool.filter((x) => !skip.has(x.id) && !(now - (SL.own(st.bad, x.id) || 0) < BAD_MS));
      let fresh = open.filter((x) => !SL.own(st.seen, x.id));
      let again = false;
      if (!fresh.length && open.length) {
        // Everything was watched: the ones seen longest ago come round again.
        fresh = open.sort((a, b) => st.seen[a.id] - st.seen[b.id]).slice(0, 30);
        again = true;
      }
      const words = (await local.get('w:' + lang))['w:' + lang] || {};
      let known = 0;
      for (const k of Object.keys(words)) if (words[k] === 2) known++;
      known += SL.levelWords(await SL.getSettings(), lang);
      const count = Math.max(1, Math.min(30, m.count | 0 || 8));
      // About 1 clip in 3 from Twitch for someone into games or streamers (more on a Twitch-heavy topic).
      const hasTwitch = fresh.some((x) => x.source === 'twitch');
      const twitch = !hasTwitch ? 0 : forYou ? (ints.likes.some((id) => GAMING.has(id)) ? 1 / 3 : 0) : 0.4;
      const order = rank(fresh, st, { known, recent: m.recent, likes: ints.likes, batch: count, twitch, limit: 60 });
      const got = await pickGood(order, count, (x) => (x.source === 'twitch' ? true : hasSubtitles(x.id, lang)));
      if (got.bad.length) {
        await change(lang, (s) => {
          for (const x of got.bad) s.bad[x.id] = now;
        });
      }
      const items = got.ok;
      remember(items);
      const liked = new Set(st.saved.map((x) => x.id));
      return { items: items.map(({ found: _f, ...x }) => ({ source: 'youtube', ...x, liked: liked.has(x.id) })), channels: sources, again, more: got.left > 0 || order.length < fresh.length };
    },

    async 'feed.captions'(m) {
      const lang = SL.normLang(m.lang);
      const cues = buildCues(String(m.text || ''), lang);
      const statusOf = await statusResolver(lang);
      const status = {};
      for (const c of cues) for (const w of c.words) if (w.k) status[w.k] = statusOf(w.k);
      return { cues, status, ...knownShare(cues, statusOf) };
    },

    /** what: 'seen' | 'done' (watched to the end) | 'skip' (left at once) | 'like' | 'unlike' | 'less' | 'bad' (no subtitles).
     *  id: a YouTube id, 'tw:<slug>' or 'tt:<digits>'; channel: 'UC…', 'tw:<login>' or 'tt:<name>';
     *  topic (optional): the clip's interest id, else the one it was served with. */
    async 'feed.signal'(m) {
      const lang = SL.normLang(m.lang);
      if (!clipId(m.id)) return false;
      const topic = isInterest(m.topic) ? m.topic : served.get(m.id) || '';
      return change(lang, (st) => {
        const now = Date.now();
        const c = channelId(m.channel) ? (st.ch[m.channel] = { ...(SL.own(st.ch, m.channel) || {}) }) : {};
        const add = { done: 1, skip: -0.5, like: 2, unlike: -2, less: -4, bad: -0.5 }[m.what] || 0;
        if (add) c.score = Math.max(-8, Math.min(8, (c.score || 0) + add));
        if (typeof m.pct === 'number' && isFinite(m.pct)) c.pct = c.pct == null ? m.pct : Math.round(c.pct * 0.7 + m.pct * 0.3);
        // The topic learns more slowly than the channel: one dull clip says little about all of gaming.
        const t = { done: 0.5, skip: -0.25, like: 1.5, unlike: -1.5, less: -2 }[m.what] || 0;
        if (t && isInterest(topic)) st.topics[topic] = Math.max(-8, Math.min(8, Math.round(((SL.own(st.topics, topic) || 0) + t) * 100) / 100));
        if (m.what === 'bad') st.bad[m.id] = now;
        else if (m.what !== 'unlike') st.seen[m.id] = now;
        if (m.what === 'like' || m.what === 'unlike') st.saved = st.saved.filter((x) => x.id !== m.id);
        if (m.what === 'like')
          st.saved = [{ id: m.id, title: String(m.title || '').slice(0, 200), channel: channelId(m.channel) ? m.channel : '', channelName: String(m.channelName || '').slice(0, 80), at: now, ...(topic ? { topic } : {}) }]
            .concat(st.saved)
            .slice(0, 500);
        for (const k of ['seen', 'bad']) {
          const ids = Object.keys(st[k]);
          if (ids.length > SEEN_MAX) for (const id of ids.sort((a, b) => st[k][a] - st[k][b]).slice(0, ids.length - SEEN_MAX + 200)) delete st[k][id];
        }
        // Channels met once in a search pile up: the ones that say least go (never one switched off).
        const chs = Object.keys(st.ch);
        if (chs.length > 1500) {
          const weight = (id) => (st.ch[id].off ? 99 : Math.abs(st.ch[id].score || 0) + (st.ch[id].pct != null ? 0.5 : 0));
          for (const id of chs.sort((a, b) => weight(a) - weight(b)).slice(0, chs.length - 1300)) delete st.ch[id];
        }
        return true;
      });
    },

    /** Ids seen (or found without subtitles) lately that start with prefix, newest first. */
    async 'feed.seenIds'(m) {
      const prefix = typeof m.prefix === 'string' ? m.prefix : '';
      if (!/^(?:tt|tw):$/.test(prefix)) throw new Error('prefix: tt: or tw:');
      const st = await read(SL.normLang(m.lang));
      const at = {};
      for (const k of ['seen', 'bad']) for (const [id, t] of Object.entries(st[k])) if (id.startsWith(prefix)) at[id] = Math.max(at[id] || 0, t);
      return Object.keys(at)
        .sort((a, b) => at[b] - at[a])
        .slice(0, 2000);
    },

    async 'feed.interests'() {
      return readInterests();
    },
    async 'feed.interests.set'(m) {
      const v = cleanInterests({ likes: m.likes, hides: m.hides, set: true });
      await local.set({ [INTERESTS_KEY]: v });
      return true;
    },

    /** The topics with something to show in this language: 'mine' with channels of one's own, then
     *  every interest that has built-in channels, a search phrase or Twitch clips here. */
    async 'feed.topics'(m) {
      const lang = SL.normLang(m.lang);
      const st = await read(lang);
      const have = new Set(builtIn(lang).map((c) => c.topic));
      if (builtIn(lang).some((c) => c.kind === 'learn')) have.add('learn');
      const tw = !!twitchLang(lang);
      const out = INTEREST_IDS.filter((id) => have.has(id) || phraseFor(id, lang) || (tw && (INTERESTS.find((x) => x.id === id) || {}).twitch));
      return (st.own.length ? ['mine'] : []).concat(out);
    },

    /** A Twitch clip's MP4, signed for playing: { url, duration }. */
    async 'feed.twitch.clip'(m) {
      const slug = String(m.slug || '').replace(/^tw:/, '');
      if (!TW_ID.test('tw:' + slug)) throw new Error('Not a Twitch clip.');
      const r = twitchClipUrl(await twitchGQL(twitchClipQuery(slug)));
      if (!r) throw new Error('This Twitch clip is gone.');
      return r;
    },

    async 'feed.channels'(m) {
      const lang = SL.normLang(m.lang);
      const st = await read(lang);
      return channelsOf(lang, st).map((c) => {
        const s = SL.own(st.ch, c.id) || {};
        return { ...c, own: !!c.own, off: !!s.off, score: s.score || 0, pct: s.pct == null ? null : s.pct };
      });
    },
    async 'feed.channel.set'(m) {
      return change(SL.normLang(m.lang), (st) => {
        if (!channelId(m.id)) throw new Error('Not a channel.');
        st.ch[m.id] = { ...(SL.own(st.ch, m.id) || {}), off: !!m.off };
        return true;
      });
    },
    async 'feed.channel.add'(m) {
      const lang = SL.normLang(m.lang);
      const l = parseLink(m.link);
      if (!l || l.video) throw new Error('Paste a channel link, or its @name.');
      let id = l.channel;
      if (!id) {
        const res = await SL.net.fetchT('https://www.youtube.com/' + encodeURI(l.handle), { credentials: 'omit' }, 15000);
        if (res.status === 404) throw new Error(`YouTube has no channel called ${l.handle}.`);
        if (!res.ok) throw new Error('YouTube answered ' + res.status);
        const html = await res.text();
        id = (html.match(/"externalId":"(UC[\w-]{22})"/) || html.match(/youtube\.com\/channel\/(UC[\w-]{22})/) || [])[1];
        if (!id) throw new Error(`Couldn't find ${l.handle} on YouTube. Try the channel's full link.`);
      }
      const rss = await fetchRSS(id);
      if (!rss.items.length) throw new Error('This channel has no Shorts.');
      const name = (rss.name || l.handle || id).slice(0, 80);
      await change(lang, (st) => {
        st.own = [{ id, name }].concat(st.own.filter((c) => c.id !== id)).slice(0, 200);
        st.ch[id] = { ...(SL.own(st.ch, id) || {}), off: false };
      });
      return { id, name, count: rss.items.length };
    },
    async 'feed.channel.remove'(m) {
      return change(SL.normLang(m.lang), (st) => {
        st.own = st.own.filter((c) => c.id !== m.id);
        return true;
      });
    },
    /** A word or line said by Google's voice, for the app to play: { data } (MP3, base64). */
    async 'feed.say'(m) {
      return { data: await SL.dict.ttsAudio(m.text, SL.normLang(m.lang)) };
    },
    async 'feed.saved'(m) {
      return (await read(SL.normLang(m.lang))).saved;
    },

    async 'feed.quiz'(m) {
      const lang = SL.normLang(m.lang);
      const tl = SL.normLang(m.native);
      const words = (Array.isArray(m.words) ? m.words : []).filter((w) => w && w.k && w.t).slice(0, 12);
      if (!words.length) return [];
      // Wrong answers: the meanings of other words met in subtitles, then of common words.
      const key = 'seen:' + lang;
      const met = Object.entries((await local.get(key))[key] || {})
        .filter(([k]) => k.length > 2 && !words.some((w) => w.k === k))
        .sort((a, b) => b[1][0] - a[1][0])
        .slice(0, 60)
        .map(([k]) => k);
      const others = shuffle(met, Math.random).slice(0, 10);
      const gl = await SL.glosses(words.map((w) => w.k).concat(others), lang, tl);
      return makeQuiz(words.map((w) => ({ ...w, gloss: SL.own(gl, w.k) || w.gloss || '' })), others.map((k) => SL.own(gl, k)).filter(Boolean)).slice(0, 3);
    },
  };

  SL.api.runtime.onMessage.addListener((msg, sender, sendResponse) => {
    const h = msg && typeof msg.type === 'string' && SL.hasOwn(handlers, msg.type) ? handlers[msg.type] : null;
    if (!h) return false;
    if (SL.fromWebPage && SL.fromWebPage(sender)) return false;
    Promise.resolve()
      .then(() => h(msg))
      .then((data) => sendResponse({ ok: true, data }), (e) => sendResponse({ ok: false, error: String((e && e.message) || e) }));
    return true;
  });
})(typeof globalThis !== 'undefined' ? globalThis : self);
