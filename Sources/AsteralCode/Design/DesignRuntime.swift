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

      function canvas() {
        document.documentElement.classList.add('asteral-canvas');
        const layout = () => {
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
            const s = Math.min(1, avail / w);
            el.style.transform = 'scale(' + s + ')';
            wrap.style.width = (w * s) + 'px'; wrap.style.height = (h * s) + 'px';
            wrap.style.overflow = 'visible';
          });
        };
        layout();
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
        const show = () => all.forEach((el, k) => {
          el.style.display = k === i ? '' : 'none';
          el.classList.toggle('asteral-present-frame', k === i);
          const [w, h] = sizeOf(el);
          const s = Math.min(window.innerWidth / w, window.innerHeight / h);
          el.style.width = w + 'px'; el.style.height = h + 'px';
          el.style.transform = 'translate(-50%, -50%) scale(' + s + ')';
        });
        Array.from(document.body.children).forEach(c => { if (!all.includes(c) && c.tagName !== 'SCRIPT' && !all.some(f => c.contains(f))) c.style.display = 'none'; });
        window.addEventListener('keydown', e => {
          if (['ArrowRight', 'ArrowDown', ' ', 'PageDown'].includes(e.key)) { i = Math.min(all.length - 1, i + 1); show(); }
          if (['ArrowLeft', 'ArrowUp', 'PageUp'].includes(e.key)) { i = Math.max(0, i - 1); show(); }
          if (e.key === 'Escape') { try { window.webkit.messageHandlers.asteralPresent.postMessage('exit'); } catch (_) {} }
        });
        window.addEventListener('click', () => { i = (i + 1) % all.length; show(); });
        window.addEventListener('resize', show);
        show();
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
          if (node === outline) { node.style.width = r.width + 'px'; node.style.height = r.height + 'px'; }
        };
        const target = e => { let el = e.target; while (el && isOurs(el) && el !== document.body) el = el.parentElement; return isOurs(el) ? null : el; };
        const leafText = el => el.children.length === 0 && (el.textContent || '').trim().length > 0;

        document.addEventListener('mouseover', e => {
          if (mode === 'view') return;
          const el = target(e);
          if (!el || (mode === 'edit' && !leafText(el))) { outline.style.display = 'none'; return; }
          outline.style.display = 'block'; place(outline, el);
        }, true);

        document.addEventListener('click', e => {
          if (mode === 'view') return;
          const el = target(e);
          if (!el) return;
          if (mode === 'comment') {
            e.preventDefault(); e.stopPropagation();
            const p = pathOf(el);
            host.postMessage({ type: 'select', frame: p.frame, path: p.path, label: labelOf(el), tag: el.tagName.toLowerCase() });
          } else if (mode === 'edit' && leafText(el) && el.contentEditable !== 'true') {
            e.preventDefault(); e.stopPropagation();
            const before = el.textContent;
            const same = Array.from(document.querySelectorAll('body *')).filter(n => n.children.length === 0 && n.textContent === before);
            const occurrence = same.indexOf(el);
            el.contentEditable = 'true'; el.classList.add('asteral-editing'); el.focus();
            const range = document.createRange(); range.selectNodeContents(el);
            const sel = window.getSelection(); sel.removeAllRanges(); sel.addRange(range);
            const finish = commit => {
              el.removeEventListener('keydown', onKey); el.removeEventListener('blur', onBlur);
              el.contentEditable = 'false'; el.classList.remove('asteral-editing');
              if (!commit) { el.textContent = before; return; }
              const after = el.textContent;
              if (after !== before) {
                const p = pathOf(el);
                host.postMessage({ type: 'text', frame: p.frame, path: p.path, label: labelOf(el), oldText: before, newText: after, occurrence });
              }
            };
            const onKey = k => { if (k.key === 'Enter' && !k.shiftKey) { k.preventDefault(); el.blur(); } if (k.key === 'Escape') { k.preventDefault(); finish(false); el.blur(); } };
            const onBlur = () => finish(true);
            el.addEventListener('keydown', onKey); el.addEventListener('blur', onBlur);
          }
        }, true);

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
        window.addEventListener('resize', () => requestAnimationFrame(drawPins));

        window.__asteralCanvas = {
          setMode(m) {
            mode = m;
            document.documentElement.classList.remove('asteral-mode-comment', 'asteral-mode-edit');
            if (m !== 'view') document.documentElement.classList.add('asteral-mode-' + m);
            outline.style.display = 'none';
          },
          showPins(list) { pins = list || []; drawPins(); },
          setVar(name, value) { document.documentElement.style.setProperty(name, value); setTimeout(drawPins, 0); },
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
