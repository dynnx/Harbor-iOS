/* Subling — what is being watched: the stream's channel, game, title, language and the words its viewers use.
 * Twitch and Kick say it themselves, YouTube's page knows its title and channel. Used to pick this
 * tab's language (main.js) and to tell the recognizer on this computer which names and game words to
 * expect (made.js). The chat is only read here, in the page: its words, never who wrote them.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  const words = (s) => s.split(/\s*,\s*/);
  // What people say while playing, as it is written. By the game's name as Twitch, Kick or YouTube have it.
  const GAMES = [
    [/rocket league/i, words('Rocket League, bots, flip reset, boost, demo, bump, musty, flick, air dribble, double tap, ceiling shot, kickoff, aerial, backboard, save, whiff, freestyle, Grand Champion, GC, SSL, MMR, ranked, casual, replay, flip, half flip, wavedash, own goal, spawn, Psyonix, Octane, Fennec')],
    [/valorant/i, words('Valorant, Vandal, Phantom, Operator, Spectre, Sheriff, spike, Jett, Reyna, Sage, Omen, Raze, Sova, Viper, Cypher, Killjoy, Chamber, Clove, Radiant, Immortal, clutch, ace, eco, flash, smoke, peek, rush, lurk, one tap'), words('无畏契约, 特戰英豪, 幻象, 暴徒, 爆能器, 闪光, 烟雾, 残局')],
    [/counter-?strike|cs ?2|cs:?go/i, words('Counter-Strike, CS2, AWP, AK, Deagle, smoke, flash, molotov, Mirage, Inferno, Dust 2, Nuke, Ancient, Anubis, clutch, ace, eco, rush B, headshot, Faceit, Premier, defuse, bombsite'), words('大狙, 闪光, 烟雾弹, 燃烧弹, 残局, 爆头, 拆包, 下包')],
    [/league of legends/i, words('League of Legends, gank, jungle, top, mid, ADC, support, Baron, Nashor, drake, Herald, flash, smite, TP, ult, farm, freeze, push, roam, skirmish, splitpush, Challenger, KDA, ward, inhib'), words('英雄联盟, 打野, 上单, 中单, 辅助, 大龙, 小龙, 先锋, 闪现, 惩戒, 大招, 补刀, 推塔, 团战, 抓人, 对线, 水晶')],
    [/teamfight|tft/i, words('TFT, reroll, items, augment, carry, comp, streak, board, level, econ'), words('云顶之弈, 羁绊, 海克斯, 装备, 连胜, 连败, 上分, 搜牌')],
    [/fortnite/i, words('Fortnite, Victory Royale, box fight, build, edit, zero build, storm, loot, shockwave, pump, sniper, shield, medallion, reboot, third party, FNCS, Battle Royale'), words('堡垒之夜, 毒圈, 建造, 护盾')],
    [/pubg|battlegrounds|playerunknown/i, words('PUBG, chicken dinner, Erangel, Miramar, Sanhok, Taego, airdrop, blue zone, Kar98, M416, Beryl, AWM, DMR, vest, helmet, scope, squad, duo, UAZ, BRDM'), words('绝地求生, 吃鸡, 空投, 毒圈, 装甲车, 信号枪, 倍镜, 三级头, 三级甲, 舔包, 烟雾弹, 手雷, 燃烧瓶')],
    [/minecraft/i, words('Minecraft, creeper, Enderman, Ender Dragon, Nether, Netherite, diamond, redstone, villager, portal, skeleton, zombie, obsidian, elytra, enchant, spawn, biome, hardcore, speedrun, mod'), words('我的世界, 苦力怕, 末影龙, 下界, 钻石, 红石, 村民, 附魔, 岩浆, 黑曜石')],
    [/just chatting|discussion|irl/i, words('chat, sub, follow, raid, stream, streamer, clip, mod, emote, drama, TikTok, YouTube, Twitch, Discord, Insta, react')],
  ];
  const ALWAYS = words('Twitch, stream, sub, chat');
  const ALWAYS_ZH = words('直播, 主播, 聊天室, 訂閱, 追隨');

  const LETTERS = /^[\p{L}\p{M}\p{N}][\p{L}\p{M}\p{N}'’-]*$/u;
  const HAN = /\p{Script=Han}/u;

  let cur = null; // { page, info, at } of the page now
  let asking = null; // { page, p }
  let chat = { page: '', seen: new Set(), counts: new Map(), at: 0 };

  async function json(url, opts) {
    const r = await fetch(url, opts);
    if (!r.ok) throw new Error('HTTP ' + r.status);
    return r.json();
  }
  async function gql(query, variables) {
    const r = await json('https://gql.twitch.tv/gql', {
      method: 'POST',
      credentials: 'omit',
      headers: { 'Client-ID': 'kimne78kx3ncx6brgo4mv6wki5h1ko', 'Content-Type': 'application/json' },
      body: JSON.stringify({ query, variables }),
    });
    return r.data || {};
  }
  const NOT_A_CHANNEL = /^(directory|videos|settings|search|subscriptions|wallet|drops|downloads|friends|inventory|jobs|p|turbo|store|prime|login|signup|following|browse|category|categories|dashboard|help|clips|community-guidelines|terms-of-service|privacy-policy)$/i;

  /** Which stream is this address? { site, channel } | { site, vod } | { site, clip } | null */
  function where(href) {
    let u;
    try {
      u = new URL(href);
    } catch {
      return null;
    }
    const h = u.hostname;
    const part = u.pathname.split('/').filter(Boolean);
    const name = part[0] && /^\w{2,30}$/.test(part[0]) && !NOT_A_CHANNEL.test(part[0]) ? part[0].toLowerCase() : '';
    if (/(^|\.)twitch\.tv$/.test(h)) {
      const vod = (u.pathname.match(/\/(?:videos|video|v)\/v?(\d+)/) || [])[1] || (u.searchParams.get('video') || '').replace(/^v/, '');
      if (/^\d+$/.test(vod)) return { site: 'twitch', vod };
      const clip = h === 'clips.twitch.tv' ? part[0] : (u.pathname.match(/\/clip\/([\w-]+)/) || [])[1];
      if (clip) return { site: 'twitch', clip };
      const channel = h === 'player.twitch.tv' ? (u.searchParams.get('channel') || '').toLowerCase() : name;
      return channel ? { site: 'twitch', channel } : null;
    }
    if (/(^|\.)kick\.com$/.test(h)) return part[0] && /^[\w-]{2,40}$/.test(part[0]) && !NOT_A_CHANNEL.test(part[0]) ? { site: 'kick', channel: part[0].toLowerCase(), vod: part[1] === 'videos' ? part[2] || '' : '' } : null;
    if (/(^|\.)youtube\.com$/.test(h)) {
      const id = u.searchParams.get('v') || (u.pathname.match(/^\/(?:live|shorts|embed)\/([\w-]{6,})/) || [])[1];
      return id ? { site: 'youtube', id } : null;
    }
    return null;
  }

  /** “French”, “FR”, “zh-tw”, “OTHER” → one of our codes, or ''. */
  function langOf(x) {
    const s = String(x || '').trim();
    if (!s || /^(other|asl|multi.*)$/i.test(s)) return '';
    const byName = SL.LANGS.find((l) => l.name.toLowerCase() === s.toLowerCase() || l.native.toLowerCase() === s.toLowerCase() || l.name.toLowerCase().replace(/ \(.*/, '') === s.toLowerCase());
    if (byName) return byName.code;
    const n = SL.normLang(s);
    return SL.LANGS.some((l) => l.code === n) ? n : '';
  }

  const ASK = {
    async twitch(w) {
      const user = 'login displayName broadcastSettings{language title game{displayName}}';
      if (w.vod) {
        const v = (await gql(`query($v:ID!){video(id:$v){title language game{displayName} owner{${user}}}}`, { v: w.vod })).video;
        if (!v) return null;
        const o = v.owner || {};
        return { channel: o.login || '', name: o.displayName || '', game: (v.game && v.game.displayName) || '', title: v.title || '', lang: langOf(v.language) || langOf(o.broadcastSettings && o.broadcastSettings.language), vod: w.vod, live: false };
      }
      if (w.clip) {
        const c = (await gql(`query($s:ID!){clip(slug:$s){title language game{displayName} broadcaster{${user}}}}`, { s: w.clip })).clip;
        if (!c) return null;
        const o = c.broadcaster || {};
        return { channel: o.login || '', name: o.displayName || '', game: (c.game && c.game.displayName) || '', title: c.title || '', lang: langOf(c.language), vod: '', live: false };
      }
      const u = (await gql(`query($l:String!){user(login:$l){${user} stream{type}}}`, { l: w.channel })).user;
      if (!u) return null;
      const b = u.broadcastSettings || {};
      return { channel: u.login, name: u.displayName || u.login, game: (b.game && b.game.displayName) || '', title: b.title || '', lang: langOf(b.language), vod: '', live: !!u.stream };
    },
    async kick(w) {
      const c = await json(`https://kick.com/api/v2/channels/${encodeURIComponent(w.channel)}`, { credentials: 'omit' });
      const s = c.livestream || ((c.recent_categories || []).length ? { categories: c.recent_categories } : {});
      return { channel: w.channel, name: (c.user && c.user.username) || w.channel, game: ((s.categories || [])[0] || {}).name || '', title: s.session_title || '', lang: langOf(s.language), vod: w.vod || '', live: !!c.livestream && !w.vod };
    },
    async youtube(w) {
      // The player answers for the video once it has loaded it.
      for (let i = 0; i < 12; i++) {
        const y = await SL.page.call('yt-info', null, 1500);
        if (y && y.videoId === w.id) {
          if (!y.live) return { channel: y.channelId || '', name: y.author || '', game: '', title: y.title || '', lang: '', vod: '', live: false };
          // It doesn't say what language a live is in: its automatic captions do, else its title when that is clear.
          const asr = (y.tracks || []).find((t) => t.kind === 'asr');
          let lang = asr ? langOf(asr.lang) : '';
          if (!lang && SL.detectLang) {
            const text = `${y.title}. ${(y.description || '').slice(0, 600)}`.replace(/https?:\S+|[#@]\S+/g, ' ');
            const d = await SL.detectLang(text);
            if (d && d.reliable && d.pct >= 80) lang = langOf(d.lang);
          }
          const game = (GAMES.find((x) => x[0].test(y.title)) || [])[0];
          return { channel: y.channelId || '', name: y.author || '', game: game ? (y.title.match(game) || [''])[0] : '', title: y.title || '', lang, vod: '', live: true };
        }
        if (where(location.href)?.id !== w.id) return null;
        await SL.sleep(600);
      }
      return null;
    },
  };

  const pageOf = (w) => (w ? [w.site, w.channel || '', w.vod || '', w.clip || '', w.id || ''].join(':') : '');

  // ---------- hints ----------
  const common = (w, lang) => !!(SL.madeCommon && SL.madeCommon(w, lang));
  /** Text → the words worth telling a recognizer about: names, capitals, words that aren't everyday ones. */
  function split(text, lang) {
    const clean = String(text || '').replace(/https?:\S+|[@#!]\S+/g, ' ');
    if (HAN.test(clean) || /^(zh|ja|yue)/.test(lang)) {
      let seg = null;
      try {
        seg = new Intl.Segmenter(lang || 'zh', { granularity: 'word' });
      } catch {}
      // Whole names first (《白銀之城》 is one, not 白銀), then the words of the rest.
      const names = (clean.match(/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}ー]+/gu) || []).filter((x) => x.length >= 2 && x.length <= 6);
      return seg ? names.concat([...seg.segment(clean)].filter((s) => s.isWordLike && s.segment.length >= 2 && s.segment.length <= 12 && /\p{L}/u.test(s.segment)).map((s) => s.segment)) : [];
    }
    return (clean.match(/[\p{L}\p{M}\p{N}'’-]+/gu) || []).filter((w) => w.length >= 3 && w.length <= 24 && LETTERS.test(w) && /\p{L}/u.test(w));
  }
  /** SHOUTED words of a title as they are normally written. */
  const calm = (w) => (w.length > 4 && w === w.toUpperCase() && /\p{L}{4}/u.test(w) ? w.toLowerCase() : w);

  const CHAT = {
    twitch: ['.chat-line__message', '.text-fragment, [data-a-target="chat-message-text"]'],
    kick: ['#chatroom-messages [data-index], #channel-chatroom [data-index]', 'span.font-normal'],
    youtube: ['yt-live-chat-text-message-renderer', '#message'],
  };
  /** The last messages on the page: which words come back? (every 20 s at most) */
  function readChat(site, lang) {
    const sel = CHAT[site];
    if (!sel || Date.now() - chat.at < 20000) return;
    chat.at = Date.now();
    try {
      let doc = document;
      if (site === 'youtube') {
        const f = document.querySelector('iframe#chatframe');
        doc = f && f.contentDocument;
        if (!doc) return;
      }
      const lines = [...doc.querySelectorAll(sel[0])].slice(-80);
      for (const el of lines) {
        const text = [...el.querySelectorAll(sel[1])].map((x) => x.textContent).join(' ').slice(0, 300);
        const id = SL.hash(text);
        if (!text.trim() || chat.seen.has(id)) continue; // a message counted before, or the same one pasted again
        chat.seen.add(id);
        for (const w of new Set(split(text, lang))) {
          if (/(.)\1\1/u.test(w) || /^\d/.test(w)) continue;
          const k = w.toLowerCase();
          const c = chat.counts.get(k) || { n: 0, as: w };
          c.n++;
          if (w !== k && w !== w.toUpperCase()) c.as = w;
          chat.counts.set(k, c);
        }
      }
      // What chat talked about a while ago fades.
      if (chat.seen.size > 600) {
        chat.seen.clear();
        for (const [k, c] of chat.counts) if ((c.n = Math.floor(c.n / 2)) < 1) chat.counts.delete(k);
      }
    } catch {}
  }
  function chatWords(lang) {
    const W = SL.Words;
    const sameWords = W && SL.sameLang(W.lang, lang);
    const everyday = (k) => common(k, lang) || (sameWords && ((W.fam && W.fam.has(k)) || (W.levelSet && W.levelSet.has(k)) || (W.map && W.map[k])));
    return [...chat.counts]
      .filter(([k, c]) => c.n >= 4 && !everyday(k))
      .sort((a, b) => b[1].n - a[1].n)
      .slice(0, 15)
      .map(([, c]) => c.as);
  }

  SL.Stream = {
    where,
    /** The stream on this page, or null. { site, channel, name, game, title, lang, vod, live } */
    info() {
      const w = where(location.href);
      return w && cur && cur.page === pageOf(w) ? cur.info : null;
    },
    /** The same, asked for when not known yet (or when `fresh`: the title and game change during a stream). */
    async load(fresh) {
      const w = where(location.href);
      const page = pageOf(w);
      if (!w) return (cur = null);
      if (cur && cur.page === page && !fresh) return cur.info;
      if (!asking || asking.page !== page) {
        const p = ASK[w.site](w).then(
          (i) => (i ? Object.assign({ site: w.site }, i) : null),
          () => (cur && cur.page === page ? cur.info : null)
        );
        asking = { page, p };
        p.then((info) => {
          if (asking && asking.p === p) asking = null;
          if (pageOf(where(location.href)) !== page) return;
          cur = { page, info, at: Date.now() };
          if (chat.page !== page) chat = { page, seen: new Set(), counts: new Map(), at: 0 };
        });
      }
      const p = asking.p;
      await p;
      return this.info();
    },
    /** Every 1.5 s (main.js): the title and game change during a stream, and it ends. Asked again every
     *  three minutes, and as soon as its video has ended: info().live is false then. */
    keep(video) {
      const i = this.info();
      if (!i || !i.live || document.hidden) return;
      const over = !!video && video.ended;
      if (over && i.site === 'youtube') return void (cur.info = Object.assign({}, i, { live: false })); // its page goes on saying live
      if (Date.now() - cur.at > (over ? 15000 : 180000)) {
        cur.at = Date.now(); // also when it doesn't answer
        this.load(true);
      }
    },
    /** Words the recognizer should expect: names, the game's words, what chat keeps writing. At most 100. */
    hints(lang) {
      const i = this.info();
      const l = SL.normLang(lang || (SL.S && SL.S.targetLang) || '');
      const zh = /^(zh|yue)/.test(l);
      const out = new Map();
      const add = (list) => {
        for (const x of list) {
          const s = String(x || '').replace(/\s+/g, ' ').trim().slice(0, 40);
          const k = s.toLowerCase();
          if (s.length > 1 && out.size < 100 && !out.has(k)) out.set(k, s);
        }
      };
      // What was corrected by hand matters most.
      if (SL.Fixes.rights) add(SL.Fixes.rights(l, this.key()));
      if (i) {
        // “Mawkzy_”, and the way it is said.
        const plain = (s) => String(s || '').replace(/[_\d]+/g, ' ').trim();
        add([i.name, plain(i.name)].filter((x) => /\p{L}/u.test(x)));
        if (plain(i.channel).toLowerCase() !== plain(i.name).toLowerCase() && i.site !== 'youtube') add([plain(i.channel)]);
        if (i.game) add([i.game]);
        const game = GAMES.find((x) => x[0].test(i.game)) || (i.game ? null : GAMES.find((x) => x[0].test(i.title)));
        if (game) add(zh && game[2] ? game[2].concat(game[1].slice(0, 12)) : game[1]);
        add(split(i.title, l).map(calm).filter((w) => !common(w, l)).slice(0, 14));
        readChat(i.site, l);
        add(chatWords(l));
        if (i.site !== 'youtube') add(zh ? ALWAYS_ZH : ALWAYS);
      }
      return [...out.values()];
    },
    /** The key its corrections are kept under: 'twitch:<channel>', or '*'. */
    key() {
      const w = where(location.href);
      const i = this.info();
      const channel = (i && i.channel) || (w && w.channel) || '';
      return w && channel ? `${w.site}:${channel}` : '*';
    },
    /** The code of `lang` you study it under (zh-TW for a Chinese stream, say), or '': a language with
     *  saved words or a word level, or one you picked in the last two months. */
    async studies(lang) {
      const S = SL.S;
      if (!lang || SL.sameLang(lang, S.nativeLang)) return '';
      if (SL.savedLang && SL.sameLang(lang, SL.savedLang())) return SL.savedLang();
      const codes = SL.LANGS.map((l) => l.code).filter((c) => SL.sameLang(c, lang));
      try {
        const got = await SL.api.storage.local.get(codes.map((c) => 'w:' + c).concat('langsUsed'));
        const used = got.langsUsed || {};
        const score = (c) => Object.keys(got['w:' + c] || {}).length + (+(S.knownLevel || {})[c] > 0 ? 50 : 0) + (Date.now() - (+used[c] || 0) < 60 * 864e5 ? 1000 : 0);
        const best = codes.map((c) => [score(c), c]).sort((a, b) => b[0] - a[0])[0];
        return best && best[0] > 0 ? best[1] : '';
      } catch {
        return '';
      }
    },
  };
})(typeof globalThis !== 'undefined' ? globalThis : self);
