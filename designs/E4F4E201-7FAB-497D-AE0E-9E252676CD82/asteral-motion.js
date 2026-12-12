/* Asteral Motion kit: clock, helpers, timeline and checks. Replaced when the design opens; don't edit.
   Your animation lives in script.js:  motion.setup({ duration, fps, scenes });  motion.render(t => { … });  */
(function () {
  if (window.motion && window.motion.__kit) return;
  const hash = location.hash;
  const mode = hash.indexOf('motion-render') >= 0 ? 'render' : hash.startsWith('#capture') ? 'capture' : hash === '#present' ? 'present' : 'canvas';

  // ---------- math ----------
  const clamp = (v, a, b) => Math.min(b === undefined ? 1 : b, Math.max(a === undefined ? 0 : a, v));
  const lerp = (a, b, p) => a + (b - a) * p;
  const bezier = (x1, y1, x2, y2) => {
    const cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx;
    const cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by;
    const sx = u => ((ax * u + bx) * u + cx) * u, sy = u => ((ay * u + by) * u + cy) * u, dx = u => (3 * ax * u + 2 * bx) * u + cx;
    return p => {
      if (p <= 0) return 0; if (p >= 1) return 1;
      let u = p;
      for (let i = 0; i < 8; i++) { const x = sx(u) - p, d = dx(u); if (Math.abs(x) < 1e-6 || Math.abs(d) < 1e-6) break; u -= x / d; }
      if (u < 0 || u > 1 || Math.abs(sx(u) - p) > 1e-4) { let lo = 0, hi = 1; u = p; for (let i = 0; i < 40; i++) { const x = sx(u); if (Math.abs(x - p) < 1e-6) break; if (x < p) lo = u; else hi = u; u = (lo + hi) / 2; } }
      return sy(u);
    };
  };
  const spring = (o) => {
    o = o || {};
    const k = o.stiffness || 170, c = o.damping || 18, m = o.mass || 1;
    const w0 = Math.sqrt(k / m), z = c / (2 * Math.sqrt(k * m));
    const settle = Math.min(12, -Math.log(0.001) / (Math.min(z, 1) * w0));
    if (z < 1) { const wd = w0 * Math.sqrt(1 - z * z); return p => { if (p >= 1) return 1; const s = p * settle; return 1 - Math.exp(-z * w0 * s) * (Math.cos(wd * s) + (z * w0 / wd) * Math.sin(wd * s)); }; }
    return p => { if (p >= 1) return 1; const s = p * settle; return 1 - Math.exp(-w0 * s) * (1 + w0 * s); };
  };
  const bounceOut = p => { const n = 7.5625, d = 2.75; if (p < 1 / d) return n * p * p; if (p < 2 / d) return n * (p -= 1.5 / d) * p + 0.75; if (p < 2.5 / d) return n * (p -= 2.25 / d) * p + 0.9375; return n * (p -= 2.625 / d) * p + 0.984375; };
  const ease = {
    linear: p => p,
    sineIn: p => 1 - Math.cos(p * Math.PI / 2), sineOut: p => Math.sin(p * Math.PI / 2), sineInOut: p => -(Math.cos(Math.PI * p) - 1) / 2,
    quadIn: p => p * p, quadOut: p => 1 - (1 - p) * (1 - p), quadInOut: p => p < .5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2,
    cubicIn: p => p * p * p, cubicOut: p => 1 - Math.pow(1 - p, 3), cubicInOut: p => p < .5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2,
    quartIn: p => p * p * p * p, quartOut: p => 1 - Math.pow(1 - p, 4), quartInOut: p => p < .5 ? 8 * p * p * p * p : 1 - Math.pow(-2 * p + 2, 4) / 2,
    quintOut: p => 1 - Math.pow(1 - p, 5),
    expoIn: p => p === 0 ? 0 : Math.pow(2, 10 * p - 10), expoOut: p => p === 1 ? 1 : 1 - Math.pow(2, -10 * p),
    expoInOut: p => p === 0 ? 0 : p === 1 ? 1 : p < .5 ? Math.pow(2, 20 * p - 10) / 2 : (2 - Math.pow(2, -20 * p + 10)) / 2,
    circOut: p => Math.sqrt(1 - Math.pow(p - 1, 2)),
    backIn: p => 2.70158 * p * p * p - 1.70158 * p * p,
    backOut: p => 1 + 2.70158 * Math.pow(p - 1, 3) + 1.70158 * Math.pow(p - 1, 2),
    backInOut: p => { const c = 2.5949095; return p < .5 ? (Math.pow(2 * p, 2) * ((c + 1) * 2 * p - c)) / 2 : (Math.pow(2 * p - 2, 2) * ((c + 1) * (p * 2 - 2) + c) + 2) / 2; },
    elasticOut: p => p === 0 ? 0 : p === 1 ? 1 : Math.pow(2, -10 * p) * Math.sin((p * 10 - 0.75) * (2 * Math.PI) / 3) + 1,
    bounceOut,
    bezier, spring,
  };
  const E = e => typeof e === 'function' ? e : (ease[e] || ease.cubicOut);
  const progress = (t, start, dur) => dur <= 0 ? (t >= start ? 1 : 0) : clamp((t - start) / dur);
  const tween = (t, start, dur, from, to, e) => lerp(from, to, E(e)(progress(t, start, dur)));
  const track = (t, keys) => {
    if (!keys || !keys.length) return 0;
    if (t <= keys[0][0]) return keys[0][1];
    for (let i = 1; i < keys.length; i++) {
      const k = keys[i], j = keys[i - 1];
      if (t <= k[0]) return lerp(j[1], k[1], E(k[2] || 'cubicInOut')(progress(t, j[0], k[0] - j[0])));
    }
    return keys[keys.length - 1][1];
  };
  const envelope = (t, inStart, inDur, outStart, outDur, eIn, eOut) =>
    t < outStart ? E(eIn || 'cubicOut')(progress(t, inStart, inDur)) : 1 - E(eOut || 'cubicIn')(progress(t, outStart, outDur));
  const stagger = (i, each, start) => (start || 0) + i * each;
  const random = seed => { let s = (seed >>> 0) || 1; return () => { s ^= s << 13; s >>>= 0; s ^= s >> 17; s ^= s << 5; s >>>= 0; return s / 4294967296; }; };
  const hex = h => { h = String(h).replace('#', ''); if (h.length === 3) h = h.split('').map(c => c + c).join(''); const v = parseInt(h, 16); return [(v >> 16) & 255, (v >> 8) & 255, v & 255]; };
  const mixColor = (a, b, p) => { const x = hex(a), y = hex(b); return 'rgb(' + x.map((v, i) => Math.round(lerp(v, y[i], clamp(p)))).join(',') + ')'; };

  // ---------- DOM helpers ----------
  const $ = s => document.querySelector(s);
  const $$ = s => Array.from(document.querySelectorAll(s));
  const els = target => {
    if (!target) return [];
    if (typeof target === 'string') return $$(target);
    if (target.nodeType === 1) return [target];
    return Array.from(target).filter(Boolean);
  };
  const unit = (v, u) => typeof v === 'number' ? v + u : v;
  const set = (target, p) => {
    p = p || {};
    for (const el of els(target)) {
      const tf = [];
      if (p.x !== undefined || p.y !== undefined) tf.push('translate(' + unit(p.x || 0, 'px') + ',' + unit(p.y || 0, 'px') + ')');
      if (p.rotate !== undefined) tf.push('rotate(' + unit(p.rotate, 'deg') + ')');
      if (p.skewX !== undefined) tf.push('skewX(' + unit(p.skewX, 'deg') + ')');
      if (p.scale !== undefined) tf.push('scale(' + p.scale + ')');
      if (p.scaleX !== undefined || p.scaleY !== undefined) tf.push('scale(' + (p.scaleX === undefined ? 1 : p.scaleX) + ',' + (p.scaleY === undefined ? 1 : p.scaleY) + ')');
      if (tf.length || p.transform) el.style.transform = ((p.transform || '') + ' ' + tf.join(' ')).trim();
      if (p.opacity !== undefined) el.style.opacity = String(clamp(p.opacity));
      if (p.blur !== undefined) el.style.filter = p.blur > 0.01 ? 'blur(' + p.blur + 'px)' : 'none';
      if (p.clip !== undefined) el.style.clipPath = Array.isArray(p.clip) ? 'inset(' + p.clip.map(v => unit(v, '%')).join(' ') + ')' : p.clip;
      if (p.origin) el.style.transformOrigin = p.origin;
      if (p.text !== undefined && el.textContent !== String(p.text)) el.textContent = String(p.text);
      if (p.style) for (const k in p.style) el.style[k] = p.style[k];
    }
  };
  // Splits text into masked pieces. Translating a piece by 100%+ on y hides it below its mask: the mask reveal.
  const split = (target, by, opts) => {
    by = by || 'words'; opts = opts || {};
    const out = [];
    for (const el of els(target)) {
      if (el.__mk && el.__mk.by === by && el.__mk.pieces.length && el.__mk.pieces[0].isConnected && el.contains(el.__mk.pieces[0])) { out.push(...el.__mk.pieces); continue; }
      // Still split (another mode was asked for): use the original text; otherwise the markup may have changed.
      const text = el.__mkText !== undefined && el.querySelector('.mk-word, .mk-char, .mk-line') ? el.__mkText : el.textContent;
      el.__mkText = text;
      el.textContent = '';
      const mask = opts.mask !== false;
      // The piece carries the padding (room for accents and descenders) and the mask cancels it with negative
      // margins, so the text lays out as before and translating a piece by 100% hides it completely.
      const maskStyle = 'display:inline-block;vertical-align:top;' + (mask ? 'overflow:hidden;margin:-0.06em -0.04em -0.14em;' : '');
      const pieceStyle = 'display:inline-block;' + (mask ? 'padding:0.06em 0.04em 0.14em;' : '');
      const pieces = [];
      const parts = text.split(/(\s+)/);
      for (const part of parts) {
        if (!part) continue;
        if (/^\s+$/.test(part)) { el.appendChild(document.createTextNode(' ')); continue; }
        if (by === 'chars') {
          const word = document.createElement('span');
          word.style.cssText = 'display:inline-block;white-space:nowrap';
          for (const ch of Array.from(part)) {
            const m = document.createElement('span'); m.className = 'mk-mask'; m.style.cssText = maskStyle;
            const s = document.createElement('span'); s.className = 'mk-char'; s.style.cssText = pieceStyle; s.textContent = ch;
            m.appendChild(s); word.appendChild(m); pieces.push(s);
          }
          el.appendChild(word);
        } else {
          const m = document.createElement('span'); m.className = 'mk-mask'; m.style.cssText = maskStyle;
          const s = document.createElement('span'); s.className = 'mk-word'; s.style.cssText = pieceStyle; s.textContent = part;
          m.appendChild(s); el.appendChild(m); pieces.push(s);
        }
      }
      let result = pieces;
      if (by === 'lines' && pieces.length) {
        const rows = [];
        pieces.forEach(p => { const top = Math.round(p.parentElement.offsetTop); const row = rows.length && Math.abs(rows[rows.length - 1].top - top) < 4 ? rows[rows.length - 1] : null; if (row) row.items.push(p.textContent); else rows.push({ top, items: [p.textContent] }); });
        el.textContent = '';
        result = rows.map(r => {
          const m = document.createElement('span'); m.className = 'mk-mask'; m.style.cssText = 'display:block;' + (mask ? 'overflow:hidden;margin:-0.06em 0 -0.14em;' : '');
          const s = document.createElement('span'); s.className = 'mk-line'; s.style.cssText = 'display:block;' + (mask ? 'padding:0.06em 0 0.14em;' : ''); s.textContent = r.items.join(' ');
          m.appendChild(s); el.appendChild(m); return s;
        });
      }
      el.dataset.mkSplit = by;
      el.__mk = { by, pieces: result };
      out.push(...result);
    }
    return out;
  };
  // Line drawing for SVG strokes: p = 0 hidden, 1 fully drawn.
  const drawPath = (target, p) => {
    for (const el of els(target)) {
      const L = el.__mkLen || (el.__mkLen = (el.getTotalLength ? el.getTotalLength() : 0) || 1);
      el.style.strokeDasharray = L + ' ' + L;
      el.style.strokeDashoffset = String(L * (1 - clamp(p)));
    }
  };

  // ---------- clock ----------
  const stage = () => document.querySelector('.stage');
  const cfg = { duration: 8, fps: 30, scenes: [], loop: false, poster: null };
  let renderFn = null, now = 0, playing = false, startedAt = 0, startT = 0, loop = true, lastErr = '';
  const errors = [];
  const sizeOf = () => { const st = stage(); const s = ((st && st.dataset.size) || '').split('x').map(Number); return s.length === 2 && s[0] > 0 ? s : [1920, 1080]; };

  function normalizeScenes(list) {
    let at = 0;
    return (Array.isArray(list) ? list : []).map((s, i) => {
      const start = typeof s.start === 'number' ? s.start : at;
      const end = typeof s.end === 'number' ? s.end : start + (+s.duration || 0);
      at = end;
      return { name: String(s.name || ('Scene ' + (i + 1))), start, end };
    }).filter(s => s.end > s.start);
  }
  function setup(c) {
    c = c || {};
    for (const k in c) cfg[k] = c[k];
    cfg.duration = Math.max(0.5, +cfg.duration || 8);
    cfg.fps = [24, 25, 30, 50, 60].indexOf(+cfg.fps) >= 0 ? +cfg.fps : 30;
    cfg.scenes = normalizeScenes(c.scenes || cfg.scenes);
    if (ui.ready) ui.build();
  }
  function apply(t) {
    if (renderFn) {
      try { renderFn(t, api); }
      catch (e) {
        const m = String((e && e.message) || e);
        if (m !== lastErr) { lastErr = m; if (errors.length < 10) errors.push({ t: Math.round(t * 100) / 100, message: m }); console.error('motion render(t) failed at t=' + t.toFixed(2) + 's: ' + m); }
      }
    }
    const ms = t * 1000;
    if (document.getAnimations) for (const a of document.getAnimations()) {
      const tg = a.effect && a.effect.target;
      if (tg && tg.closest && tg.closest('.asteral-motion-ui')) continue;
      try { a.pause(); a.currentTime = ms; } catch (_) {}
    }
  }
  function seek(t) { now = clamp(+t || 0, 0, cfg.duration); apply(now); ui.update(); return now; }
  function render(fn) { renderFn = fn; if (started) seek(now); }

  function tick() {
    if (!playing) return;
    let t = startT + (performance.now() - startedAt) / 1000;
    if (t >= cfg.duration) {
      if (loop) { startT = 0; startedAt = performance.now(); t = 0; }
      else { t = cfg.duration; playing = false; }
    }
    now = t; apply(t); ui.update();
    if (playing) requestAnimationFrame(tick);
  }
  function play() { if (playing) return; if (now >= cfg.duration - 1e-3) now = 0; playing = true; startT = now; startedAt = performance.now(); ui.update(); requestAnimationFrame(tick); }
  function pause() { playing = false; ui.update(); remember(); }
  function remember() { try { sessionStorage.setItem('asteral-motion', JSON.stringify({ t: now, playing, loop })); } catch (_) {} }

  // ---------- canvas timeline ----------
  const css = `
    .stage { position: relative; overflow: hidden; box-sizing: border-box; }
    html.asteral-motion-canvas body { padding-bottom: 104px !important; }
    .asteral-motion-bar { position: fixed; left: 50%; bottom: 14px; transform: translateX(-50%); width: min(920px, calc(100% - 32px)); box-sizing: border-box;
      display: flex; align-items: center; gap: 10px; padding: 8px 12px; border-radius: 12px; z-index: 2147483640;
      background: rgba(255,255,255,.94); border: 1px solid #E9E3D6; box-shadow: 0 8px 24px rgba(58,47,94,.12);
      font: 12px -apple-system, system-ui, sans-serif; color: #3A2F5E; user-select: none; -webkit-user-select: none; }
    .asteral-motion-bar button { all: unset; cursor: pointer; display: grid; place-items: center; width: 28px; height: 28px; border-radius: 14px; flex: none; }
    .asteral-motion-bar .asteral-motion-play { background: #D6C8F4; }
    .asteral-motion-bar .asteral-motion-loop { color: #736C86; }
    .asteral-motion-bar .asteral-motion-loop.on { color: #3A2F5E; background: #F4F1EA; }
    .asteral-motion-time { font-variant-numeric: tabular-nums; min-width: 92px; color: #736C86; flex: none; }
    .asteral-motion-track { position: relative; flex: 1; height: 30px; border-radius: 7px; background: #F4F1EA; overflow: hidden; cursor: pointer; }
    .asteral-motion-scene { position: absolute; top: 0; bottom: 0; box-sizing: border-box; border-right: 1px solid rgba(58,47,94,.12);
      padding: 0 6px; font-size: 11px; line-height: 30px; color: #736C86; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .asteral-motion-scene:nth-child(even) { background: rgba(214,200,244,.35); }
    .asteral-motion-fill { position: absolute; top: 0; bottom: 0; left: 0; background: rgba(214,200,244,.45); pointer-events: none; }
    .asteral-motion-head { position: absolute; top: 0; bottom: 0; width: 2px; margin-left: -1px; background: #7C61C9; pointer-events: none; }
    @media (prefers-color-scheme: dark) {
      .asteral-motion-bar { background: rgba(36,33,45,.94); border-color: rgba(255,255,255,.08); color: #EFEAFB; }
      .asteral-motion-time, .asteral-motion-scene { color: #ADA6C2; }
      .asteral-motion-track { background: #1F1C26; }
      .asteral-motion-bar .asteral-motion-play { color: #3A2F5E; }
      .asteral-motion-bar .asteral-motion-loop.on { background: #1F1C26; color: #EFEAFB; }
    }`;
  const icon = {
    play: '<svg width="12" height="12" viewBox="0 0 12 12"><path d="M3 1.5v9l7.5-4.5z" fill="currentColor"/></svg>',
    pause: '<svg width="12" height="12" viewBox="0 0 12 12"><rect x="2.5" y="1.5" width="2.6" height="9" rx=".8" fill="currentColor"/><rect x="6.9" y="1.5" width="2.6" height="9" rx=".8" fill="currentColor"/></svg>',
    loop: '<svg width="14" height="14" viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><path d="M2 6.5V5.5a2 2 0 0 1 2-2h7.5M9.5 1.5l2 2-2 2M12 7.5v1a2 2 0 0 1-2 2H2.5M4.5 12.5l-2-2 2-2"/></svg>',
  };
  const ui = {
    ready: false, bar: null,
    build() {
      if (mode !== 'canvas') return;
      this.ready = true;
      if (!this.bar) {
        const bar = document.createElement('div');
        bar.className = 'asteral-motion-ui asteral-motion-bar';
        bar.id = 'asteral-motion-bar';
        bar.innerHTML = '<button class="asteral-motion-play" title="Play or pause (space)"></button>' +
          '<span class="asteral-motion-time"></span><div class="asteral-motion-track"><div class="asteral-motion-fill"></div><div class="asteral-motion-head"></div></div>' +
          '<button class="asteral-motion-loop" title="Loop">' + icon.loop + '</button>';
        document.body.appendChild(bar);
        this.bar = bar;
        bar.querySelector('.asteral-motion-play').addEventListener('click', e => { e.stopPropagation(); playing ? pause() : play(); });
        bar.querySelector('.asteral-motion-loop').addEventListener('click', e => { e.stopPropagation(); loop = !loop; ui.update(); remember(); });
        const trackEl = bar.querySelector('.asteral-motion-track');
        const at = e => { const r = trackEl.getBoundingClientRect(); return clamp((e.clientX - r.left) / r.width) * cfg.duration; };
        trackEl.addEventListener('mousedown', e => {
          e.preventDefault(); e.stopPropagation();
          const was = playing; playing = false; seek(at(e));
          const move = m => seek(at(m));
          const up = () => { window.removeEventListener('mousemove', move); window.removeEventListener('mouseup', up); if (was) play(); else remember(); };
          window.addEventListener('mousemove', move); window.addEventListener('mouseup', up);
        });
      }
      const trackEl = this.bar.querySelector('.asteral-motion-track');
      trackEl.querySelectorAll('.asteral-motion-scene').forEach(n => n.remove());
      cfg.scenes.forEach(s => {
        const n = document.createElement('div');
        n.className = 'asteral-motion-scene';
        n.style.left = (s.start / cfg.duration * 100) + '%';
        n.style.width = ((s.end - s.start) / cfg.duration * 100) + '%';
        n.textContent = s.name; n.title = s.name + ' · ' + s.start.toFixed(2) + '–' + s.end.toFixed(2) + 's';
        trackEl.insertBefore(n, trackEl.firstChild);
      });
      this.update();
    },
    update() {
      if (!this.bar) return;
      const p = cfg.duration ? now / cfg.duration * 100 : 0;
      this.bar.querySelector('.asteral-motion-head').style.left = p + '%';
      this.bar.querySelector('.asteral-motion-fill').style.width = p + '%';
      this.bar.querySelector('.asteral-motion-time').textContent = now.toFixed(2) + ' / ' + cfg.duration.toFixed(2) + ' s';
      const pb = this.bar.querySelector('.asteral-motion-play');
      const want = playing ? 'pause' : 'play';
      if (pb.dataset.icon !== want) { pb.innerHTML = icon[want]; pb.dataset.icon = want; }
      this.bar.querySelector('.asteral-motion-loop').classList.toggle('on', loop);
    },
  };

  // ---------- measuring (inspection, poster, motion paths) ----------
  const nameOf = el => {
    let s = el.tagName.toLowerCase();
    if (el.id) s += '#' + el.id;
    else if (typeof el.className === 'string' && el.className.trim()) s += '.' + el.className.trim().split(/\s+/).filter(c => !c.startsWith('asteral')).slice(0, 2).join('.');
    else if (el.className && el.className.baseVal) s += '.' + el.className.baseVal.trim().split(/\s+/)[0];
    const t = (el.textContent || '').trim().replace(/\s+/g, ' ');
    return t ? s + ' "' + t.slice(0, 32) + (t.length > 32 ? '…' : '') + '"' : s;
  };
  const SVG_SHAPES = /^(path|line|polyline|polygon|circle|ellipse|rect|text|g|image|use)$/i;
  function trackedElements() {
    const st = stage(); if (!st) return [];
    const out = [];
    for (const el of st.querySelectorAll('*')) {
      if (out.length >= 400) break;
      const tag = el.tagName;
      if (/^(SCRIPT|STYLE|BR|TEMPLATE|DEFS|LINEARGRADIENT|RADIALGRADIENT|STOP|CLIPPATH|MASK|FILTER)$/i.test(tag)) continue;
      if (el.classList && (el.classList.contains('mk-mask') || Array.from(el.classList).some(c => c.startsWith('asteral-')))) continue;
      if (el.ownerSVGElement && !SVG_SHAPES.test(tag)) continue;
      out.push(el);
    }
    return out;
  }
  // Blocks that animate by changing content (typing, decoding, counting, flipping) mark their element: its
  // changes aren't movement, so the movement checks (linear, pop, stagger) skip it; reading and contrast still apply.
  const selfAnimated = el => !!(el && el.closest && el.closest('[data-mk-self]'));
  const ownText = el => Array.from(el.childNodes).some(n => n.nodeType === 3 && n.textContent.trim());
  const words = s => (s || '').trim().split(/\s+/).filter(Boolean).length;
  const inter = (a, b) => ({ l: Math.max(a.l, b.l), t: Math.max(a.t, b.t), r: Math.min(a.r, b.r), b: Math.min(a.b, b.b) });
  const area = r => Math.max(0, r.r - r.l) * Math.max(0, r.b - r.t);
  const insetOf = (cs, r) => {
    const cp = cs.clipPath || cs.webkitClipPath || '';
    const m = cp.match(/^inset\(([^)]+)\)/);
    if (!m) return r;
    const v = m[1].split(/\s+round\s+/)[0].trim().split(/\s+/).map(x => x.endsWith('%') ? { p: parseFloat(x) / 100 } : { px: parseFloat(x) || 0 });
    const [a, b, c, d] = [v[0], v[1] || v[0], v[2] || v[0], v[3] || v[1] || v[0]];
    const w = r.r - r.l, h = r.b - r.t, f = (q, s) => q.p !== undefined ? q.p * s : q.px;
    return { l: r.l + f(d, w), t: r.t + f(a, h), r: r.r - f(b, w), b: r.b - f(c, h) };
  };
  const numOf = s => { const m = String(s || '').match(/-?\d+(\.\d+)?/g); return m ? m.reduce((a, b) => a + parseFloat(b), 0) : 0; };

  // One frame: every tracked element's box (stage px), effective opacity, visible fraction and a style signature.
  function measure(list) {
    const st = stage();
    const sr0 = st.getBoundingClientRect();
    const sc = sr0.width / (st.offsetWidth || sr0.width || 1);
    const S = { l: sr0.left, t: sr0.top, r: sr0.right, b: sr0.bottom };
    const op = new Map(), clip = new Map(), styles = new Map();
    const csOf = el => { let c = styles.get(el); if (!c) { c = getComputedStyle(el); styles.set(el, c); } return c; };
    const effOp = el => {
      if (!el || el === st || el === document.body) return 1;
      if (op.has(el)) return op.get(el);
      const cs = csOf(el);
      let v = cs.visibility === 'hidden' || cs.display === 'none' ? 0 : (+cs.opacity);
      if (v > 0) v *= effOp(el.parentElement);
      op.set(el, v); return v;
    };
    const clipFor = el => { // region that clips el's children
      if (!el || el === document.body) return S;
      if (clip.has(el)) return clip.get(el);
      let c;
      if (el === st) c = S;
      else {
        c = clipFor(el.parentElement);
        const cs = csOf(el);
        const r0 = el.getBoundingClientRect();
        const r = { l: r0.left, t: r0.top, r: r0.right, b: r0.bottom };
        if (cs.overflow !== 'visible' && cs.overflow !== '' && !el.ownerSVGElement) c = inter(c, r);
        if (cs.clipPath && cs.clipPath !== 'none') c = inter(c, insetOf(cs, r));
      }
      clip.set(el, c); return c;
    };
    return list.map(el => {
      const r0 = el.getBoundingClientRect();
      const cs = csOf(el);
      let r = { l: r0.left, t: r0.top, r: r0.right, b: r0.bottom };
      const a = area(r);
      let vis = 0;
      if (a > 0) { let v = inter(r, clipFor(el.parentElement)); if (cs.clipPath && cs.clipPath !== 'none') v = inter(v, insetOf(cs, r)); vis = area(v) / a; }
      const o = effOp(el);
      const sig = (el.ownerSVGElement ? parseFloat(cs.strokeDashoffset) || 0 : 0) + numOf(cs.filter) * 7 + numOf(cs.clipPath) * 3;
      return [(r.l - S.l) / sc, (r.t - S.t) / sc, (r.r - r.l) / sc, (r.b - r.t) / sc, o, vis, sig, +cs.opacity];
    });
  }

  function textStyle(el) {
    const cs = getComputedStyle(el);
    const parse = c => { const m = String(c).match(/rgba?\(([^)]+)\)/); if (!m) return null; const p = m[1].split(',').map(Number); return { r: p[0], g: p[1], b: p[2], a: p.length > 3 ? p[3] : 1 }; };
    const lum = c => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b); };
    let bg = null, image = false;
    for (let e = el; e; e = e.parentElement) { const s = getComputedStyle(e); if (s.backgroundImage && s.backgroundImage !== 'none') { image = true; break; } const c = parse(s.backgroundColor); if (c && c.a > 0.5) { bg = c; break; } if (e === stage()) break; }
    const fg = parse(cs.color);
    const scale = el.offsetWidth ? el.getBoundingClientRect().width / el.offsetWidth / ((stage().getBoundingClientRect().width / stage().offsetWidth) || 1) : 1;
    const size = parseFloat(cs.fontSize) * (isFinite(scale) && scale > 0 ? scale : 1);
    let ratio = null;
    if (fg && bg && !image) { const a = lum(fg), b = lum(bg); ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05); }
    return { size, ratio, weight: +cs.fontWeight || 400 };
  }

  let lastTracks = null;
  function inspect(beats) {
    const st = stage();
    const report = { duration: cfg.duration, fps: cfg.fps, scenes: cfg.scenes, size: sizeOf(), hasRender: !!renderFn, errors: errors.slice(), issues: [], elements: 0, samples: 0, cssAnimations: 0 };
    if (!st) { report.issues.push({ t: 0, kind: 'structure', text: 'No .stage element: put everything inside <div class="stage"> directly in <body>.' }); return report; }
    const keep = now;
    const list = trackedElements();
    report.elements = list.length;
    report.cssAnimations = document.getAnimations ? document.getAnimations().filter(a => { const tg = a.effect && a.effect.target; return tg && st.contains(tg); }).length : 0;
    const [W, H] = sizeOf();
    const dur = cfg.duration;
    const rate = dur <= 20 ? 20 : Math.max(5, Math.floor(600 / dur));
    const n = Math.max(2, Math.floor(dur * rate) + 1);
    const ts = Array.from({ length: n }, (_, i) => Math.min(dur, i / rate));
    const dt = 1 / rate;
    const sceneAt = t => { const s = cfg.scenes.find(s => t >= s.start - 1e-6 && t < s.end - 1e-6) || cfg.scenes[cfg.scenes.length - 1]; return s ? s.name : ''; };
    const issue = (t, kind, text) => report.issues.push({ t: Math.round(t * 100) / 100, scene: sceneAt(t), kind, text });

    // Same t must give the same frame.
    const pause = ms => { const end = performance.now() + ms; while (performance.now() < end) {} };
    seek(dur * 0.61); const f1 = measure(list); pause(45); seek(dur * 0.13); measure(list); pause(45); seek(dur * 0.61); const f2 = measure(list);
    const drift = f1.reduce((mx, a, i) => Math.max(mx, Math.abs(a[0] - f2[i][0]) + Math.abs(a[1] - f2[i][1]) + Math.abs(a[2] - f2[i][2]) + 50 * Math.abs(a[4] - f2[i][4])), 0);
    if (drift > 0.5) issue(dur * 0.61, 'nondeterministic', 'The same time gives a different frame each time it is rendered: something depends on real time (setTimeout, setInterval, requestAnimationFrame, Date.now, Math.random or CSS transitions). Compute every value from t inside render(t); use motion.random(seed) for randomness.');

    // Sample the whole piece.
    const data = [];
    const firstFull = new Map();
    const units = [];
    const idx = new Map(list.map((el, i) => [el, i]));
    const parentIdx = list.map(el => { for (let e = el.parentElement; e && e !== st; e = e.parentElement) if (idx.has(e)) return idx.get(e); return -1; });
    const isPiece = el => el.classList && (el.classList.contains('mk-word') || el.classList.contains('mk-char') || el.classList.contains('mk-line'));
    list.forEach((el, i) => {
      if (el.dataset && el.dataset.mkSplit) {
        const members = list.map((x, j) => (isPiece(x) && el.contains(x)) ? j : -1).filter(j => j >= 0);
        if (members.length) units.push({ i, members, words: words(el.textContent), text: nameOf(el) });
      } else if (!el.ownerSVGElement && ownText(el) && !el.closest('[data-mk-split]')) {
        units.push({ i, members: [i], words: words(Array.from(el.childNodes).filter(c => c.nodeType === 3).map(c => c.textContent).join(' ')), text: nameOf(el) });
      }
    });
    const styleAt = new Map();
    for (let k = 0; k < n; k++) {
      seek(ts[k]);
      const m = measure(list);
      data.push(m);
      for (const u of units) {
        if (styleAt.has(u.i)) continue;
        const sc = u.members.reduce((a, j) => a + m[j][4] * m[j][5], 0) / u.members.length;
        if (sc > 0.85) { const el = list[u.members[0]]; styleAt.set(u.i, textStyle(el)); }
      }
    }
    report.samples = n;
    const score = (e, k) => data[k][e][4] * data[k][e][5];
    // Own motion: the change that the nearest tracked parent's move (translate + scale) doesn't explain.
    const ancestors = list.map((_, e) => { const out = []; for (let p = parentIdx[e]; p >= 0; p = parentIdx[p]) out.push(p); return out; });
    const own = list.map(() => new Array(n).fill(false)), strong = list.map(() => new Array(n).fill(false));
    for (let k = 1; k < n; k++) {
      const A = data[k - 1], B = data[k];
      for (let e = 0; e < list.length; e++) {
        if (score(e, k) < 0.02 && score(e, k - 1) < 0.02) continue;
        const a = A[e], b = B[e], p = parentIdx[e];
        let px = a[0], py = a[1], pw = a[2], ph = a[3], dv = 0, carried = false;
        if (p >= 0) {
          const P0 = A[p], P1 = B[p];
          const sx = P0[2] > 0.5 ? P1[2] / P0[2] : 1, sy = P0[3] > 0.5 ? P1[3] / P0[3] : 1;
          px = P1[0] + (a[0] - P0[0]) * sx; py = P1[1] + (a[1] - P0[1]) * sy; pw = a[2] * sx; ph = a[3] * sy;
          dv = P1[5] - P0[5];
          carried = Math.abs(P1[0] - P0[0]) + Math.abs(P1[1] - P0[1]) + Math.abs(P1[2] - P0[2]) + Math.abs(P1[3] - P0[3]) > 0.6;
        }
        const d = Math.abs(b[0] - px) + Math.abs(b[1] - py) + Math.abs(b[2] - pw) + Math.abs(b[3] - ph);
        const dOp = Math.abs(b[7] - a[7]), dVis = carried ? 0 : Math.abs((b[5] - a[5]) - dv), dSig = Math.abs(b[6] - a[6]);
        own[e][k] = d > 0.6 || dOp > 0.004 || dVis > 0.01 || dSig > 0.01;
        strong[e][k] = own[e][k] && (d > 2 || dOp > 0.01 || dVis > 0.02 || dSig > 0.01);
      }
    }
    const stageArea = W * H;
    const big = e => { const d = data[Math.floor(n / 2)][e]; return d[2] * d[3] > stageArea * 0.6; };
    const keyOf = e => { const el = list[e]; if (isPiece(el)) { const c = el.closest('[data-mk-split]'); return c && idx.has(c) ? idx.get(c) : e; } return e; };
    const segs = list.map((_, e) => { const out = []; let s = -1; for (let k = 1; k < n; k++) { if (own[e][k]) { if (s < 0) s = k - 1; } else if (s >= 0) { out.push([s, k - 1]); s = -1; } } if (s >= 0) out.push([s, n - 1]); return out; });
    const anyMove = ts.map((_, k) => list.some((_, e) => own[e][k]));
    const sceneEdges = cfg.scenes.map(s => s.start).concat(cfg.scenes.map(s => s.end));
    const nearEdge = t => sceneEdges.some(x => Math.abs(x - t) <= dt * 1.5);
    const readNeed = w => Math.max(0.8, 0.4 + w * 0.25);

    if (!anyMove.some(Boolean)) {
      issue(0, 'static', report.hasRender || report.cssAnimations ? 'Nothing visible moves at any time. Check that render(t) changes the elements (selectors match, values depend on t).'
        : 'Nothing moves: script.js must call motion.setup({ … }) and motion.render(t => { … }).');
    }

    // Simultaneous starts (no stagger).
    const starts = new Map();
    list.forEach((el, e) => { if (big(e) || selfAnimated(el)) return; segs[e].forEach(([a]) => { const key = keyOf(e); if (key !== e && isPiece(el)) return; const arr = starts.get(a) || []; if (!arr.includes(key)) arr.push(key); starts.set(a, arr); }); });
    let simCount = 0;
    for (const [k, arr] of Array.from(starts.entries()).sort((a, b) => a[0] - b[0])) {
      const roots = arr.filter(e => !arr.includes(parentIdx[e]));
      if (roots.length >= 3 && simCount < 3) { simCount++; issue(ts[k], 'no-stagger', roots.length + ' elements start moving at the same moment (' + roots.slice(0, 4).map(e => nameOf(list[e])).join(', ') + (roots.length > 4 ? ', …' : '') + '). Stagger them 40–80 ms apart and lead with the most important one, or move them as one group.'); }
    }
    // Split text whose pieces all start together.
    units.filter(u => u.members.length >= 3).forEach(u => {
      const firsts = u.members.map(j => segs[j].length ? segs[j][0][0] : -1).filter(x => x >= 0);
      if (firsts.length >= 3 && new Set(firsts).size === 1) issue(ts[firsts[0]], 'no-stagger', 'All pieces of ' + u.text + ' start together, so the split adds nothing: stagger them (words 30–60 ms, characters 15–30 ms).');
    });

    // Too much at once.
    let busyFrom = -1, busyReported = 0;
    for (let k = 1; k <= n; k++) {
      let busy = false, who = [];
      if (k < n) {
        const keys = new Set(), parents = new Set();
        list.forEach((el, e) => { if (own[e][k] && !big(e)) { keys.add(keyOf(e)); parents.add(parentIdx[keyOf(e)]); } });
        busy = keys.size >= 6 && parents.size >= 3; who = Array.from(keys);
      }
      if (busy && busyFrom < 0) busyFrom = k;
      if (!busy && busyFrom >= 0) {
        if ((k - busyFrom) * dt >= 0.6 && busyReported < 2) { busyReported++; issue(ts[busyFrom], 'busy', 'Too much moving at once from ' + ts[busyFrom].toFixed(2) + ' to ' + ts[k - 1].toFixed(2) + 's: separate things move in parallel. Keep one focal motion at a time; let secondary elements wait or stay still.'); }
        busyFrom = -1;
      }
    }

    // Text: reading time, pops, clipping at rest, title-safe, overlaps, contrast and size.
    const uScore = (u, k) => u.members.reduce((a, j) => a + score(j, k), 0) / u.members.length;
    let coverUntil = new Array(n).fill(-1);
    // At rest: no clear motion of its own or of anything carrying it (a slow camera drift doesn't count).
    const restAt = (e, k) => { if (k < 1) return false; for (let j = Math.max(1, k - Math.round(0.4 * rate)); j <= k; j++) { if (strong[e][j]) return false; for (const a of ancestors[e]) if (strong[a][j]) return false; } return true; };
    const unitRest = (u, k) => restAt(u.i, k) && u.members.every(j => restAt(j, k));
    const reported = new Set();
    const once = (key, f) => { if (!reported.has(key)) { reported.add(key); f(); } };
    units.forEach(u => {
      if (!u.words) return;
      let best = 0, runStart = -1, prev = 0;
      for (let k = 0; k < n; k++) {
        const sc = uScore(u, k);
        if (sc > 0.85) {
          if (runStart < 0) { runStart = k; const need = readNeed(u.words); for (let j = k; j < n && ts[j] <= ts[k] + need; j++) coverUntil[j] = Math.max(coverUntil[j], ts[k] + need); }
          best = Math.max(best, (k - runStart) * dt);
        } else runStart = -1;
        if (k > 0 && prev < 0.05 && sc > 0.9 && !nearEdge(ts[k]) && ts[k] > dt * 1.5 && !selfAnimated(list[u.i])) once('pop' + u.i, () => issue(ts[k], 'pop', u.text + ' pops in with no transition in one frame. Give it an entrance (fade + 20–40px rise with expoOut, or a mask reveal).'));
        prev = sc;
      }
      const need = readNeed(u.words);
      if (best > 0 && best + dt < need) once('read' + u.i, () => issue(0, 'reading', u.text + ' is fully readable for only ' + best.toFixed(1) + 's; ' + u.words + ' word' + (u.words === 1 ? '' : 's') + ' need about ' + need.toFixed(1) + 's. Hold it longer or cut words.'));
      const style = styleAt.get(u.i);
      if (style) {
        const min = 24 * W / 1920;
        if (style.size < min) once('size' + u.i, () => issue(0, 'small-text', u.text + ' is ' + Math.round(style.size) + 'px: too small for video (≥ ' + Math.round(28 * W / 1920) + 'px at this size).'));
        if (style.ratio !== null) { const large = style.size >= 36 || (style.size >= 28 && style.weight >= 700); if (style.ratio < (large ? 3 : 4.5)) once('contrast' + u.i, () => issue(0, 'contrast', u.text + ' has low contrast (' + style.ratio.toFixed(1) + ':1) against its background.')); }
      }
      for (let k = 1; k < n; k++) {
        const sc = uScore(u, k);
        if (!unitRest(u, k)) continue;
        const d = data[k][u.i];
        const vis = u.members.reduce((a, j) => a + data[k][j][5], 0) / u.members.length;
        const o = data[k][u.i][4];
        if (o > 0.5 && vis > 0.05 && vis < 0.85) once('clip' + u.i, () => issue(ts[k], 'clipped', u.text + ' rests only ' + Math.round(vis * 100) + '% visible (cut off by a mask, clip or the frame). Check mask padding for descenders, or its position.'));
        if (sc > 0.85) {
          const m = 0.04;
          if (d[0] < W * m - 1 || d[1] < H * m - 1 || d[0] + d[2] > W * (1 - m) + 1 || d[1] + d[3] > H * (1 - m) + 1)
            once('safe' + u.i, () => issue(ts[k], 'title-safe', u.text + ' sits outside the title-safe area (keep text ≥ ' + Math.round(W * 0.05) + 'px from the edges).'));
        }
      }
    });
    // Overlapping text at rest.
    let overlaps = 0;
    for (let a = 0; a < units.length && overlaps < 3; a++) for (let b = a + 1; b < units.length && overlaps < 3; b++) {
      const A = list[units[a].i], B = list[units[b].i];
      if (A.contains(B) || B.contains(A)) continue;
      for (let k = 1; k < n; k += 2) {
        if (uScore(units[a], k) < 0.85 || uScore(units[b], k) < 0.85 || !unitRest(units[a], k) || !unitRest(units[b], k)) continue;
        const p = data[k][units[a].i], q = data[k][units[b].i];
        const x = Math.max(0, Math.min(p[0] + p[2], q[0] + q[2]) - Math.max(p[0], q[0])), y = Math.max(0, Math.min(p[1] + p[3], q[1] + q[3]) - Math.max(p[1], q[1]));
        if (x * y > 0.2 * Math.min(p[2] * p[3], q[2] * q[3])) { overlaps++; issue(ts[k], 'overlap', units[a].text + ' overlaps ' + units[b].text + ' while both are on screen.'); break; }
      }
    }

    // Elements resting outside the frame.
    let off = 0;
    list.forEach((el, e) => {
      if (off >= 4 || big(e) || isPiece(el) || el.ownerSVGElement) return;
      for (let k = 1; k < n; k += 2) {
        if (score(e, k) < 0.5 || data[k][e][4] < 0.5 || !restAt(e, k)) continue;
        const d = data[k][e], by = Math.max(-d[0], -d[1], d[0] + d[2] - W, d[1] + d[3] - H);
        if (by > 4 && d[2] * d[3] < stageArea * 0.6) { off++; issue(ts[k], 'off-frame', nameOf(el) + ' rests ' + Math.round(by) + 'px outside the frame.'); break; }
      }
    });

    // Linear movement and slow exits.
    let linear = 0, exits = 0;
    list.forEach((el, e) => {
      if (big(e) || isPiece(el) || selfAnimated(el)) return;
      segs[e].forEach(([a, b]) => {
        const len = (b - a) * dt;
        if (linear < 3 && b - a >= 6 && len >= 0.25 && len <= 2.5) {
          const sp = []; for (let k = a + 1; k <= b; k++) sp.push(Math.hypot(data[k][e][0] - data[k - 1][e][0], data[k][e][1] - data[k - 1][e][1]));
          const total = sp.reduce((x, y) => x + y, 0), mx = Math.max(...sp);
          if (total > 60 && sp[0] > 0.6 * mx && sp[sp.length - 1] > 0.6 * mx) { linear++; issue(ts[a], 'linear', nameOf(el) + ' moves at constant speed from ' + ts[a].toFixed(2) + ' to ' + ts[b].toFixed(2) + 's (no easing): it starts and stops abruptly. Ease out entrances (expoOut, quartOut), ease in exits (cubicIn).'); }
        }
      });
      if (exits < 2) {
        const enter = segs[e].find(([a, b]) => score(e, a) < 0.05 && score(e, b) > 0.9);
        const exit = segs[e].slice().reverse().find(([a, b]) => score(e, a) > 0.9 && score(e, b) < 0.05);
        if (enter && exit && exit[0] > enter[1]) {
          const din = (enter[1] - enter[0]) * dt, dout = (exit[1] - exit[0]) * dt;
          if (din >= 2 * dt && dout > din * 1.15 + dt) { exits++; issue(ts[exit[0]], 'slow-exit', nameOf(el) + ' leaves slower (' + dout.toFixed(2) + 's) than it entered (' + din.toFixed(2) + 's). Exits should be ~30% quicker than entrances.'); }
        }
      }
    });

    // Dead time, a late start and the ending.
    const visibleContent = k => list.some((el, e) => !big(e) && score(e, k) > 0.05 && data[k][e][2] * data[k][e][3] > 4);
    let firstK = -1; for (let k = 0; k < n; k++) if (visibleContent(k)) { firstK = k; break; }
    let firstMove = anyMove.indexOf(true);
    if (firstK > 0 && ts[firstK] > 0.6) issue(0, 'late-start', 'The first ' + ts[firstK].toFixed(1) + 's show only the background. Start the first entrance within 0.1–0.3s.');
    else if (firstMove > 0 && ts[firstMove] > 0.8) issue(0, 'late-start', 'Nothing moves until ' + ts[firstMove].toFixed(1) + 's. Start the first motion within 0.3s.');
    let lastMove = -1; for (let k = n - 1; k >= 0; k--) if (anyMove[k]) { lastMove = k; break; }
    let run = -1, dead = 0;
    for (let k = 1; k <= n; k++) {
      const still = k < n && !anyMove[k] && ts[k] > coverUntil[k] + 0.3 && k <= lastMove;
      if (still && run < 0) run = k;
      if (!still && run >= 0) {
        if ((k - run) * dt >= 1.2 && dead < 3) { dead++; issue(ts[run], 'dead-time', 'Dead time: nothing moves from ' + ts[run].toFixed(2) + ' to ' + ts[k - 1].toFixed(2) + 's and nothing new needs reading. Tighten the timing, or keep the frame alive (slow 2–4% camera push, gentle drift).'); }
        run = -1;
      }
    }
    if (!cfg.loop && lastMove >= 0) {
      const tail = dur - ts[lastMove];
      if (tail < 0.5) issue(ts[lastMove], 'no-settle', 'Still moving at the very end (' + ts[lastMove].toFixed(2) + 's of ' + dur.toFixed(2) + 's). Let everything settle and hold the final frame for 1–2.5s.');
      else if (tail > 3.5) issue(ts[lastMove], 'long-hold', 'The last ' + tail.toFixed(1) + 's are a frozen hold. 1–2.5s is enough: shorten the duration or keep the end subtly alive.');
    }

    // Scenes and the beat sheet.
    if (cfg.scenes.length) {
      for (let i = 1; i < cfg.scenes.length; i++) if (Math.abs(cfg.scenes[i].start - cfg.scenes[i - 1].end) > 0.01) issue(cfg.scenes[i].start, 'scenes', 'Scene "' + cfg.scenes[i].name + '" starts at ' + cfg.scenes[i].start + 's but the previous one ends at ' + cfg.scenes[i - 1].end + 's: scenes should be back to back.');
      const last = cfg.scenes[cfg.scenes.length - 1];
      if (Math.abs(last.end - dur) > 0.05) issue(last.end, 'scenes', 'The scenes end at ' + last.end + 's but the duration is ' + dur + 's.');
    }
    const beatNotes = [];
    (Array.isArray(beats) ? beats : []).slice(0, 80).forEach(b => {
      const at = +b.at; const sel = b.target || b.el || b.element;
      if (!sel || !isFinite(at)) return;
      let targets = [];
      try { targets = Array.from(st.querySelectorAll(sel)); } catch (_) { beatNotes.push({ t: at, text: 'Beat at ' + at.toFixed(2) + 's: "' + sel + '" is not a valid selector.' }); return; }
      if (!targets.length) { beatNotes.push({ t: at, text: 'Beat at ' + at.toFixed(2) + 's targets "' + sel + '", which matches nothing on the stage.' }); return; }
      const ids = new Set();
      targets.forEach(tg => { if (idx.has(tg)) ids.add(idx.get(tg)); tg.querySelectorAll('*').forEach(c => { if (idx.has(c)) ids.add(idx.get(c)); }); });
      let bestStart = null;
      ids.forEach(e => segs[e].forEach(([a]) => { if (bestStart === null || Math.abs(ts[a] - at) < Math.abs(bestStart - at)) bestStart = ts[a]; }));
      if (bestStart === null) beatNotes.push({ t: at, text: 'Beat at ' + at.toFixed(2) + 's: "' + sel + '" (' + (b.move || 'move') + ') never moves.' });
      else if (Math.abs(bestStart - at) > 0.3) beatNotes.push({ t: at, text: 'Beat at ' + at.toFixed(2) + 's: "' + sel + '" (' + (b.move || 'move') + ') actually starts at ' + bestStart.toFixed(2) + 's.' });
    });
    beatNotes.slice(0, 8).forEach(x => issue(x.t, 'beat', x.text));

    // Paths for the motion-path picture: the elements that travel furthest.
    const tracks = [];
    list.forEach((el, e) => {
      if (big(e) || isPiece(el)) return;
      let len = 0; const pts = [];
      for (let k = 0; k < n; k++) { const d = data[k][e]; if (score(e, k) < 0.05) continue; const p = [d[0] + d[2] / 2, d[1] + d[3] / 2]; if (pts.length) len += Math.hypot(p[0] - pts[pts.length - 1][0], p[1] - pts[pts.length - 1][1]); pts.push(p); }
      if (len > 40) tracks.push({ name: nameOf(el).slice(0, 34), len, pts });
    });
    lastTracks = { rate, tracks: tracks.sort((a, b) => b.len - a.len).slice(0, 10) };

    report.issues.sort((a, b) => a.t - b.t);
    report.errors = errors.slice();
    seek(keep);
    return report;
  }

  function autoPoster() {
    const list = trackedElements();
    if (!list.length) return cfg.duration / 2;
    const textEls = list.filter(el => !el.ownerSVGElement && (ownText(el) || el.dataset.mkSplit));
    let best = cfg.duration / 2, bestScore = -1;
    const keep = now;
    for (let t = 0.25; t <= cfg.duration; t += 0.25) {
      seek(t);
      const m = measure(list);
      let s = 0;
      list.forEach((el, i) => { const v = m[i][4] * m[i][5]; if (v > 0.85) s += textEls.includes(el) ? (el.textContent || '').length : 2; });
      if (s > bestScore) { bestScore = s; best = t; }
    }
    seek(keep);
    return best;
  }

  function overlayPaths() {
    removeOverlay();
    if (!lastTracks || !lastTracks.tracks.length) return 0;
    const [W, H] = sizeOf();
    const colors = ['#E5484D', '#0091FF', '#30A46C', '#F76B15', '#8E4EC6', '#D6409F', '#12A594', '#FFB224', '#3E63DD', '#AB4ABA'];
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('id', 'asteral-motion-paths'); svg.setAttribute('class', 'asteral-motion-ui');
    svg.setAttribute('viewBox', '0 0 ' + W + ' ' + H); svg.setAttribute('width', W); svg.setAttribute('height', H);
    svg.style.cssText = 'position:absolute;left:0;top:0;z-index:2147483647;pointer-events:none;background:rgba(255,255,255,.55)';
    const every = Math.max(1, Math.round(lastTracks.rate / 10));
    lastTracks.tracks.forEach((tr, i) => {
      const c = colors[i % colors.length];
      const pl = document.createElementNS(ns, 'polyline');
      pl.setAttribute('points', tr.pts.map(p => p[0].toFixed(1) + ',' + p[1].toFixed(1)).join(' '));
      pl.setAttribute('fill', 'none'); pl.setAttribute('stroke', c); pl.setAttribute('stroke-width', '3'); pl.setAttribute('stroke-opacity', '0.8');
      svg.appendChild(pl);
      tr.pts.forEach((p, k) => { if (k % every) return; const d = document.createElementNS(ns, 'circle'); d.setAttribute('cx', p[0]); d.setAttribute('cy', p[1]); d.setAttribute('r', '6'); d.setAttribute('fill', c); svg.appendChild(d); });
      const end = tr.pts[tr.pts.length - 1];
      const label = document.createElementNS(ns, 'text');
      label.setAttribute('x', Math.min(W - 420, end[0] + 12)); label.setAttribute('y', Math.max(30, end[1] - 12));
      label.setAttribute('fill', c); label.setAttribute('font-size', '26'); label.setAttribute('font-family', '-apple-system, system-ui, sans-serif'); label.setAttribute('font-weight', '600');
      label.textContent = (i + 1) + '. ' + tr.name;
      svg.appendChild(label);
    });
    stage().appendChild(svg);
    return lastTracks.tracks.length;
  }
  function removeOverlay() { const o = document.getElementById('asteral-motion-paths'); if (o) o.remove(); }

  // ---------- start ----------
  let started = false;
  function start() {
    if (started) return;
    started = true;
    const style = document.createElement('style');
    style.id = 'asteral-motion-style'; style.textContent = css;
    document.head.appendChild(style);
    if (mode === 'canvas') {
      document.documentElement.classList.add('asteral-motion-canvas');
      ui.build();
      let saved = null;
      try { saved = JSON.parse(sessionStorage.getItem('asteral-motion') || 'null'); } catch (_) {}
      if (saved) { loop = saved.loop !== false; seek(Math.min(saved.t || 0, cfg.duration)); }
      else seek(0);
      if (!saved || saved.playing !== false) play();
      window.addEventListener('keydown', e => {
        if (e.target && (e.target.isContentEditable || /INPUT|TEXTAREA/.test(e.target.tagName))) return;
        if (e.key === ' ') { e.preventDefault(); playing ? pause() : play(); }
        else if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') { e.preventDefault(); pause(); seek(now + (e.key === 'ArrowRight' ? 1 : -1) * (e.shiftKey ? 1 : 1 / cfg.fps)); remember(); }
        else if (e.key === 'Home') { e.preventDefault(); seek(0); remember(); }
      });
      window.addEventListener('pagehide', remember);
      // Commenting or editing text pauses playback, so the element stays put.
      new MutationObserver(() => { if (/asteral-mode-(comment|edit)/.test(document.documentElement.className) && playing) pause(); })
        .observe(document.documentElement, { attributes: true, attributeFilter: ['class'] });
      // Live edits to index.html: show the new markup at the current time.
      const st = stage();
      let queued = false;
      if (st) new MutationObserver(() => { if (queued || playing) return; queued = true; requestAnimationFrame(() => { queued = false; apply(now); }); })
        .observe(st, { childList: true, subtree: true });
    } else if (mode === 'present') {
      loop = true; seek(0); play();
      window.addEventListener('keydown', e => { if (e.key === ' ') { e.preventDefault(); playing ? pause() : play(); } });
    } else if (mode === 'capture') {
      seek(cfg.poster !== null && cfg.poster !== undefined ? +cfg.poster : autoPoster());
    } else {
      seek(0);
    }
  }

  const api = {
    __kit: 1,
    setup, render, seek, play, pause,
    get time() { return now; }, get playing() { return playing; }, get duration() { return cfg.duration; }, get fps() { return cfg.fps; }, get scenes() { return cfg.scenes.slice(); },
    tween, track, envelope, progress, clamp, lerp, mixColor, stagger, random, ease, set, split, drawPath, $, $$,
    info() { return { duration: cfg.duration, fps: cfg.fps, scenes: cfg.scenes, size: sizeOf(), loop: !!cfg.loop, hasRender: !!renderFn, errors: errors.slice(), poster: cfg.poster }; },
    poster() { return cfg.poster !== null && cfg.poster !== undefined ? +cfg.poster : autoPoster(); },
    __inspect: inspect, __overlayPaths: overlayPaths, __removeOverlay: removeOverlay,
  };
  window.motion = api;
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => setTimeout(start, 0));
  else setTimeout(start, 0);
})();
/* Asteral Motion blocks: ingredients for render(t). Each returns a function of t; call it from render. */
(function () {
  const M = window.motion;
  if (!M || M.blocks) return;
  const { clamp, lerp, ease, set, split, drawPath, random, track } = M;
  const E = e => typeof e === 'function' ? e : (ease[e] || ease.cubicOut);
  const P = (t, s, d, e) => E(e)(d <= 0 ? (t >= s ? 1 : 0) : clamp((t - s) / d));
  const els = target => !target ? [] : typeof target === 'string' ? Array.from(document.querySelectorAll(target)) : target.nodeType === 1 ? [target] : Array.from(target).filter(Boolean);
  const one = target => els(target)[0];
  const mod = (a, n) => ((a % n) + n) % n;
  const hash = (a, b) => { let h = (Math.imul(a | 0, 374761393) + Math.imul(b | 0, 668265263)) | 0; h = Math.imul(h ^ (h >>> 13), 1274126177); return ((h ^ (h >>> 16)) >>> 0) / 4294967296; };
  const make = (tag, parent, css, cls) => { const e = document.createElement(tag); if (css) e.style.cssText = css; if (cls) e.className = cls; if (parent) parent.appendChild(e); return e; };
  const opts = (o, d) => { o = Object.assign({ at: 0, dur: 0.7, ease: 'expoOut', outEase: 'cubicIn' }, d || {}, o || {}); if (o.outDur === undefined) o.outDur = o.dur * 0.7; return o; };
  const exitP = (t, o, delay) => o.out === undefined ? 0 : P(t, o.out + (delay || 0), o.outDur, o.outEase);
  const done = (fn, start, end) => { fn.start = start; fn.end = end; return fn; };
  const positioned = el => { if (getComputedStyle(el).position === 'static') el.style.position = 'relative'; };
  const rgb = c => { const m = String(c).match(/[\d.]+/g) || [255, 255, 255]; if (String(c)[0] === '#') { let h = c.slice(1); if (h.length === 3) h = h.split('').map(x => x + x).join(''); const v = parseInt(h, 16); return [(v >> 16) & 255, (v >> 8) & 255, v & 255]; } return m.slice(0, 3).map(Number); };
  const rgba = (c, a) => { const v = rgb(c); return 'rgba(' + v[0] + ',' + v[1] + ',' + v[2] + ',' + clamp(a) + ')'; };
  const ranks = (n, from, seed) => {
    const idx = Array.from({ length: n }, (_, i) => i);
    if (from === 'end') return idx.map(i => n - 1 - i);
    if (from === 'center') { const c = (n - 1) / 2; return idx.map(i => Math.abs(i - c)); }
    if (from === 'edges') { const c = (n - 1) / 2; return idx.map(i => c - Math.abs(i - c)); }
    if (from === 'random') { const r = random(seed || 7), k = idx.map(() => r()), out = []; idx.slice().sort((a, b) => k[a] - k[b]).forEach((i, j) => { out[i] = j; }); return out; }
    return idx;
  };
  // Number text like "$4,200+" → prefix "$", value 4200, suffix "+", grouping, decimals.
  const numberFormat = text => {
    const m = String(text).trim().match(/^(\D*?)(-?[\d.,]*\d)(.*)$/);
    if (!m) return { prefix: '', suffix: '', value: 0, decimals: 0, grouped: true };
    const raw = m[2];
    return { prefix: m[1], suffix: m[3], value: parseFloat(raw.replace(/,/g, '')), decimals: (raw.split('.')[1] || '').length, grouped: raw.indexOf(',') >= 0 || Math.abs(parseFloat(raw.replace(/,/g, ''))) >= 10000 };
  };
  const formatNumber = (v, f) => f.prefix + (f.grouped ? v.toLocaleString('en-US', { minimumFractionDigits: f.decimals, maximumFractionDigits: f.decimals }) : v.toFixed(f.decimals)) + f.suffix;

  // A canvas for drawn layers. Behind: under all the stage's content. Front: over it (overlays, transitions).
  function surface(target, o, front) {
    const host = one(target || '.stage');
    if (!host) return null;
    positioned(host);
    const st = document.querySelector('.stage');
    if (st) st.style.isolation = 'isolate';
    const m = o.margin || 0;
    const cv = make('canvas', null, 'position:absolute;pointer-events:none;left:' + (-m) + 'px;top:' + (-m) + 'px;width:calc(100% + ' + 2 * m + 'px);height:calc(100% + ' + 2 * m + 'px);z-index:' + (front ? (o.z || 20) : -1) + ';' + (o.blend ? 'mix-blend-mode:' + o.blend + ';' : ''), 'asteral-ambient mk-canvas');
    if (front) host.appendChild(cv); else host.insertBefore(cv, host.firstChild);
    const s = { cv, ctx: cv.getContext('2d'), w: 0, h: 0, host };
    s.fit = () => {
      const w = Math.max(1, Math.round((host.clientWidth || 1920) + 2 * m)), h = Math.max(1, Math.round((host.clientHeight || 1080) + 2 * m));
      if (w !== s.w || h !== s.h) { s.w = cv.width = w; s.h = cv.height = h; }
      s.ctx.setTransform(1, 0, 0, 1, 0, 0);
      s.ctx.globalAlpha = 1; s.ctx.globalCompositeOperation = 'source-over';
      s.ctx.clearRect(0, 0, s.w, s.h);
      return s;
    };
    return s;
  }

  const B = {};

  // ---------------- TEXT ----------------
  const REVEAL = {
    rise: (a, b) => ({ y: ((1 - a) * 110 - b * 110) + '%' }),
    fall: (a, b) => ({ y: (-(1 - a) * 110 + b * 110) + '%' }),
    fade: (a, b, o) => ({ y: (1 - a) * o.distance * 0.5 - b * o.distance * 0.3, opacity: a * (1 - b) }),
    blur: (a, b, o) => ({ y: (1 - a) * o.distance * 0.3, blur: (1 - a) * 16 + b * 12, opacity: a * (1 - b) }),
    scale: (a, b) => ({ scale: lerp(0.86, 1, a) * lerp(1, 0.94, b), opacity: a * (1 - b) }),
    slide: (a, b, o) => ({ x: (1 - a) * o.distance - b * o.distance * 0.6, opacity: a * (1 - b) }),
    flip: (a, b) => ({ transform: 'perspective(900px) rotateX(' + ((1 - a) * -95 + b * 95) + 'deg)', origin: '50% 100%', opacity: Math.min(1, a * 1.6) * (1 - b) }),
    lift: (a, b, o) => ({ y: (1 - a) * o.distance - b * o.distance * 0.6, opacity: a * (1 - b) }),
  };
  // Text or elements enter piece by piece. by: 'words' | 'chars' | 'lines' | 'none' (the matched elements themselves).
  B.reveal = function (target, o) {
    const by = (o && o.by) || 'words';
    const d = { chars: [0.5, 0.025, 28], words: [0.7, 0.05, 40], lines: [0.8, 0.09, 50], none: [0.7, 0.08, 40] }[by] || [0.7, 0.05, 40];
    o = opts(o, { by, style: 'rise', dur: d[0], stagger: d[1], distance: d[2], from: 'start' });
    const masked = by !== 'none' && (o.style === 'rise' || o.style === 'fall');
    const style = !masked && (o.style === 'rise' || o.style === 'fall') ? 'lift' : o.style;
    const pieces = by === 'none' ? els(target) : split(target, by, { mask: masked });
    const rank = ranks(pieces.length, o.from, o.seed);
    const f = REVEAL[style] || REVEAL.rise;
    const last = Math.max(0, ...rank);
    return done(t => {
      pieces.forEach((el, i) => {
        const a = P(t, o.at + rank[i] * o.stagger, o.dur, o.ease);
        const b = exitP(t, o, rank[i] * o.stagger * 0.5);
        set(el, f(a, b, o));
      });
    }, o.at, o.at + last * o.stagger + o.dur);
  };

  // Types the element's text with a natural cadence and a cursor; out erases it.
  B.typewriter = function (target, o) {
    o = opts(o, { cps: 18, jitter: 0.35, cursor: true, seed: 3 });
    const el = one(target);
    if (!el) return done(() => {}, o.at, o.at);
    const full = el.__mkFull !== undefined ? el.__mkFull : el.textContent;
    el.__mkFull = full;
    el.dataset.mkSelf = 'typewriter';
    const chars = Array.from(full);
    el.textContent = '';
    const text = document.createTextNode('');
    el.appendChild(text);
    const cursor = o.cursor ? make('span', el, 'display:inline-block;width:0.07em;height:1em;margin-left:0.05em;vertical-align:-0.12em;background:currentColor;', 'asteral-ambient mk-cursor') : null;
    const r = random(o.seed);
    let acc = o.at;
    const times = chars.map((ch, i) => { const prev = chars[i - 1] || ''; acc += (1 / o.cps) * (1 + (r() * 2 - 1) * o.jitter) * (/[.,!?;:]/.test(prev) ? 5 : ch === ' ' ? 0.7 : 1); return acc; });
    const end = times.length ? times[times.length - 1] : o.at;
    return done(t => {
      let n = 0;
      while (n < times.length && times[n] <= t) n++;
      if (o.out !== undefined && t > o.out) n = Math.max(0, Math.min(n, chars.length - Math.floor((t - o.out) * o.cps * 2.5)));
      const s = chars.slice(0, n).join('');
      if (text.data !== s) text.data = s;
      if (cursor) {
        const typing = t >= o.at && t <= end + 0.15;
        const on = t < o.at - 0.6 || (o.out !== undefined && n === 0 && t > o.out) ? 0 : typing ? 1 : (Math.floor((t - end) * 1.8) % 2 === 0 ? 1 : 0);
        cursor.style.opacity = String(on);
      }
    }, o.at, end);
  };

  // Characters cycle through glyphs and resolve into the text (decoding). out scrambles it away.
  B.scramble = function (target, o) {
    o = opts(o, { dur: 1.1, charset: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#%&*+=/<>', rate: 20, seed: 11, from: 'start' });
    const el = one(target);
    if (!el) return done(() => {}, o.at, o.at);
    const full = el.__mkFull !== undefined ? el.__mkFull : el.textContent;
    el.__mkFull = full;
    el.dataset.mkSelf = 'scramble';
    const chars = Array.from(full), n = chars.length || 1;
    const rank = ranks(chars.length, o.from, o.seed);
    const set1 = Array.from(o.charset);
    return done(t => {
      let s = '';
      chars.forEach((ch, i) => {
        if (/\s/.test(ch)) { s += ch; return; }
        const k = rank[i] / n;
        const appear = o.at + 0.4 * o.dur * k, resolve = o.at + 0.35 * o.dur + 0.65 * o.dur * k;
        const glyph = set1[Math.floor(hash(i + o.seed * 31, Math.floor(t * o.rate)) * set1.length)];
        if (o.out !== undefined && t >= o.out) {
          const gone = o.out + o.outDur * k;
          s += t >= gone ? ' ' : t >= o.out + o.outDur * k * 0.5 ? glyph : ch;
          return;
        }
        s += t < appear ? ' ' : t < resolve ? glyph : ch;
      });
      if (el.textContent !== s) el.textContent = s;
      el.style.opacity = String(P(t, o.at - 0.05, 0.15, 'linear'));
    }, o.at, o.at + o.dur);
  };

  // Cycles through phrases in place (text "fast|calm|offline" or words: […]); the box resizes to each phrase.
  B.rotate = function (target, o) {
    o = opts(o, { hold: 1.4, dur: 0.6, ease: 'expoInOut' });
    const el = one(target);
    if (!el) return done(() => {}, o.at, o.at);
    const words = o.words || (el.__mkWords || el.textContent.split('|').map(s => s.trim()));
    el.__mkWords = words;
    el.dataset.mkSelf = 'rotate';
    el.textContent = '';
    el.style.display = 'inline-block'; el.style.overflow = 'hidden'; el.style.verticalAlign = 'bottom'; el.style.whiteSpace = 'nowrap';
    const inner = make('span', el, 'display:block;', 'mk-rot');
    inner.dataset.mkSelf = 'rotate';
    const spans = words.map(w => { const s = make('span', inner, 'display:block;width:max-content;', 'mk-rot-word'); s.textContent = w; return s; });
    let lh = 0, widths = [];
    const n = words.length;
    return done(t => {
      if (!lh) { lh = spans[0].offsetHeight || 1; widths = spans.map(s => s.offsetWidth); el.style.height = lh + 'px'; }
      let pos = 0;
      for (let k = 0; k < n - 1; k++) pos += P(t, o.at + k * (o.hold + o.dur) + o.hold, o.dur, o.ease);
      set(inner, { y: -pos * lh });
      const a = Math.floor(pos), b = Math.min(n - 1, a + 1);
      el.style.width = lerp(widths[a], widths[b], pos - a) + 'px';
    }, o.at, o.at + (n - 1) * (o.hold + o.dur));
  };

  // Split-flap board: each character flips through letters to its own.
  B.flap = function (target, o) {
    o = opts(o, { dur: 1.2, stagger: 0.04, flips: 10, charset: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789', seed: 5, tile: 'rgba(0,0,0,0.38)' });
    const pieces = split(target, 'chars', { mask: false });
    els(target).forEach(el => { el.dataset.mkSelf = 'flap'; });
    const set1 = Array.from(o.charset);
    pieces.forEach(p => { p.__mkChar = p.__mkChar || p.textContent; p.style.textAlign = 'center'; p.style.minWidth = '0.62em'; p.style.background = o.tile; p.style.borderRadius = '0.08em'; p.style.margin = '0 0.025em'; p.style.padding = '0 0.05em'; });
    const step = o.dur / o.flips;
    return done(t => {
      pieces.forEach((p, i) => {
        const start = o.at + i * o.stagger, u = (t - start) / step;
        const s = clamp(Math.floor(u), 0, o.flips);
        const ch = s >= o.flips ? p.__mkChar : set1[Math.floor(hash(i + o.seed * 17, s) * set1.length)];
        if (p.textContent !== ch) p.textContent = ch;
        const squash = s < o.flips && u > 0 ? Math.sin(mod(u, 1) * Math.PI) * 0.55 : 0;
        set(p, { scaleY: 1 - squash, opacity: P(t, start - 0.15, 0.15, 'linear') * (1 - exitP(t, o, i * o.stagger * 0.5)) });
      });
    }, o.at, o.at + (pieces.length - 1) * o.stagger + o.dur);
  };

  // A sheen sweeps through the letters (every: repeat period in s). Don't combine with reveal on the same element.
  B.shine = function (target, o) {
    o = opts(o, { dur: 1.1, ease: 'sineInOut', color: 'rgba(255,255,255,0.95)', width: 12, angle: 110, every: 0 });
    const list = els(target).map(el => { const base = getComputedStyle(el).color; el.style.webkitBackgroundClip = 'text'; el.style.backgroundClip = 'text'; el.style.webkitTextFillColor = 'transparent'; return { el, base }; });
    return done(t => {
      let u = t - o.at;
      if (o.every > 0 && u > 0) u = mod(u, o.every);
      const p = u < 0 ? 0 : E(o.ease)(clamp(u / o.dur));
      const pos = lerp(-o.width, 100 + o.width, p);
      for (const { el, base } of list) el.style.backgroundImage = 'linear-gradient(' + o.angle + 'deg,' + base + ' 0%,' + base + ' ' + (pos - o.width) + '%,' + o.color + ' ' + pos + '%,' + base + ' ' + (pos + o.width) + '%,' + base + ' 100%)';
    }, o.at, o.at + o.dur);
  };

  // Colours drift slowly inside the glyphs.
  B.gradient = function (target, o) {
    o = opts(o, { colors: ['#7DD3FC', '#C4B5FD', '#F9A8D4'], speed: 0.08, angle: 90 });
    const list = els(target);
    const stops = o.colors.concat(o.colors[0]).join(',');
    list.forEach(el => { el.style.backgroundImage = 'linear-gradient(' + o.angle + 'deg,' + stops + ')'; el.style.backgroundSize = '300% 100%'; el.style.webkitBackgroundClip = 'text'; el.style.backgroundClip = 'text'; el.style.webkitTextFillColor = 'transparent'; });
    return done(t => { for (const el of list) el.style.backgroundPosition = (mod(t * o.speed, 1) * 150) + '% 50%'; }, o.at, o.at);
  };

  // Outlined letters wipe on, then fill in.
  B.outline = function (target, o) {
    o = opts(o, { dur: 1.0, ease: 'cubicInOut', width: 2, fillDur: 0.6 });
    const list = els(target).map(el => { const c = o.color || getComputedStyle(el).color; el.style.webkitTextStroke = o.width + 'px ' + c; return { el, c }; });
    const fillAt = o.fillAt !== undefined ? o.fillAt : o.at + o.dur * 0.8;
    return done(t => {
      for (const { el, c } of list) {
        const p = P(t, o.at, o.dur, o.ease), q = exitP(t, o);
        set(el, { clip: [0, (1 - p) * 100, 0, q * 100] });
        el.style.webkitTextFillColor = rgba(c, P(t, fillAt, o.fillDur, 'sineInOut'));
      }
    }, o.at, Math.max(o.at + o.dur, fillAt + o.fillDur));
  };

  // RGB split, jitter and slicing in short bursts. reveal: true flickers the element in.
  B.glitch = function (target, o) {
    o = opts(o, { dur: 0.5, amount: 10, rate: 24, seed: 5, colors: ['#FF3B6B', '#22D3EE'], reveal: false, every: 0 });
    const list = els(target);
    list.forEach(el => { el.dataset.mkSelf = 'glitch'; });
    return done(t => {
      let u = t - o.at;
      const active = u >= 0 && (u < o.dur || (o.every > 0 && mod(u, o.every) < o.dur));
      const f = Math.floor(t * o.rate);
      list.forEach((el, i) => {
        if (active && hash(f + i * 7, o.seed) < 0.75) {
          const dx = (hash(f, o.seed + 1) - 0.5) * o.amount;
          el.style.textShadow = dx + 'px 0 ' + o.colors[0] + ',' + (-dx) + 'px 0 ' + o.colors[1];
          const top = hash(f, o.seed + 2) * 70;
          set(el, { x: (hash(f, o.seed + 3) - 0.5) * o.amount * 0.6, skewX: (hash(f, o.seed + 4) - 0.5) * 6, clip: hash(f, o.seed + 5) < 0.4 ? [top, 0, Math.max(0, 100 - top - 12 - hash(f, 9) * 30), 0] : 'none', opacity: o.reveal && u < o.dur ? (hash(f, o.seed + 6) > 0.3 ? 1 : 0.15) : 1 });
        } else {
          el.style.textShadow = 'none';
          set(el, { x: 0, skewX: 0, clip: 'none', opacity: o.reveal && u < 0 ? 0 : 1 });
        }
      });
    }, o.at, o.at + o.dur);
  };

  // A marker, underline or box sweeps in behind an inline element (wrap the words in <span> or <mark>).
  B.highlight = function (target, o) {
    o = opts(o, { dur: 0.55, color: 'var(--accent, #FFD84D)', style: 'marker', stagger: 0.12 });
    const shape = { marker: 'bottom:0.06em;height:0.42em;', underline: 'bottom:-0.04em;height:0.09em;', box: 'top:0;bottom:0;' }[o.style] || 'bottom:0.06em;height:0.42em;';
    const bars = els(target).map(el => { positioned(el); el.style.isolation = 'isolate'; return make('span', el, 'position:absolute;left:-0.08em;right:-0.08em;z-index:-1;border-radius:0.12em;background:' + o.color + ';' + shape, 'mk-highlight'); });
    return done(t => {
      bars.forEach((bar, i) => {
        const p = P(t, o.at + i * o.stagger, o.dur, o.ease), q = exitP(t, o, i * o.stagger * 0.5);
        set(bar, { scaleX: q > 0 ? 1 - q : p, origin: q > 0 ? '100% 50%' : '0% 50%' });
      });
    }, o.at, o.at + (bars.length - 1) * o.stagger + o.dur);
  };

  // Ghost copies trail the text and converge into it.
  B.echo = function (target, o) {
    o = opts(o, { dur: 0.9, copies: 4, distance: 36, dir: 'up' });
    const v = { up: [0, 1], down: [0, -1], left: [1, 0], right: [-1, 0] }[o.dir] || [0, 1];
    const list = els(target).map(el => ({ el, c: getComputedStyle(el).color }));
    return done(t => {
      const p = P(t, o.at, o.dur, o.ease), q = exitP(t, o);
      for (const { el, c } of list) {
        const d = (1 - p) * o.distance;
        const sh = [];
        for (let k = 1; k <= o.copies && p < 1; k++) sh.push((v[0] * k * d) + 'px ' + (v[1] * k * d) + 'px 0 ' + rgba(c, (1 - k / (o.copies + 1)) * 0.5 * (1 - p)));
        el.style.textShadow = sh.length ? sh.join(',') : 'none';
        set(el, { x: v[0] * d * 0.4, y: v[1] * d * 0.4 - q * 30, opacity: P(t, o.at, o.dur * 0.3, 'quadOut') * (1 - q) });
      }
    }, o.at, o.at + o.dur);
  };

  // ---------------- NUMBERS & DATA ----------------
  // Counts up to the number already written in the element ("$4,200+" keeps "$", "," and "+"), or to `to`.
  B.count = function (target, o) {
    o = opts(o, { dur: 1.6, from: 0, stagger: 0.1 });
    const list = els(target).map(el => {
      const f = el.__mkFmt || (el.__mkFmt = numberFormat(el.textContent));
      const g = Object.assign({}, f);
      if (o.to !== undefined) g.value = +o.to;
      if (o.decimals !== undefined) g.decimals = o.decimals;
      if (o.prefix !== undefined) g.prefix = o.prefix;
      if (o.suffix !== undefined) g.suffix = o.suffix;
      el.style.fontVariantNumeric = 'tabular-nums';
      el.dataset.mkSelf = 'count';
      return { el, g };
    });
    return done(t => {
      list.forEach(({ el, g }, i) => { const s = formatNumber(lerp(o.from, g.value, P(t, o.at + i * o.stagger, o.dur, o.ease)), g); if (el.textContent !== s) el.textContent = s; });
    }, o.at, o.at + (list.length - 1) * o.stagger + o.dur);
  };

  // Rolling digit columns, like a mechanical counter, landing on the number written in the element.
  B.odometer = function (target, o) {
    o = opts(o, { dur: 1.8, stagger: 0.06, spins: 1 });
    const el = one(target);
    if (!el) return done(() => {}, o.at, o.at);
    const f = el.__mkFmt || (el.__mkFmt = numberFormat(el.textContent));
    if (o.to !== undefined) f.value = +o.to;
    const text = formatNumber(f.value, f);
    el.textContent = '';
    el.style.whiteSpace = 'nowrap'; el.style.fontVariantNumeric = 'tabular-nums';
    el.dataset.mkSelf = 'odometer';
    const cols = [];
    for (const ch of text) {
      if (/\d/.test(ch)) {
        const col = make('span', el, 'display:inline-block;height:1.1em;line-height:1.1em;overflow:hidden;vertical-align:top;', 'mk-odometer');
        const stack = make('span', col, 'display:block;', 'asteral-ambient');
        for (let k = 0; k < 30; k++) make('span', stack, 'display:block;height:1.1em;', 'asteral-ambient').textContent = String(k % 10);
        cols.push({ stack, d: +ch });
      } else make('span', el, 'display:inline-block;line-height:1.1em;vertical-align:top;').textContent = ch;
    }
    return done(t => {
      cols.forEach((c, j) => {
        const spins = Math.min(2, o.spins + (j >= cols.length - 2 ? 1 : 0));
        const pos = lerp(0, 10 * spins + c.d, P(t, o.at + j * o.stagger, o.dur, o.ease));
        set(c.stack, { y: (-pos * 1.1) + 'em' });
      });
    }, o.at, o.at + (cols.length - 1) * o.stagger + o.dur);
  };

  // Bars grow from their base, one after another; a [data-count] element inside a bar counts with it.
  B.bars = function (target, o) {
    o = opts(o, { dur: 0.9, stagger: 0.08, axis: 'y' });
    const list = els(target).map(el => ({ el, label: el.querySelector('[data-count]') }));
    list.forEach(({ label }) => { if (label) { label.__mkFmt = numberFormat(label.dataset.count || label.textContent); label.style.fontVariantNumeric = 'tabular-nums'; } });
    return done(t => {
      list.forEach(({ el, label }, i) => {
        const p = P(t, o.at + i * o.stagger, o.dur, o.ease), q = exitP(t, o, i * o.stagger * 0.4);
        const s = p * (1 - q);
        set(el, o.axis === 'x' ? { scaleX: s, origin: '0% 50%' } : { scaleY: s, origin: '50% 100%' });
        if (label) { const g = label.__mkFmt; label.textContent = formatNumber(g.value * P(t, o.at + i * o.stagger, o.dur * 1.1, 'expoOut'), g); label.style.opacity = String(clamp(p * 2 - 0.6)); }
      });
    }, o.at, o.at + (list.length - 1) * o.stagger + o.dur);
  };

  // A line chart: the SVG path draws, an optional dot rides its tip, an optional area fades up under it.
  B.chart = function (target, o) {
    o = opts(o, { dur: 1.6, ease: 'cubicInOut' });
    const path = one(target), dot = one(o.dot), area = one(o.area);
    if (!path) return done(() => {}, o.at, o.at);
    const L = path.getTotalLength();
    if (area) { area.style.transformBox = 'fill-box'; area.style.transformOrigin = '50% 100%'; }
    return done(t => {
      const p = P(t, o.at, o.dur, o.ease), q = exitP(t, o);
      drawPath(path, p);
      path.style.opacity = String(1 - q);
      if (dot) { const pt = path.getPointAtLength(L * p); dot.setAttribute('cx', pt.x); dot.setAttribute('cy', pt.y); dot.style.opacity = String(P(t, o.at, 0.2, 'linear') * (1 - q)); }
      if (area) set(area, { scaleY: lerp(0.6, 1, P(t, o.at + o.dur * 0.5, o.dur * 0.6, 'expoOut')), opacity: P(t, o.at + o.dur * 0.5, o.dur * 0.6, 'cubicOut') * (1 - q) });
    }, o.at, o.at + o.dur * 1.1);
  };

  // A progress ring: an SVG <circle> fills to `to` (0–1); `label` counts to the percentage.
  B.ring = function (target, o) {
    o = opts(o, { dur: 1.4, to: 0.75 });
    const c = one(target), label = one(o.label);
    if (!c) return done(() => {}, o.at, o.at);
    const r = +c.getAttribute('r') || 50, C = 2 * Math.PI * r;
    c.style.strokeDasharray = C + ' ' + C; c.style.transformBox = 'fill-box'; c.style.transformOrigin = '50% 50%'; c.style.transform = 'rotate(-90deg)';
    if (label) label.style.fontVariantNumeric = 'tabular-nums';
    return done(t => {
      const p = P(t, o.at, o.dur, o.ease), q = exitP(t, o);
      c.style.strokeDashoffset = String(C * (1 - o.to * p * (1 - q)));
      if (label) { const v = Math.round(o.to * 100 * p) + '%'; if (label.textContent !== v) label.textContent = v; }
    }, o.at, o.at + o.dur);
  };

  // A field of dots that pops in as a wave from an origin; wave > 0 keeps it breathing.
  B.dots = function (target, o) {
    o = opts(o, { cols: 24, rows: 13, dur: 0.6, stagger: 0.035, from: 'center', color: 'rgba(255,255,255,0.45)', size: 4, wave: 0, waveSpeed: 0.8, front: false });
    const s = surface(target, o, o.front);
    if (!s) return done(() => {}, o.at, o.at);
    const back = E('backOut');
    return done(t => {
      s.fit();
      const { ctx, w, h } = s, cw = w / o.cols, ch = h / o.rows;
      const ox = o.from === 'left' ? 0 : o.from === 'right' ? o.cols - 1 : Array.isArray(o.from) ? o.from[0] : (o.cols - 1) / 2;
      const oy = Array.isArray(o.from) ? o.from[1] : (o.rows - 1) / 2;
      ctx.fillStyle = o.color;
      for (let y = 0; y < o.rows; y++) for (let x = 0; x < o.cols; x++) {
        const d = Math.hypot(x - ox, y - oy);
        const p = back(clamp((t - o.at - d * o.stagger) / o.dur)) * (1 - exitP(t, o, d * o.stagger * 0.4));
        if (p <= 0.001) continue;
        const r = Math.max(0, o.size * p * (1 + o.wave * Math.sin(t * o.waveSpeed * Math.PI * 2 - d * 0.6)));
        ctx.beginPath(); ctx.arc((x + 0.5) * cw, (y + 0.5) * ch, r, 0, Math.PI * 2); ctx.fill();
      }
    }, o.at, o.at + Math.hypot(o.cols, o.rows) * 0.5 * o.stagger + o.dur);
  };

  // ---------------- SHAPES & LOGOS ----------------
  // SVG strokes draw on one after another, then their fill fades in.
  B.draw = function (target, o) {
    o = opts(o, { dur: 1.2, ease: 'cubicInOut', stagger: 0.1, fill: true, fillDur: 0.6, width: 2 });
    const shapes = [];
    for (const el of els(target)) {
      const list = el.tagName.toLowerCase() === 'svg' ? el.querySelectorAll('path,line,polyline,polygon,circle,ellipse,rect') : [el];
      for (const s of list) {
        const cs = getComputedStyle(s);
        const fill = cs.fill && cs.fill !== 'none' && !/rgba\(0, 0, 0, 0\)/.test(cs.fill);
        if (cs.stroke === 'none') { s.style.stroke = fill ? cs.fill : 'currentColor'; s.style.strokeWidth = String(o.width); }
        shapes.push({ s, fill, fo: +cs.fillOpacity || 1 });
      }
    }
    return done(t => {
      const q = exitP(t, o);
      shapes.forEach(({ s, fill, fo }, i) => {
        drawPath(s, P(t, o.at + i * o.stagger, o.dur, o.ease));
        if (fill) s.style.fillOpacity = String(o.fill ? fo * P(t, o.at + i * o.stagger + o.dur * 0.75, o.fillDur, 'sineInOut') : 0);
        s.style.opacity = String(1 - q);
      });
    }, o.at, o.at + (shapes.length - 1) * o.stagger + o.dur + (o.fill ? o.fillDur * 0.75 : 0));
  };

  // Scales in on a spring with a blur that clears: logos, icons, badges.
  B.pop = function (target, o) {
    o = opts(o, { dur: 0.9, from: 0.7, blur: 10, rotate: 0, stagger: 0.06, ease: ease.spring({ stiffness: 180, damping: 14 }) });
    const list = els(target);
    return done(t => {
      list.forEach((el, i) => {
        const st = o.at + i * o.stagger, e = P(t, st, o.dur, o.ease), q = exitP(t, o, i * o.stagger * 0.5);
        set(el, { scale: lerp(o.from, 1, e) * lerp(1, 0.92, q), rotate: (1 - e) * o.rotate, opacity: P(t, st, o.dur * 0.3, 'quadOut') * (1 - q), blur: (1 - P(t, st, o.dur * 0.5, 'cubicOut')) * o.blur + q * 6 });
      });
    }, o.at, o.at + (list.length - 1) * o.stagger + o.dur);
  };

  // Lines, dots or rings burst out from the centre of an element: an accent on an impact.
  B.burst = function (target, o) {
    o = opts(o, { dur: 0.8, count: 12, radius: [60, 220], color: 'var(--accent, #FFD84D)', width: 3, shape: 'lines', seed: 3, offset: [0, 0] });
    const s = surface(target, { margin: o.radius[1] + 20, z: 25 }, true);
    if (!s) return done(() => {}, o.at, o.at);
    const r = random(o.seed), jit = Array.from({ length: o.count }, () => [r() * 0.3 - 0.15, 0.8 + r() * 0.4]);
    let color = '';
    return done(t => {
      s.fit();
      const u = progress01(t, o.at, o.dur);
      if (u <= 0 || u >= 1) return;
      if (!color) color = o.color.indexOf('var(') === 0 ? getComputedStyle(s.host).getPropertyValue(o.color.slice(4, -1).split(',')[0].trim()).trim() || '#FFD84D' : o.color;
      const { ctx, w, h } = s, cx = w / 2 + o.offset[0], cy = h / 2 + o.offset[1], [R0, R1] = o.radius;
      ctx.strokeStyle = color; ctx.fillStyle = color; ctx.lineCap = 'round';
      const head = E('expoOut')(u), tail = E('expoOut')(clamp((u - 0.2) / 0.8));
      for (let i = 0; i < o.count; i++) {
        const a = (i / o.count + jit[i][0] / o.count) * Math.PI * 2, k = jit[i][1];
        const ca = Math.cos(a), sa = Math.sin(a);
        if (o.shape === 'rings') { if (i) break; ctx.globalAlpha = 1 - u; ctx.lineWidth = o.width * (1 - u) * 2 + 0.5; ctx.beginPath(); ctx.arc(cx, cy, lerp(R0, R1, head), 0, Math.PI * 2); ctx.stroke(); continue; }
        if (o.shape === 'dots') { const rr = lerp(R0, R1 * k, head); ctx.globalAlpha = 1; ctx.beginPath(); ctx.arc(cx + ca * rr, cy + sa * rr, o.width * 1.6 * (1 - u), 0, Math.PI * 2); ctx.fill(); continue; }
        const r1 = lerp(R0, R1 * k, head), r0 = lerp(R0, R1 * k, tail);
        ctx.lineWidth = o.width; ctx.beginPath(); ctx.moveTo(cx + ca * r0, cy + sa * r0); ctx.lineTo(cx + ca * r1, cy + sa * r1); ctx.stroke();
      }
    }, o.at, o.at + o.dur);
  };
  const progress01 = (t, s, d) => d <= 0 ? (t >= s ? 1 : 0) : (t - s) / d;

  // Items orbit an ellipse around their resting point (place them all at the centre in CSS).
  B.orbit = function (target, o) {
    o = opts(o, { radius: 300, tilt: 0.32, speed: 0.08, ramp: 0.8, phase: 0, depth: 0.25, dur: 1.0 });
    const items = els(target);
    items.forEach(el => el.classList.add('asteral-ambient'));
    return done(t => {
      const u = t - o.at, turns = u <= 0 ? 0 : u < o.ramp ? u * u / (2 * o.ramp) : u - o.ramp / 2;
      const R = o.radius * P(t, o.at, o.dur, 'expoOut') * (1 - exitP(t, o));
      items.forEach((el, k) => {
        const a = (o.phase + turns * o.speed + k / items.length) * Math.PI * 2;
        const z = Math.sin(a);
        set(el, { x: Math.cos(a) * R, y: z * R * o.tilt, scale: 1 + o.depth * z, opacity: lerp(0.5, 1, (z + 1) / 2) * P(t, o.at, 0.4, 'linear') });
        el.style.zIndex = String(Math.round(z * 100) + 100);
      });
    }, o.at, o.at + o.dur);
  };

  // An element travels along an SVG path (it should rest where the path starts or anywhere; offsets are computed).
  B.followPath = function (target, o) {
    o = opts(o, { dur: 2, ease: 'cubicInOut', rotate: true });
    const el = one(target), path = one(o.path);
    if (!el || !path) return done(() => {}, o.at, o.at);
    const svg = path.ownerSVGElement, L = path.getTotalLength();
    const st = document.querySelector('.stage');
    let rest = null;
    return done(t => {
      const scale = st ? st.getBoundingClientRect().width / (st.offsetWidth || 1) : 1;
      const sr = svg.getBoundingClientRect();
      if (!rest) { const prev = el.style.transform; el.style.transform = 'none'; const r = el.getBoundingClientRect(); rest = [(r.left + r.width / 2 - sr.left) / scale, (r.top + r.height / 2 - sr.top) / scale]; el.style.transform = prev; }
      const p = P(t, o.at, o.dur, o.ease), l = L * p;
      const m = path.getScreenCTM();
      const at = q => { const pt = path.getPointAtLength(q); const s = new DOMPoint(pt.x, pt.y).matrixTransform(m); return [(s.x - sr.left) / scale, (s.y - sr.top) / scale]; };
      const a = at(l), b = at(Math.min(L, l + 1)), c = at(Math.max(0, l - 1));
      set(el, { x: a[0] - rest[0], y: a[1] - rest[1], rotate: o.rotate ? Math.atan2(b[1] - c[1], b[0] - c[0]) * 180 / Math.PI : undefined, opacity: 1 - exitP(t, o) });
    }, o.at, o.at + o.dur);
  };

  // ---------------- SCENES, TRANSITIONS, CAMERA ----------------
  // A whole section enters and leaves. enter/exit: fade, rise, slide, scale, blur, wipe, iris, none. dir for rise/slide/wipe.
  B.scene = function (target, o) {
    o = opts(o, { dur: 0.8, enter: 'fade', dir: 'up', distance: 60 });
    if (o.exit === undefined) o.exit = o.enter;
    const list = els(target);
    const vec = { up: [0, 1], down: [0, -1], left: [1, 0], right: [-1, 0] }[o.dir] || [0, 1];
    const look = (type, a, entering) => {
      const k = entering ? 1 - a : -a; // remaining entrance offset, or exit offset (continues the same way)
      switch (type) {
        case 'none': return { opacity: entering ? (a > 0 ? 1 : 0) : (a < 1 ? 1 : 0) };
        case 'rise': return { x: vec[0] * k * o.distance, y: vec[1] * k * o.distance, opacity: entering ? a : 1 - a };
        case 'slide': return { x: (vec[0] * k * 100) + '%', y: (vec[1] * k * 100) + '%', opacity: 1 };
        case 'scale': return { scale: entering ? lerp(0.92, 1, a) : lerp(1, 1.06, a), opacity: entering ? a : 1 - a };
        case 'blur': return { blur: entering ? (1 - a) * 20 : a * 20, opacity: entering ? a : 1 - a };
        case 'wipe': {
          const hide = entering ? (1 - a) * 100 : a * 100;
          const c = { up: [hide, 0, 0, 0], down: [0, 0, hide, 0], left: [0, 0, 0, hide], right: [0, hide, 0, 0] }[o.dir] || [hide, 0, 0, 0];
          const e = entering ? c : { up: [0, 0, hide, 0], down: [hide, 0, 0, 0], left: [0, hide, 0, 0], right: [0, 0, 0, hide] }[o.dir] || c;
          return { clip: e, opacity: 1 };
        }
        case 'iris': return { clip: 'circle(' + ((entering ? a : 1 - a) * 75) + '% at 50% 50%)', opacity: 1 };
        default: return { opacity: entering ? a : 1 - a };
      }
    };
    return done(t => {
      for (const el of list) {
        const exiting = o.out !== undefined && t >= o.out;
        const v = exiting ? look(o.exit, P(t, o.out, o.outDur, o.outEase), false) : look(o.enter, P(t, o.at, o.dur, o.ease), true);
        set(el, Object.assign({ x: 0, y: 0, scale: 1, blur: 0, clip: 'none' }, v));
      }
    }, o.at, o.at + o.dur);
  };

  // A full-frame cover that hides a cut: it closes, the scene changes at its middle (fn.mid), then it opens.
  // type: wipe, blinds, pixels, shutter, circle, slash. colors: one or more layers.
  B.transition = function (target, o) {
    o = opts(o, { dur: 1.0, type: 'wipe', colors: null, color: '#111111', count: 8, dir: 'right', ease: 'cubicInOut', seed: 9 });
    const s = surface(target || '.stage', { z: 30 }, true);
    const colors = o.colors || [o.color];
    const fn = done(t => {
      if (!s) return;
      s.fit();
      const u = progress01(t, o.at, o.dur);
      if (u <= 0 || u >= 1) return;
      const { ctx } = s;
      let W = s.w, H = s.h;
      if (o.dir === 'left') ctx.setTransform(-1, 0, 0, 1, s.w, 0);
      else if (o.dir === 'down') { ctx.setTransform(0, 1, 1, 0, 0, 0); W = s.h; H = s.w; }
      else if (o.dir === 'up') { ctx.setTransform(0, -1, 1, 0, 0, s.h); W = s.h; H = s.w; }
      colors.forEach((col, layer) => {
        const lag = layer * 0.06, lu = clamp((u - lag) / (1 - lag * colors.length + lag) );
        const closing = lu < 0.5, c = closing ? E(o.ease)(lu * 2) : E(o.ease)((lu - 0.5) * 2);
        ctx.fillStyle = col;
        if (o.type === 'blinds') {
          const n = o.count, bh = H / n;
          for (let i = 0; i < n; i++) {
            const li = clamp(lu * 1.4 - i / n * 0.4), lc = li < 0.5 ? E(o.ease)(li * 2) : E(o.ease)((li - 0.5) * 2);
            if (li < 0.5) ctx.fillRect(0, i * bh, W, bh * lc); else ctx.fillRect(0, i * bh + bh * lc, W, bh * (1 - lc) + 0.5);
          }
        } else if (o.type === 'pixels') {
          const cols = o.count * 2, cell = W / cols, rows = Math.ceil(H / cell);
          for (let y = 0; y < rows; y++) for (let x = 0; x < cols; x++) {
            const r = hash(x + 1000 * layer, y + o.seed * 97);
            if (closing ? c > r : c < r) ctx.fillRect(Math.floor(x * cell), Math.floor(y * cell), Math.ceil(cell) + 1, Math.ceil(cell) + 1);
          }
        } else if (o.type === 'shutter') {
          const half = H / 2 * (closing ? c : 1 - c);
          ctx.fillRect(0, 0, W, half); ctx.fillRect(0, H - half, W, half);
        } else if (o.type === 'circle') {
          const R = Math.hypot(W, H) / 2;
          ctx.beginPath();
          if (closing) ctx.arc(W / 2, H / 2, R * c, 0, Math.PI * 2);
          else { ctx.rect(0, 0, W, H); ctx.arc(W / 2, H / 2, R * c, 0, Math.PI * 2, true); }
          ctx.fill('evenodd');
        } else if (o.type === 'slash') {
          const sk = W * 0.3, bw = W * 2, x = lerp(-bw, W + sk, E(o.ease)(lu));
          ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x + bw, 0); ctx.lineTo(x + bw - sk, H); ctx.lineTo(x - sk, H); ctx.closePath(); ctx.fill();
        } else {
          if (closing) ctx.fillRect(0, 0, W * c, H); else ctx.fillRect(W * c, 0, W * (1 - c) + 1, H);
        }
      });
    }, o.at, o.at + o.dur);
    fn.mid = o.at + o.dur / 2;
    return fn;
  };

  // Keyframed camera on a wrapper: keys [[time, { x, y, scale, rotate }], …]; shake adds a gentle handheld drift.
  B.camera = function (target, o) {
    o = opts(o, { keys: [[0, { scale: 1 }], [8, { scale: 1.05 }]], ease: 'sineInOut', shake: 0, shakeSpeed: 0.5, seed: 2, origin: '50% 50%' });
    const list = els(target);
    const props = ['x', 'y', 'scale', 'rotate'];
    const tracks = {};
    for (const p of props) {
      const keys = o.keys.filter(k => k[1][p] !== undefined).map(k => [k[0], k[1][p], k[1].ease || o.ease]);
      tracks[p] = keys.length ? keys : null;
    }
    const r = random(o.seed), ph = Array.from({ length: 6 }, () => r() * 6.28);
    const noise = (t, i) => Math.sin(t * o.shakeSpeed * 6.28 + ph[i]) * 0.6 + Math.sin(t * o.shakeSpeed * 2.7 * 6.28 + ph[i + 3]) * 0.4;
    const last = o.keys.length ? o.keys[o.keys.length - 1][0] : 0;
    return done(t => {
      const v = {};
      for (const p of props) v[p] = tracks[p] ? track(t, tracks[p]) : (p === 'scale' ? 1 : 0);
      if (o.shake) { v.x += noise(t, 0) * o.shake; v.y += noise(t, 1) * o.shake; v.rotate += noise(t, 2) * o.shake * 0.03; }
      for (const el of list) set(el, { x: v.x, y: v.y, scale: v.scale, rotate: v.rotate, origin: o.origin });
    }, o.keys.length ? o.keys[0][0] : 0, last);
  };

  // Layers marked data-depth="0.2 … 1.5" pan at different speeds between at and at + dur.
  B.parallax = function (target, o) {
    o = opts(o, { dur: 8, x: -120, y: 0, scale: 0, ease: 'sineInOut' });
    const list = els(target);
    return done(t => {
      const p = P(t, o.at, o.dur, o.ease) - 0.5;
      for (const el of list) { const d = +(el.dataset.depth || 1); set(el, { x: o.x * d * p, y: o.y * d * p, scale: 1 + o.scale * d * (p + 0.5) }); }
    }, o.at, o.at + o.dur);
  };

  // Cards deal in (fly up with a twist) or spread out of a stack into their places.
  B.cards = function (target, o) {
    o = opts(o, { dur: 0.9, stagger: 0.09, style: 'deal', rotate: 10, distance: 520, seed: 4, ease: ease.spring({ stiffness: 160, damping: 17 }) });
    const items = els(target);
    const r = random(o.seed), tw = items.map(() => (r() * 2 - 1));
    let offs = null;
    return done(t => {
      if (o.style === 'stack' && !offs) { const a = items[0]; offs = items.map(el => [a.offsetLeft - el.offsetLeft, a.offsetTop - el.offsetTop]); }
      items.forEach((el, i) => {
        const q = exitP(t, o, i * o.stagger * 0.5);
        if (o.style === 'stack') {
          const show = P(t, o.at + i * 0.05, 0.35, 'cubicOut'), e = P(t, o.at + 0.3 + i * o.stagger, o.dur, o.ease);
          set(el, { x: offs[i][0] * (1 - e), y: offs[i][1] * (1 - e) - q * 60, rotate: (1 - e) * (i - (items.length - 1) / 2) * 3, scale: lerp(0.94, 1, show), opacity: show * (1 - q) });
        } else {
          const st = o.at + i * o.stagger, e = P(t, st, o.dur, o.ease);
          set(el, { y: (1 - e) * (o.distance + i * 20) - q * 80, rotate: (1 - e) * tw[i] * o.rotate * 2, opacity: P(t, st, 0.25, 'linear') * (1 - q) });
        }
      });
    }, o.at, o.at + (o.style === 'stack' ? 0.3 : 0) + (items.length - 1) * o.stagger + o.dur);
  };

  // Lower third: children [data-lt="bar"], [data-lt="name"], [data-lt="title"] (or the first three children).
  B.lowerThird = function (target, o) {
    o = opts(o, { dur: 0.7 });
    const el = one(target);
    if (!el) return done(() => {}, o.at, o.at);
    const pick = (k, i) => el.querySelector('[data-lt="' + k + '"]') || el.children[i];
    const bar = pick('bar', 0), name = pick('name', 1), title = pick('title', 2);
    return done(t => {
      const q = exitP(t, o);
      if (bar) set(bar, { scaleX: q > 0 ? 1 - P(t, o.out + o.outDur * 0.3, o.outDur * 0.7, o.outEase) : P(t, o.at, o.dur, o.ease), origin: q > 0 ? '100% 50%' : '0% 50%' });
      if (name) { const p = P(t, o.at + 0.15, o.dur, o.ease); set(name, { x: (1 - p) * 24, clip: [0, (1 - p) * 100, 0, q * 100] }); }
      if (title) { const p = P(t, o.at + 0.3, o.dur, o.ease), qq = exitP(t, o, -0.05); set(title, { y: (1 - p) * 14, opacity: p * (1 - qq) }); }
    }, o.at, o.at + 0.3 + o.dur);
  };

  // A ticker: the element's children scroll endlessly (speed px/s; dir -1 left, 1 right).
  B.marquee = function (target, o) {
    o = opts(o, { speed: 90, dir: -1, gap: 64 });
    const el = one(target);
    if (!el) return done(() => {}, o.at, o.at);
    el.style.overflow = 'hidden'; el.style.whiteSpace = 'nowrap';
    const inner = make('div', null, 'display:inline-flex;gap:' + o.gap + 'px;', 'asteral-ambient mk-marquee');
    while (el.firstChild) inner.appendChild(el.firstChild);
    el.appendChild(inner);
    const kids = Array.from(inner.children);
    for (let k = 0; k < 2; k++) kids.forEach(c => { const d = c.cloneNode(true); d.setAttribute('aria-hidden', 'true'); inner.appendChild(d); });
    inner.querySelectorAll('*').forEach(c => c.classList.add('asteral-ambient'));
    let unit = 0;
    return done(t => {
      if (!unit) unit = (inner.scrollWidth + o.gap) / 3 || 1;
      const d = mod(o.speed * (t - o.at), unit);
      set(inner, { x: o.dir < 0 ? -d : d - unit });
    }, o.at, o.at);
  };

  // A short emphasis on something already on screen: pulse, shake, nudge or tilt.
  B.attention = function (target, o) {
    o = opts(o, { dur: 0.6, style: 'pulse' });
    const list = els(target);
    return done(t => {
      const p = clamp((t - o.at) / o.dur), env = Math.sin(p * Math.PI);
      const a = o.amount;
      for (const el of list) {
        if (o.style === 'shake') set(el, { x: (a || 14) * Math.sin(p * Math.PI * 6) * (1 - p) });
        else if (o.style === 'nudge') set(el, { y: -(a || 16) * env });
        else if (o.style === 'tilt') set(el, { rotate: (a || 4) * Math.sin(p * Math.PI * 3) * (1 - p) });
        else set(el, { scale: 1 + (a || 0.06) * env });
      }
    }, o.at, o.at + o.dur);
  };

  // A light streak sweeps across a card, image or button (every: repeat period).
  B.glare = function (target, o) {
    o = opts(o, { dur: 0.9, ease: 'sineInOut', width: 22, angle: 18, color: 'rgba(255,255,255,0.35)', every: 0 });
    const bands = els(target).map(host => {
      positioned(host);
      const wrap = make('div', host, 'position:absolute;inset:0;overflow:hidden;pointer-events:none;border-radius:inherit;z-index:2;', 'asteral-ambient');
      return make('div', wrap, 'position:absolute;top:-50%;bottom:-50%;width:' + o.width + '%;background:linear-gradient(90deg,transparent,' + o.color + ',transparent);transform:rotate(' + o.angle + 'deg);', 'asteral-ambient');
    });
    return done(t => {
      let u = t - o.at;
      if (o.every > 0 && u > 0) u = mod(u, o.every);
      const p = u < 0 ? 0 : E(o.ease)(clamp(u / o.dur));
      for (const b of bands) b.style.left = lerp(-o.width * 1.6, 100 + o.width * 0.6, p) + '%';
    }, o.at, o.at + o.dur);
  };

  // ---------------- BACKGROUNDS & TEXTURE (drawn; target an empty full-size div, or the stage) ----------------
  // Soft glowing colour fields drifting slowly.
  B.aurora = function (target, o) {
    o = opts(o, { colors: ['#38BDF8', '#A78BFA', '#F472B6'], base: null, speed: 0.05, size: 0.6, alpha: 0.55, seed: 21 });
    const s = surface(target, o, false);
    const r = random(o.seed), blobs = o.colors.map(() => [r() * 6.28, r() * 6.28, 0.6 + r() * 0.8, 0.5 + r() * 0.9]);
    return done(t => {
      if (!s) return;
      s.fit();
      const { ctx, w, h } = s;
      if (o.base) { ctx.fillStyle = o.base; ctx.fillRect(0, 0, w, h); }
      ctx.globalCompositeOperation = 'screen';
      o.colors.forEach((c, i) => {
        const b = blobs[i], a = t * o.speed * Math.PI * 2;
        const cx = w * (0.5 + 0.36 * Math.sin(a * b[2] + b[0])), cy = h * (0.5 + 0.3 * Math.cos(a * b[3] + b[1]));
        const R = o.size * Math.max(w, h) * (0.85 + 0.15 * Math.sin(a * 1.3 + b[0]));
        const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, R);
        g.addColorStop(0, rgba(c, o.alpha)); g.addColorStop(1, rgba(c, 0));
        ctx.fillStyle = g; ctx.fillRect(0, 0, w, h);
      });
    }, o.at, o.at);
  };

  // Drifting particles; twinkle, and links (px) joins near neighbours like a constellation.
  B.particles = function (target, o) {
    o = opts(o, { count: 90, color: '#FFFFFF', size: [1, 3], speed: 18, drift: 'up', twinkle: true, links: 0, alpha: 0.7, seed: 12, front: false });
    const s = surface(target, o, o.front);
    const r = random(o.seed);
    const ps = Array.from({ length: o.count }, () => { const a = r() * 6.28; return { x: r(), y: r(), vx: o.drift === 'up' ? (r() - 0.5) * 0.3 : Math.cos(a), vy: o.drift === 'up' ? -(0.5 + r()) : Math.sin(a), s: lerp(o.size[0], o.size[1], r()), ph: r() * 6.28, f: 0.5 + r() * 1.5 }; });
    return done(t => {
      if (!s) return;
      s.fit();
      const { ctx, w, h } = s, u = t - o.at;
      const pts = ps.map(p => [mod(p.x * (w + 40) + p.vx * o.speed * u, w + 40) - 20, mod(p.y * (h + 40) + p.vy * o.speed * u, h + 40) - 20]);
      const fade = P(t, o.at, 0.8, 'sineInOut') * (1 - exitP(t, o));
      if (o.links > 0) {
        ctx.strokeStyle = o.color; ctx.lineWidth = 1;
        for (let i = 0; i < pts.length; i++) for (let j = i + 1; j < pts.length; j++) {
          const d = Math.hypot(pts[i][0] - pts[j][0], pts[i][1] - pts[j][1]);
          if (d < o.links) { ctx.globalAlpha = (1 - d / o.links) * 0.35 * o.alpha * fade; ctx.beginPath(); ctx.moveTo(pts[i][0], pts[i][1]); ctx.lineTo(pts[j][0], pts[j][1]); ctx.stroke(); }
        }
      }
      ctx.fillStyle = o.color;
      ps.forEach((p, i) => {
        ctx.globalAlpha = o.alpha * fade * (o.twinkle ? 0.55 + 0.45 * Math.sin(t * p.f * 2 + p.ph) : 1);
        ctx.beginPath(); ctx.arc(pts[i][0], pts[i][1], p.s, 0, Math.PI * 2); ctx.fill();
      });
    }, o.at, o.at + 0.8);
  };

  // Flowing line waves, like silk or sound.
  B.lines = function (target, o) {
    o = opts(o, { count: 26, amplitude: 60, speed: 0.12, color: 'rgba(255,255,255,0.35)', width: 1.2, spread: 0.5, freq: 1.1, front: false });
    const s = surface(target, o, o.front);
    return done(t => {
      if (!s) return;
      s.fit();
      const { ctx, w, h } = s, ph = t * o.speed * Math.PI * 2, fade = P(t, o.at, 1, 'sineInOut') * (1 - exitP(t, o));
      ctx.strokeStyle = o.color; ctx.lineWidth = o.width;
      for (let i = 0; i < o.count; i++) {
        const yb = h * (0.5 + o.spread * (i / Math.max(1, o.count - 1) - 0.5));
        ctx.globalAlpha = fade * (0.35 + 0.65 * Math.sin(Math.PI * (i + 0.5) / o.count));
        ctx.beginPath();
        for (let x = 0; x <= w + 16; x += 16) {
          const k = x / w, env = Math.sin(Math.PI * k);
          const y = yb + o.amplitude * env * (Math.sin(k * 6.28 * o.freq + ph + i * 0.22) * 0.7 + Math.sin(k * 6.28 * o.freq * 2.3 - ph * 0.8 + i * 0.13) * 0.3);
          if (x === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
        }
        ctx.stroke();
      }
    }, o.at, o.at + 1);
  };

  // A perspective grid floor rolling towards the viewer.
  B.floor = function (target, o) {
    o = opts(o, { color: 'rgba(120,200,255,0.55)', speed: 160, spacing: 120, horizon: 0.55, verticals: 26, width: 1.5, front: false });
    const s = surface(target, o, o.front);
    return done(t => {
      if (!s) return;
      s.fit();
      const { ctx, w, h } = s, hy = h * o.horizon, off = mod(o.speed * (t - o.at), o.spacing);
      const fade = P(t, o.at, 1, 'sineInOut') * (1 - exitP(t, o));
      ctx.strokeStyle = o.color; ctx.lineWidth = o.width;
      for (let k = 1; k < 60; k++) {
        const z = k * o.spacing - off;
        if (z < o.spacing * 0.35) continue;
        const y = hy + (h - hy) * (o.spacing / z);
        if (y > h + 2) continue;
        ctx.globalAlpha = fade * clamp((y - hy) / (h - hy) * 2.2);
        ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke();
      }
      for (let i = 0; i <= o.verticals; i++) {
        const x = lerp(-w * 1.5, w * 2.5, i / o.verticals);
        const g = ctx.createLinearGradient(0, hy, 0, h);
        ctx.globalAlpha = fade;
        g.addColorStop(0, rgba(o.color, 0)); g.addColorStop(1, o.color);
        ctx.strokeStyle = g; ctx.beginPath(); ctx.moveTo(w / 2, hy); ctx.lineTo(x, h); ctx.stroke();
      }
    }, o.at, o.at + 1);
  };

  // Flying through stars; warp: [[time, speed], …] to accelerate into streaks.
  B.stars = function (target, o) {
    o = opts(o, { count: 500, speed: 0.15, warp: null, color: '#FFFFFF', streak: 0.05, seed: 13, front: false });
    const s = surface(target, o, o.front);
    const r = random(o.seed), st = Array.from({ length: o.count }, () => [(r() * 2 - 1) * 1.6, (r() * 2 - 1) * 0.9, r()]);
    const travel = t => {
      if (!o.warp) return o.speed * Math.max(0, t - o.at);
      let d = 0;
      const n = Math.ceil(Math.max(0, t) * 30);
      for (let i = 0; i < n; i++) { const a = i / 30, b = Math.min(t, (i + 1) / 30); d += (track(a, o.warp) + track(b, o.warp)) / 2 * (b - a); }
      return d;
    };
    return done(t => {
      if (!s) return;
      s.fit();
      const { ctx, w, h } = s, cx = w / 2, cy = h / 2, f = w * 0.5, d = travel(t), v = o.warp ? track(t, o.warp) : o.speed;
      const fade = P(t, o.at, 0.6, 'linear') * (1 - exitP(t, o));
      ctx.strokeStyle = o.color; ctx.fillStyle = o.color; ctx.lineCap = 'round';
      for (const p of st) {
        const z = Math.max(0.02, 1 - mod(1 - p[2] + d, 1));
        const x = cx + p[0] / z * f * 0.3, y = cy + p[1] / z * f * 0.3;
        if (x < -50 || x > w + 50 || y < -50 || y > h + 50) continue;
        const a = clamp((1 - z) * 1.5) * fade, size = (1 - z) * 2.4 + 0.3;
        ctx.globalAlpha = a;
        const z2 = Math.min(1, z + v * o.streak * 4);
        if (v * o.streak > 0.004) { ctx.lineWidth = size; ctx.beginPath(); ctx.moveTo(cx + p[0] / z2 * f * 0.3, cy + p[1] / z2 * f * 0.3); ctx.lineTo(x, y); ctx.stroke(); }
        else { ctx.beginPath(); ctx.arc(x, y, size / 2, 0, Math.PI * 2); ctx.fill(); }
      }
    }, o.at, o.at + 0.6);
  };

  // Film grain over the whole frame (front). amount 0.04 subtle … 0.15 heavy.
  B.grain = function (target, o) {
    o = opts(o, { amount: 0.07, fps: 24, seed: 31 });
    const s = surface(target || '.stage', { z: 40, blend: 'overlay' }, true);
    if (!s) return done(() => {}, 0, 0);
    s.cv.style.opacity = String(clamp(o.amount * 4));
    const tiles = [];
    const tile = k => {
      if (tiles[k]) return tiles[k];
      const c = document.createElement('canvas'); c.width = c.height = 256;
      const x = c.getContext('2d'), img = x.createImageData(256, 256), r = random(o.seed + k * 101);
      for (let i = 0; i < img.data.length; i += 4) { const v = Math.floor(r() * 255); img.data[i] = img.data[i + 1] = img.data[i + 2] = v; img.data[i + 3] = 255; }
      x.putImageData(img, 0, 0);
      return (tiles[k] = s.ctx.createPattern(c, 'repeat'));
    };
    return done(t => {
      s.fit();
      const i = Math.floor(t * o.fps), ox = Math.floor(hash(i, 1) * 256), oy = Math.floor(hash(i, 2) * 256);
      s.ctx.translate(-ox, -oy); s.ctx.fillStyle = tile(mod(i, 6)); s.ctx.fillRect(ox, oy, s.w, s.h);
    }, 0, 0);
  };

  // A confetti burst from origin [x, y] (fractions of the frame), falling with air drag and flutter.
  B.confetti = function (target, o) {
    o = opts(o, { dur: 3.2, count: 140, origin: [0.5, 0.62], spread: 65, power: 1500, gravity: 1500, drag: 1.4, colors: ['#FFD84D', '#FF6B6B', '#4DD4FF', '#8B7CFF', '#7CFF9B'], size: [8, 16], seed: 17 });
    const s = surface(target || '.stage', { z: 25 }, true);
    const r = random(o.seed);
    const ps = Array.from({ length: o.count }, () => { const a = (-90 + (r() * 2 - 1) * o.spread) * Math.PI / 180, v = o.power * (0.45 + 0.55 * r()); return { vx: Math.cos(a) * v, vy: Math.sin(a) * v, w: lerp(o.size[0], o.size[1], r()), c: o.colors[Math.floor(r() * o.colors.length)], rot: r() * 6.28, spin: (r() * 2 - 1) * 8, flip: 4 + r() * 8, delay: r() * 0.08 }; });
    return done(t => {
      if (!s) return;
      s.fit();
      const { ctx, w, h } = s, k = o.drag, g = o.gravity;
      for (const p of ps) {
        const u = t - o.at - p.delay;
        if (u < 0 || u > o.dur) continue;
        const e = 1 - Math.exp(-k * u);
        const x = w * o.origin[0] + p.vx / k * e;
        const y = h * o.origin[1] + g / k * u + (p.vy - g / k) / k * e;
        ctx.globalAlpha = 1 - clamp((u - o.dur * 0.7) / (o.dur * 0.3));
        ctx.save(); ctx.translate(x, y); ctx.rotate(p.rot + p.spin * u); ctx.scale(1, Math.cos(p.flip * u));
        ctx.fillStyle = p.c; ctx.fillRect(-p.w / 2, -p.w * 0.3, p.w, p.w * 0.6); ctx.restore();
      }
    }, o.at, o.at + o.dur);
  };

  // Runs several block functions as one.
  B.together = function () { const fns = Array.from(arguments).filter(f => typeof f === 'function'); return done(t => { for (const f of fns) f(t); }, Math.min(...fns.map(f => f.start || 0)), Math.max(...fns.map(f => f.end || 0))); };

  M.blocks = B;
})();