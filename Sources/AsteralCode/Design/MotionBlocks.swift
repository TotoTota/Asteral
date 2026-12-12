import Foundation

/// Reusable motion blocks, appended to the motion kit (asteral-motion.js) as `motion.blocks`. Written for Asteral from
/// scratch (effect ideas only, no code taken from elsewhere). Each block is an ingredient, not a template: it does one
/// job (a text reveal, a counter, a wipe, a background), takes its timing and look as options, and returns a pure
/// function of time that the model calls from its own render(t), next to the motion it writes itself.
///
///     const title = motion.blocks.reveal('#title', { at: 0.4, by: 'words', style: 'rise' });
///     motion.render(t => { title(t); myOwnHeroMove(t); });
enum MotionBlocks {
    /// Names, for tests and the "built only from blocks" check.
    static let names = ["reveal", "typewriter", "scramble", "rotate", "flap", "shine", "gradient", "outline", "glitch",
                        "highlight", "echo", "count", "odometer", "draw", "pop", "burst", "orbit", "followPath",
                        "bars", "chart", "ring", "dots", "scene", "transition", "camera", "parallax", "cards",
                        "lowerThird", "marquee", "attention", "glare", "aurora", "particles", "lines", "floor",
                        "stars", "grain", "confetti", "together"]

    static let js = #"""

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
    """#

    /// The catalogue in the model's prompt: what each block does and its main options.
    static let catalog = """
    # Motion blocks (motion.blocks): ingredients, not templates
    Tested building blocks for the routine parts, so your effort goes into what makes THIS piece unique. Each call \
    (once, outside render) returns a function of t; call it inside render. Common options: `at` (start, s), `dur`, \
    `ease`, `stagger`, `out` (exit start; exits default to 70% of dur with cubicIn), `outDur`. Each returned function \
    has `.start` and `.end` (when it settles) for chaining: `const b = reveal('#sub', { at: title.end - 0.2 })`.

    Rules for using them:
    - Blocks are a palette, not the design. Every piece also needs motion you write yourself with tween/track/set: \
    the hero moment, the transitions between scenes and the camera, specific to the concept. A script that only \
    calls blocks with new text is not acceptable.
    - Tune every block to the piece's one motion language (shared easing family, consistent stagger and distance), \
    and layer them: a reveal inside a scene() inside a camera(), over a background.
    - A block owns the properties it sets on its targets (transform, opacity, clip). Never set the same element from \
    a block and your own code; wrap it in another element and move the wrapper.

    Text (target: an element with plain text, unless noted)
    - reveal(t, { by: 'words'|'chars'|'lines'|'none', style: 'rise'|'fall'|'fade'|'blur'|'scale'|'slide'|'flip', from: 'start'|'end'|'center'|'edges'|'random', distance }): pieces enter one by one; rise/fall are mask reveals. by 'none' staggers the matched elements (list rows, icons).
    - typewriter(t, { cps: 18, cursor: true }): types with a human cadence and a cursor; out erases.
    - scramble(t, { dur: 1.1, charset, from }): glyphs cycle and decode into the text.
    - rotate(t, { hold: 1.4, dur: 0.6 }): cycles phrases written "fast|calm|offline" in place; the box resizes.
    - flap(t, { dur: 1.2, stagger: 0.04, tile }): split-flap board.
    - shine(t, { dur, color, width, angle, every }): a sheen sweeps through the letters.
    - gradient(t, { colors, speed }): colours drift inside the glyphs.
    - outline(t, { dur, width, fillAt }): outlined letters wipe on, then fill.
    - glitch(t, { dur: 0.5, amount, colors, reveal, every }): RGB split and slicing bursts.
    - highlight(spans, { style: 'marker'|'underline'|'box', color }): sweeps in behind inline <span>s.
    - echo(t, { copies: 4, distance, dir }): ghost copies converge into the text.

