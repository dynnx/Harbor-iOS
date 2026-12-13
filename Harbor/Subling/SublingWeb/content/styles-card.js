/* Subling — styles for the lookup card (appended to the overlay's shadow CSS). */
(function (g) {
  const SL = (g.SL = g.SL || {});
  SL.CSS = (SL.CSS || '') + `
/* ---------- lookup card ---------- */
/* 8-pt rhythm: 16px side gutters, 8px between blocks, 4px inside rows. */
.sl-card{position:fixed;pointer-events:auto;display:flex;flex-direction:column;background:#1c1c1e;color:#f2f2f7;border:1px solid rgba(255,255,255,.1);border-radius:14px;box-shadow:0 12px 32px rgba(0,0,0,.45);font:14px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"Hiragino Sans","Noto Sans",sans-serif;overflow:hidden;max-height:70vh;animation:sl-in .14s ease-out;-webkit-font-smoothing:antialiased}
.sl-card .cin{display:contents}
@keyframes sl-in{from{opacity:0;transform:translateY(4px)}to{opacity:1;transform:none}}
@media (prefers-reduced-motion:reduce){.sl-card,.sl-bar,.sl-toast,.cmenu{animation:none;transition:none}.sk{animation:none}}

/* header: word · reading · gender · listen · frequency   …   selection · keys · close */
.sl-card .hd{flex:none;display:flex;align-items:flex-start;gap:8px;padding:12px 8px 8px 16px;border-bottom:1px solid rgba(255,255,255,.08)}
.hl{flex:1 1 auto;min-width:0;display:flex;align-items:center;flex-wrap:wrap;gap:4px 8px;min-height:30px}
.hr{flex:none;display:flex;align-items:center;gap:2px;height:30px}
.hw{display:flex;align-items:baseline;gap:8px;min-width:0;flex-wrap:wrap}
.word[dir=rtl]{unicode-bidi:isolate}
.word{font-size:22px;font-weight:700;letter-spacing:-.01em;line-height:1.25;overflow-wrap:anywhere}
.reading{font-size:14px;color:#aeaeb2;font-weight:400;letter-spacing:0}
.ib.play{color:var(--sl-accent,#0a84ff);margin:0 -4px}
.ib.play:hover{color:#409cff}
.ib.play.native{margin:0 -2px 0 0}
.ib.play.native.busy{opacity:.5}
.nat{font-size:12px;color:#8e8e93;white-space:nowrap}
.sp{flex:1}
.span-ctl{display:inline-flex;gap:1px;padding:1px;border-radius:7px;background:#2c2c2e;margin-right:4px}
.span-ctl .ib.sm{width:22px;height:22px}
.ib.help{font:600 13px/1 -apple-system,BlinkMacSystemFont,sans-serif;color:#8e8e93}
.ib.help:hover,.ib.help.open{color:#f2f2f7;background:rgba(255,255,255,.1)}

/* body */
.sl-card .bd{flex:1 1 auto;min-height:0;overflow-y:auto;padding:0 16px 8px;overscroll-behavior:contain;scrollbar-width:thin}
.sec{padding:8px 0;border-bottom:1px solid rgba(255,255,255,.06)}
.sec:last-child{border-bottom:0}
details.sec summary{list-style:none;cursor:pointer}
details.sec summary::-webkit-details-marker{display:none}
details.sec summary h4{margin:0}
details.sec summary h4::after{content:" ›";color:#8e8e93}
details.sec[open] summary h4{margin-bottom:4px}
details.sec[open] summary h4::after{content:" ⌄"}
.sec h4{margin:0 0 4px;font-size:12px;font-weight:600;color:#8e8e93;letter-spacing:.01em}
.muted{color:#8e8e93}
.tr-sec{min-height:48px;box-sizing:border-box}
.gloss{font-size:16px;font-weight:600;line-height:1.35;margin-bottom:4px}
.unav .ut{display:flex;align-items:baseline;flex-wrap:wrap;gap:4px 8px;font-size:14px;font-weight:600;color:#d1d1d6}
.unav .why{font-size:12.5px;color:#8e8e93;margin-top:2px}
.lnk.retry{font-size:13px;font-weight:500;text-decoration:none}
.lnk.retry:hover{text-decoration:underline}
.pos-row{display:flex;flex-wrap:wrap;align-items:center;gap:4px;margin:4px 0}
.pos{font-size:11.5px;color:#8e8e93;font-style:italic;margin-right:4px}
.chip{background:#2c2c2e;border-radius:6px;padding:1px 8px;font-size:13px}
.base{padding:4px 0 0;font-size:13px;color:#aeaeb2}
.famn{margin:-2px 0 6px;font-size:12px;color:#aeaeb2}
.famn .lnk{font-size:12px}
.lnk{color:#64d2ff;font-weight:600;text-decoration:underline;text-underline-offset:2px}
ol{margin:2px 0 4px;padding:0;padding-inline-start:20px}
li{margin:2px 0}
li>.pos:first-child{margin-right:2px}
li::marker{color:#8e8e93}
.ex-mini{color:#aeaeb2;font-size:12.5px;margin-top:2px}
.ex-mini span{color:#8e8e93}
.ex{padding:4px 0;font-size:14px}
.ex .tr{color:#aeaeb2;font-size:13px}
.ex.row{display:flex;gap:8px;text-align:start;border-radius:8px;padding:4px 8px;margin:0 -8px;width:calc(100% + 16px);box-sizing:border-box}
.ex.row:hover{background:rgba(255,255,255,.06)}
.ex.row .t{color:#8e8e93;font-variant-numeric:tabular-nums;font-size:12px;padding-top:2px;flex:none}
[dir=rtl]{text-align:start}
mark{background:rgba(255,214,10,.28);color:inherit;border-radius:3px;padding:0 1px}
.jentry{margin-bottom:8px}
.jentry:last-child{margin-bottom:0}
.jhw{font-weight:600;display:flex;align-items:baseline;flex-wrap:wrap;gap:2px 8px}
.jhw .reading{font-size:13px}
.tag{display:inline-block;font-size:10.5px;font-weight:600;color:#d1d1d6;background:#3a3a3c;border-radius:4px;padding:0 5px;line-height:16px;align-self:center}
.sent .s{font-size:14.5px}
.sent .tr{color:#aeaeb2;font-size:13px;margin-top:4px}
.links{display:flex;flex-wrap:wrap;gap:4px 12px;padding:8px 0 0;font-size:12px}
.links a{color:#64d2ff;text-decoration:none}
.links a:hover{text-decoration:underline}
.sk{display:block;height:12px;border-radius:6px;background:linear-gradient(90deg,#2c2c2e,#3a3a3c,#2c2c2e);background-size:200% 100%;animation:sl-sk 1.2s linear infinite;margin:6px 0;width:90%}
.sk.big{height:16px;width:60%}
.sk.short{width:55%}
@keyframes sl-sk{to{background-position:-200% 0}}

/* footer: status line (word … pill), then Add · Edit · deck · bookmark · copy */
.sl-card .ft{flex:none;display:flex;flex-direction:column;gap:6px;padding:6px 12px 10px;border-top:1px solid rgba(255,255,255,.08);background:#1c1c1e}
.strow{display:flex;align-items:center;gap:8px;min-height:24px}
.stw{flex:0 1 auto;min-width:0;font-size:12.5px;color:#8e8e93;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;unicode-bidi:isolate}
.acts{display:flex;align-items:center;gap:6px}
.strow .sp{flex:1}
.strow .ib.cp{width:22px;height:22px;border-radius:6px;color:#8e8e93}
.strow .ib.cp:hover{color:#f2f2f7;background:rgba(255,255,255,.08)}
.acts .primary{flex:1 1 auto;min-width:0;justify-content:center}
.acts .primary .lbl{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.acts .deck{flex:0 1 auto;min-width:0;max-width:34%;gap:4px;padding:0 8px 0 10px;color:#d1d1d6}
.acts .deck .dn{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.acts .deck .ico{opacity:.7;flex:none}
.acts .deck.open,.acts .icon:active{background:#3a3a3c}
.acts .icon{flex:none;width:34px;padding:0;justify-content:center;color:#d1d1d6}
.acts .bm.on{color:var(--sl-accent,#0a84ff);background:color-mix(in srgb,var(--sl-accent,#0a84ff) 14%,transparent);border-color:color-mix(in srgb,var(--sl-accent,#0a84ff) 30%,transparent)}
.acts .bm:disabled{opacity:1}

/* status pill (footer, right): quiet until hovered */
.pill{flex:none;display:inline-flex;align-items:center;gap:5px;height:22px;padding:0 9px 0 8px;cursor:pointer;user-select:none;-webkit-tap-highlight-color:transparent;transition:background .12s,transform .08s;border-radius:11px;font-size:12px;font-weight:600;color:#d1d1d6;background:#2c2c2e;border:1px solid rgba(255,255,255,.08)}
.pill:hover,.pill.open{background:#3a3a3c;color:#f2f2f7}
.pill .ico{opacity:.6}
.pill:active{transform:scale(.94)}
.dot{display:inline-block;flex:none;width:7px;height:7px;border-radius:50%;background:var(--c)}

/* header extras: gender and frequency */
.gen{align-self:center;font-size:11px;font-weight:600;color:#aeaeb2;border:1px solid rgba(255,255,255,.18);border-radius:4px;padding:0 4px;line-height:15px}
.freq{flex:none;font-size:11px;font-weight:600;color:#aeaeb2;background:#2c2c2e;border-radius:5px;padding:0 6px;line-height:18px;font-variant-numeric:tabular-nums}
.freq.rare{color:#8e8e93;background:none;border:1px solid rgba(255,255,255,.1)}

/* status / deck / keys menus (fixed, so a short card never clips them) */
.cmenu{position:fixed;z-index:2;display:flex;flex-direction:column;min-width:180px;max-width:280px;padding:4px;border-radius:11px;background:#2c2c2e;border:1px solid rgba(255,255,255,.1);box-shadow:0 10px 28px rgba(0,0,0,.5);color:#f2f2f7;font-size:13px;overflow:hidden;animation:sl-menu .12s ease-out}
@keyframes sl-menu{from{opacity:0}to{opacity:1}}
.cmenu.deck{width:260px}
.cmenu.keys{min-width:0;width:220px;padding:4px 4px 6px}
.mi{display:flex;align-items:center;gap:8px;width:100%;min-height:30px;padding:0 8px;border-radius:7px;text-align:left}
.mi:hover,.mi:focus-visible,.mi.kb{background:rgba(255,255,255,.09);outline:none}
.mi .ml{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:#f2f2f7}
.mi .ck{width:14px;flex:none;color:var(--sl-accent,#0a84ff)}
.cmenu kbd{font:600 11px/16px -apple-system,BlinkMacSystemFont,sans-serif;color:#aeaeb2;border:1px solid rgba(255,255,255,.18);border-radius:4px;padding:0 4px;min-width:16px;text-align:center;box-sizing:border-box}
.mi.new{color:var(--sl-accent,#0a84ff)}
.mi.new .ml{color:var(--sl-accent,#0a84ff)}
.cmenu .mh{padding:6px 8px 4px;font-size:12px;font-weight:600;color:#8e8e93}
.kr{display:flex;align-items:center;gap:8px;min-height:22px;padding:0 8px}
.kr .ml{flex:1;min-width:0;color:#d1d1d6}
.kr .ks{display:inline-flex;align-items:center;gap:4px;flex:none}
.kr .to{color:#8e8e93}
.mf{flex:none;display:flex;align-items:center;gap:6px;height:30px;margin:0 2px 4px;padding:0 8px;border-radius:8px;background:#1c1c1e;color:#8e8e93}
.mf input{flex:1;min-width:0;background:none;border:0;outline:none;color:#f2f2f7;font:inherit;font-size:13px}
.mf:focus-within{box-shadow:0 0 0 2px var(--sl-accent,#0a84ff)}
.ml-list{flex:1 1 auto;min-height:0;max-height:240px;overflow-y:auto;overscroll-behavior:contain;scrollbar-width:thin}
.mnote{padding:6px 8px;font-size:12px;line-height:1.4;color:#8e8e93}
.mnote .sk{width:70%;margin:2px 0}

/* small players: tighter header and footer so the body keeps room */
.sl-card.compact .hd{padding:8px 4px 4px 12px}
.sl-card.compact .word{font-size:19px}
.sl-card.compact .bd{padding:0 12px 4px}
.sl-card.compact .ft{padding:4px 8px 8px;gap:4px}
.sl-card.compact .ft .btn{height:30px}
.sl-card.compact .strow{min-height:22px}

/* ---------- card editor ---------- */
.sl-card .ehd{align-items:center;padding:10px 8px 8px 16px}
.etitle{font-size:15px;font-weight:600}
.elang{font-size:12px;color:#8e8e93}
.ebd{padding:4px 16px 8px}
.ef{display:flex;flex-direction:column;gap:4px;padding:6px 0;min-width:0;flex:1 1 0}
.el{display:flex;align-items:baseline;gap:8px;font-size:12px;font-weight:600;color:#8e8e93}
.lnk.sm{font-size:12px;font-weight:500;text-decoration:none;color:var(--sl-accent,#0a84ff)}
.lnk.sm:hover{text-decoration:underline}
.erow{display:flex;gap:10px}
.erow.media .ef{flex:1 1 0}
.inp{box-sizing:border-box;width:100%;min-width:0;background:#2c2c2e;color:#f2f2f7;border:1px solid rgba(255,255,255,.08);border-radius:8px;padding:6px 8px;font:inherit;font-size:13.5px;line-height:1.4;outline:none;resize:vertical}
textarea.inp{min-height:44px;max-height:160px}
select.inp{height:32px;padding:0 6px;resize:none;cursor:pointer}
.inp:focus{border-color:var(--sl-accent,#0a84ff);box-shadow:0 0 0 1px var(--sl-accent,#0a84ff)}
.etoks{font-size:15px;line-height:1.7;padding:4px 8px;border-radius:8px;background:#2c2c2e;border:1px solid rgba(255,255,255,.08);overflow-wrap:anywhere}
.etoks.empty{color:#8e8e93;font-size:13px}
.etok{cursor:pointer;border-radius:4px;padding:1px 0}
.etok:hover{background:rgba(255,255,255,.1)}
.etok.on{font-weight:700;color:#fff;box-shadow:inset 0 -2px 0 var(--sl-accent,#0a84ff)}
.esrc{font-size:11px;font-weight:600;color:#8e8e93;margin:4px 0 0}
.esrc:first-child{margin-top:0}
.ed-defs{max-height:200px;overflow-y:auto;overscroll-behavior:contain;scrollbar-width:thin}
.edef{display:flex;align-items:flex-start;gap:8px;padding:3px 0;font-size:13.5px;cursor:pointer}
.edef input,.echk input{accent-color:var(--sl-accent,#0a84ff);margin:3px 0 0;flex:none;width:14px;height:14px}
.edef i{color:#8e8e93}
.echk{display:flex;align-items:center;gap:8px;padding:6px 0;font-size:13.5px;cursor:pointer}
.echk input{margin:0}
.enote{font-size:12px;color:#8e8e93;line-height:1.4}
.emedia{display:flex;flex-direction:column;gap:6px}
.ethumb{display:block;width:100%;max-width:180px;aspect-ratio:16/9;object-fit:cover;border-radius:8px;background:#2c2c2e;border:1px solid rgba(255,255,255,.08);box-sizing:border-box}
.ethumb.none{display:flex;align-items:center;justify-content:center;font-size:12px;color:#8e8e93}
.ethumb.sk-box{background:linear-gradient(90deg,#2c2c2e,#3a3a3c,#2c2c2e);background-size:200% 100%;animation:sl-sk 1.2s linear infinite}
.ebtns,.eaud{display:flex;flex-wrap:wrap;align-items:center;gap:6px}
.btn.ghost{background:none;color:#aeaeb2}
.btn.ghost:hover{background:rgba(255,255,255,.08);color:#f2f2f7}
.eplay{gap:4px}
.eplay.busy,.eplay.none{display:inline-flex;align-items:center;gap:6px;height:28px;font-size:12px;color:#8e8e93}
.spin{width:12px;height:12px;border-radius:50%;border:2px solid #3a3a3c;border-top-color:#8e8e93;animation:sl-spin .8s linear infinite}
@keyframes sl-spin{to{transform:rotate(360deg)}}
.epads{display:flex;flex-wrap:wrap;gap:4px 10px;margin-top:6px}
.epad{display:inline-flex;align-items:center;gap:2px;font-size:12px;color:#aeaeb2}
.epad .pl{color:#8e8e93;margin-right:2px}
.epad .pv{min-width:42px;text-align:center;font-variant-numeric:tabular-nums}
.epad .ib.xs{width:22px;height:22px;border-radius:6px;background:#2c2c2e}
.epad .ib.xs:hover{background:#3a3a3c}
.sl-card .eft{flex-direction:row;align-items:center;gap:8px;padding:8px 12px}
.eft .sp{flex:1}
.eft .primary{flex:0 1 auto;min-width:0;max-width:60%}
.eft .primary .lbl{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.ehint{display:inline-flex;align-items:center;gap:3px;font-size:11.5px;color:#8e8e93}
.ehint kbd{font:600 10.5px/15px -apple-system,BlinkMacSystemFont,sans-serif;border:1px solid rgba(255,255,255,.16);border-radius:4px;padding:0 4px;color:#aeaeb2}
.sl-card.editing.compact .erow{flex-direction:column;gap:0}
@media (prefers-reduced-motion:reduce){.spin,.ethumb.sk-box{animation:none}}

/* ---------- light card on Subling's own pages (Reader) when the page is light: host gets .sl-light ---------- */
:host(.sl-light) .sl-card{background:#fff;color:#1d1d1f;border-color:rgba(0,0,0,.1);box-shadow:0 12px 32px rgba(0,0,0,.16)}
:host(.sl-light) .sl-card .hd,:host(.sl-light) .sl-card .ft{border-color:rgba(0,0,0,.08)}
:host(.sl-light) .sl-card .ft{background:#fff}
:host(.sl-light) .sec{border-color:rgba(0,0,0,.07)}
:host(.sl-light) .sl-card .muted,:host(.sl-light) .sec h4,:host(.sl-light) .pos,:host(.sl-light) li::marker,:host(.sl-light) .stw,:host(.sl-light) .ex.row .t,:host(.sl-light) .el,:host(.sl-light) .elang,:host(.sl-light) .esrc,:host(.sl-light) .enote,:host(.sl-light) .ehint,:host(.sl-light) .mnote,:host(.sl-light) .cmenu .mh,:host(.sl-light) .kr .to,:host(.sl-light) .edef i,:host(.sl-light) .epad .pl,:host(.sl-light) .unav .why{color:#6e6e73}
:host(.sl-light) .reading,:host(.sl-light) .base,:host(.sl-light) .famn,:host(.sl-light) .ex .tr,:host(.sl-light) .sent .tr,:host(.sl-light) .ex-mini,:host(.sl-light) .epad,:host(.sl-light) .gen,:host(.sl-light) .freq,:host(.sl-light) .unav .ut{color:#3a3a3c}
:host(.sl-light) .lnk,:host(.sl-light) .links a{color:#0a6fd6}
:host(.sl-light) .chip,:host(.sl-light) .freq,:host(.sl-light) .span-ctl,:host(.sl-light) .epad .ib.xs{background:#f2f2f7}
:host(.sl-light) .tag{background:#e5e5ea;color:#3a3a3c}
:host(.sl-light) .gen,:host(.sl-light) .freq.rare{border-color:rgba(0,0,0,.16)}
:host(.sl-light) mark{background:rgba(255,204,0,.32)}
:host(.sl-light) .ex.row:hover,:host(.sl-light) .etok:hover{background:rgba(0,0,0,.05)}
:host(.sl-light) .sk,:host(.sl-light) .ethumb.sk-box{background:linear-gradient(90deg,#ececf0,#f5f5f7,#ececf0);background-size:200% 100%}
:host(.sl-light) .sl-card .btn{background:#f2f2f7;color:#1d1d1f;border-color:rgba(0,0,0,.08)}
:host(.sl-light) .sl-card .btn:hover,:host(.sl-light) .acts .deck.open,:host(.sl-light) .acts .icon:active{background:#e5e5ea}
:host(.sl-light) .sl-card .btn.primary{background:var(--sl-accent,#0a84ff);color:#fff;border-color:transparent}
:host(.sl-light) .sl-card .btn.primary:hover{background:#0077ed}
:host(.sl-light) .sl-card .btn.ghost{background:none;color:#3a3a3c}
:host(.sl-light) .sl-card .btn.ghost:hover{background:rgba(0,0,0,.05)}
:host(.sl-light) .acts .deck,:host(.sl-light) .acts .icon{color:#3a3a3c}
:host(.sl-light) .acts .bm.on{color:var(--sl-accent,#0a84ff);background:color-mix(in srgb,var(--sl-accent,#0a84ff) 10%,transparent);border-color:color-mix(in srgb,var(--sl-accent,#0a84ff) 30%,transparent)}
:host(.sl-light) .sl-card .ib{color:#3a3a3c}
:host(.sl-light) .sl-card .ib:hover,:host(.sl-light) .strow .ib.cp:hover,:host(.sl-light) .ib.help.open{background:rgba(0,0,0,.06);color:#1d1d1f}
:host(.sl-light) .sl-card .ib.play{color:var(--sl-accent,#0a84ff)}
:host(.sl-light) .ib.help,:host(.sl-light) .strow .ib.cp{color:#6e6e73}
:host(.sl-light) .pill{background:#f2f2f7;color:#3a3a3c;border-color:rgba(0,0,0,.08)}
:host(.sl-light) .pill:hover,:host(.sl-light) .pill.open{background:#e5e5ea;color:#1d1d1f}
:host(.sl-light) .cmenu{background:#fff;color:#1d1d1f;border-color:rgba(0,0,0,.1);box-shadow:0 10px 28px rgba(0,0,0,.18)}
:host(.sl-light) .mi .ml{color:#1d1d1f}
:host(.sl-light) .mi:hover,:host(.sl-light) .mi:focus-visible,:host(.sl-light) .mi.kb{background:rgba(0,0,0,.05)}
:host(.sl-light) .mi.new .ml{color:var(--sl-accent,#0a84ff)}
:host(.sl-light) .kr .ml{color:#3a3a3c}
:host(.sl-light) .cmenu kbd,:host(.sl-light) .ehint kbd{color:#3a3a3c;border-color:rgba(0,0,0,.16)}
:host(.sl-light) .mf{background:#f2f2f7;color:#6e6e73}
:host(.sl-light) .mf input{color:#1d1d1f}
:host(.sl-light) .inp,:host(.sl-light) .etoks{background:#f2f2f7;color:#1d1d1f;border-color:rgba(0,0,0,.1)}
:host(.sl-light) .etok.on{color:#000}
:host(.sl-light) .ethumb{background:#f2f2f7;border-color:rgba(0,0,0,.08)}
:host(.sl-light) .spin{border-color:#d1d1d6;border-top-color:#6e6e73}
:host(.sl-light) .sl-toast{background:#fff;color:#1d1d1f;border-color:rgba(0,0,0,.1);box-shadow:0 8px 24px rgba(0,0,0,.14)}


/* Touch screens have no keyboard: no key hints on buttons and menus. */
@media (hover:none) and (pointer:coarse){.sl-card kbd,.cmenu kbd,.ehint{display:none}}
`;
})(typeof globalThis !== 'undefined' ? globalThis : self);
