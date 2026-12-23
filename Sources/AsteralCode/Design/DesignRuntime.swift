import Foundation

/// The small runtime copied into every design folder. It gives slides, pages and social frames fixed sizes,
/// lays them out on the canvas, isolates one frame for capture (#capture=N), presents (#present), and
/// exposes `__asteralInspect()` for automatic layout checks.
enum DesignRuntime {
    static let css = """
    /* Asteral Design runtime: frame sizes and canvas layout. Don't edit; it is replaced when the design opens. */
    .slide { width: 1920px; height: 1080px; position: relative; overflow: hidden; box-sizing: border-box; }
    .page { width: 794px; height: 1123px; position: relative; overflow: hidden; box-sizing: border-box; }
    .frame { width: 1080px; height: 1080px; position: relative; overflow: hidden; box-sizing: border-box; }
    .stage { width: 1920px; height: 1080px; position: relative; overflow: hidden; box-sizing: border-box; }
    html.asteral-canvas, html.asteral-canvas body { background: #E7E4DD; margin: 0; }
    @media (prefers-color-scheme: dark) { html.asteral-canvas, html.asteral-canvas body { background: #121016; } }
    html.asteral-canvas body { padding: 32px 24px; display: flex; flex-direction: column; align-items: center; gap: 28px; }
    .asteral-frame-wrap { position: relative; flex: none; box-shadow: 0 6px 24px rgba(0,0,0,.12); border-radius: 6px; overflow: hidden; }
    .asteral-frame-wrap > .slide, .asteral-frame-wrap > .page, .asteral-frame-wrap > .frame, .asteral-frame-wrap > .stage { transform-origin: top left; position: absolute; top: 0; left: 0; }
    .asteral-frame-label { position: absolute; top: -20px; left: 0; font: 12px -apple-system, system-ui, sans-serif; color: #8C86A0; }
    html.asteral-capture, html.asteral-capture body { margin: 0; padding: 0; background: transparent; overflow: hidden; }
    html.asteral-present, html.asteral-present body { margin: 0; background: #000; overflow: hidden; height: 100%; }
    html.asteral-present .asteral-present-frame { position: fixed; top: 50%; left: 50%; transform-origin: center; }
    .asteral-empty { font: 500 18px -apple-system, system-ui, sans-serif; color: #8C86A0; padding: 80px; text-align: center; }
    .asteral-outline { position: absolute; pointer-events: none; border: 2px solid #A88FE6; border-radius: 4px; z-index: 2147483646; display: none; box-sizing: border-box; }
    .asteral-pin { position: absolute; z-index: 2147483647; width: 24px; height: 24px; margin: -12px 0 0 -12px; border-radius: 12px 12px 12px 2px;
      background: #D6C8F4; color: #3A2F5E; font: 600 12px/24px -apple-system, system-ui, sans-serif; text-align: center;
      box-shadow: 0 2px 8px rgba(58,47,94,.3); pointer-events: none; }
    .asteral-pin.sent { background: #B9E4E8; color: #1B4A50; }
    html.asteral-mode-comment *, html.asteral-mode-edit * { cursor: crosshair !important; }
    [contenteditable="true"].asteral-editing { outline: 2px solid #A88FE6 !important; outline-offset: 2px; cursor: text !important; }
    .asteral-outline.asteral-selected { box-shadow: 0 0 0 4px rgba(168,143,230,.25); }
    .asteral-outline.asteral-also { border-width: 1.5px; box-shadow: none; }
    .asteral-handle { position: absolute; width: 10px; height: 10px; box-sizing: border-box; border: 2px solid #A88FE6; border-radius: 3px; background: #fff; pointer-events: auto; }
    .asteral-handle.e { right: -6px; top: calc(50% - 5px); cursor: ew-resize !important; }
    .asteral-handle.s { bottom: -6px; left: calc(50% - 5px); cursor: ns-resize !important; }
    .asteral-handle.se { right: -6px; bottom: -6px; cursor: nwse-resize !important; }
    .asteral-guide { position: absolute; z-index: 2147483645; background: #E08BB0; pointer-events: none; display: none; }
    html.asteral-mode-edit, html.asteral-mode-edit * { -webkit-user-select: none; user-select: none; }
    html.asteral-mode-edit [contenteditable="true"] { -webkit-user-select: text; user-select: text; }
    /* Speaker notes live inside each slide and only show in the presenter view. */
    aside.notes { display: none !important; }
    """