    Numbers and data
    - count(t, { dur: 1.6, from: 0, to? }): counts to the number written in the element, keeping "$", "," and "%".
    - odometer(t, { dur: 1.8, stagger }): rolling digit columns landing on the written number.
    - bars('.bar', { axis: 'y'|'x', stagger }): bars grow from their base; a [data-count] child counts along.
    - chart('#line-path', { dot: '#dot', area: '#area' }): SVG line draws, a <circle> rides its tip, the area fades up.
    - ring('#ring-circle', { to: 0.75, label: '#pct' }): SVG circle progress ring with a counting label.
    - dots('#bg', { cols, rows, from: 'center'|'left'|[x, y], wave }): a dot grid pops in as a wave (drawn).

    Shapes and logos
    - draw('#logo-svg', { dur, stagger, fill }): strokes draw on, then fills fade in.
    - pop(t, { from: 0.7, blur, rotate }): springy scale-in with a clearing blur.
    - burst('#mark', { shape: 'lines'|'dots'|'rings', count, radius: [60, 220], color }): an accent burst on an impact.
    - orbit('.planet', { radius, tilt, speed }): items circle an ellipse around their resting point.
    - followPath('#plane', { path: '#route', rotate: true }): an element travels along an SVG path.

    Scenes, transitions, camera
    - scene('#hook', { enter, exit: 'fade'|'rise'|'slide'|'scale'|'blur'|'wipe'|'iris'|'none', dir, out }): a section enters and leaves as a unit.
    - transition('.stage', { type: 'wipe'|'blinds'|'pixels'|'shutter'|'circle'|'slash', colors: [...], dir }): a cover that closes and opens; cut scenes at its `.mid`.
    - camera('.camera', { keys: [[0, { scale: 1 }], [6, { scale: 1.08, x: -40 }]], shake }): keyframed camera with optional handheld drift.
    - parallax('[data-depth]', { dur, x, y }): layers pan at speeds set by data-depth.
    - cards('.card', { style: 'deal'|'stack' }): cards fly in with a twist, or spread out of a stack.
    - lowerThird('#lt', {}): bar, name and title ([data-lt="bar|name|title"]) in sequence; out reverses.
    - marquee('#ticker', { speed: 90 }): children scroll endlessly.
    - attention(t, { style: 'pulse'|'shake'|'nudge'|'tilt' }): a short emphasis on something on screen.
    - glare('.card', { dur, every }): a light streak sweeps across.

    Backgrounds and texture (drawn on a canvas; target an empty full-size <div class="bg"> first in the stage, or the stage)
    - aurora(bg, { colors, base, speed }) · particles(bg, { count, drift: 'up'|'random', links: 140 }) · lines(bg, { count, amplitude }) · floor(bg, { color, speed }) · stars(bg, { warp: [[0, 0.1], [3, 2]] }) · grain('.stage', { amount: 0.06 }) · confetti('.stage', { at, origin: [0.5, 0.6] })
    - together(a, b, c) runs several block functions as one.

    Example of composing (blocks for the routine, your own code for the hero):
    ```js
    const { reveal, count, scene, transition, aurora } = motion.blocks;
    const bg = aurora('#bg', { colors: ['#0EA5E9', '#6366F1'], base: '#05070D' });
    const hookIn = scene('#hook', { at: 0, enter: 'none', out: 3.0, exit: 'blur' });
    const title = reveal('#title', { at: 0.3, by: 'words', style: 'rise' });
    const cut = transition('.stage', { at: 2.8, type: 'slash', colors: ['#6366F1', '#0EA5E9'] });
    const stat = count('#stat', { at: cut.mid + 0.3 });
    function hero(t) { // your own motion: the number lands with a squash, the underline snaps under it
      const land = motion.track(t, [[cut.mid + 0.3, 0.8], [cut.mid + 0.9, 1.06, 'expoOut'], [cut.mid + 1.2, 1, 'cubicInOut']]);
      motion.set('#stat-wrap', { scale: land });
      motion.set('#underline', { scaleX: motion.tween(t, cut.mid + 0.8, 0.5, 0, 1, 'expoOut'), origin: '0 50%' });
    }
    motion.render(t => { bg(t); hookIn(t); title(t); cut(t); stat(t); hero(t); });
    ```
    """
}
