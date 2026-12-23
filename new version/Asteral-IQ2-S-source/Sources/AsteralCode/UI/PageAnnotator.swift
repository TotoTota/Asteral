import AppKit
import AsteralBrand
import SwiftUI
import WebKit

/// Mark up a web page for Nova, like the annotate mode of Claude's browser: pick elements (their selector shows as
/// you hover; hold ⌥ to measure the gap to the last picked one), draw with a pen, draw boxes and drop text notes.
/// Send puts a screenshot of the page with the marks, and a list of what was marked, into the chat box.
/// The same overlay is the Preview browser's annotate mode and the Design canvas's Draw tool.
@MainActor
final class PageAnnotator: NSObject, ObservableObject, WKScriptMessageHandler {
    enum Tool: String, CaseIterable, Identifiable {
        case select, pen, box, text
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .select: return "cursorarrow"
            case .pen: return "pencil"
            case .box: return "square"
            case .text: return "textformat"
            }
        }
        var help: String {
            switch self {
            case .select: return "Select an element (hold ⌥ to measure)"
            case .pen: return "Draw"
            case .box: return "Draw a box"
            case .text: return "Add a note"
            }
        }
    }

    static let handlerName = "asteralAnnotate"

    @Published private(set) var active = false
    @Published var tool: Tool = .select
    /// Marks on the page (elements, drawings, boxes, notes).
    @Published private(set) var marks = 0
    weak var webView: WKWebView?

    /// Registers the page → app messages on a web view's content controller. Call once, when the web view is made.
    func attach(to controller: WKUserContentController, webView: WKWebView) {
        controller.add(WeakHandler(self), name: Self.handlerName)
        self.webView = webView
    }

    func start() {
        active = true
        marks = 0
        inject()
    }

    func toggle() { active ? stop() : start() }

    func setTool(_ t: Tool) {
        tool = t
        js("window.__asteralAnnot && __asteralAnnot.setTool('\(t.rawValue)')")
    }

    func clear() {
        js("window.__asteralAnnot && __asteralAnnot.clear()")
        marks = 0
    }

    func stop() {
        active = false
        marks = 0
        js("window.__asteralAnnot && __asteralAnnot.remove()")
    }

    /// A new page loaded while annotating: the overlay comes back (marks on the old page are gone).
    func pageDidLoad() {
        guard active else { return }
        marks = 0
        inject()
    }

    private func inject() {
        js(Self.script + "\n;__asteralAnnot.setTool('\(tool.rawValue)');")
    }

    private func js(_ s: String) { webView?.evaluateJavaScript(s, completionHandler: nil) }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        switch body["type"] as? String {
        case "count": marks = body["n"] as? Int ?? 0
        case "escape": stop()
        case "tool": if let t = (body["tool"] as? String).flatMap(Tool.init) { tool = t }
        default: break
        }
    }

    struct Result {
        /// The screenshot with the marks, saved as a chat attachment.
        var image: String?
        /// What was marked, for the message.
        var text: String
    }

    /// Reads the marks, takes a screenshot of the page with them (without the hover outline), then leaves annotate mode.
    func collect(page: String) async -> Result? {
        guard let webView else { return nil }
        let json = (try? await webView.evaluateJavaScript("window.__asteralAnnot ? __asteralAnnot.collect() : '[]'")) as? String ?? "[]"
        _ = try? await webView.evaluateJavaScript("window.__asteralAnnot && __asteralAnnot.prepareShot()")
        let image: NSImage? = await withCheckedContinuation { cont in
            webView.takeSnapshot(with: nil) { img, _ in cont.resume(returning: img) }
        }
        stop()
        let marks = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []
        return Result(image: image.flatMap(Attachments.save), text: Self.describe(marks, page: page))
    }

    /// The marks as a short list the model can act on.
    nonisolated static func describe(_ marks: [[String: Any]], page: String) -> String {
        func n(_ v: Any?) -> Int { Int((v as? Double ?? Double(v as? Int ?? 0)).rounded()) }
        func box(_ m: [String: Any]) -> String { "at \(n(m["x"])),\(n(m["y"])) size \(n(m["w"]))×\(n(m["h"]))" }
        var lines: [String] = []
        for m in marks {
            switch m["type"] as? String {
            case "element":
                var line = "\(n(m["n"])). Element `\(m["selector"] as? String ?? "?")`"
                if let t = m["text"] as? String, !t.isEmpty { line += " “\(t)”" }
                lines.append(line + " (\(box(m)))")
            case "pen": lines.append("- A drawing around the area \(box(m))")
            case "box": lines.append("- A box \(box(m))" + ((m["inside"] as? String).map { $0.isEmpty ? "" : ", around `\($0)`" } ?? ""))
            case "text": lines.append("- Note “\(m["text"] as? String ?? "")” \(box(m))")
            default: break
            }
        }
        let head = "I marked up \(page.isEmpty ? "the page" : page) (screenshot attached; positions are page pixels):"
        return lines.isEmpty ? "" : head + "\n" + lines.joined(separator: "\n") + "\n\n"
    }

    // MARK: Page side

    /// The overlay. Marks live in page coordinates (they scroll with the page); the hover outline, its label and the
    /// measurements are fixed to the viewport.
    static let script = #"""
    (function(){
    if (window.__asteralAnnot) { return; }
    const NS = 'http://www.w3.org/2000/svg', ACC = '#7c5cff', INK = '#1f1a3d';
    const post = m => { try { webkit.messageHandlers.asteralAnnotate.postMessage(m) } catch (e) {} };
    const root = document.createElement('div');
    root.id = '__asteral_annot';
    root.style.cssText = 'position:absolute;left:0;top:0;width:0;height:0;z-index:2147483646;';
    const svg = document.createElementNS(NS, 'svg');
    svg.style.cssText = 'position:absolute;left:0;top:0;overflow:visible;pointer-events:none;';
    const cap = document.createElement('div');
    cap.style.cssText = 'position:fixed;left:0;top:0;right:0;bottom:0;background:transparent;';
    const hover = document.createElement('div');
    hover.style.cssText = 'position:fixed;pointer-events:none;border:1.5px solid ' + ACC + ';background:rgba(124,92,255,.08);border-radius:2px;display:none;';
    const tag = document.createElement('div');
    tag.style.cssText = 'position:fixed;pointer-events:none;display:none;gap:4px;font:600 11px -apple-system,system-ui,sans-serif;white-space:nowrap;';
    const meas = document.createElement('div');
    meas.style.cssText = 'position:fixed;left:0;top:0;width:0;height:0;pointer-events:none;';
    root.append(svg, cap, hover, tag, meas);
    document.documentElement.appendChild(root);

    let tool = 'select', marks = [], picked = null, hovered = null, last = {x: 0, y: 0, alt: false}, drag = null, editor = null;
    const sizeSvg = () => {
      const d = document.documentElement;
      svg.setAttribute('width', Math.max(d.scrollWidth, innerWidth));
      svg.setAttribute('height', Math.max(d.scrollHeight, innerHeight));
    };
    sizeSvg();
    const count = () => post({type: 'count', n: marks.length});
    const el = (n, a, parent) => { const e = document.createElementNS(NS, n); for (const k in a) e.setAttribute(k, a[k]); (parent || svg).appendChild(e); return e; };
    const docRect = r => ({x: r.left + scrollX, y: r.top + scrollY, w: r.width, h: r.height});

    function elementAt(x, y) {
      cap.style.pointerEvents = 'none';
      const e = document.elementFromPoint(x, y);
      cap.style.pointerEvents = 'auto';
      return e && !root.contains(e) && e !== document.documentElement ? e : null;
    }
    function label(e) {
      let s = e.tagName.toLowerCase();
      if (e.id) s += '#' + e.id;
      const cls = (typeof e.className === 'string' ? e.className : '').trim().split(/\s+/).filter(Boolean).slice(0, 2);
      if (cls.length) s += '.' + cls.join('.');
      return s.length > 42 ? s.slice(0, 41) + '…' : s;
    }
    function selector(e) {
      const parts = [];
      for (let n = e; n && n.nodeType === 1 && n !== document.body && parts.length < 5; n = n.parentElement) {
        if (n.id) { parts.unshift('#' + CSS.escape(n.id)); break; }
        let p = n.tagName.toLowerCase();
        const cls = (typeof n.className === 'string' ? n.className : '').trim().split(/\s+/).filter(c => c && !/\d{3,}|__|--[a-z0-9]{5,}/i.test(c))[0];
        if (cls) p += '.' + CSS.escape(cls);
        const sib = n.parentElement ? Array.from(n.parentElement.children).filter(c => c.tagName === n.tagName) : [];
        if (sib.length > 1) p += ':nth-of-type(' + (sib.indexOf(n) + 1) + ')';
        parts.unshift(p);
      }
      return parts.join(' > ');
    }
    function chip(text, bg) {
      const c = document.createElement('span');
      c.textContent = text;
      c.style.cssText = 'display:inline-block;padding:2px 6px;border-radius:4px;color:#fff;background:' + bg + ';margin-right:4px;';
      return c;
    }
    function showHover(e) {
      if (!e) { hover.style.display = 'none'; tag.style.display = 'none'; return; }
      const r = e.getBoundingClientRect();
      Object.assign(hover.style, {display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px'});
      tag.replaceChildren(chip(label(e), ACC), chip(picked && picked !== e ? 'Hold ⌥ to measure' : Math.round(r.width) + ' × ' + Math.round(r.height), INK));
      tag.style.display = 'flex';
      const top = r.top > 24 ? r.top - 22 : Math.min(innerHeight - 22, r.bottom + 4);
      Object.assign(tag.style, {left: Math.max(4, Math.min(r.left, innerWidth - 320)) + 'px', top: top + 'px'});
    }
    function line(x1, y1, x2, y2, text) {
      const horiz = Math.abs(y1 - y2) < 0.5;
      const d = document.createElement('div');
      d.style.cssText = 'position:fixed;background:#ff4d6d;' + (horiz
        ? 'height:1px;left:' + Math.min(x1, x2) + 'px;top:' + y1 + 'px;width:' + Math.abs(x2 - x1) + 'px;'
        : 'width:1px;left:' + x1 + 'px;top:' + Math.min(y1, y2) + 'px;height:' + Math.abs(y2 - y1) + 'px;');
      const t = document.createElement('div');
      t.textContent = text;
      t.style.cssText = 'position:fixed;font:600 10px -apple-system,system-ui;color:#fff;background:#ff4d6d;padding:1px 4px;border-radius:3px;'
        + 'left:' + ((x1 + x2) / 2 + (horiz ? -12 : 4)) + 'px;top:' + ((y1 + y2) / 2 + (horiz ? 3 : -7)) + 'px;';
      meas.append(d, t);
    }
    function measure() {
      meas.replaceChildren();
      if (!last.alt || !picked || !hovered || picked === hovered) return;
      const a = picked.getBoundingClientRect(), b = hovered.getBoundingClientRect();
      const cy = (Math.max(a.top, b.top) + Math.min(a.bottom, b.bottom)) / 2;
      const y = cy >= Math.max(a.top, b.top) && cy <= Math.min(a.bottom, b.bottom) ? cy : b.top + b.height / 2;
      const cx = (Math.max(a.left, b.left) + Math.min(a.right, b.right)) / 2;
      const x = cx >= Math.max(a.left, b.left) && cx <= Math.min(a.right, b.right) ? cx : b.left + b.width / 2;
      const h = (x1, x2) => { if (Math.abs(x2 - x1) > 0.5) line(x1, y, x2, y, Math.round(Math.abs(x2 - x1)) + '') };
      const v = (y1, y2) => { if (Math.abs(y2 - y1) > 0.5) line(x, y1, x, y2, Math.round(Math.abs(y2 - y1)) + '') };
      if (b.left >= a.right) h(a.right, b.left); else if (a.left >= b.right) h(b.right, a.left); else { h(a.left, b.left); h(a.right, b.right); }
      if (b.top >= a.bottom) v(a.bottom, b.top); else if (a.top >= b.bottom) v(b.bottom, a.top); else { v(a.top, b.top); v(a.bottom, b.bottom); }
    }
    function pin(nr, x, y) {
      const g = el('g', {});
      el('circle', {cx: x, cy: y, r: 10, fill: ACC, stroke: '#fff', 'stroke-width': 2}, g);
      const t = el('text', {x: x, y: y + 4, 'text-anchor': 'middle', fill: '#fff', 'font-size': 11, 'font-weight': 700, 'font-family': '-apple-system,system-ui'}, g);
      t.textContent = nr;
      return g;
    }
    function pick(e) {
      const r = docRect(e.getBoundingClientRect());
      const nr = marks.filter(m => m.type === 'element').length + 1;
      const g = el('g', {});
      el('rect', {x: r.x, y: r.y, width: r.w, height: r.h, fill: 'rgba(124,92,255,.10)', stroke: ACC, 'stroke-width': 2, 'stroke-dasharray': '5 3', rx: 2}, g);
      g.appendChild(pin(nr, r.x, r.y));
      const text = (e.innerText || e.getAttribute('alt') || e.getAttribute('aria-label') || '').replace(/\s+/g, ' ').trim().slice(0, 80);
      marks.push({type: 'element', n: nr, selector: selector(e), label: label(e), text, x: r.x, y: r.y, w: r.w, h: r.h, node: g});
      picked = e;
      count();
    }
    function commitText() {
      if (!editor) return;
      const v = editor.input.value.trim(), x = editor.x, y = editor.y;
      editor.input.remove(); editor = null;
      if (!v) return;
      const g = el('g', {});
      const t = el('text', {x: x + 8, y: y + 16, fill: '#fff', 'font-size': 13, 'font-weight': 600, 'font-family': '-apple-system,system-ui'}, g);
      t.textContent = v;
      const bb = t.getBBox();
      const bg = el('rect', {x: x, y: y, width: bb.width + 16, height: 24, rx: 6, fill: '#ff4d6d'});
      g.insertBefore(bg, t);
      marks.push({type: 'text', text: v, x, y, w: bb.width + 16, h: 24, node: g});
      count();
    }
    cap.addEventListener('mousemove', ev => {
      last.x = ev.clientX; last.y = ev.clientY; last.alt = ev.altKey;
      if (drag && drag.kind === 'pen') {
        drag.pts.push([ev.clientX + scrollX, ev.clientY + scrollY]);
        drag.node.setAttribute('points', drag.pts.map(p => p.join(',')).join(' '));
      } else if (drag && drag.kind === 'box') {
        const x = Math.min(drag.x, ev.clientX + scrollX), y = Math.min(drag.y, ev.clientY + scrollY);
        const w = Math.abs(ev.clientX + scrollX - drag.x), h = Math.abs(ev.clientY + scrollY - drag.y);
        Object.entries({x, y, width: w, height: h}).forEach(([k, v]) => drag.node.setAttribute(k, v));
      } else if (tool === 'select') {
        hovered = elementAt(ev.clientX, ev.clientY);
        showHover(hovered);
        measure();
      }
    });
    cap.addEventListener('mousedown', ev => {
      if (ev.button !== 0) return;
      ev.preventDefault();
      const x = ev.clientX + scrollX, y = ev.clientY + scrollY;
      if (tool === 'select') { const e = elementAt(ev.clientX, ev.clientY); if (e) pick(e); }
      else if (tool === 'pen') drag = {kind: 'pen', pts: [[x, y]], node: el('polyline', {points: x + ',' + y, fill: 'none', stroke: '#ff4d6d', 'stroke-width': 3, 'stroke-linecap': 'round', 'stroke-linejoin': 'round'})};
      else if (tool === 'box') drag = {kind: 'box', x, y, node: el('rect', {x, y, width: 0, height: 0, fill: 'none', stroke: '#ff4d6d', 'stroke-width': 2.5, rx: 3})};
      else if (tool === 'text') {
        commitText();
        const input = document.createElement('input');
        input.placeholder = 'Note for Nova';
        input.style.cssText = 'position:fixed;z-index:2147483647;left:' + ev.clientX + 'px;top:' + ev.clientY + 'px;font:600 13px -apple-system,system-ui;'
          + 'padding:4px 8px;border-radius:6px;border:2px solid #ff4d6d;outline:none;background:#fff;color:#1f1a3d;min-width:180px;';
        root.appendChild(input);
        editor = {input, x, y};
        input.addEventListener('keydown', k => { k.stopPropagation(); if (k.key === 'Enter') commitText(); if (k.key === 'Escape') { input.remove(); editor = null; } });
        input.addEventListener('blur', () => setTimeout(commitText, 0));
        setTimeout(() => input.focus(), 0);
      }
    });
    window.addEventListener('mouseup', () => {
      if (!drag) return;
      const d = drag; drag = null;
      const bb = d.node.getBBox();
      if (bb.width < 3 && bb.height < 3) { d.node.remove(); return; }
      let inside = '';
      if (d.kind === 'box') {
        const e = elementAt(bb.x - scrollX + bb.width / 2, bb.y - scrollY + bb.height / 2);
        if (e) inside = selector(e);
      }
      marks.push({type: d.kind, x: bb.x, y: bb.y, w: bb.width, h: bb.height, inside, node: d.node});
      count();
    }, true);
    const onKey = ev => {
      if (editor) return;
      if (ev.key === 'Alt') { last.alt = ev.type === 'keydown'; measure(); }
      if (ev.type === 'keydown' && ev.key === 'Escape') post({type: 'escape'});
      if (ev.type === 'keydown' && (ev.key === 'Backspace' || ev.key === 'Delete') && marks.length) {
        const m = marks.pop(); m.node.remove(); if (m.type === 'element') picked = null; count(); ev.preventDefault();
      }
    };
    window.addEventListener('keydown', onKey, true);
    window.addEventListener('keyup', onKey, true);
    const onScroll = () => { showHover(null); meas.replaceChildren(); sizeSvg(); };
    window.addEventListener('scroll', onScroll, true);
    window.__asteralAnnot = {
      setTool(t) {
        commitText();
        tool = t;
        cap.style.cursor = t === 'select' ? 'default' : t === 'text' ? 'text' : 'crosshair';
        showHover(null); meas.replaceChildren();
      },
      clear() { marks.forEach(m => m.node.remove()); marks = []; picked = null; count(); },
      collect() { commitText(); return JSON.stringify(marks.map(({node, ...m}) => m)); },
      prepareShot() { showHover(null); meas.replaceChildren(); cap.style.cursor = 'default'; },
      remove() {
        window.removeEventListener('keydown', onKey, true);
        window.removeEventListener('keyup', onKey, true);
        window.removeEventListener('scroll', onScroll, true);
        root.remove();
        delete window.__asteralAnnot;
      }
    };
    })();
    """#
}

/// The floating bar at the bottom of an annotated page: select, pen, box, note, clear, Send and close.
struct AnnotateBar: View {
    @ObservedObject var annotator: PageAnnotator
    var sendTitle = "Send"
    var onSend: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PageAnnotator.Tool.allCases) { t in
                Button { annotator.setTool(t) } label: {
                    Image(systemName: t.symbol).font(.system(size: 13, weight: .medium))
                        .frame(width: 30, height: 28)
                        .foregroundStyle(annotator.tool == t ? Palette.canvas : Palette.ink2)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(annotator.tool == t ? Palette.lilacStrong : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(t.help)
            }
            Button { annotator.clear() } label: {
                Image(systemName: "trash").font(.system(size: 12, weight: .medium)).frame(width: 30, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(annotator.marks == 0 ? Palette.ink3.opacity(0.5) : Palette.ink2)
            .disabled(annotator.marks == 0).help("Clear all marks (⌫ removes the last one)")
            Rectangle().fill(Palette.hairline).frame(width: 1, height: 18).padding(.horizontal, 4)
            Button(annotator.marks > 0 ? "\(sendTitle) \(annotator.marks)" : sendTitle, action: onSend)
                .buttonStyle(PrimaryButtonStyle(height: 26)).disabled(annotator.marks == 0)
                .help("Put a screenshot with your marks and the list of marked elements in the chat box")
            Button { annotator.stop() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Stop annotating (esc)")
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .padding(.bottom, 14)
    }
}
