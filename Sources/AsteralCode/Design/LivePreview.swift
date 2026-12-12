import Foundation

/// Live canvas updates while Asteral Design edits: the page is patched in place from the changed file (no reload,
/// so scroll position, selection and tweak values survive), files still streaming in render their last complete
/// state, and whatever just changed is briefly highlighted.
enum LivePreview {
    /// Injected into the canvas page. `__asteralLive.patchHTML(html, final)` morphs the body towards the new markup;
    /// `previewCSS(name, css)` shows a stylesheet that's still being written; `refreshCSS(name)` reloads one in place.
    static let script = #"""
    (() => {
      if (window.__asteralLive) return;
      const style = document.createElement('style');
      style.textContent = '.asteral-changed{outline:2px solid rgba(124,97,201,.85)!important;outline-offset:2px;transition:outline-color 1.2s ease}' +
        '.asteral-changed.asteral-fade{outline-color:rgba(124,97,201,0)!important}';
      (document.head || document.documentElement).appendChild(style);
      const runtime = n => n.nodeType === 1 && (/(^| )asteral-(outline|pin|frame-label)( |$)/.test(n.className || '') || (n.id || '').startsWith('asteral-'));
      const isWrap = n => n.nodeType === 1 && (n.className || '').split(' ').includes('asteral-frame-wrap');
      // The page's children as the source sees them: runtime nodes skipped, frame wrappers looked through.
      const logical = parent => Array.from(parent.childNodes).filter(n => !runtime(n) && !(n.nodeType === 3 && !n.nodeValue.trim() && false))
        .map(n => isWrap(n) ? { node: Array.from(n.children).find(c => !runtime(c)) || n, anchor: n } : { node: n, anchor: n });
      const same = (a, b) => a && b && a.nodeType === b.nodeType && a.nodeName === b.nodeName &&
        (a.nodeType !== 1 || ((a.id || '') === (b.id || '') && (a.getAttribute('class') || '').replace(/ ?asteral-[a-z-]+/g, '') === (b.getAttribute('class') || '')));
      const syncAttrs = (f, t) => {
        for (const a of Array.from(f.attributes)) if (!t.hasAttribute(a.name) && !a.name.startsWith('data-asteral') && a.name !== 'style' && a.name !== 'class') f.removeAttribute(a.name);
        for (const a of Array.from(t.attributes)) {
          if (a.name === 'class') { const keep = (f.getAttribute('class') || '').split(' ').filter(c => c.startsWith('asteral-')); const v = [a.value, ...keep].join(' ').trim(); if (f.getAttribute('class') !== v) f.setAttribute('class', v); }
          else if (f.getAttribute(a.name) !== a.value) f.setAttribute(a.name, a.value);
        }
      };
      let frameChange = false;
      const morph = (from, to, changed) => {
        if (from.nodeName === 'SCRIPT') return;
        const fc = logical(from), tc = Array.from(to.childNodes);
        let i = 0, j = 0;
        while (j < tc.length) {
          const t = tc[j], f = fc[i];
          if (!f) { const n = document.importNode(t, true); from.appendChild(n); if (n.nodeType === 1) changed.push(n); else if (n.nodeValue.trim()) changed.push(from); j++; continue; }
          if (same(f.node, t)) {
            if (t.nodeType === 3 || t.nodeType === 8) { if (f.node.nodeValue !== t.nodeValue) { f.node.nodeValue = t.nodeValue; if (t.nodeValue.trim()) changed.push(from); } }
            else { syncAttrs(f.node, t); morph(f.node, t, changed); }
            i++; j++; continue;
          }
          // One step of lookahead: an inserted node, or a removed one.
          if (same(f.node, tc[j + 1])) {
            const n = document.importNode(t, true);
            if (isWrap(f.anchor)) frameChange = true;
            from.insertBefore(n, f.anchor); if (n.nodeType === 1) changed.push(n); else if (n.nodeValue.trim()) changed.push(from); j++; continue;
          }
          if (fc[i + 1] && same(fc[i + 1].node, t)) { if (isWrap(f.anchor)) frameChange = true; from.removeChild(f.anchor); i++; continue; }
          const n = document.importNode(t, true);
          if (isWrap(f.anchor)) frameChange = true;
          from.replaceChild(n, f.anchor); if (n.nodeType === 1) changed.push(n); else changed.push(from); i++; j++;
        }
        for (; i < fc.length; i++) { if (isWrap(fc[i].anchor)) frameChange = true; from.removeChild(fc[i].anchor); }
      };
      const flash = els => {
        const seen = new Set();
        for (const e of els) {
          const el = e.nodeType === 1 ? e : e.parentElement;
          if (!el || seen.has(el) || el === document.body) continue; seen.add(el);
          el.classList.add('asteral-changed');
          setTimeout(() => el.classList.add('asteral-fade'), 600);
          setTimeout(() => el.classList.remove('asteral-changed', 'asteral-fade'), 1900);
        }
      };
      window.__asteralLive = {
        patches: 0,
        patchHTML(html, final) {
          const doc = new DOMParser().parseFromString(html, 'text/html');
          frameChange = false;
          const changed = [];
          if (doc.title && doc.title !== document.title) document.title = doc.title;
          morph(document.body, doc.body, changed);
          this.patches++;
          if (final) flash(changed.slice(0, 40));
          document.documentElement.toggleAttribute('data-asteral-updating', !final);
          // New or removed frames need the runtime's layout again.
          return { changed: changed.length, frames: frameChange };
        },
        previewCSS(name, css) {
          let el = document.getElementById('asteral-live-css');
          if (!el) { el = document.createElement('style'); el.id = 'asteral-live-css'; document.head.appendChild(el); }
          for (const l of document.querySelectorAll('link[rel=stylesheet]')) if (l.getAttribute('href') && l.getAttribute('href').split('?')[0].endsWith(name)) l.disabled = true;
          el.textContent = css;
        },
        refreshCSS(name) {
          const el = document.getElementById('asteral-live-css'); if (el) el.remove();
          for (const l of document.querySelectorAll('link[rel=stylesheet]')) {
            const href = l.getAttribute('href') || '';
            if (!name || href.split('?')[0].endsWith(name)) { const u = new URL(l.href); u.searchParams.set('v', Date.now()); l.href = u.toString(); l.disabled = false; }
          }
        },
      };
    })();
    """#

    private static let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "param"]

    /// The last syntactically complete state of half-written HTML: an unfinished tag is cut off and the open
    /// elements are closed, in a copy.
    static func closeOpenTags(_ html: String) -> String {
        var text = html
        // Cut an unfinished tag or comment at the end.
        if let lt = text.lastIndex(of: "<"), !text[lt...].contains(">") { text = String(text[..<lt]) }
        if let c = text.range(of: "<!--", options: .backwards), !text[c.upperBound...].contains("-->") { text = String(text[..<c.lowerBound]) }
        var stack: [String] = []
        let tag = try! NSRegularExpression(pattern: #"<(/?)([a-zA-Z][a-zA-Z0-9-]*)([^>]*?)(/?)>"#)
        let ns = text as NSString
        var raw: String?
        for m in tag.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let closing = ns.substring(with: m.range(at: 1)) == "/"
            let name = ns.substring(with: m.range(at: 2)).lowercased()
            let selfClosing = ns.substring(with: m.range(at: 4)) == "/"
            if let r = raw { if closing && name == r { raw = nil; if stack.last == name { stack.removeLast() } }; continue }
            if closing { if let i = stack.lastIndex(of: name) { stack.removeSubrange(i...) } }
            else if !selfClosing && !void.contains(name) {
                stack.append(name)
                if name == "script" || name == "style" { raw = name }
            }
        }
        return text + stack.reversed().map { "</\($0)>" }.joined()
    }

    /// CSS up to the last complete rule.
    static func completeCSS(_ css: String) -> String {
        guard let end = css.lastIndex(of: "}") else { return "" }
        var text = String(css[...end])
        // Balance braces for a half-written @media block.
        let open = text.filter { $0 == "{" }.count - text.filter { $0 == "}" }.count
        if open > 0 { text += String(repeating: "}", count: open) }
        return text
    }

    /// A string value from JSON that may still be arriving: what's there so far, and whether it's complete.
    static func partialString(_ key: String, in json: String) -> (String, Bool)? {
        guard let r = json.range(of: "\"\(key)\"") else { return nil }
        let chars = Array(json[r.upperBound...])
        var i = 0
        while i < chars.count, [" ", ":", "\n", "\t"].contains(chars[i]) { i += 1 }
        guard i < chars.count, chars[i] == "\"" else { return nil }
        i += 1
        var out = ""
        while i < chars.count {
            let c = chars[i]
            if c == "\"" { return (out, true) }
            if c == "\\" {
                guard i + 1 < chars.count else { return (out, false) }
                switch chars[i + 1] {
                case "n": out.append("\n"); i += 2
                case "t": out.append("\t"); i += 2
                case "r": out.append("\r"); i += 2
                case "u":
                    guard i + 5 < chars.count, let v = UInt32(String(chars[(i + 2)...(i + 5)]), radix: 16), let sc = Unicode.Scalar(v) else { return (out, false) }
                    out.unicodeScalars.append(sc); i += 6
                default: out.append(chars[i + 1]); i += 2
                }
                continue
            }
            out.append(c); i += 1
        }
        return (out, false)
    }
}
