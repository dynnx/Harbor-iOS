/* Subling — Sync section of the settings page (word lists, settings and phone cards through a secret GitHub Gist). */
(function () {
  const SL = globalThis.SL;
  const api = SL.api;
  const root = document.getElementById('sync');
  if (!root) return;

  const TOKEN_URL = 'https://github.com/settings/personal-access-tokens/new';

  const style = document.createElement('style');
  style.textContent = `
#sync .sy-steps{margin:6px 0 0;padding-left:18px;color:var(--text2)}
#sync .sy-steps li{margin:3px 0}
#sync .sy-token{flex:1;min-width:220px;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px}
#sync .sy-err{color:var(--bad)}
#sync .sy-facts{display:grid;grid-template-columns:auto 1fr;gap:4px 16px;margin:10px 0 2px;font-size:13px}
#sync .sy-facts dt{color:var(--text2)}
#sync .sy-facts dd{margin:0;overflow-wrap:anywhere}
#sync .sy-gh{display:inline-flex;align-items:center;gap:8px}
#sync .sy-gh svg{width:18px;height:18px;fill:currentColor}
#sync .sy-code{font:600 28px/1.2 ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:.12em;margin:6px 0 10px;user-select:all}
#sync .sy-wait{margin:12px 0 0;padding:14px 16px;border-radius:10px;background:var(--bg2,rgba(127,127,127,.08))}
#sync details.sy-tok{margin:14px 0 0}
#sync details.sy-tok summary{cursor:pointer;color:var(--text2)}
#sync details.sy-tok[open] summary{margin-bottom:6px}`;
  document.head.appendChild(style);

  root.innerHTML = `
  <h2>Sync</h2>
  <p class="lead muted">Keep your word list, settings, bookmarks and cards made on your phone in step between browsers and the Subling iPhone app. There is no Subling server: everything goes to a secret gist in your own GitHub account.</p>

  <div class="card" id="syOff">
    <h3 class="ch">Connect GitHub</h3>
    <div id="sySignin" hidden>
      <p class="small muted" style="margin:0 0 10px">Sign in with the same GitHub account on each browser and on your iPhone; they all use one gist.</p>
      <button class="btn primary sy-gh" id="syGh"><svg viewBox="0 0 16 16" aria-hidden="true"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z"/></svg>Sign in with GitHub</button>
      <div class="sy-wait" id="syWait" hidden>
        <div class="small muted">Enter this code on GitHub:</div>
        <div class="sy-code" id="syCode"></div>
        <div class="row wrap gap"><button class="btn primary" id="syOpen">Copy Code and Open GitHub</button><button class="btn" id="syCancel">Cancel</button></div>
        <p class="small muted" style="margin:10px 0 0" id="syWaitMsg">Waiting for you to approve Subling on GitHub…</p>
      </div>
    </div>
    <details class="sy-tok" id="syTok">
    <summary class="small">Use a token instead</summary>
    <ol class="sy-steps small">
      <li><a href="${TOKEN_URL}" target="_blank" rel="noopener">Create a fine-grained token</a> on GitHub. Under <b>Account permissions</b>, set <b>Gists</b> to <b>Read and write</b>. Nothing else is needed. (A classic token with the <kbd>gist</kbd> scope also works.)</li>
      <li>Paste it here and choose Connect. Use the same token on your other browsers and in the iPhone app. A browser that joins later takes the settings already shared; word lists are combined.</li>
    </ol>
    <div class="row wrap gap">
      <input type="password" id="syToken" class="sy-token" placeholder="github_pat_…" autocomplete="off" spellcheck="false" aria-label="GitHub token">
      <button class="btn primary" id="syConnect">Connect</button>
    </div>
    </details>
    <p class="small muted" style="margin:10px 0 0">Subling can only read and write your gists. The key GitHub gives it stays in this browser and is sent to nobody but GitHub.</p>
  </div>

  <div class="card" id="syOn" hidden>
    <div class="row"><span class="dot" id="syDot"></span><strong class="grow" id="syState">Connected</strong><button class="btn primary" id="syNow">Sync now</button><button class="btn danger" id="syOffBtn">Disconnect</button></div>
    <dl class="sy-facts">
      <dt>Account</dt><dd id="syLogin">—</dd>
      <dt>Last sync</dt><dd id="syLast" class="num">Never</dd>
      <dt>Words synced</dt><dd id="syWords" class="num">0</dd>
      <dt>Gist</dt><dd id="syGist">—</dd>
    </dl>
    <p class="small muted" style="margin:8px 0 0">Syncs when the browser starts, half a minute after you change a word, and every 15 minutes. If two devices change the same word, the later change wins.</p>
  </div>

  <p class="small" id="syMsg" role="status" aria-live="polite"></p>`;

  const $ = (id) => document.getElementById(id);

  function ago(ts) {
    if (!ts) return 'Never';
    const s = Math.round((Date.now() - ts) / 1000);
    if (s < 45) return 'Just now';
    if (s < 3600) return Math.round(s / 60) + ' min ago';
    if (s < 86400) return Math.round(s / 3600) + ' h ago';
    return new Date(ts).toLocaleString();
  }

  function msg(text, bad) {
    const m = $('syMsg');
    m.textContent = text || '';
    m.className = 'small' + (bad ? ' sy-err' : ' muted');
  }

  let last = null;
  async function render() {
    let st;
    try {
      st = await SL.send('sync.status');
    } catch (e) {
      msg(e.message, true);
      return;
    }
    last = st;
    $('sySignin').hidden = !st.signin;
    if (!st.signin) $('syTok').open = true;
    // A token GitHub no longer takes: signing in again is right here, without disconnecting first.
    $('syOff').hidden = st.connected && !st.signinAgain;
    $('syOn').hidden = !st.connected;
    if (!st.connected) return;
    $('syLogin').textContent = st.login ? '@' + st.login : st.fromApp ? 'From the Subling app' : '—';
    $('syLast').textContent = st.busy ? 'Syncing…' : ago(st.lastSync);
    $('syWords').textContent = Number(st.words || 0).toLocaleString();
    const g = $('syGist');
    if (st.gistUrl && /^https:\/\/gist\.github\.com\//.test(st.gistUrl)) g.innerHTML = `<a href="${SL.esc(st.gistUrl)}" target="_blank" rel="noopener">Subling sync</a> <span class="muted small">(secret)</span>`;
    else g.textContent = 'Not created yet';
    const err = st.lastError;
    $('syDot').className = 'dot ' + (err ? 'bad' : st.lastSync ? 'ok' : '');
    $('syState').textContent = st.signinAgain ? 'Sign in again' : err ? 'Sync problem' : 'Connected';
    $('syNow').hidden = !!st.signinAgain;
    if (err) msg(err, true);
    else if ($('syMsg').classList.contains('sy-err')) msg('');
  }

  async function busy(btn, label, fn) {
    const was = btn.textContent;
    btn.disabled = true;
    btn.textContent = label;
    try {
      await fn();
    } finally {
      btn.disabled = false;
      btn.textContent = was;
    }
  }

  function summary(r) {
    if (!r || r.skipped) return 'Up to date.';
    const parts = [];
    if (r.pulled) parts.push(`${r.pulled} word${r.pulled === 1 ? '' : 's'} updated here`);
    if (r.pushed) parts.push(`${r.pushed} sent`);
    if (r.cards) parts.push(`${r.cards} card${r.cards === 1 ? '' : 's'} from your phone`);
    return parts.length ? 'Synced: ' + parts.join(', ') + '.' : 'Synced. Everything was already up to date.';
  }

  $('syConnect').onclick = () =>
    busy($('syConnect'), 'Connecting…', async () => {
      const token = $('syToken').value.trim();
      if (!token) {
        msg('Paste a GitHub token first.', true);
        $('syToken').focus();
        return;
      }
      msg('Checking the token with GitHub…');
      try {
        const r = await SL.send('sync.config.set', { token });
        $('syToken').value = '';
        msg(summary(r));
      } catch (e) {
        msg(e.message, true);
      }
      await render();
    });
  $('syToken').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') $('syConnect').click();
  });

  // ---------- Sign in with GitHub: show the code, open GitHub, wait for the approval ----------
  let signin = null; // { id, code, url, timer }

  function stopSignin(cancel) {
    if (!signin) return;
    clearTimeout(signin.timer);
    if (cancel) SL.send('sync.signin.cancel', { id: signin.id }).catch(() => {});
    signin = null;
    $('syWait').hidden = true;
    $('syGh').hidden = false;
  }

  function openGitHub() {
    if (!signin) return;
    try {
      navigator.clipboard.writeText(signin.code).catch(() => {});
    } catch {}
    window.open(signin.url, '_blank', 'noopener');
    $('syWaitMsg').textContent = 'Paste the code on GitHub (⌘V or Ctrl+V), choose Continue, then Authorize. This page carries on by itself.';
  }

  function poll() {
    const s = signin;
    if (!s) return;
    s.timer = setTimeout(async () => {
      if (signin !== s) return;
      try {
        const r = await SL.send('sync.signin.poll', { id: s.id });
        if (signin !== s) return;
        if (r && r.done) {
          stopSignin(false);
          msg((r.login ? `Signed in as @${r.login}. ` : '') + summary(r));
          render();
          return;
        }
        if (r && r.interval) s.interval = r.interval;
        poll();
      } catch (e) {
        if (signin !== s) return;
        stopSignin(false);
        msg(e.message, true);
        render();
      }
    }, (s.interval || 5) * 1000);
  }

  $('syGh').onclick = () =>
    busy($('syGh'), 'Asking GitHub…', async () => {
      stopSignin(true);
      msg('');
      let r;
      try {
        r = await SL.send('sync.signin.start');
      } catch (e) {
        msg(e.message, true);
        return;
      }
      signin = { id: r.id, code: r.code, url: r.url, interval: r.interval };
      $('syCode').textContent = r.code;
      $('syWaitMsg').textContent = 'Waiting for you to approve Subling on GitHub…';
      $('syWait').hidden = false;
      $('syGh').hidden = true;
      $('syOpen').focus();
      poll();
    });
  $('syOpen').onclick = openGitHub;
  $('syCancel').onclick = () => {
    stopSignin(true);
    msg('');
  };

  $('syNow').onclick = () =>
    busy($('syNow'), 'Syncing…', async () => {
      try {
        const r = await SL.send('sync.now');
        await render();
        msg(summary(r));
      } catch (e) {
        await render();
        msg(e.message, true);
      }
    });

  $('syOffBtn').onclick = async () => {
    if (!confirm('Stop syncing this browser? Your words stay here and in the gist; the token is removed from this browser.')) return;
    try {
      await SL.send('sync.disconnect');
    } catch (e) {
      msg("Couldn't disconnect: " + e.message, true);
      return;
    }
    msg('Disconnected. The gist is still in your GitHub account.');
    render();
  };

  // Keep the status fresh while the page is open (auto syncs, changes from other devices).
  api.storage.onChanged.addListener((changes, area) => {
    if (area === 'local' && (changes.syncState || changes.syncConfig)) render();
  });
  setInterval(() => {
    if (last && last.connected && root.classList.contains('on')) $('syLast').textContent = last.busy ? 'Syncing…' : ago(last.lastSync);
  }, 30000);

  render();
})();