    static let js = #"""
    /* Asteral Design runtime. Replaced when the design opens. */
    (function () {
      const KINDS = { slides: ['.slide', 1920, 1080], onepager: ['.page', 794, 1123], social: ['.frame', 1080, 1080], motion: ['.stage', 1920, 1080] };
      const kind = document.body.dataset.kind || 'prototype';
      const spec = KINDS[kind];
      const frames = () => spec ? Array.from(document.querySelectorAll(spec[0])) : [];
      const sizeOf = el => {
        const s = (el.dataset.size || '').split('x').map(Number);
        return s.length === 2 && s[0] > 0 ? s : [spec[1], spec[2]];
      };
      const hash = location.hash;
      // Each frame carries its number, so edits.css selectors work on the canvas, in captures and in exports alike.
      const stamp = () => frames().forEach((el, i) => { const n = String(i + 1); if (el.getAttribute('data-asteral-frame') !== n) el.setAttribute('data-asteral-frame', n); });
      stamp();

      function canvas() {
        document.documentElement.classList.add('asteral-canvas');
        const layout = () => {
          stamp();
          const avail = Math.max(200, window.innerWidth - 48);
          frames().forEach((el, i) => {
            let wrap = el.parentElement;
            if (!wrap.classList.contains('asteral-frame-wrap')) {
              wrap = document.createElement('div');
              wrap.className = 'asteral-frame-wrap';
              el.replaceWith(wrap);
              wrap.appendChild(el);
              const label = document.createElement('div');
              label.className = 'asteral-frame-label';
              label.textContent = kind === 'motion' ? 'Video' : (kind === 'slides' ? 'Slide ' : kind === 'onepager' ? 'Page ' : 'Frame ') + (i + 1);
              wrap.appendChild(label);
            }
            const [w, h] = sizeOf(el);
            el.style.width = w + 'px'; el.style.height = h + 'px';
            // The canvas zoom (null = fit the width).
            const s = window.__asteralZoom || Math.min(1, avail / w);
            el.style.transform = 'scale(' + s + ')';
            wrap.style.width = (w * s) + 'px'; wrap.style.height = (h * s) + 'px';
            wrap.style.overflow = 'visible';
          });
        };
        layout();
        window.__asteralLayout = layout;
        window.addEventListener('resize', layout);
        new MutationObserver(() => requestAnimationFrame(layout)).observe(document.body, { childList: true });
      }

      function capture(n) {
        document.documentElement.classList.add('asteral-capture');
        frames().forEach((el, i) => { el.style.display = i === n ? '' : 'none'; const [w, h] = sizeOf(el); el.style.width = w + 'px'; el.style.height = h + 'px'; });
        Array.from(document.body.children).forEach(c => { if (!frames().includes(c) && c.tagName !== 'SCRIPT' && !c.contains(frames()[n])) c.style.display = 'none'; });
      }

      function present() {
        document.documentElement.classList.add('asteral-present');
        let i = 0;
        const all = frames();
        // Inside Asteral the app moves the slides (so a presenter-notes window follows); in a browser, the page does.
        const host = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.asteralPresent;
        const send = m => { try { host.postMessage(m); } catch (_) {} };
        const show = () => all.forEach((el, k) => {
          el.style.display = k === i ? '' : 'none';
          el.classList.toggle('asteral-present-frame', k === i);
          const [w, h] = sizeOf(el);
          const s = Math.min(window.innerWidth / w, window.innerHeight / h);
          el.style.width = w + 'px'; el.style.height = h + 'px';
          el.style.transform = 'translate(-50%, -50%) scale(' + s + ')';
        });
        const go = k => { i = Math.max(0, Math.min(all.length - 1, k)); show(); return i; };
        const move = k => { if (host) send({ type: 'go', index: Math.max(0, Math.min(all.length - 1, k)) }); else go(k); };
        Array.from(document.body.children).forEach(c => { if (!all.includes(c) && c.tagName !== 'SCRIPT' && !all.some(f => c.contains(f))) c.style.display = 'none'; });
        window.addEventListener('keydown', e => {
          if (['ArrowRight', 'ArrowDown', ' ', 'PageDown'].includes(e.key)) { e.preventDefault(); move(i + 1); }
          if (['ArrowLeft', 'ArrowUp', 'PageUp'].includes(e.key)) { e.preventDefault(); move(i - 1); }
          if (e.key === 'Home') move(0);
          if (e.key === 'End') move(all.length - 1);
          if (e.key === 'Escape') send('exit');
        });
        window.addEventListener('click', () => move(host ? i + 1 : (i + 1) % all.length));
        window.addEventListener('resize', show);
        show();
        // Speaker notes: <aside class="notes"> inside each slide.
        const notes = () => all.map(f => {
          const n = f.querySelector('aside.notes');
          if (!n) return '';
          const parts = Array.from(n.querySelectorAll('p, li')).map(p => p.textContent.trim().replace(/\s+/g, ' ')).filter(Boolean);
          return parts.length ? parts.join('\n\n') : (n.textContent || '').trim().replace(/[ \t]+/g, ' ');
        });
        window.__asteralPresent = { go, get index() { return i; }, count: all.length, notes };
        if (host) send({ type: 'ready', count: all.length, notes: notes() });
      }

      if (spec) {
        if (hash.startsWith('#capture=')) capture(parseInt(hash.slice(9), 10) || 0);
        else if (hash === '#present') present();
        else canvas();
      }

      // Slider values the user set in Asteral (generated; loaded last so they win).
      const tweaks = document.createElement('link');
      tweaks.rel = 'stylesheet'; tweaks.href = 'tweaks.css';
      document.head.appendChild(tweaks);
      // Style edits made with the canvas's Edit tool (index.html links edits.css; this keeps it if the link was lost).
      if (!document.querySelector('link[href*="edits.css"], style[data-asteral-edits]')) {
        const edits = document.createElement('link');
        edits.rel = 'stylesheet'; edits.href = 'edits.css';
        document.head.appendChild(edits);
      }

      // Canvas bridge: only inside Asteral's canvas (not in captures, presenting or exported files).
      const host = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.asteralCanvas;
      if (host && !hash.startsWith('#capture') && hash !== '#present') {
        let mode = 'view';
        const outline = document.createElement('div');
        outline.className = 'asteral-outline';
        document.body.appendChild(outline);
        const isOurs = el => !el || el === document.body || el === document.documentElement ||
          (typeof el.className === 'string' && /(^|\s)asteral-/.test(el.className) && !el.matches('.slide,.page,.frame'));
        const frameOf = el => { const all = frames(); for (let i = 0; i < all.length; i++) if (all[i] === el || all[i].contains(el)) return i; return -1; };
        const segment = el => {
          let s = el.tagName.toLowerCase();
          if (el.id) return s + '#' + el.id;
          const cls = (typeof el.className === 'string' ? el.className : '').trim().split(/\s+/).filter(c => c && !c.startsWith('asteral') && c !== 'asteral-editing').slice(0, 2);
          if (cls.length) s += '.' + cls.join('.');
          const same = Array.from(el.parentElement ? el.parentElement.children : []).filter(c => c.tagName === el.tagName);
          if (same.length > 1) s += ':nth-of-type(' + (same.indexOf(el) + 1) + ')';
          return s;
        };
        // A path relative to its frame (or the body), which survives the canvas's frame wrappers.
        const pathOf = el => {
          const fi = frameOf(el);
          const root = fi >= 0 ? frames()[fi] : document.body;
          const parts = [];
          for (let e = el; e && e !== root && e !== document.body; e = e.parentElement) { if (!isOurs(e)) parts.unshift(segment(e)); }
          return { frame: fi >= 0 ? fi + 1 : 0, path: parts.join(' > ') };
        };
        const resolve = (frame, path) => {
          const root = frame > 0 ? frames()[frame - 1] : document.body;
          if (!root) return null;
          if (!path) return root;
          try { return root.querySelector(':scope > ' + path); } catch (_) { return null; }
        };
        const labelOf = el => {
          const t = (el.innerText || el.textContent || '').trim().replace(/\s+/g, ' ');
          return segment(el).replace(/:nth-of-type\(\d+\)/, '') + (t ? ' "' + t.slice(0, 60) + (t.length > 60 ? '…' : '') + '"' : '');
        };
        const place = (node, el) => {
          const r = el.getBoundingClientRect();
          node.style.left = (r.left + window.scrollX) + 'px'; node.style.top = (r.top + window.scrollY) + 'px';
          if (node.classList.contains('asteral-outline')) { node.style.width = r.width + 'px'; node.style.height = r.height + 'px'; }
        };
        const target = e => { let el = e.target; while (el && isOurs(el) && el !== document.body) el = el.parentElement; return isOurs(el) ? null : el; };
        const leafText = el => el.children.length === 0 && (el.textContent || '').trim().length > 0;

        document.addEventListener('mouseover', e => {
          if (mode === 'view') return;
          const el = target(e);
          if (!el) { outline.style.display = 'none'; return; }
          outline.style.display = 'block'; place(outline, el);
        }, true);

        // Edit mode: a click selects an element for Properties (⇧ adds more), a drag moves it, the handles resize it,
        // the arrow keys nudge it, a double-click edits its text.
        let selected = null, editing = null, also = [];
        const selBox = document.createElement('div');
        selBox.className = 'asteral-outline asteral-selected';
        document.body.appendChild(selBox);
        ['e', 's', 'se'].forEach(d => { const h = document.createElement('div'); h.className = 'asteral-handle ' + d; h.dataset.dir = d; selBox.appendChild(h); });
        const guideX = document.createElement('div'), guideY = document.createElement('div');
        [guideX, guideY].forEach(g => { g.className = 'asteral-guide'; document.body.appendChild(g); });
        const placeSel = () => {
          if (selected && selected.isConnected) { selBox.style.display = 'block'; place(selBox, selected); } else selBox.style.display = 'none';
          document.querySelectorAll('.asteral-also').forEach(b => b.remove());
          also = also.filter(el => el.isConnected && el !== selected);
          also.forEach(el => { const b = document.createElement('div'); b.className = 'asteral-outline asteral-also'; b.style.display = 'block'; document.body.appendChild(b); place(b, el); });
        };
        // The element's position as a chain of tag:nth-of-type steps from its frame (or the body): stable while
        // classes change, and the same on the canvas and in exports.
        const chainOf = el => {
          const fi = frameOf(el);
          const root = fi >= 0 ? frames()[fi] : document.body;
          const chain = [];
          for (let e = el; e && e !== root && e !== document.body && e !== document.documentElement; e = e.parentElement) {
            const same = e.parentElement ? Array.from(e.parentElement.children).filter(c => c.tagName === e.tagName) : [e];
            chain.unshift([e.tagName.toLowerCase(), same.indexOf(e) + 1]);
          }
          return { frame: fi >= 0 ? fi + 1 : 0, chain };
        };
        const px = v => { const n = parseFloat(v); return isNaN(n) ? 0 : n; };
        const byChain = (frame, chain) => {
          let e = frame > 0 ? frames()[frame - 1] : document.body;
          for (const [t, n] of chain) { if (!e) return null; e = Array.from(e.children).filter(c => c.tagName.toLowerCase() === t)[n - 1]; }
          return e || null;
        };
        const pick = el => {
          selected = el; placeSel();
          const p = chainOf(el), cs = getComputedStyle(el), r = el.getBoundingClientRect();
          host.postMessage({ type: 'pick', frame: p.frame, chain: p.chain, label: labelOf(el), text: leafText(el),
            also: also.map(a => { const c = chainOf(a); return { frame: c.frame, chain: c.chain, label: labelOf(a) }; }),
            x: r.left, y: r.top, w: r.width, h: r.height,
            styles: { color: cs.color, background: cs.backgroundColor, fontSize: px(cs.fontSize), fontWeight: parseInt(cs.fontWeight, 10) || 400,
              lineHeight: cs.lineHeight === 'normal' ? 0 : px(cs.lineHeight), letterSpacing: cs.letterSpacing === 'normal' ? 0 : px(cs.letterSpacing),
              paddingV: px(cs.paddingTop), paddingH: px(cs.paddingLeft), radius: px(cs.borderTopLeftRadius), opacity: +cs.opacity,
              width: el.offsetWidth || Math.round(r.width), height: el.offsetHeight || Math.round(r.height), translate: cs.translate || 'none' } });
        };
        const startEdit = el => {
          if (el.contentEditable === 'true') return;
          const before = el.textContent;
          const same = Array.from(document.querySelectorAll('body *')).filter(n => n.children.length === 0 && n.textContent === before);
          const occurrence = same.indexOf(el);
          editing = el;
          host.postMessage({ type: 'editing', on: true });
          el.contentEditable = 'true'; el.classList.add('asteral-editing'); el.focus();
          const range = document.createRange(); range.selectNodeContents(el);
          const sel = window.getSelection(); sel.removeAllRanges(); sel.addRange(range);
          const finish = commit => {
            el.removeEventListener('keydown', onKey); el.removeEventListener('blur', onBlur);
            el.contentEditable = 'false'; el.classList.remove('asteral-editing');
            editing = null;
            host.postMessage({ type: 'editing', on: false });
            if (!commit) { el.textContent = before; return; }
            const after = el.textContent;
            if (after !== before) {
              const p = pathOf(el);
              host.postMessage({ type: 'text', frame: p.frame, path: p.path, label: labelOf(el), oldText: before, newText: after, occurrence });
            }
            requestAnimationFrame(placeSel);
          };
          const onKey = k => { if (k.key === 'Enter' && !k.shiftKey) { k.preventDefault(); el.blur(); } if (k.key === 'Escape') { k.preventDefault(); k.stopPropagation(); finish(false); el.blur(); } };
          const onBlur = () => finish(true);
          el.addEventListener('keydown', onKey); el.addEventListener('blur', onBlur);
        };

        document.addEventListener('click', e => {
          if (mode === 'view') return;
          const el = target(e);
          if (!el) return;
          if (mode === 'comment') {
            e.preventDefault(); e.stopPropagation();
            const p = pathOf(el);
            const r = el.getBoundingClientRect();
            host.postMessage({ type: 'select', frame: p.frame, path: p.path, label: labelOf(el), tag: el.tagName.toLowerCase(),
                               x: r.left, y: r.top, w: r.width, h: r.height });
          } else if (mode === 'edit') {
            if (el.contentEditable === 'true') return; // a click inside the text being edited
            e.preventDefault(); e.stopPropagation();
            if (justDragged) { justDragged = false; return; }
            if (e.shiftKey && selected && el !== selected) {
              if (also.includes(el)) also = also.filter(a => a !== el); else also.push(el);
              pick(selected);
            } else { also = []; pick(el); }
          }
        }, true);

        // Moving and resizing. The element follows the pointer with inline styles; the result goes to the app, which
        // writes it to edits.css and sends it back (setEditsCSS), and the inline styles go away.
        let drag = null, justDragged = false, live = [];
        const scaleOf = el => { const r = el.getBoundingClientRect(); return el.offsetWidth ? r.width / el.offsetWidth || 1 : 1; };
        const shiftOf = el => { const t = getComputedStyle(el).translate; if (!t || t === 'none') return [0, 0]; const p = t.split(' ').map(parseFloat); return [p[0] || 0, p[1] || 0]; };
        const movable = el => {
          // An inline element can't be moved by itself: its block moves.
          while (el && !isOurs(el) && getComputedStyle(el).display === 'inline' && !/^(IMG|SVG|VIDEO|CANVAS|INPUT)$/i.test(el.tagName)) el = el.parentElement;
          return !el || isOurs(el) || frames().includes(el) ? null : el;
        };
        const paint = (el, k, v) => { el.style.setProperty(k, v, 'important'); live.push([el, k]); };
        const settle = () => { live.forEach(([el, k]) => el.style.removeProperty(k)); live = []; };
        // Lines to snap to: the edges and centres of the frame, the parent and the siblings.
        const lines = els => {
          const el = els[0], out = { x: [], y: [] };
          const fi = frameOf(el), root = fi >= 0 ? frames()[fi] : document.body;
          const near = [root, el.parentElement, ...Array.from(el.parentElement ? el.parentElement.children : []).filter(c => !els.includes(c) && !isOurs(c))].slice(0, 60);
          near.forEach(n => { const r = n.getBoundingClientRect(); if (r.width && r.height) { out.x.push(r.left, r.left + r.width / 2, r.right); out.y.push(r.top, r.top + r.height / 2, r.bottom); } });
          return out;
        };
        const snap = (edges, targets) => {
          let best = null;
          edges.forEach(a => targets.forEach(t => { const d = t - a; if (Math.abs(d) <= 6 && (!best || Math.abs(d) < Math.abs(best.d))) best = { d, at: t }; }));
          return best;
        };
        const guide = (g, axis, at) => {
          if (at === null) { g.style.display = 'none'; return; }
          g.style.display = 'block';
          if (axis === 'x') { g.style.left = (at + window.scrollX) + 'px'; g.style.top = window.scrollY + 'px'; g.style.width = '1px'; g.style.height = window.innerHeight + 'px'; }
          else { g.style.top = (at + window.scrollY) + 'px'; g.style.left = window.scrollX + 'px'; g.style.height = '1px'; g.style.width = window.innerWidth + 'px'; }
        };
        const report = (items, coalesce) => host.postMessage({ type: 'moved', coalesce: !!coalesce, items: items.map(([el, props]) => { const c = chainOf(el); return { frame: c.frame, chain: c.chain, label: labelOf(el), props }; }) });
        document.addEventListener('mousedown', e => {
          justDragged = false;
          if (mode !== 'edit' || editing || e.button) return;
          const handle = e.target.closest && e.target.closest('.asteral-handle');
          if (handle && selected) {
            const el = selected, cs = getComputedStyle(el), r = el.getBoundingClientRect();
            const extra = cs.boxSizing === 'border-box' ? [0, 0] : [px(cs.paddingLeft) + px(cs.paddingRight) + px(cs.borderLeftWidth) + px(cs.borderRightWidth), px(cs.paddingTop) + px(cs.paddingBottom) + px(cs.borderTopWidth) + px(cs.borderBottomWidth)];
            drag = { dir: handle.dataset.dir, el, x: e.clientX, y: e.clientY, rect: r, scale: scaleOf(el), w: el.offsetWidth || r.width, h: el.offsetHeight || r.height, extra, limit: px(cs.maxWidth), lines: lines([el]), moved: false };
            e.preventDefault(); e.stopPropagation();
            return;
          }
          const hit = target(e);
          if (!hit) return;
          e.preventDefault();
          const group = [selected, ...also].filter(Boolean);
          const inside = group.some(s => s === hit || s.contains(hit));
          if (e.shiftKey) return;
          const els = (inside ? group : [hit]).map(movable).filter(Boolean);
          if (els.length) drag = { els: Array.from(new Set(els)), pickFirst: inside ? null : els[0], x: e.clientX, y: e.clientY, moved: false };
        }, true);
        document.addEventListener('mousemove', e => {
          if (!drag) return;
          let dx = e.clientX - drag.x, dy = e.clientY - drag.y;
          if (!drag.moved) {
            if (Math.abs(dx) + Math.abs(dy) < 4) return;
            drag.moved = true;
            outline.style.display = 'none';
            if (drag.els) {
              if (drag.pickFirst) { also = []; pick(drag.pickFirst); }
              drag.from = drag.els.map(shiftOf); drag.scales = drag.els.map(scaleOf);
              drag.rect = drag.els[0].getBoundingClientRect(); drag.lines = lines(drag.els);
            }
          }
          e.preventDefault();
          const r = drag.rect;
          let sx = null, sy = null;
          if (drag.els) {
            if (e.shiftKey) { if (Math.abs(dx) > Math.abs(dy)) dy = 0; else dx = 0; }
            if (!e.metaKey) {
              sx = snap([r.left + dx, r.left + r.width / 2 + dx, r.right + dx], drag.lines.x);
              sy = snap([r.top + dy, r.top + r.height / 2 + dy, r.bottom + dy], drag.lines.y);
              if (sx) dx += sx.d; if (sy) dy += sy.d;
            }
            drag.out = drag.els.map((el, i) => {
              const v = Math.round(drag.from[i][0] + dx / drag.scales[i]) + 'px ' + Math.round(drag.from[i][1] + dy / drag.scales[i]) + 'px';
              paint(el, 'translate', v);
              return [el, { translate: v }];
            });
          } else {
            const props = {};
            if (drag.dir.includes('e')) {
              if (!e.metaKey) { sx = snap([r.right + dx], drag.lines.x); if (sx) dx += sx.d; }
              const w = Math.max(4, Math.round(drag.w + dx / drag.scale - drag.extra[0]));
              props.width = w + 'px'; if (drag.limit && w > drag.limit) props['max-width'] = 'none';
            }
            if (drag.dir.includes('s')) {
              if (!e.metaKey) { sy = snap([r.bottom + dy], drag.lines.y); if (sy) dy += sy.d; }
              props.height = Math.max(4, Math.round(drag.h + dy / drag.scale - drag.extra[1])) + 'px';
            }
            Object.entries(props).forEach(([k, v]) => paint(drag.el, k, v));
            drag.out = [[drag.el, props]];
          }
          guide(guideX, 'x', sx ? sx.at : null); guide(guideY, 'y', sy ? sy.at : null);
          placeSel();
        }, true);
        const endDrag = () => {
          if (!drag) return;
          const d = drag; drag = null;
          guide(guideX, 'x', null); guide(guideY, 'y', null);
          if (!d.moved || !d.out) return;
          justDragged = true; setTimeout(() => { justDragged = false; }, 80);
          report(d.out);
        };
        document.addEventListener('mouseup', endDrag, true);
        window.addEventListener('blur', endDrag);
        document.addEventListener('keydown', e => {
          if (mode !== 'edit' || editing || !selected || e.metaKey || e.altKey || e.ctrlKey) return;
          const step = e.shiftKey ? 10 : 1;
          const by = { ArrowLeft: [-step, 0], ArrowRight: [step, 0], ArrowUp: [0, -step], ArrowDown: [0, step] }[e.key];
          if (!by) return;
          e.preventDefault(); e.stopPropagation();
          const els = Array.from(new Set([selected, ...also].map(movable).filter(Boolean)));
          report(els.map(el => { const [x, y] = shiftOf(el); const v = (x + by[0]) + 'px ' + (y + by[1]) + 'px'; paint(el, 'translate', v); return [el, { translate: v }]; }), true);
          placeSel();
        }, true);

        // The layers list: the page's elements with names people recognise.
        const words = s => s.replace(/[-_]+/g, ' ').replace(/([a-z])([A-Z])/g, '$1 $2').trim().replace(/^./, c => c.toUpperCase());
        const layerOf = el => {
          const tag = el.tagName.toLowerCase(), text = (el.innerText || '').trim().replace(/\s+/g, ' ').slice(0, 48);
          const cls = (typeof el.className === 'string' ? el.className : '').trim().split(/\s+/).filter(c => c && !c.startsWith('asteral'))[0];
          const named = el.getAttribute('aria-label') || (el.id ? words(el.id) : cls ? words(cls) : '');
          if (/^h[1-6]$/.test(tag)) return ['heading', text || 'Heading'];
          if (tag === 'img') return ['image', el.alt || (el.getAttribute('src') || 'Image').split('/').pop()];
          if (/^(svg|canvas|video|picture)$/.test(tag)) return ['image', named || (tag === 'video' ? 'Video' : 'Graphic')];
          if (tag === 'button' || (tag === 'a' && /btn|button|cta/i.test(cls || ''))) return ['button', text || named || 'Button'];
          if (/^(input|textarea|select)$/.test(tag)) return ['input', el.placeholder || named || 'Field'];
          if (tag === 'a') return ['link', text || 'Link'];
          if (leafText(el) || /^(p|li|blockquote|label|figcaption)$/.test(tag)) return ['text', text || 'Text'];
          return ['group', named || { nav: 'Navigation', header: 'Header', footer: 'Footer', main: 'Main', section: 'Section', article: 'Article', aside: 'Side', ul: 'List', ol: 'List', form: 'Form', table: 'Table' }[tag] || 'Group'];
        };
        const sendLayers = () => {
          const out = [];
          const walk = (el, depth) => {
            for (const c of el.children) {
              if (out.length >= 500) return;
              if (isOurs(c) || /^(script|style|link|template|br|hr|source|meta|title)$/i.test(c.tagName) || c.matches('aside.notes')) continue;
              const p = chainOf(c), [kind, name] = layerOf(c);
              const deep = kind !== 'image' && c.children.length > 0 && !(kind === 'heading' || kind === 'button');
              out.push({ frame: p.frame, chain: p.chain, depth, kind, name, more: deep, hidden: getComputedStyle(c).display === 'none' });
              if (deep && depth < 9) walk(c, depth + 1);
            }
          };
          const all = frames();
          if (all.length) all.forEach((f, i) => { out.push({ frame: i + 1, chain: [], depth: 0, kind: 'frame', name: (kind === 'slides' ? 'Slide ' : kind === 'onepager' ? 'Page ' : 'Post ') + (i + 1), more: f.children.length > 0, hidden: false }); walk(f, 1); });
          else walk(document.body, 0);
          host.postMessage({ type: 'layers', items: out });
        };
        let layerTimer = null;
        new MutationObserver(list => {
          if (mode !== 'edit' || drag || editing) return;
          if (!list.some(m => m.target === document.body ? [...m.addedNodes, ...m.removedNodes].some(n => n.nodeType === 1 && !/asteral-/.test(n.className || '')) : !isOurs(m.target))) return;
          clearTimeout(layerTimer); layerTimer = setTimeout(sendLayers, 350);
        }).observe(document.body, { childList: true, subtree: true });
        document.addEventListener('dblclick', e => {
          if (mode !== 'edit') return;
          const el = target(e);
          if (!el || !leafText(el) || el.contentEditable === 'true') return;
          e.preventDefault(); e.stopPropagation();
          startEdit(el);
        }, true);
        document.addEventListener('keydown', e => {
          if (mode === 'edit' && e.key === 'Escape' && selected && !editing) { e.preventDefault(); selected = null; also = []; placeSel(); host.postMessage({ type: 'deselect' }); }
        });

        let pins = [];
        const drawPins = () => {
          document.querySelectorAll('.asteral-pin').forEach(p => p.remove());
          pins.forEach(p => {
            const el = resolve(p.frame, p.path);
            if (!el) return;
            const dot = document.createElement('div');
            dot.className = 'asteral-pin' + (p.sent ? ' sent' : '');
            dot.textContent = p.n;
            document.body.appendChild(dot);
            const r = el.getBoundingClientRect();
            dot.style.left = (r.right + window.scrollX - 4) + 'px'; dot.style.top = (r.top + window.scrollY + 4) + 'px';
          });
        };
        window.addEventListener('resize', () => requestAnimationFrame(() => { drawPins(); placeSel(); }));

        window.__asteralCanvas = {
          setMode(m) {
            mode = m;
            document.documentElement.classList.remove('asteral-mode-comment', 'asteral-mode-edit');
            if (m !== 'view') document.documentElement.classList.add('asteral-mode-' + m);
            outline.style.display = 'none';
            if (m !== 'edit') { selected = null; also = []; drag = null; placeSel(); } else sendLayers();
          },
          layers: sendLayers,
          // From the layers list.
          select(frame, chain, add) {
            const el = byChain(frame, chain);
            if (!el) return;
            if (add && selected && el !== selected) { if (also.includes(el)) also = also.filter(a => a !== el); else also.push(el); pick(selected); return; }
            also = [];
            const r = el.getBoundingClientRect();
            if (r.bottom < 0 || r.top > window.innerHeight) el.scrollIntoView({ block: 'center' });
            requestAnimationFrame(() => pick(el));
          },
          hover(frame, chain) {
            const el = chain ? byChain(frame, chain) : null;
            if (!el) { outline.style.display = 'none'; return; }
            outline.style.display = 'block'; place(outline, el);
          },
          showPins(list) { pins = list || []; drawPins(); },
          setVar(name, value) { document.documentElement.style.setProperty(name, value); setTimeout(() => { drawPins(); placeSel(); }, 0); },
          setZoom(z) { window.__asteralZoom = z || null; if (window.__asteralLayout) window.__asteralLayout(); setTimeout(() => { drawPins(); placeSel(); }, 0); },
          // The Edit tool's rules, shown live (the linked edits.css is switched off so removed rules disappear too).
          setEditsCSS(css) {
            let st = document.getElementById('asteral-edits-live');
            if (!st) { st = document.createElement('style'); st.id = 'asteral-edits-live'; st.setAttribute('data-asteral-edits', ''); document.head.appendChild(st); }
            st.textContent = css;
            document.querySelectorAll('link[href*="edits.css"]').forEach(l => { l.disabled = true; });
            settle();
            requestAnimationFrame(() => { placeSel(); drawPins(); });
          },
          refreshSelection() { if (selected && selected.isConnected) requestAnimationFrame(() => pick(selected)); },
          editSelected() { if (selected && leafText(selected)) startEdit(selected); },
          clearSelection() { selected = null; also = []; placeSel(); },
          resolves(frame, path) { return !!resolve(frame, path); },
          pathOfSelector(css) { const el = document.querySelector(css); return el ? pathOf(el) : null; },
        };
        host.postMessage({ type: 'ready' });
      }

      // Built-in AI: prototypes call the local model with `await asteral.complete(…)`.
      window.asteral = window.asteral || {};
      window.asteral.complete = async function (input, opts) {
        opts = opts || {};
        const req = typeof input === 'string' ? { messages: [{ role: 'user', content: input }] } : Object.assign({}, input || {});
        if (!req.messages && req.prompt) req.messages = [{ role: 'user', content: String(req.prompt) }];
        let messages = (req.messages || []).slice();
        if (req.system) messages.unshift({ role: 'system', content: String(req.system) });
        const json = opts.json || req.json;
        if (json) messages.unshift({ role: 'system', content: 'Reply with valid JSON only: no prose, no code fences.' });
        const maxTokens = opts.maxTokens || req.maxTokens || 1024;
        const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.asteralAI;
        let text;
        if (bridge) {
          text = await bridge.postMessage({ messages, maxTokens });
        } else {
          // Outside Asteral (an exported file): Asteral's local endpoint, when it runs without an API key.
          const r = await fetch('http://127.0.0.1:7777/v1/chat/completions', { method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ model: 'asteral', messages, max_tokens: maxTokens, reasoning_effort: 'low' }) });
          if (!r.ok) throw new Error('Asteral answered ' + r.status);
          const d = await r.json();
          text = d.choices && d.choices[0] && d.choices[0].message ? d.choices[0].message.content : '';
        }
        text = String(text || '').replace(/<think>[\s\S]*?<\/think>/g, '').trim();
        if (!json) return text;
        const body = text.replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '');
        return JSON.parse(body);
      };

      // Layout checks the agent reads through inspect_design.
      window.__asteralInspect = function () {
        const report = { kind, frames: frames().length, overflow: [], contrast: [], smallText: [], brokenImages: [], horizontalScroll: false, empty: [] };
        const name = el => {
          let s = el.tagName.toLowerCase();
          if (el.id) s += '#' + el.id;
          else if (el.className && typeof el.className === 'string') s += '.' + el.className.trim().split(/\s+/).filter(c => !c.startsWith('asteral')).slice(0, 2).join('.');
          const t = (el.innerText || '').trim().replace(/\s+/g, ' ').slice(0, 40);
          return t ? s + ' "' + t + '"' : s;
        };
        const parse = c => { const m = c.match(/rgba?\(([^)]+)\)/); if (!m) return null; const p = m[1].split(',').map(Number); return { r: p[0], g: p[1], b: p[2], a: p.length > 3 ? p[3] : 1 }; };
        const lum = c => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b); };
        const bgOf = el => { for (let e = el; e; e = e.parentElement) { const c = parse(getComputedStyle(e).backgroundColor); if (c && c.a > 0.5) return c; } return { r: 255, g: 255, b: 255, a: 1 }; };
        const minSize = kind === 'slides' ? 20 : 12;
        const roots = spec ? frames() : [document.body];
        roots.forEach((root, fi) => {
          const rb = root.getBoundingClientRect();
          const scale = rb.width / (root.offsetWidth || rb.width || 1);
          if (!(root.innerText || '').trim() && !root.querySelector('img,svg,canvas,video')) report.empty.push(spec ? fi + 1 : 'page');
          root.querySelectorAll('*').forEach(el => {
            const cs = getComputedStyle(el);
            if (cs.display === 'none' || cs.visibility === 'hidden' || +cs.opacity === 0) return;
            const r = el.getBoundingClientRect();
            if (r.width === 0 || r.height === 0) return;
            if (spec && (r.right > rb.right + 2 || r.bottom > rb.bottom + 2 || r.left < rb.left - 2 || r.top < rb.top - 2) && report.overflow.length < 25)
              report.overflow.push({ frame: fi + 1, element: name(el), by: Math.round(Math.max(r.right - rb.right, r.bottom - rb.bottom, rb.left - r.left, rb.top - r.top) / scale) + 'px' });
            if (el.scrollWidth > el.clientWidth + 2 && cs.overflowX === 'hidden' && el.children.length === 0 && report.overflow.length < 25)
              report.overflow.push({ frame: fi + 1, element: name(el), by: 'text clipped horizontally' });
            const own = Array.from(el.childNodes).some(n => n.nodeType === 3 && n.textContent.trim());
            if (own) {
              const size = parseFloat(cs.fontSize);
              if (size < minSize && report.smallText.length < 15) report.smallText.push({ frame: fi + 1, element: name(el), size: Math.round(size) + 'px' });
              const fg = parse(cs.color);
              if (fg) {
                const bg = bgOf(el), a = lum(fg), b = lum(bg);
                const ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
                const large = size >= 24 || (size >= 18.66 && +cs.fontWeight >= 700);
                if (ratio < (large ? 3 : 4.5) && report.contrast.length < 15)
                  report.contrast.push({ frame: fi + 1, element: name(el), ratio: Math.round(ratio * 10) / 10 });
              }
            }
            if (el.tagName === 'IMG' && el.complete && el.naturalWidth === 0) report.brokenImages.push(el.getAttribute('src'));
          });
        });
        report.horizontalScroll = !spec && document.documentElement.scrollWidth > window.innerWidth + 2;
        return JSON.stringify(report);
      };
    })();
    """#
}
