/* Subling — builds settings rows from SL.SETTINGS_SCHEMA (ui/settings-schema.js).
 * Every change is saved with SL.setSettings; changes from anywhere else (the video panel, the
 * settings page, another device) come back through SL.onSettings and update the rows in place.
 *
 *   const ui = SL.SettingsUI.create({ S, onAction(id, btn), custom: { id(el, S) -> update(S) }, onChange(S) })
 *   ui.renderGroup(groupId) -> element with the group's sections
 *   ui.search(query)        -> [{ group, item }]  (labels, help, section titles)
 *   ui.isListening()        -> true while a shortcut field waits for a key
 *   SL.SettingsUI.capsHTML(spec)
 */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const esc = (s) => SL.esc(s);
  const isMac = /mac/i.test((g.navigator && ((g.navigator.userAgentData && g.navigator.userAgentData.platform) || g.navigator.platform)) || '');

  // Custom play mode: the same defaults as the in-video panel (player.js CUSTOM_DEFAULT).
  const CUSTOM_DEFAULT = { pauseBefore: false, beforeShow: 'target', pauseAfter: true, hidePlaying: false, showOnPause: false, onlyI1: false };

  // ------------------------------------------------------------ shortcut specs (same rules as options.js)
  // Spec strings: "a", "Shift+K", "Alt+ArrowRight" (modifiers Ctrl, Alt, Shift, Meta in that order).
  const MODS = ['Ctrl', 'Alt', 'Shift', 'Meta'];
  const FIXED = ['1', '2', '3', '4', 'u', 't', 'k', 'i'];
  const NAMES = { ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓', ' ': 'Space', Escape: 'Esc' };
  const MAC = { Ctrl: '⌃', Alt: '⌥', Shift: '⇧', Meta: '⌘' };
  const parts = (spec) => String(spec || '').split('+').filter(Boolean);
  const normSpec = (spec) => {
    const p = parts(spec);
    if (!p.length) return '';
    const key = p.pop();
    const mods = MODS.filter((m) => p.some((x) => x.toLowerCase() === m.toLowerCase() || (m === 'Ctrl' && /^control$/i.test(x))));
    return mods.concat(key.length === 1 ? key.toLowerCase() : key).join('+').toLowerCase();
  };
  const capLabel = (x, last) => (last ? NAMES[x] || (x.length === 1 ? x.toUpperCase() : x) : isMac ? MAC[x] || x : x);
  function capsHTML(spec) {
    const p = parts(spec);
    if (!p.length) return '';
    return p.map((x, i) => `<kbd>${esc(capLabel(x, i === p.length - 1))}</kbd>`).join('');
  }
  const specText = (spec) =>
    parts(spec)
      .map((x, i, a) => capLabel(x, i === a.length - 1))
      .join(isMac ? '' : ' + ');
  function specFromEvent(e) {
    if (['Shift', 'Alt', 'Control', 'Meta', 'CapsLock', 'Fn', 'AltGraph', 'Dead', 'Unidentified', 'Process'].includes(e.key)) return null;
    let key;
    let m;
    if ((m = /^Key([A-Z])$/.exec(e.code || ''))) key = m[1];
    else if ((m = /^Digit(\d)$/.exec(e.code || ''))) key = m[1];
    else key = e.key === ' ' ? 'Space' : e.key;
    const mods = [];
    if (e.ctrlKey) mods.push('Ctrl');
    if (e.altKey) mods.push('Alt');
    // Shift is part of a punctuation key's character ("?" is Shift+/): keep it only for letters, digits and named keys.
    if (e.shiftKey && !(key.length === 1 && !/[a-z0-9]/i.test(key))) mods.push('Shift');
    if (e.metaKey) mods.push('Meta');
    if (key.length === 1) key = mods.length ? key.toUpperCase() : key.toLowerCase();
    return mods.concat(key).join('+');
  }

  const FMT = {
    pct: (v) => Math.round(v * 100) + '%',
    'int%': (v) => Math.round(v) + '%',
  };

  /** Every item of the schema with its group and section: [{ group, section, item }]. */
  function flat() {
    const out = [];
    for (const group of SL.SETTINGS_SCHEMA || [])
      for (const section of group.sections)
        for (const item of section.items) out.push({ group, section, item });
    return out;
  }
  const fold = (s) => String(s || '').normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
  const opts = (item) => (typeof item.options === 'function' ? item.options() : item.options || []);

  /** Settings that match q, best first: [{ group, section, item, score }] (item null = the whole group).
   *  shown(cond): is a section with that showIf on screen now? */
  function find(q, shown = () => true) {
    const words = fold(q).split(/\s+/).filter(Boolean);
    if (!words.length) return [];
    const res = [];
    for (const f of flat()) {
      const { group, section, item } = f;
      if (!item.label) continue;
      const own = fold([item.label, item.help, item.search, ...(item.type === 'select' && item.style !== 'list' && typeof item.options !== 'function' ? opts(item).map((o) => o[1]) : [])].join(' '));
      const ctx = fold([group.title, section.title].join(' '));
      if (words.every((w) => own.includes(w) || ctx.includes(w))) {
        const score = (fold(item.label).startsWith(words[0]) ? 0 : own.includes(words[0]) ? 1 : 2) + (section.showIf && !shown(section.showIf) ? 3 : 0);
        res.push({ group, section, item, score });
      }
    }
    for (const group of SL.SETTINGS_SCHEMA || []) {
      if (words.every((w) => fold(group.title).includes(w))) res.push({ group, section: null, item: null, score: -1 });
    }
    return res.sort((a, b) => a.score - b.score).slice(0, 40);
  }

  function create(cfg) {
    let S = cfg.S;
    const mounted = []; // { item, row, sync(S) }
    const shows = []; // { el, cond }
    const custom = cfg.custom || {};
    const onAction = cfg.onAction || (() => {});

    const KEY_ITEMS = flat()
      .map((f) => f.item)
      .filter((i) => i.type === 'key' && i.key);
    const EDITABLE = KEY_ITEMS.map((i) => i.key);
    const LABEL = Object.fromEntries(KEY_ITEMS.map((i) => [i.key, i.label]));

    // ---------------------------------------------------------- values
    function get(key, s = S) {
      if (key.startsWith('customMode.')) return Object.assign({}, CUSTOM_DEFAULT, s.customMode || {})[key.slice(11)];
      return s[key];
    }
    function patchFor(item, v) {
      const key = item.key;
      let patch;
      if (key.startsWith('customMode.')) patch = { customMode: Object.assign({}, CUSTOM_DEFAULT, S.customMode || {}, { [key.slice(11)]: v }) };
      else patch = { [key]: v };
      if (item.also) Object.assign(patch, item.also(v));
      return patch;
    }
    async function save(patch) {
      Object.assign(S, patch);
      update(S);
      const next = await SL.setSettings(patch);
      S = Object.assign(next, pending);
      update(S);
      if (cfg.onChange) cfg.onChange(S);
      return S;
    }
    const set = (item, v) => {
      if (item.apply) item.apply(v);
      return save(patchFor(item, v));
    };

    // Sliders and colour pickers fire 'input' many times a second; storage.sync allows
    // about 120 writes a minute, so those are batched into one write.
    let pending = {};
    let pendingT = 0;
    function saveSoon(patch) {
      Object.assign(pending, patch);
      Object.assign(S, patch);
      update(S);
      clearTimeout(pendingT);
      pendingT = setTimeout(saveNow, 300);
    }
    function saveNow() {
      clearTimeout(pendingT);
      const patch = pending;
      pending = {};
      if (Object.keys(patch).length) save(patch);
    }

    function shown(cond, s = S) {
      if (!cond) return true;
      if (typeof cond === 'function') return !!cond(s);
      const v = get(cond.key, s);
      if ('is' in cond) return cond.is === true ? !!v : String(v) === String(cond.is);
      if ('not' in cond) return String(v) !== String(cond.not);
      return true;
    }

    // ---------------------------------------------------------- shortcuts
    function derived(k, spec) {
      if (!spec) return [];
      if (k === 'keyTarget' && !/\+/.test(spec)) return ['Shift+' + spec.toUpperCase()];
      if (k === 'keySeek' && /ArrowRight$/.test(spec)) return [spec.replace(/ArrowRight$/, 'ArrowLeft')];
      return [];
    }
    const DERIVED_LABEL = { keySeek: 'Back 5 seconds', keyTarget: 'Show or hide the translation line' };
    /** Who already uses `spec` (other than setting k): a label, or ''. */
    function conflict(k, spec) {
      const n = normSpec(spec);
      if (FIXED.includes(n)) return `${spec.toUpperCase()} sets a word's status`;
      if (S.arrowKeys && ['arrowleft', 'arrowright', 'arrowup', 'arrowdown'].includes(n)) return 'Arrow keys move between lines (turn that off under Subtitles & video)';
      if (['escape', 'enter', 'tab', 'space'].includes(n)) return `${spec} is kept for the card and the player`;
      if (/(^|\+)meta\+/.test(n)) return isMac ? '⌘ combinations belong to the browser and macOS' : 'Windows-key combinations belong to the system';
      for (const o of EDITABLE) {
        if (o === k) continue;
        if (normSpec(S[o]) === n) return `Already used for “${LABEL[o]}”`;
        if (derived(o, S[o]).some((d) => normSpec(d) === n)) return `Already used for “${DERIVED_LABEL[o] || LABEL[o]}”`;
      }
      for (const d of derived(k, spec)) {
        for (const o of EDITABLE) if (o !== k && normSpec(S[o]) === normSpec(d)) return `${d} would clash with “${LABEL[o]}”`;
      }
      return '';
    }

    let listening = null; // { item, btn, row }
    function stopListening() {
      if (!listening) return;
      g.removeEventListener('keydown', onKeyCapture, true);
      g.document.removeEventListener('mousedown', onOutside, true);
      const l = listening;
      listening = null;
      l.btn.classList.remove('listen');
      l.sync(S);
    }
    function onOutside(e) {
      if (listening && !listening.btn.contains(e.target)) stopListening();
    }
    function onKeyCapture(e) {
      if (!listening) return;
      e.preventDefault();
      e.stopPropagation();
      e.stopImmediatePropagation();
      const { item } = listening;
      const k = item.key;
      if (e.key === 'Escape') return stopListening();
      if ((e.key === 'Backspace' || e.key === 'Delete') && !e.ctrlKey && !e.altKey && !e.metaKey) {
        stopListening();
        save({ [k]: '' });
        return;
      }
      const spec = specFromEvent(e);
      if (!spec) return;
      const clash = conflict(k, spec);
      if (clash) {
        listening.btn.innerHTML = `<span class="sx-kmsg">${esc(clash)}</span>`;
        return;
      }
      stopListening();
      save({ [k]: spec });
    }
    function listen(item, btn, sync) {
      const same = listening && listening.btn === btn;
      stopListening();
      if (same) return;
      listening = { item, btn, sync };
      btn.classList.add('listen');
      btn.innerHTML = '<span class="sx-kmsg">Press a key…</span>';
      btn.focus();
      g.addEventListener('keydown', onKeyCapture, true);
      g.document.addEventListener('mousedown', onOutside, true);
    }

    // ---------------------------------------------------------- rows
    const el = (tag, cls, html) => {
      const e = g.document.createElement(tag);
      if (cls) e.className = cls;
      if (html != null) e.innerHTML = html;
      return e;
    };
    const labelHTML = (item, extra = '') =>
      `<span class="sx-l"><span class="sx-t">${esc(item.label)}</span>${item.help ? `<span class="sx-h">${esc(item.help)}</span>` : ''}${extra}</span>`;

    function row(item) {
      const r = el(item.type === 'toggle' ? 'label' : 'div', 'sx-row sx-' + item.type);
      if (item.key) r.dataset.key = item.key;
      if (item.id) r.dataset.id = item.id;
      if (item.sub) r.classList.add('sx-subrow');
      let sync = () => {};

      if (item.type === 'toggle') {
        r.innerHTML = labelHTML(item) + '<span class="switch"><input type="checkbox"><span></span></span>';
        const inp = r.querySelector('input');
        inp.setAttribute('aria-label', item.label);
        inp.addEventListener('change', () => set(item, inp.checked));
        sync = (s) => (inp.checked = !!get(item.key, s));
      } else if (item.type === 'select' && item.style === 'list') {
        r.classList.add('sx-listwrap');
        r.setAttribute('role', 'radiogroup');
        r.setAttribute('aria-label', item.label);
        r.innerHTML = opts(item)
          .map(
            ([v, name, about]) =>
              `<button class="sx-opt" role="radio" data-v="${esc(v)}"><span class="sx-l"><span class="sx-t">${esc(name)}</span>${about ? `<span class="sx-h">${esc(about)}</span>` : ''}</span><svg class="sx-check" viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg></button>`
          )
          .join('');
        r.addEventListener('click', (e) => {
          const b = e.target.closest('[data-v]');
          if (b) set(item, b.dataset.v);
        });
        // One Tab stop (the choice), and the arrow keys pick the next one, as radio buttons do.
        r.addEventListener('keydown', (e) => {
          const b = e.target.closest('.sx-opt');
          if (!b || e.altKey || e.ctrlKey || e.metaKey) return;
          const all = [...r.querySelectorAll('.sx-opt')];
          const i = all.indexOf(b);
          const rtl = getComputedStyle(b).direction === 'rtl';
          const step = { ArrowDown: 1, ArrowUp: -1, ArrowRight: rtl ? -1 : 1, ArrowLeft: rtl ? 1 : -1 }[e.key];
          const next = e.key === 'Home' ? all[0] : e.key === 'End' ? all[all.length - 1] : step ? all[(i + step + all.length) % all.length] : null;
          if (!next) return;
          e.preventDefault();
          all.forEach((x) => (x.tabIndex = x === next ? 0 : -1));
          next.focus();
          set(item, next.dataset.v);
        });
        sync = (s) => {
          const v = String(get(item.key, s) || opts(item)[0][0]);
          r.querySelectorAll('.sx-opt').forEach((b) => {
            b.classList.toggle('on', b.dataset.v === v);
            b.setAttribute('aria-checked', String(b.dataset.v === v));
            b.tabIndex = b.dataset.v === v ? 0 : -1;
          });
        };
      } else if (item.type === 'select' && item.style === 'seg') {
        const o = opts(item);
        const wide = o.length > 3 || o.reduce((n, [, l]) => n + l.length, 0) > 15;
        if (wide) r.classList.add('sx-stack');
        r.innerHTML =
          labelHTML(item) +
          `<div class="seg${wide ? ' sx-segwide' : ''}" role="group" aria-label="${esc(item.label)}">${o.map(([v, l]) => `<button data-v="${esc(v)}">${esc(l)}</button>`).join('')}</div>`;
        r.querySelector('.seg').addEventListener('click', (e) => {
          const b = e.target.closest('button[data-v]');
          if (!b) return;
          const cur = get(item.key);
          set(item, typeof cur === 'number' && isFinite(+b.dataset.v) ? +b.dataset.v : b.dataset.v);
        });
        sync = (s) => {
          const v = String(get(item.key, s));
          r.querySelectorAll('.seg button').forEach((b) => {
            b.classList.toggle('on', b.dataset.v === v);
            b.setAttribute('aria-pressed', String(b.dataset.v === v));
          });
        };
      } else if (item.type === 'select') {
        // Long choices get the row's full width, under the label.
        if (typeof item.options !== 'function' && Math.max(...opts(item).map((o) => o[1].length)) > 20) r.classList.add('sx-stack');
        r.innerHTML = labelHTML(item, '<span class="sx-err" hidden></span>') + `<span class="sx-sel"><select aria-label="${esc(item.label)}"></select></span>`;
        const sel = r.querySelector('select');
        sel.innerHTML = opts(item)
          .map(([v, l]) => `<option value="${esc(v)}">${esc(l)}</option>`)
          .join('');
        const err = r.querySelector('.sx-err');
        sel.addEventListener('change', () => {
          if (item.notSameAs && SL.normLang(sel.value) === SL.normLang(S[item.notSameAs])) {
            sel.value = get(item.key);
            err.textContent = `You're learning ${SL.langName(S[item.notSameAs])}. To change that, use the flag.`;
            err.hidden = false;
            return;
          }
          err.hidden = true;
          set(item, sel.value);
        });
        sync = (s) => {
          const v = get(item.key, s);
          sel.value = v == null ? '' : String(v);
          const o = sel.options[sel.selectedIndex];
          sel.title = o ? o.textContent : '';
        };
      } else if (item.type === 'range') {
        r.classList.add('sx-stack');
        r.innerHTML = `<span class="sx-l sx-lrow"><span class="sx-t">${esc(item.label)}</span><output class="num"></output></span><input type="range" min="${item.min}" max="${item.max}" step="${item.step}" aria-label="${esc(item.label)}">`;
        const inp = r.querySelector('input');
        const out = r.querySelector('output');
        const read = () => Math.min(item.max, Math.max(item.min, parseFloat(inp.value)));
        inp.addEventListener('input', () => saveSoon(patchFor(item, read())));
        inp.addEventListener('change', () => {
          Object.assign(pending, patchFor(item, read()));
          saveNow();
        });
        sync = (s) => {
          const v = get(item.key, s);
          out.textContent = (FMT[item.fmt] || String)(v);
          if (inp !== g.document.activeElement || !inp.matches(':active')) inp.value = v;
          inp.style.setProperty('--p', ((v - item.min) / (item.max - item.min)) * 100 + '%');
        };
      } else if (item.type === 'number') {
        r.innerHTML =
          labelHTML(item) +
          `<span class="sx-num"><input type="number" class="num"${item.min != null ? ` min="${item.min}"` : ''}${item.max != null ? ` max="${item.max}"` : ''} step="${item.step || 1}" aria-label="${esc(item.label)}">${item.unit ? `<span>${esc(item.unit)}</span>` : ''}</span>`;
        const inp = r.querySelector('input');
        inp.addEventListener('change', () => {
          let n = parseFloat(inp.value);
          if (!isFinite(n)) n = item.fallback ? S[item.fallback] || 0 : SL.DEFAULTS[item.key] || 0;
          if (item.min != null) n = Math.max(item.min, n);
          if (item.max != null) n = Math.min(item.max, n);
          n = Math.round(n * 1000) / 1000;
          inp.value = n;
          set(item, n);
        });
        sync = (s) => {
          if (inp === g.document.activeElement) return;
          let v = get(item.key, s);
          if (v == null && item.fallback) v = s[item.fallback];
          inp.value = v == null ? '' : v;
        };
      } else if (item.type === 'text') {
        r.classList.add('sx-stack');
        r.innerHTML =
          labelHTML(item) +
          `<input type="${item.secret ? 'password' : item.inputType || 'text'}" autocomplete="off" spellcheck="false"${item.placeholder ? ` placeholder="${esc(item.placeholder)}"` : ''} aria-label="${esc(item.label)}">`;
        const inp = r.querySelector('input');
        inp.addEventListener('change', () => set(item, inp.value.trim()));
        inp.addEventListener('keydown', (e) => {
          if (e.key === 'Enter') inp.blur();
        });
        sync = (s) => {
          if (inp === g.document.activeElement) return;
          const v = get(item.key, s);
          inp.value = v == null ? '' : v;
        };
      } else if (item.type === 'color') {
        r.innerHTML = labelHTML(item) + `<span class="sx-color"><span class="num"></span><input type="color" aria-label="${esc(item.label)}"></span>`;
        const inp = r.querySelector('input');
        const hex = r.querySelector('.sx-color .num');
        inp.addEventListener('input', () => saveSoon(patchFor(item, inp.value)));
        inp.addEventListener('change', () => {
          Object.assign(pending, patchFor(item, inp.value));
          saveNow();
        });
        sync = (s) => {
          const v = get(item.key, s) || '#000000';
          hex.textContent = String(v).toUpperCase();
          if (inp !== g.document.activeElement) inp.value = v;
        };
      } else if (item.type === 'key' && item.fixed) {
        r.innerHTML = labelHTML(item) + `<span class="sx-kfixed" title="Fixed">${item.fixed.map(capsHTML).join('<span class="sx-or">or</span>')}</span>`;
      } else if (item.type === 'key') {
        r.innerHTML =
          labelHTML(item, '<span class="sx-h sx-derived"></span><span class="sx-warn" hidden></span>') +
          `<button class="sx-reset" title="Back to the default" aria-label="Reset ${esc(item.label)}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12a8 8 0 1 0 2.5-5.8"/><path d="M4 4v4.5h4.5"/></svg></button><button class="sx-kbtn"></button>`;
        const btn = r.querySelector('.sx-kbtn');
        const reset = r.querySelector('.sx-reset');
        const warn = r.querySelector('.sx-warn');
        const der = r.querySelector('.sx-derived');
        sync = (s) => {
          const spec = s[item.key] || '';
          if (!(listening && listening.btn === btn)) btn.innerHTML = spec ? capsHTML(spec) : '<span class="sx-off">Off</span>';
          btn.setAttribute('aria-label', `${item.label}: ${spec ? specText(spec) : 'off'}. Change`);
          reset.hidden = normSpec(spec) === normSpec(SL.DEFAULTS[item.key]);
          reset.title = `Back to ${SL.DEFAULTS[item.key] ? specText(SL.DEFAULTS[item.key]) : 'off'}`;
          const clash = spec ? conflict(item.key, spec) : '';
          warn.textContent = clash;
          warn.hidden = !clash;
          const d = derived(item.key, spec)[0];
          der.innerHTML = d ? (item.derivedNote === 'seek' ? `${capsHTML(d)} goes back 5 seconds` : `${capsHTML(d)} the translation line`) : '';
          der.hidden = !d;
        };
        btn.addEventListener('click', () => listen(item, btn, sync));
        reset.addEventListener('click', () => {
          const def = SL.DEFAULTS[item.key] || '';
          const clash = def ? conflict(item.key, def) : '';
          if (clash) {
            warn.textContent = `Can't reset: ${clash}`;
            warn.hidden = false;
            return;
          }
          save({ [item.key]: def });
        });
      } else if (item.type === 'action') {
        const b = el('button', 'sx-row sx-action' + (item.danger ? ' danger' : ''));
        if (item.id) b.dataset.id = item.id;
        b._sxItem = item;
        b.innerHTML =
          labelHTML(item) +
          (item.ext
            ? '<svg class="sx-go" viewBox="0 0 24 24" aria-hidden="true"><path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>'
            : '');
        let armT = 0;
        b.addEventListener('click', async () => {
          if (item.confirm && !b.classList.contains('arm')) {
            b.classList.add('arm');
            b.querySelector('.sx-t').textContent = item.confirm;
            armT = setTimeout(() => {
              b.classList.remove('arm');
              b.querySelector('.sx-t').textContent = item.label;
            }, 3500);
            return;
          }
          clearTimeout(armT);
          b.classList.remove('arm');
          b.querySelector('.sx-t').textContent = item.label;
          if (item.id === 'keysReset') {
            stopListening();
            await save(Object.fromEntries(EDITABLE.map((k) => [k, SL.DEFAULTS[k] || ''])));
          }
          onAction(item.id, b);
        });
        return b;
      } else if (item.type === 'custom') {
        r.classList.add('sx-customrow');
        const fn = custom[item.id];
        if (fn) {
          const upd = fn(r, S, api);
          if (typeof upd === 'function') sync = upd;
        }
      }

      r._sxItem = item;
      mounted.push({ item, row: r, sync });
      if (item.showIf) shows.push({ el: r, cond: item.showIf });
      sync(S);
      return r;
    }

    function renderGroup(id) {
      const group = (SL.SETTINGS_SCHEMA || []).find((x) => x.id === id);
      const wrap = el('div', 'sx-group');
      if (!group) return wrap;
      wrap.dataset.group = id;
      for (const section of group.sections) {
        const sec = el('section', 'sx-sec');
        if (section.intro) sec.appendChild(el('p', 'sx-intro', esc(section.intro)));
        if (section.title) sec.appendChild(el('h2', 'sx-sh', esc(section.title)));
        const card = el('div', 'sx-card');
        for (const item of section.items) card.appendChild(row(item));
        sec.appendChild(card);
        if (section.note) sec.appendChild(el('p', 'sx-note', esc(section.note)));
        if (section.showIf) shows.push({ el: sec, cond: section.showIf });
        wrap.appendChild(sec);
      }
      update(S);
      return wrap;
    }

    function update(s) {
      S = s;
      for (const m of mounted) m.sync(S);
      for (const x of shows) x.el.hidden = !shown(x.cond, S);
    }

    // Rows that left the page are dropped, so the list doesn't grow with every visit.
    function prune() {
      for (let i = mounted.length - 1; i >= 0; i--) if (!mounted[i].row.isConnected) mounted.splice(i, 1);
      for (let i = shows.length - 1; i >= 0; i--) if (!shows[i].el.isConnected) shows.splice(i, 1);
    }

    const search = (q) => find(q, (cond) => shown(cond));

    SL.onSettings((s) => update(Object.assign(s, pending)));
    g.addEventListener('pagehide', saveNow);

    const api = {
      renderGroup,
      search,
      update,
      prune,
      flush: saveNow,
      get S() {
        return S;
      },
      save,
      isListening: () => !!listening,
      stopListening,
      capsHTML,
      specText,
    };
    return api;
  }

  SL.SettingsUI = { create, find, capsHTML, specText, normSpec, CUSTOM_DEFAULT };
})(typeof globalThis !== 'undefined' ? globalThis : self);
