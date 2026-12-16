/* Subling — styles for everything inside the overlay's shadow root. */
(function (g) {
  const SL = (g.SL = g.SL || {});
  const FONT = '-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"Hiragino Sans","Hiragino Kaku Gothic ProN","Noto Sans CJK JP","Noto Sans","Apple SD Gothic Neo","Microsoft YaHei",sans-serif';
  const UI = '-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif';
  SL.CSS = `
:host{all:initial}
*{box-sizing:border-box}
[hidden]{display:none !important}
.ico{display:block;flex:none}
button{font:inherit;color:inherit;background:none;border:0;margin:0;padding:0;cursor:pointer}
button:focus-visible,select:focus-visible,input:focus-visible,a:focus-visible,summary:focus-visible{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:2px}
.sp{flex:1}

/* ---------- stage over the video ---------- */
.sl-stage{position:fixed;pointer-events:none;font-family:${FONT};--fs:24px;--fs2:.72em;--bottom:9%;--x:50%;--lift:0px;--shade:.74}
.sl-stage.off .sl-subs{display:none}
.sl-subs{position:absolute;left:var(--x);bottom:var(--bottom);transform:translate(-50%,calc(var(--mid,0%) - var(--lift)));transition:transform .15s ease-out,opacity .15s;width:max-content;max-width:var(--maxw,88%);display:flex;flex-direction:column;align-items:center;gap:.26em;pointer-events:auto;text-align:center;font-size:var(--fs);line-height:1.36}
.sl-subs.empty{pointer-events:none}
/* drag to move: a grip on the left on hover; the line itself drags after a few px */
.sl-grip{position:absolute;right:100%;top:calc(.81em - 14px);width:22px;height:28px;margin-right:6px;display:grid;grid-template-columns:repeat(2,4px);grid-auto-rows:4px;gap:3px;align-content:center;justify-content:center;border-radius:7px;background:rgba(12,12,14,.62);cursor:grab;opacity:0;transition:opacity .15s ease-out;touch-action:none}
.sl-grip i{display:block;width:4px;height:4px;border-radius:50%;background:rgba(255,255,255,.85)}
.sl-grip:hover{background:rgba(44,44,46,.92)}
.sl-subs:hover .sl-grip,.sl-subs.dragging .sl-grip{opacity:1}
.sl-subs.empty .sl-grip,.hide-t .sl-grip{display:none}
.sl-subs:hover{outline:1px dashed rgba(255,255,255,.28);outline-offset:6px;border-radius:.4em}
.sl-subs.dragging{transition:opacity .15s;cursor:grabbing;user-select:none;outline:1px dashed rgba(255,255,255,.6)}
.sl-subs.dragging *{cursor:grabbing!important}
@media (hover:none){.sl-grip{opacity:.8}.sl-subs:hover{outline:none}}
.m-hide .sl-subs{opacity:0;pointer-events:none}
.sl-line{max-width:100%;white-space:pre-wrap;overflow-wrap:anywhere}
.sl-line:empty{display:none}
.sl-primary{color:#fff;font-weight:600;letter-spacing:.003em;background:rgba(12,12,14,var(--shade));padding:.1em .48em .12em;border-radius:.28em;-webkit-box-decoration-break:clone;box-decoration-break:clone;text-shadow:0 1px 2px rgba(0,0,0,.55)}
.sl-primary ruby{ruby-position:over}
.sl-primary:has(rt){line-height:1.95;padding-top:.05em}
.sl-primary rt{font-size:.48em;font-weight:500;color:rgba(255,255,255,.86);letter-spacing:0;text-shadow:none;user-select:none}
.sl-roman{color:rgba(255,255,255,.82);font-size:.62em;background:rgba(12,12,14,calc(var(--shade) * .9));padding:.1em .55em;border-radius:.3em}
.sl-secondary{color:#e5e5ea;font-size:max(12.5px,var(--fs2));font-weight:500;background:rgba(12,12,14,calc(var(--shade) * .9));padding:.1em .55em .12em;border-radius:.3em;-webkit-box-decoration-break:clone;box-decoration-break:clone;transition:filter .15s}
.no-shade .sl-primary,.no-shade .sl-roman,.no-shade .sl-secondary{background:none;text-shadow:0 0 2px #000,0 0 4px rgba(0,0,0,.9),0 1px 2px #000}
.hide-t .sl-primary,.hide-t .sl-roman,.hold-sec .sl-primary,.hold-sec .sl-roman{display:none}
.hide-s .sl-secondary{display:none}
.hold-sec.hide-s .sl-secondary{display:block}
.tr-blur .sl-secondary{filter:blur(.32em)}
.tr-blur .sl-secondary:hover,.hold-sec .sl-secondary{filter:none}
.tr-hide .sl-secondary{display:none}
.hold-sec.tr-hide .sl-secondary{display:block}
.p-blur .sl-primary{filter:blur(.3em);transition:filter .15s}
.p-blur .sl-subs:hover .sl-primary{filter:none}
.small .sl-subs{max-width:96%}

/* word translations under words (settings.wordGlosses; glossPosition 'above' puts them over); furigana stays inside the word */
.w.has-gl{display:inline-flex;flex-direction:column;align-items:center;vertical-align:baseline;line-height:1.2;text-decoration:none !important}
.gl{font-size:max(11px,.44em);font-weight:500;line-height:1.15;color:rgba(235,235,245,.78);letter-spacing:0;text-shadow:none;max-width:10em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;margin-top:.1em;user-select:none}
/* the word first, its translation after it: the words share one baseline, whether or not they have
   a reading (furigana, pinyin) over them */
.sl-primary:not(.gl-above) .has-gl>.wt{order:-1}
.sl-primary.glossed{padding-bottom:.16em}
/* glossPosition 'above' */
.sl-primary.gl-above .w.has-gl{flex-direction:column;vertical-align:bottom}
.sl-primary.gl-above .gl{margin:.3em 0 .08em}
.sl-primary.glossed.gl-above{padding-top:.16em;padding-bottom:0}
.w.has-gl .wt{text-decoration-thickness:.09em;text-underline-offset:.2em}
.xp.has-gl{display:inline-flex;flex-direction:column;align-items:center;vertical-align:baseline;line-height:1.2}
.xp.has-gl>.gl{cursor:pointer;pointer-events:auto;align-self:stretch;max-width:14em;text-align:center;border-top:1px solid rgba(235,235,245,.32);padding-top:.06em}
.sl-primary.gl-above .xp.has-gl{flex-direction:column;vertical-align:bottom}
.sl-primary.gl-above .xp.has-gl>.gl{border-top:0;border-bottom:1px solid rgba(235,235,245,.32);padding:0 0 .06em}

/* bookmark button beside the line: shows on hover (and stays, dimmed, on a bookmarked line) */
.sl-bm{position:absolute;left:100%;top:calc(.81em - 14px);height:28px;padding-left:8px;display:flex;align-items:center;opacity:0;transition:opacity .15s ease-out;font-size:inherit;line-height:1}
.sl-bm .c{width:28px;height:28px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(12,12,14,.62);color:rgba(255,255,255,.9)}
.sl-bm:hover .c{background:rgba(44,44,46,.92);color:#fff}
.sl-bm.on .c{color:var(--sl-accent,#0a84ff)}
.sl-subs:hover .sl-bm{opacity:1}
.sl-bm.on{opacity:.6}
.sl-bm:focus-visible{opacity:1;outline:none}
.sl-bm:focus-visible .c{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:1px}
.sl-subs.empty .sl-bm,.hide-t .sl-bm,.hold-sec .sl-bm{display:none}
/* a stop that plays on by itself: the wait runs out under the line */
.sl-wait{display:block;align-self:stretch;height:2px;margin-top:.1em;border-radius:1px;background:rgba(255,255,255,.6);transform-origin:left center}
.sl-wait[hidden]{display:none}
@keyframes sl-wait{from{transform:scaleX(1)}to{transform:scaleX(0)}}
/* loop this line: beside the bookmark button; stays on screen (blue, with the pass count) while looping */
.sl-lp{position:absolute;left:calc(100% + 36px);top:calc(.81em - 14px);height:28px;padding-left:8px;display:flex;align-items:center;opacity:0;transition:opacity .15s ease-out;font-size:inherit;line-height:1}
.sl-lp .c{min-width:28px;height:28px;padding:0 7px;box-sizing:border-box;gap:3px;border-radius:14px;display:flex;align-items:center;justify-content:center;background:rgba(12,12,14,.62);color:rgba(255,255,255,.9)}
.sl-lp .n{font:600 12px/1 ${UI};font-variant-numeric:tabular-nums}
.sl-lp .n:empty{display:none}
.sl-lp:hover .c{background:rgba(44,44,46,.92);color:#fff}
.sl-subs:hover .sl-lp,.sl-lp.on{opacity:1}
.sl-lp.on .c{color:var(--sl-accent,#0a84ff)}
.sl-lp:focus-visible{opacity:1;outline:none}
.sl-lp:focus-visible .c{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:1px}
.sl-subs.empty .sl-lp,.hide-t .sl-lp{display:none}
@media (hover:none){.sl-lp{opacity:.8}}
.no-bm .sl-lp{left:100%}
.sl-dt{position:absolute;left:calc(100% + 72px);top:calc(.81em - 14px);height:28px;padding-left:8px;display:flex;align-items:center;opacity:0;transition:opacity .15s ease-out;font-size:inherit;line-height:1}
.sl-dt .c{width:28px;height:28px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(12,12,14,.62);color:rgba(255,255,255,.9)}
.sl-dt:hover .c{background:rgba(44,44,46,.92);color:#fff}
.sl-subs:hover .sl-dt{opacity:1}
.sl-dt:focus-visible{opacity:1;outline:none}
.sl-dt:focus-visible .c{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:1px}
.sl-subs.empty .sl-dt,.hide-t .sl-dt,.sl-stage.looping .sl-dt,.sl-stage.dictating .sl-dt{display:none}
.no-bm .sl-dt{left:calc(100% + 36px)}
@media (hover:none){.sl-dt{opacity:.8}}
.sl-sh{position:absolute;left:calc(100% + 108px);top:calc(.81em - 14px);height:28px;padding-left:8px;display:flex;align-items:center;opacity:0;transition:opacity .15s ease-out;font-size:inherit;line-height:1}
.sl-sh .c{width:28px;height:28px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(12,12,14,.62);color:rgba(255,255,255,.9)}
.sl-sh:hover .c{background:rgba(44,44,46,.92);color:#fff}
.sl-subs:hover .sl-sh{opacity:1}
.sl-sh:focus-visible{opacity:1;outline:none}
.sl-sh:focus-visible .c{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:1px}
.sl-subs.empty .sl-sh,.hide-t .sl-sh,.sl-stage.looping .sl-sh,.sl-stage.dictating .sl-sh,.sl-stage.shadowing .sl-sh,.sl-stage.shadowing .sl-dt,.sl-stage.shadowing .sl-lp{display:none}
.no-bm .sl-sh{left:calc(100% + 72px)}
@media (hover:none){.sl-sh{opacity:.8}}
/* a live stream's line, heard again over the stream: in the place of dictation and shadowing, which need to wind back */
.sl-rp{position:absolute;left:calc(100% + 72px);top:calc(.81em - 14px);height:28px;padding-left:8px;display:none;align-items:center;opacity:0;transition:opacity .15s ease-out;font-size:inherit;line-height:1}
.sl-rp .c{width:28px;height:28px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(12,12,14,.62);color:rgba(255,255,255,.9)}
.sl-rp:hover .c{background:rgba(44,44,46,.92);color:#fff}
.air .sl-rp{display:flex}
.air .sl-dt,.air .sl-sh,.sl-subs.empty .sl-rp,.hide-t .sl-rp{display:none}
.sl-subs:hover .sl-rp,.sl-rp.on{opacity:1}
.sl-rp.on .c{color:var(--sl-accent,#0a84ff)}
.sl-rp:focus-visible{opacity:1;outline:none}
.sl-rp:focus-visible .c{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:1px}
.no-bm .sl-rp{left:calc(100% + 36px)}
@media (hover:none){.sl-rp{opacity:.8}}
/* narrow players: above the line's right end instead of beside it (no room at the side) */
.small .sl-bm{left:auto;right:0;top:auto;bottom:100%;padding:0 0 4px}
.small .sl-lp{left:auto;right:34px;top:auto;bottom:100%;padding:0 0 4px}
.small .sl-rp{left:auto;right:68px;top:auto;bottom:100%;padding:0 0 4px}
.small .sl-bm .c{width:26px;height:26px}
@media (hover:none){.sl-bm{opacity:.8}}

.w{cursor:pointer;border-radius:.18em;text-decoration-thickness:.09em;text-underline-offset:.2em;transition:background-color .1s}
.w:hover{background:rgba(255,255,255,.2)}
/* grammatical gender (settings.genderColors); status colours below win where both colour text */
.gender .w.g-m{color:#9ccbff}
.gender .w.g-f{color:#ffa3c2}
.gender .w.g-n{color:#d8d8de}
.hl-underline .w.st-new:not(.has-gl),.hl-underline .w.st-new .wt{text-decoration-line:underline;text-decoration-color:var(--sl-new,#4ea1ff)}
.hl-underline .w.st-learning:not(.has-gl),.hl-underline .w.st-learning .wt{text-decoration-line:underline;text-decoration-color:var(--sl-learning,#ffb02e)}
.hl-text .w.st-new{color:var(--sl-new,#4ea1ff)}
.hl-text .w.st-learning{color:var(--sl-learning,#ffb02e)}
.hl-background .w.st-new{background:color-mix(in srgb,var(--sl-new,#4ea1ff) 38%,transparent)}
.hl-background .w.st-learning{background:color-mix(in srgb,var(--sl-learning,#ffb02e) 38%,transparent)}
.hl-text .w .gl,.hl-background .w .gl{color:rgba(235,235,245,.78)}

/* ---------- corner button: top right of the picture, only while the pointer moves over it ---------- */
.sl-corner{position:absolute;top:12px;right:12px;width:34px;height:34px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(28,28,30,.74);color:#f2f2f7;border:1px solid rgba(255,255,255,.1);pointer-events:auto;opacity:0;visibility:hidden;transition:opacity .2s ease-out,visibility 0s linear .2s,background-color .12s}
.corner-on .sl-corner{opacity:1;visibility:visible;transition-delay:0s}
.sl-corner:hover{background:rgba(58,58,60,.94);color:#fff}
.sheet-on .sl-corner{background:var(--sl-accent,#0a84ff);border-color:transparent;color:#fff}
.no-corner .sl-corner{display:none}
.tiny .sl-corner{top:8px;right:8px;width:30px;height:30px}
.sl-modechip{position:absolute;top:16px;left:50%;transform:translate(-50%,-4px);max-width:min(440px,80%);display:flex;flex-direction:column;align-items:center;gap:2px;padding:8px 16px 9px;border-radius:14px;background:rgba(28,28,30,.9);color:#f2f2f7;font:13px/1.35 ${UI};text-align:center;opacity:0;transition:opacity .18s,transform .18s;pointer-events:none}
.sl-modechip b{font-size:15px;font-weight:600}
.sl-modechip span{color:#aeaeb2}
.small .sl-modechip span{display:none}
.sl-modechip.show{opacity:1;transform:translate(-50%,0)}

/* ---------- optional toolbar (settings.toolbar 'auto' | 'always'): bottom-left, above the site's controls ---------- */
.sl-top{position:absolute;top:10px;left:max(12px,var(--tb-l,0px));right:max(12px,var(--tb-r,0px));display:flex;justify-content:center;pointer-events:none;font:500 12.5px/1 ${UI};color:#f2f2f7}
.tb{display:flex;align-items:center;gap:2px;width:100%;max-width:1040px;min-width:0;padding:4px 6px;border-radius:12px;background:rgba(28,28,30,.8);border:1px solid rgba(255,255,255,.08);-webkit-backdrop-filter:saturate(1.4) blur(12px);backdrop-filter:saturate(1.4) blur(12px);overflow-x:auto;scrollbar-width:none;visibility:hidden;opacity:0;transform:translateY(-4px);transition:opacity .16s ease-out,transform .16s ease-out,visibility 0s linear .16s}
.tb::-webkit-scrollbar{display:none}
.tb-top.bar-on .tb{pointer-events:auto;visibility:visible;opacity:1;transform:none;transition-delay:0s}
.tb-folded .tb,.tb-hidden .sl-top{display:none}
.tbb{height:30px;min-width:30px;display:inline-flex;align-items:center;justify-content:center;gap:8px;border-radius:8px;color:#e5e5ea;white-space:nowrap;flex:none}
.tbb:hover{background:rgba(255,255,255,.12);color:#fff}
.tbb.on{color:var(--sl-accent,#0a84ff);background:color-mix(in srgb,var(--sl-accent,#0a84ff) 16%,transparent)}
.tbb.lang{padding:0 4px 0 3px;gap:3px;color:#8e8e93}
.tbb.lang:hover,.tbb[aria-expanded=true]{color:#fff;background:rgba(255,255,255,.12)}
.bmgrp{display:inline-flex;align-items:center;flex:none}
.no-bm .bmgrp,.no-bm .sl-bm{display:none}
.tbb.bmc{min-width:0;padding:0 6px 0 2px;gap:2px;margin-left:-2px;color:#aeaeb2;font-variant-numeric:tabular-nums;font-weight:600}
.tpop{position:absolute;z-index:4;top:44px;left:0;width:min(340px,100%);display:flex;flex-direction:column;pointer-events:auto;background:#1c1c1e;color:#f2f2f7;border:1px solid rgba(255,255,255,.1);border-radius:12px;box-shadow:0 12px 32px rgba(0,0,0,.4);overflow:hidden;font:13px/1.35 ${UI}}
.tpop[data-kind=bm]{width:min(400px,100%)}
.tpop .pdesc{margin:0;padding:6px 8px 6px;color:#8e8e93;font-size:12px}
.tpop .psw{padding:6px 8px;border-radius:8px;gap:12px}
.tpop .psw:hover{background:rgba(255,255,255,.06)}
.tpop .psw.sub{padding-left:20px}
.tpop .psw input:focus-visible+.tg{outline-offset:1px}
.tpop .phead{display:flex;align-items:center;gap:8px;padding:10px 12px;border-bottom:1px solid rgba(255,255,255,.08)}
.tpop .phead b{font-weight:600;flex:1}
.tpop .phead .cnt{color:#8e8e93;font-variant-numeric:tabular-nums}
.tpop input{flex:1;min-width:0;height:30px;padding:0 10px;border-radius:8px;border:1px solid rgba(255,255,255,.12);background:rgba(255,255,255,.06);color:#f2f2f7;font:inherit;outline:none}
.tpop input:focus{border-color:var(--sl-accent,#0a84ff)}
.tpop .plist{flex:1;min-height:0;overflow-y:auto;padding:4px;overscroll-behavior:contain}
.tpop h4{margin:8px 8px 4px;font:600 11.5px/1.2 ${UI};color:#8e8e93}
.tpop .pi{display:flex;align-items:center;gap:10px;width:100%;padding:6px 8px;border-radius:8px;text-align:left}
.tpop .pi:hover,.tpop .pi:focus-visible{background:rgba(255,255,255,.08)}
.tpop .pi .nm{flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tpop .pi .nm small{margin-left:6px;color:#8e8e93;font-size:12px}
.tpop .pi .note{color:#8e8e93;font-size:12px;font-variant-numeric:tabular-nums}
.tpop .pi.on{color:#64b4ff}
.tpop .pi .ck{color:var(--sl-accent,#0a84ff);display:flex}
.tpop .mk .mi{width:22px;display:flex;justify-content:center;color:#aeaeb2}
.tpop .mk .nm{white-space:normal}
.tpop .mks{margin:0;padding:0 8px 6px 46px;color:#8e8e93;font-size:12px;line-height:1.35}
.tpop .mks.bad{color:#ff9f0a}
.sl-primary .draft,.sl-secondary .draft{opacity:.72}
.sl-primary .draft{display:inline-block;text-align:start;min-width:min(100%,var(--dw,0em))}
/* who speaks (settings.madeVoices): shape and colour */
.vo{display:inline-block;width:.42em;height:.42em;margin:0 .34em 0 0;vertical-align:.14em;fill:#7cc4ff}
.vo.v1{fill:#ffc46b}.vo.v2{fill:#b9a4ff}.vo.v3{fill:#7fe0b0}
/* correct a line made from the sound; on a live one there is nothing to loop, type or say again */
.sl-fx{position:absolute;left:calc(100% + 144px);top:calc(.81em - 14px);height:28px;padding-left:8px;display:none;align-items:center;opacity:0;transition:opacity .15s ease-out;font-size:inherit;line-height:1}
.sl-fx .c{width:28px;height:28px;border-radius:50%;display:flex;align-items:center;justify-content:center;background:rgba(12,12,14,.62);color:rgba(255,255,255,.9)}
.sl-fx:hover .c{background:rgba(44,44,46,.92);color:#fff}
.made .sl-fx{display:flex}
.made-live .sl-fx{left:calc(100% + 108px)}
.made-live .sl-dt,.made-live .sl-sh{display:none}
.no-bm .sl-fx{left:calc(100% + 108px)}
.no-bm.made-live .sl-fx{left:calc(100% + 72px)}
.sl-subs:hover .sl-fx{opacity:1}
.sl-fx:focus-visible{opacity:1;outline:none}
.sl-fx:focus-visible .c{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:1px}
.sl-subs.empty .sl-fx,.hide-t .sl-fx,.looping .sl-fx,.dictating .sl-fx,.shadowing .sl-fx{display:none}
.small .sl-fx{left:auto;right:68px;top:auto;bottom:100%;padding:0 0 4px}
.small.made-live .sl-fx{left:auto;right:102px}
@media (hover:none){.sl-fx{opacity:.8}}
.tpop .flag{--s:22px}
.tpop .empty{margin:0;padding:14px 10px;color:#8e8e93}
.tpop .bi{display:flex;align-items:flex-start;border-radius:8px}
.tpop .bi:hover{background:rgba(255,255,255,.06)}
.tpop .bgo{flex:1;min-width:0;display:flex;gap:10px;padding:7px 4px 7px 8px;text-align:left}
.tpop .bt{flex:none;min-width:38px;color:#64b4ff;font-variant-numeric:tabular-nums;font-weight:600}
.tpop .bx{min-width:0;display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden}
.tpop .bx small{display:block;margin-top:2px;color:#8e8e93;font-size:12px}
.tpop .bdel{flex:none;width:28px;height:28px;margin:3px 2px;display:flex;align-items:center;justify-content:center;border-radius:7px;color:#8e8e93;opacity:0}
.tpop .bi:hover .bdel,.tpop .bdel:focus-visible{opacity:1}
.tpop .bdel:hover{background:rgba(255,255,255,.12);color:#fff}
.tpop .pfoot{display:flex;align-items:center;gap:8px;padding:8px 12px;border-top:1px solid rgba(255,255,255,.08);color:#8e8e93;font-size:12px}
.tpop .pfoot span{flex:1}
.tpop .plink{color:#64b4ff;font-weight:500;padding:4px 6px;border-radius:6px}
.tpop .plink:hover{background:color-mix(in srgb,var(--sl-accent,#0a84ff) 16%,transparent)}
.tpop[data-kind=bm] .pfoot{justify-content:space-between}
@media (hover:none){.tpop .bdel{opacity:1}}
.tbb.lang.tab .fl{position:relative}
.tbb.lang.tab .fl::after{content:"";position:absolute;right:-2px;bottom:-2px;width:7px;height:7px;border-radius:50%;background:var(--sl-accent,#0a84ff);border:1.5px solid #1c1c1e}
.tpop .pi.back{margin-bottom:4px;background:rgba(255,255,255,.06)}
.tpop .pi.back .nm small{display:block;margin-left:0}
.tbb.lang.warn .flag{box-shadow:0 0 0 2px #ffd60a}
.tbb[data-mode=blur] .ico{filter:blur(.6px)}
.tbb[data-mode=hide],.tbb[data-act=subs][data-on=false]{opacity:.55}
.tbb.comp{padding:0 8px;gap:6px}
.tbb.comp.lv{padding-left:7px}
.tpop .ph4{display:flex;align-items:center;justify-content:space-between;gap:8px;margin:8px 8px 4px}
.tpop .ph4 h4{margin:0}
.tpop .pseg{display:inline-flex;padding:2px;border-radius:8px;background:rgba(255,255,255,.08)}
.tpop .pseg button{height:22px;padding:0 8px;border-radius:6px;font-size:11.5px;font-weight:500;color:#aeaeb2}
.tpop .pseg button.on{background:rgba(255,255,255,.2);color:#fff}
.tpop .pseg button:focus-visible{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:0}
.tstat{color:#aeaeb2;white-space:nowrap;flex:none;font-variant-numeric:tabular-nums}
.tstat b{color:#f2f2f7;font-weight:600}
.tbb.tstat{padding:0 8px;gap:0;white-space:pre}
.tbb.tstat:hover,.tbb.tstat:hover b{color:#fff}
.lvl{padding:4px 8px;border-radius:999px;font-weight:600;font-size:11.5px;background:rgba(255,255,255,.12);color:#f2f2f7}
.lvl[data-lv=easy]{background:rgba(48,209,88,.2);color:#30d158}
.lvl[data-lv=ok]{background:color-mix(in srgb,var(--sl-accent,#0a84ff) 20%,transparent);color:#64b4ff}
.lvl[data-lv=mid]{background:rgba(255,159,10,.2);color:#ff9f0a}
.lvl[data-lv=hard]{background:rgba(255,69,58,.2);color:#ff6961}
.tdiv{width:1px;height:18px;margin:0 4px;background:rgba(255,255,255,.14);flex:none}
.sl-top .flag{--s:22px;position:relative;display:inline-flex;align-items:center;justify-content:center;width:var(--s);height:var(--s);border-radius:50%;overflow:hidden;flex:none;background:#3a3a3c;box-shadow:inset 0 0 0 1px rgba(255,255,255,.12)}
.sl-top .flag .fe{font-size:calc(var(--s) * 2.05);line-height:1;font-family:"Apple Color Emoji","Segoe UI Emoji","Noto Color Emoji",sans-serif;transform:translateY(.045em)}
.sl-top .flag.code{font-size:calc(var(--s) * .36);font-weight:700;letter-spacing:.02em;color:#e5e5ea}
.sl-top .flag.code.c3{font-size:calc(var(--s) * .3)}
.sl-tab{position:absolute;top:-10px;left:50%;display:none;align-items:center;gap:4px;height:28px;padding:6px 8px 0 6px;border-radius:0 0 10px 10px;background:rgba(28,28,30,.8);border:1px solid rgba(255,255,255,.08);border-top:0;color:#aeaeb2;-webkit-backdrop-filter:saturate(1.4) blur(12px);backdrop-filter:saturate(1.4) blur(12px);visibility:hidden;opacity:0;transform:translate(-50%,-4px);transition:opacity .16s ease-out,transform .16s ease-out,visibility 0s linear .16s}
.sl-tab .flag{--s:18px}
.sl-tab:hover{color:#fff;background:rgba(44,44,46,.92)}
.tb-folded .sl-tab{display:inline-flex}
.tb-folded.bar-on .sl-tab{pointer-events:auto;visibility:visible;opacity:1;transform:translate(-50%,0);transition-delay:0s}
.tb-top .sl-corner,.tb-folded .sl-corner{display:none}
/* Subling's on/off switch, top right of the picture; it stays there while Subling is off (player.js
   OffTab). The bar is centred in the room left of it. */
.sl-top .tb{margin:0 auto}
.sl-pw{display:flex;align-items:center;flex:none;height:40px;box-sizing:border-box;margin-left:auto;padding:0 8px;border-radius:12px;background:rgba(28,28,30,.8);border:1px solid rgba(255,255,255,.08);-webkit-backdrop-filter:saturate(1.4) blur(12px);backdrop-filter:saturate(1.4) blur(12px);visibility:hidden;opacity:0;transform:translateY(-4px);transition:opacity .16s ease-out,transform .16s ease-out,visibility 0s linear .16s}
.tb+.sl-pw{margin-left:8px}
.tb-folded .tb+.sl-pw{margin-left:auto}
.bar-on .sl-pw{pointer-events:auto;visibility:visible;opacity:1;transform:none;transition-delay:0s}
.site-sw .sl-pw{display:none}
.small .sl-pw{height:38px;padding:0 4px}
.small .tb+.sl-pw{margin-left:4px}
.pw{display:inline-flex;align-items:center;justify-content:center;height:30px;padding:0 4px;flex:none;border-radius:8px}
.pw .tg{width:30px;height:18px;border-radius:9px;background:#5a5a5e}
.pw .tg::after{width:14px;height:14px}
.pw[aria-checked=true] .tg{background:var(--sl-accent,#0a84ff)}
.pw[aria-checked=true] .tg::after{transform:translateX(12px)}
.pw:focus-visible .tg{outline:2px solid #fff;outline-offset:2px}
.sl-top .nm{padding:0 4px 0 6px;font-weight:600;white-space:nowrap}
/* Narrow videos (phones): the essentials stay; everything else is one tap away in the sheet. */
.small .sl-top{left:max(8px,var(--tb-l,0px));right:max(8px,var(--tb-r,0px))}
.small .tb{padding:3px 4px;gap:0}
.small .tbb.tstat{padding:0 6px}
.small .tdiv{margin:0 2px}
.small .tstat.pct,.small .comp .lvl,.small .tstat.i1n,.small [data-act=dashboard],.small [data-act=playmode],.small [data-act=addline],.small [data-act=pin]{display:none}
.tiny .tstat.known,.tiny .tb .tdiv,.tiny [data-act=cc]{display:none}
/* Wider videos whose bar has less room (the site's own buttons beside it): the same, step by step (fitBar). */
.fit1 .tstat.i1n,.fit2 .tstat.pct,.fit3 .comp .lvl,.fit3 [data-act=dashboard],.fit3 [data-act=playmode],.fit3 [data-act=addline],.fit3 [data-act=pin],.fit4 .tstat.known,.fit4 .tb .tdiv{display:none}
.div{width:1px;height:14px;background:rgba(255,255,255,.14);margin:0 3px;flex:none}

select{width:100%;height:30px;border-radius:8px;background:#2c2c2e;color:#f2f2f7;border:1px solid rgba(255,255,255,.12);padding:0 8px;font:inherit;font-size:13px}

.sl-hint{position:absolute;left:50%;top:14%;transform:translateX(-50%);max-width:80%;padding:8px 14px;border-radius:10px;background:rgba(28,28,30,.92);color:#f2f2f7;font:13px/1.4 ${UI};text-align:center}
.sl-note{position:absolute;left:50%;top:14px;transform:translateX(-50%);max-width:min(560px,86%);display:flex;align-items:center;gap:10px;padding:8px 8px 8px 14px;border-radius:10px;background:rgba(28,28,30,.92);border:1px solid rgba(255,255,255,.1);color:#f2f2f7;font:13px/1.4 ${UI};pointer-events:auto}
.sl-note{flex-wrap:wrap;row-gap:6px;padding-right:42px}
.tb-top .sl-note{top:58px}
.tb-folded .sl-note{top:30px}
.sl-note .nx{position:absolute;top:6px;right:6px}
.sl-note .nt{flex:1 1 220px;min-width:0}
.sl-note .nb{flex:none;height:28px;padding:0 11px;border-radius:7px;background:#2c2c2e;color:#f2f2f7;font:500 12px/1 ${UI};white-space:nowrap;cursor:pointer}
.sl-note .nb:hover{background:#3a3a3c}
.sl-note .nx{flex:none;width:28px;height:28px;border-radius:7px;display:grid;place-items:center;color:#aeaeb2;cursor:pointer}
.sl-note .nx:hover{background:#2c2c2e;color:#f2f2f7}
.sl-stage.dictating .sl-primary,.sl-stage.dictating .sl-roman,.sl-stage.dictating .sl-bm,.sl-stage.dictating .sl-lp{display:none}
.sl-dict{pointer-events:auto;width:min(620px,80vw);box-sizing:border-box;margin-top:.2em;padding:10px;border-radius:12px;background:#1c1c1e;border:1px solid rgba(255,255,255,.1);color:#f2f2f7;font:13px/1.4 ${UI};text-align:left}
.sl-dict[hidden]{display:none}
.sl-dict .din{width:100%;box-sizing:border-box;height:42px;padding:0 12px;border-radius:8px;border:1px solid rgba(255,255,255,.14);background:#2c2c2e;color:#fff;font:500 18px/1 ${UI};outline:none}
.sl-dict .din:focus{border-color:var(--sl-accent,#0a84ff)}
.sl-dict .din[readonly]{opacity:.7}
.sl-dict .dres:empty{display:none}
.sl-dict .dres{margin-top:10px}
.sl-dict .dline{font:500 18px/1.5 ${UI}}
.sl-dict .dw{border-radius:4px;padding:0 2px}
.sl-dict .dw.ok{color:#fff}
.sl-dict .dw.near{color:var(--sl-learning,#ffb02e);text-decoration:underline dotted 2px;text-underline-offset:4px}
.sl-dict .dw.close{color:var(--sl-learning,#ffb02e);text-decoration:underline wavy 1.5px;text-underline-offset:4px}
.sl-dict .dw.miss{color:#ff6961;text-decoration:underline 2px;text-underline-offset:4px}
.sl-dict .dw.extra{color:#8e8e93;text-decoration:line-through}
.sl-dict .shst{font:600 15px/1.3 ${UI};color:#f2f2f7;display:flex;align-items:center;gap:8px}
.sl-dict .shst.rec::before{content:"";width:9px;height:9px;border-radius:50%;background:#ff453a;flex:none}
.sl-dict .shm{margin-top:8px;height:4px;border-radius:2px;background:rgba(255,255,255,.12);overflow:hidden}
.sl-dict .shm[hidden]{display:none}
.sl-dict .shm i{display:block;height:100%;width:0;background:var(--sl-accent,#0a84ff)}
.sl-dict .dscore{margin-top:4px;color:#aeaeb2;font-size:12.5px}
.sl-dict .dscore.good{color:var(--sl-known,#30d158)}
.sl-dict .dbar{display:flex;align-items:center;gap:6px;margin-top:8px;flex-wrap:wrap}
.sl-dict .dbar .sp{flex:1}
.sl-dict .dhint{color:#8e8e93;font-size:12px}
.sl-dict .db{height:30px;padding:0 10px;border-radius:7px;background:#2c2c2e;color:#f2f2f7;display:inline-flex;align-items:center;gap:5px;font:500 12.5px/1 ${UI};cursor:pointer}
.sl-dict .db:hover{background:#3a3a3c}
.sl-dict .db[hidden]{display:none}
.sl-dict .db.on{color:var(--sl-accent,#0a84ff)}
.sl-dict .db:disabled{opacity:.5;cursor:default}
.sl-dict .db.pri{background:var(--sl-accent,#0a84ff);color:#fff}
.sl-dict .db.x{width:30px;padding:0;justify-content:center;color:#aeaeb2}
.sl-dict button:focus-visible{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:2px}
@media (max-width:640px){.sl-dict .dhint{display:none}}
.sl-recap{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);width:min(420px,calc(100% - 32px));max-height:calc(100% - 32px);overflow:auto;box-sizing:border-box;padding:14px 16px 16px;border-radius:14px;background:#1c1c1e;border:1px solid rgba(255,255,255,.1);box-shadow:0 18px 44px rgba(0,0,0,.45);color:#f2f2f7;font:13px/1.4 ${UI};pointer-events:auto;text-align:left}
.sl-recap[hidden]{display:none}
.sl-recap .rh{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:10px}
.sl-recap .rh strong{font:600 15px/1.2 ${UI}}
.sl-recap .rh .ib{width:28px;height:28px;border-radius:7px;display:grid;place-items:center;color:#aeaeb2;cursor:pointer}
.sl-recap .rh .ib:hover{background:#2c2c2e;color:#f2f2f7}
.sl-recap .rs{display:grid;grid-template-columns:repeat(4,1fr);gap:1px;border-radius:10px;overflow:hidden;background:rgba(255,255,255,.08);margin-bottom:12px}
.sl-recap .rn{background:#2c2c2e;padding:9px 8px;display:flex;flex-direction:column;gap:2px;min-width:0}
.sl-recap .rn b{font:600 19px/1.1 ${UI};font-variant-numeric:tabular-nums}
.sl-recap .rn span{font-size:11.5px;color:#aeaeb2;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.sl-recap .rw{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:14px;max-height:132px;overflow:auto}
.sl-recap .rwd{height:28px;padding:0 10px;border-radius:14px;background:#2c2c2e;color:#f2f2f7;font:500 13px/1 ${UI};cursor:pointer;border:1px solid transparent}
.sl-recap .rwd:hover{background:#3a3a3c}
.sl-recap .rwd.st-new{border-color:color-mix(in srgb,var(--sl-new,#4ea1ff) 70%,transparent)}
.sl-recap .rwd.st-learning{border-color:color-mix(in srgb,var(--sl-learning,#ffb02e) 70%,transparent)}
.sl-recap .rwd.st-known{border-color:color-mix(in srgb,var(--sl-known,#30d158) 70%,transparent)}
.sl-recap .rwd i{margin-left:5px;font-style:normal;font-size:11.5px;color:#8e8e93;font-variant-numeric:tabular-nums}
.sl-recap h5{margin:0 0 6px;font:500 12px/1.2 ${UI};color:#aeaeb2}
.sl-recap .rwd.st-ignored{color:#8e8e93}
.sl-recap .rk{margin:-2px 0 14px;color:#aeaeb2}
.sl-recap .rk b{color:#f2f2f7;font-weight:600;font-variant-numeric:tabular-nums}
.sl-recap .rk .up{color:var(--sl-known,#30d158)}
.sl-recap .rk[hidden]{display:none}
.sl-recap .rp{margin:0 0 14px;color:#aeaeb2}
.sl-recap .ra{display:flex;gap:8px;flex-wrap:wrap}
.sl-recap .rb{height:32px;padding:0 14px;border-radius:8px;background:#2c2c2e;color:#f2f2f7;font:500 13px/1 ${UI};cursor:pointer}
.sl-recap .rb:hover{background:#3a3a3c}
.sl-recap .rb.pri{background:var(--sl-accent,#0a84ff);color:#fff}
.sl-recap .rb.pri:hover{filter:brightness(1.08)}
.sl-recap button:focus-visible{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:2px}
.sl-drop{position:absolute;inset:12px;border:2px dashed rgba(255,255,255,.7);border-radius:16px;display:flex;align-items:center;justify-content:center;color:#fff;background:rgba(0,0,0,.55);font:600 18px ${UI}}

/* ---------- shared controls ---------- */
.btn{display:inline-flex;align-items:center;gap:6px;height:34px;padding:0 12px;border-radius:9px;background:#2c2c2e;color:#f2f2f7;font-weight:500;font-size:13px;border:1px solid rgba(255,255,255,.08);white-space:nowrap}
.btn:hover{background:#3a3a3c}
.btn.primary{background:var(--sl-accent,#0a84ff);color:#fff;border-color:transparent}
.btn.primary:hover{background:#2491ff}
.btn:disabled{opacity:.6;cursor:default}
.btn.sm{height:30px;padding:0 10px;font-size:12.5px}
.btn kbd{font:600 11px ${UI};opacity:.75;border:1px solid rgba(255,255,255,.35);border-radius:4px;padding:0 4px;margin-left:2px}
.ib{width:30px;height:30px;display:inline-flex;align-items:center;justify-content:center;border-radius:8px;color:#d1d1d6;flex:none}
.ib:hover{background:rgba(255,255,255,.1);color:#fff}
.ib.sm{width:28px;height:28px;border-radius:7px}
.ib.xs{width:28px;height:28px;border-radius:7px;display:inline-flex;vertical-align:middle}

/* ---------- video settings sheet ---------- */
.sl-sheet{position:fixed;top:12px;right:12px;bottom:12px;width:min(360px,calc(100vw - 24px));pointer-events:auto;display:flex;flex-direction:column;background:#1c1c1e;color:#f2f2f7;border:1px solid rgba(255,255,255,.1);border-radius:14px;box-shadow:0 18px 44px rgba(0,0,0,.45);font:13px/1.4 ${UI};overflow:hidden}
.sl-sheet:focus{outline:none}
.sh-h{display:flex;align-items:flex-start;gap:8px;padding:14px 10px 10px 16px;border-bottom:1px solid rgba(255,255,255,.08)}
.sh-t{flex:1;min-width:0;display:flex;flex-direction:column;gap:2px}
.sh-t strong{font-size:15px;font-weight:600}
.sh-sub{font-size:12px;color:#8e8e93;font-variant-numeric:tabular-nums;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.sh-body{flex:1;overflow-y:auto;overscroll-behavior:contain;padding:0 14px 14px;scrollbar-width:thin}
.sh-body section{padding:12px 2px 8px;border-top:1px solid rgba(255,255,255,.08)}
.sh-body section:first-child{border-top:0}
.sh-body h3{margin:0 0 8px;font-size:12px;font-weight:600;color:#8e8e93;letter-spacing:0}
.modes{display:grid;grid-template-columns:1fr 1fr;gap:6px}
.mode{text-align:left;padding:8px 10px 9px;border-radius:10px;background:#2c2c2e;border:1px solid transparent;display:flex;flex-direction:column;gap:2px;min-height:58px}
.mode:hover{background:#3a3a3c}
.mode .mn{font-weight:600;font-size:12.5px;color:#f2f2f7}
.mode .md{font-size:11px;line-height:1.3;color:#98989f}
.mode[aria-checked=true]{border-color:var(--sl-accent,#0a84ff);background:color-mix(in srgb,var(--sl-accent,#0a84ff) 16%,transparent)}
.custom{margin-top:8px;padding:4px 10px;border-radius:10px;background:#242426}
.sl-sheet .row{display:flex;align-items:center;gap:10px;padding:6px 0}
.sl-sheet .row .lb{flex:1;min-width:0}
.sl-sheet .row select{width:auto;min-width:96px}
.sl-sheet .row .seg{flex:none}
.lb{font-size:13px;color:#f2f2f7}
.sw{position:relative;display:flex;align-items:center;gap:10px;padding:7px 0;cursor:pointer}
.sw .sl{flex:1;min-width:0;display:flex;flex-direction:column;gap:1px}
.sw .ds{font-size:11.5px;color:#8e8e93}
.sw.sub{padding-left:14px}
.sw input{position:absolute;opacity:0;width:1px;height:1px;pointer-events:none}
.tg{width:36px;height:22px;border-radius:11px;background:#48484a;position:relative;flex:none;transition:background-color .15s}
.tg::after{content:"";position:absolute;left:2px;top:2px;width:18px;height:18px;border-radius:50%;background:#fff;transition:transform .15s}
.sw input:checked+.tg{background:var(--sl-accent,#0a84ff)}
.sw input:checked+.tg::after{transform:translateX(14px)}
.sw input:focus-visible+.tg{outline:2px solid var(--sl-accent,#0a84ff);outline-offset:2px}
.dim{opacity:.45}
.seg{display:flex;gap:2px;padding:2px;border-radius:8px;background:#2c2c2e}
.seg button{flex:1;height:26px;padding:0 8px;border-radius:6px;font-size:12px;color:#d1d1d6;white-space:nowrap}
.seg button:hover{color:#fff}
.seg button[aria-checked=true]{background:#636366;color:#fff}
.seg.sm{margin:0 0 4px 14px}
.seg.sm button{height:24px;font-size:11.5px}
.stp{display:flex;align-items:center;gap:4px;padding:3px 0}
.stp .lb{flex:1;min-width:0}
.sv{min-width:60px;text-align:center;font-variant-numeric:tabular-nums;font-size:12.5px;color:#d1d1d6}
.rng input{flex:1;min-width:0;accent-color:var(--sl-accent,#0a84ff)}
.rng .lb{flex:none;width:auto}
.fld{display:flex;flex-direction:column;gap:4px;padding:5px 0}
.fld>.lb{font-size:12px;color:#aeaeb2}
.fr{display:flex;gap:6px}
.fr select{flex:1;min-width:0}
details summary{list-style:none;cursor:pointer;display:flex;align-items:center}
details summary::-webkit-details-marker{display:none}
details summary h3{margin:0;flex:1}
details summary::after{content:"Show";font-size:12px;color:var(--sl-accent,#0a84ff)}
details[open] summary::after{content:"Hide"}
.kgrid{display:grid;grid-template-columns:auto 1fr;gap:6px 10px;align-items:center;font-size:12.5px;color:#d1d1d6;padding:10px 0 2px}
.kgrid kbd{font:600 11.5px/1.3 ${UI};min-width:24px;text-align:center;padding:2px 6px;border-radius:5px;background:#2c2c2e;border:1px solid rgba(255,255,255,.12);color:#f2f2f7;justify-self:start;white-space:nowrap}
.sl-sheet .links{display:flex;flex-wrap:wrap;gap:6px;padding:12px 2px 2px;border-top:1px solid rgba(255,255,255,.08)}

/* ---------- subtitle browser ---------- */
.sl-panel{position:fixed;top:0;right:0;bottom:0;width:min(380px,92vw);pointer-events:auto;display:flex;flex-direction:column;background:#1c1c1e;color:#f2f2f7;border-left:1px solid rgba(255,255,255,.1);font:14px/1.45 ${FONT}}
/* docked beside the page (the page is pushed left); over the picture in fullscreen / narrow windows */
.sl-panel.over{box-shadow:-12px 0 32px rgba(0,0,0,.35)}
.sl-pback{position:fixed;inset:0;pointer-events:auto;background:rgba(0,0,0,.4)}
.pgrip{position:absolute;left:-3px;top:0;bottom:0;width:7px;cursor:ew-resize;z-index:3}
.pgrip:hover,.resizing .pgrip{background:color-mix(in srgb,var(--sl-accent,#0a84ff) 45%,transparent)}
.resizing{user-select:none}
.ph{display:flex;align-items:center;gap:8px;padding:12px 8px 8px 16px}
.ph strong{font-size:16px;font-weight:600}
.ptools{position:relative;padding:0 12px 10px 16px;display:flex;flex-direction:column;gap:8px;border-bottom:1px solid rgba(255,255,255,.08)}
.prow{display:flex;align-items:center;gap:6px;flex-wrap:wrap}
.search{display:flex;align-items:center;gap:6px;height:32px;padding:0 10px;border-radius:9px;background:#2c2c2e;color:#8e8e93}
.search input{flex:1;min-width:0;background:none;border:0;color:#f2f2f7;font:inherit;font-size:13px;outline:none}
.pstat{font-size:12px;color:#8e8e93;font-variant-numeric:tabular-nums;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.pfoot{flex-wrap:nowrap}
.chips{display:flex;gap:4px;flex:none}
.sl-panel .chip{height:28px;padding:0 11px;border-radius:14px;display:inline-flex;align-items:center;gap:5px;font-size:12px;font-weight:500;color:#d1d1d6;background:#2c2c2e}
.sl-panel .chip:hover{background:#3a3a3c;color:#f2f2f7}
.sl-panel .chip.on{background:var(--sl-accent,#0a84ff);color:#fff}
.sl-panel .chip .n{font-variant-numeric:tabular-nums;opacity:.8}
.sl-panel .chip .n:empty{display:none}
.pmore{position:absolute;right:12px;top:calc(100% - 4px);z-index:4;min-width:250px;padding:5px;border-radius:12px;background:#2c2c2e;border:1px solid rgba(255,255,255,.1);box-shadow:0 12px 32px rgba(0,0,0,.45);display:flex;flex-direction:column}
.sl-panel .mi{display:flex;align-items:center;gap:10px;height:32px;padding:0 10px;border-radius:7px;font-size:13px;text-align:left;color:#f2f2f7}
.sl-panel .mi:hover,.sl-panel .mi:focus-visible{background:var(--sl-accent,#0a84ff);color:#fff;outline:none}
.plist{flex:1;overflow-y:auto;padding:6px 6px 24px;overscroll-behavior:contain;scrollbar-width:thin}
.plist .whd{padding:4px 8px 8px;color:#8e8e93;font-size:12px}
.plist .wrw{display:flex;align-items:center;gap:4px;padding:3px 6px 3px 8px;border-radius:10px}
.plist .wrw:hover{background:rgba(255,255,255,.05)}
.plist .wrw .wx{flex:1;min-width:0;font-size:15px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.plist .wrw .wx .w{cursor:pointer}
.plist .wrw .wn{flex:none;min-width:34px;text-align:right;margin-right:4px;color:#8e8e93;font-size:12px;font-variant-numeric:tabular-nums}
.plist .wrw .ws{color:#8e8e93}
.plist .wrw .ws.on[data-s="1"]{color:var(--sl-learning,#ffb02e)}
.plist .wrw .ws.on[data-s="2"]{color:var(--sl-known,#30d158)}
.plist .row{position:relative;display:flex;gap:8px;padding:7px 8px;align-items:flex-start;border-radius:10px}
.plist .row:hover{background:rgba(255,255,255,.05)}
.plist .row.cur{background:color-mix(in srgb,var(--sl-accent,#0a84ff) 18%,transparent)}
.plist .row .t{color:#8e8e93;font-size:12px;font-variant-numeric:tabular-nums;padding-top:2px;min-width:40px;text-align:left;display:flex;flex-direction:column;align-items:flex-start;gap:3px}
.plist .row .t .bmi{color:var(--sl-accent,#0a84ff)}
.plist .row .t:hover{color:#64d2ff}
.plist .row .tx{flex:1;min-width:0}
.plist .row .p{font-size:15px}
.plist .row .s{font-size:12.5px;color:#aeaeb2;margin-top:1px}
/* line actions: over the row's top-right corner on hover / focus; they take no width otherwise */
.plist .row .acts{position:absolute;top:3px;right:4px;display:flex;gap:1px;padding:1px;border-radius:8px;background:#2c2c2e;box-shadow:0 1px 4px rgba(0,0,0,.35);opacity:0;pointer-events:none;transition:opacity .12s}
.plist .row:hover .acts,.plist .row .acts:focus-within{opacity:1;pointer-events:auto}
.plist .row .acts .ib{color:#d1d1d6}
.plist .row .acts .ib:hover{color:#fff;background:rgba(255,255,255,.1)}
.plist .row.bm .bmk{color:var(--sl-accent,#0a84ff)}
.plist .row.bm .t{color:var(--sl-accent,#0a84ff)}
.i1{display:inline-block;margin-left:6px;font-size:10px;font-weight:700;color:#30d158;border:1px solid rgba(48,209,88,.5);border-radius:4px;padding:0 4px;vertical-align:middle}
.plist .w{border-radius:3px}
.plist .w.st-new{text-decoration:underline 2px var(--sl-new,#4ea1ff);text-underline-offset:3px}
.plist .w.st-learning{text-decoration:underline 2px var(--sl-learning,#ffb02e);text-underline-offset:3px}
.plist .w:hover{background:rgba(255,255,255,.12)}
.empty{padding:24px 12px;color:#8e8e93;text-align:center}

/* ---------- live chat (chat.js) ---------- */
.sl-chatbtn{position:fixed;width:20px;height:20px;padding:0;border:0;border-radius:6px;display:flex;align-items:center;justify-content:center;background:#1c1c1e;color:#f2f2f7;box-shadow:0 1px 4px rgba(0,0,0,.35);pointer-events:auto;cursor:pointer}
.sl-chatbtn[hidden]{display:none}
.sl-chatbtn:hover{background:var(--sl-accent,#0a84ff);color:#fff}
.sl-chattr{position:fixed;box-sizing:border-box;padding:7px 10px;border-radius:10px;background:#1c1c1e;color:#f2f2f7;border:1px solid rgba(255,255,255,.12);box-shadow:0 8px 24px rgba(0,0,0,.4);font:400 13px/1.4 ${UI};pointer-events:auto;user-select:text;overflow-wrap:anywhere}
.sl-chattr.bad{color:#aeaeb2}

/* ---------- toast ---------- */
.sl-toast{position:fixed;left:50%;top:var(--toast-top,18px);transform:translate(-50%,-8px);opacity:0;pointer-events:none;max-width:min(520px,90vw);padding:9px 16px;border-radius:12px;background:#1c1c1e;color:#f2f2f7;border:1px solid rgba(255,255,255,.12);box-shadow:0 8px 24px rgba(0,0,0,.4);font:500 13.5px/1.4 ${UI};transition:opacity .18s,transform .18s;text-align:center}
.sl-toast.show{opacity:1;transform:translate(-50%,0)}
.sl-toast[data-kind=ok]{border-color:rgba(48,209,88,.55)}
.sl-toast[data-kind=warn]{border-color:rgba(255,159,10,.6)}
.sl-toast[data-kind=error]{border-color:rgba(255,69,58,.7)}

@media (prefers-reduced-motion:reduce){
.sl-subs,.tb,.sl-pw,.sl-tab,.sl-bm,.sl-lp,.sl-dt,.sl-sh,.sl-rp,.sl-dict .shm i,.sl-toast,.sl-secondary,.p-blur .sl-primary,.sl-corner,.sl-modechip,.tg,.tg::after{transition:none !important}
.sl-wait{animation:none !important}
}
`;
})(typeof globalThis !== 'undefined' ? globalThis : self);
