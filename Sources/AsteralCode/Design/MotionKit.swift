import Foundation

/// The motion player copied into every motion design (asteral-motion.js). Written for Asteral, no libraries:
/// - a clock: the piece's `window.renderAt(t)` (the motion-design skill's contract, with `window.MOTION` describing
///   duration, fps and scenes) or `motion.render(t => …)` is called with the time in seconds; CSS and Web Animations
///   are synced to it, so playback, scrubbing and frame-by-frame video export all show exactly the same frame for t;
/// - small helpers the model would otherwise retype (easing curves, tween, keyframes, text splitting, set);
/// - the canvas timeline (play, scrub, scenes, loop) and the present/capture modes;
/// - `motion.__inspect(beats)`: plays the piece frame by frame and measures what a motion director would check.
enum MotionKit {
    static let fileName = "asteral-motion.js"

    static var js: String { core }

    static let core = #"""
    /* Asteral Motion player: clock, timeline, present mode, export and checks. Replaced when the design opens; don't edit.
       Your piece defines  window.MOTION = { duration, fps, scenes }  and  window.renderAt = t => { … }  */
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
      // Player keys: space plays or pauses, ←/→ seek one second (⇧ one frame), 0 or Home restarts.
      function keys(e) {
        if (e.key === ' ') { e.preventDefault(); playing ? pause() : play(); return true; }
        if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') {
          e.preventDefault(); pause();
          seek(Math.max(0, Math.min(cfg.duration, now + (e.key === 'ArrowRight' ? 1 : -1) * (e.shiftKey ? 1 / cfg.fps : 1))));
          return true;
        }
        if (e.key === '0' || e.key === 'Home') { e.preventDefault(); if (playing) { startT = 0; startedAt = performance.now(); } seek(0); return true; }
        return false;
      }
      function remember() { try { sessionStorage.setItem('asteral-motion', JSON.stringify({ t: now, playing, loop })); } catch (_) {} }

      // ---------- canvas timeline ----------
      const css = `
        .stage { position: relative; overflow: hidden; box-sizing: border-box; }
        .asteral-frame-wrap { position: relative; } .asteral-frame-wrap > .stage { transform-origin: top left; position: absolute; top: 0; left: 0; }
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
              '<span class="asteral-motion-time" title="← → one second · ⇧← ⇧→ one frame · 0 restart"></span>' +
              '<div class="asteral-motion-track" title="Drag to scrub"><div class="asteral-motion-fill"></div><div class="asteral-motion-head"></div></div>' +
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
        // Self-contained pieces (the motion-design skill): window.MOTION describes the piece, window.renderAt(t) draws it.
        if (!renderFn && typeof window.renderAt === 'function') {
          const m = window.MOTION || {};
          const st = stage();
          if (st && !st.dataset.size && +m.width > 0 && +m.height > 0) st.dataset.size = m.width + 'x' + m.height;
          setup({ duration: m.duration, fps: m.fps, scenes: m.scenes || [], loop: !!m.loop, poster: m.poster === undefined ? null : m.poster });
          renderFn = t => window.renderAt(t);
        }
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
            if (e.metaKey || e.ctrlKey || e.altKey) return;
            if (!keys(e)) return;
            remember();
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
          window.addEventListener('keydown', e => { if (!e.metaKey && !e.ctrlKey) keys(e); });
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
    """#
}
