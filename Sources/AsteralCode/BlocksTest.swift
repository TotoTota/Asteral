import AppKit
import AVFoundation
import Foundation

/// `--blocks-test [dir]`: every motion block in one gallery piece, played headlessly. Checks that each block exists,
/// renders without script errors, gives the identical frame for the same time (canvas layers included), passes the
/// inspection's determinism check, and exports. Writes gallery.mp4, contact sheets and the report to <dir>
/// (default .scratch/blocks inside the Asteral folder); the test design is removed.
enum BlocksTest {
    nonisolated(unsafe) static var failures = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }

    static let html = """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <title>Motion blocks gallery</title>
      <link rel="stylesheet" href="design-system.css">
      <link rel="stylesheet" href="asteral-runtime.css">
      <link rel="stylesheet" href="styles.css">
    </head>
    <body data-kind="motion">
      <div class="stage" data-size="1920x1080">
        <div id="bg" class="bg"></div>
        <div class="camera">
          <section class="scene center" id="s1">
            <p class="kicker" id="k1">ASTERAL MOTION BLOCKS</p>
            <h1 class="title" id="t1">Ingredients for <span class="hl">every</span> idea</h1>
          </section>
          <section class="scene center" id="s2">
            <p class="mono" id="type">render(t) is a pure function of time.</p>
            <h2 class="title">Built for <span id="rot">speed|clarity|video</span></h2>
          </section>
          <section class="scene center" id="s3">
            <div class="board" id="board">DEPARTS 0941</div>
            <h2 class="title" id="glitch">SIGNAL LOST</h2>
            <h2 class="title" id="shine">Polished finish</h2>
          </section>
          <section class="scene center" id="s4">
            <h1 class="huge" id="outline">MOTION</h1>
            <div class="row"><h2 class="title" id="echo">Echoes</h2><h2 class="title" id="grad">Gradients</h2></div>
          </section>
          <section class="scene row3" id="s5">
            <div class="stat"><span class="big" id="money">$4,200+</span><small>monthly revenue</small></div>
            <div class="stat"><span class="big" id="odo">128,450</span><small>active sailors</small></div>
            <div class="ringbox"><svg id="ringsvg" width="300" height="300" viewBox="0 0 260 260"><circle class="track" cx="130" cy="130" r="110"/><circle id="ring" cx="130" cy="130" r="110"/></svg><span id="pct">0%</span></div>
          </section>
          <section class="scene row2" id="s6">
            <div class="bars"><div class="bar" style="height:40%"><b data-count="40">40</b></div><div class="bar" style="height:65%"><b data-count="65">65</b></div><div class="bar" style="height:52%"><b data-count="52">52</b></div><div class="bar" style="height:88%"><b data-count="88">88</b></div><div class="bar" style="height:74%"><b data-count="74">74</b></div></div>
            <svg id="chartsvg" viewBox="0 0 800 400" width="800" height="400"><path id="area" d="M0 400 L0 300 C 150 280 250 120 400 160 S 650 60 800 40 L800 400 Z"/><path id="line" d="M0 300 C 150 280 250 120 400 160 S 650 60 800 40"/><circle id="dot" r="12" cx="0" cy="300"/></svg>
          </section>
          <section class="scene row2" id="s7">
            <svg id="logo" viewBox="0 0 200 200" width="360" height="360"><circle cx="100" cy="100" r="80" class="ln"/><path d="M58 128 L100 52 L142 128 Z" class="fl"/></svg>
            <div class="markbox"><div id="mark">A</div></div>
          </section>
          <section class="scene" id="s8">
            <div class="sun" id="sun"><div class="planet">1</div><div class="planet">2</div><div class="planet">3</div><div class="planet">4</div><div class="core"></div></div>
            <svg id="routesvg" viewBox="0 0 900 420" width="900" height="420"><path id="route" d="M30 380 C 260 40 560 460 870 60"/></svg>
            <div id="plane">&#10148;</div>
          </section>
          <section class="scene row2" id="s9">
            <div class="deck" id="deal"><div class="card">Plan</div><div class="card">Beats</div><div class="card">Build</div><div class="card">Check</div></div>
            <div class="deck" id="stack"><div class="card">One</div><div class="card">Two</div><div class="card">Three</div></div>
          </section>
          <section class="scene" id="s10">
            <div class="bg" id="dotsbg"></div>
            <div class="lt" id="lt"><div data-lt="bar" class="lt-bar"></div><div data-lt="name" class="lt-name">Ada Lovelace</div><div data-lt="title" class="lt-title">First programmer</div></div>
            <div class="ticker" id="ticker"><span>BREAKING</span><span>Motion blocks ship today</span><span>36 ingredients, one render(t)</span></div>
          </section>
          <section class="scene center" id="s11">
            <div class="bg" id="floorbg"></div><div class="bg" id="starsbg"></div><div class="bg" id="linesbg"></div>
            <h2 class="title" id="future">Into the future</h2>
          </section>
          <section class="scene center" id="s12">
            <div class="bg" id="partbg"></div>
            <h1 class="title" id="final">Now compose.</h1>
          </section>
        </div>
      </div>
      <script src="asteral-runtime.js"></script>
      <script src="asteral-motion.js"></script>
      <script src="script.js"></script>
    </body>
    </html>
    """

    static let css = """
    .stage { background: #070A12; color: #F2F4FA; font-family: -apple-system, "SF Pro Display", system-ui, sans-serif; --accent: #8B7CFF; }
    .bg { position: absolute; inset: 0; }
    .camera { position: absolute; inset: 0; }
    .scene { position: absolute; inset: 0; padding: 160px 200px; box-sizing: border-box; }
    .center { display: flex; flex-direction: column; justify-content: center; align-items: center; text-align: center; gap: 36px; }
    .row { display: flex; gap: 120px; }
    .row2 { display: grid; grid-template-columns: 1fr 1fr; align-items: center; justify-items: center; gap: 80px; }
    .row3 { display: grid; grid-template-columns: 1fr 1fr 1fr; align-items: center; justify-items: center; }
    .kicker { margin: 0; font-size: 32px; letter-spacing: .2em; color: #A5B4FC; font-family: ui-monospace, Menlo, monospace; }
    .title { margin: 0; font-size: 104px; line-height: 1.05; font-weight: 700; letter-spacing: -0.02em; }
    .huge { margin: 0; font-size: 260px; line-height: 1; font-weight: 800; letter-spacing: -0.03em; }
    .mono { margin: 0; font: 44px ui-monospace, Menlo, monospace; color: #C7D2FE; }
    .hl { position: relative; }
    .board { font: 700 96px ui-monospace, Menlo, monospace; color: #FDE68A; }
    .stat { display: flex; flex-direction: column; align-items: center; gap: 12px; }
    .big { font-size: 92px; font-weight: 800; }
    .stat small { font-size: 32px; color: #A5B4FC; }
    #ringsvg .track { fill: none; stroke: rgba(255,255,255,.12); stroke-width: 18; }
    #ring { fill: none; stroke: #8B7CFF; stroke-width: 18; stroke-linecap: round; }
    .ringbox { position: relative; width: 300px; height: 300px; }
    #pct { position: absolute; inset: 0; display: grid; place-items: center; font-size: 56px; font-weight: 700; }
    .bars { display: flex; align-items: flex-end; gap: 28px; height: 520px; }
    .bar { width: 96px; background: linear-gradient(#8B7CFF, #4F46E5); border-radius: 12px 12px 0 0; position: relative; }
    .bar b { position: absolute; top: -56px; left: 0; right: 0; text-align: center; font-size: 40px; }
    #line { fill: none; stroke: #7DD3FC; stroke-width: 8; stroke-linecap: round; }
    #area { fill: rgba(125,211,252,.18); }
    #dot { fill: #FFFFFF; }
    #logo .ln { fill: none; stroke: #8B7CFF; stroke-width: 6; }
    #logo .fl { fill: #7DD3FC; stroke: #7DD3FC; stroke-width: 4; }
    .markbox { position: relative; width: 300px; height: 300px; display: grid; place-items: center; }
    #mark { width: 220px; height: 220px; border-radius: 56px; background: #8B7CFF; color: #070A12; display: grid; place-items: center; font-size: 140px; font-weight: 800; }
    .sun { position: absolute; left: 160px; top: 260px; width: 600px; height: 560px; }
    .planet, .core { position: absolute; left: 50%; top: 50%; width: 90px; height: 90px; margin: -45px 0 0 -45px; border-radius: 50%; background: #7DD3FC; color: #070A12; display: grid; place-items: center; font-size: 36px; font-weight: 700; }
    .core { width: 150px; height: 150px; margin: -75px 0 0 -75px; background: #FDE68A; z-index: 100; }
    #routesvg { position: absolute; right: 140px; top: 330px; }
    #route { fill: none; stroke: rgba(255,255,255,.25); stroke-width: 4; stroke-dasharray: 10 14; }
    #plane { position: absolute; right: 1010px; top: 680px; font-size: 64px; color: #FDE68A; }
    .deck { display: flex; gap: 20px; }
    .card { width: 180px; height: 250px; border-radius: 24px; background: #1E2235; border: 1px solid rgba(255,255,255,.12); display: grid; place-items: center; font-size: 44px; font-weight: 700; position: relative; }
    .lt { position: absolute; left: 160px; bottom: 260px; }
    .lt-bar { width: 640px; height: 10px; background: #8B7CFF; border-radius: 5px; margin-bottom: 20px; }
    .lt-name { font-size: 64px; font-weight: 700; }
    .lt-title { font-size: 36px; color: #A5B4FC; margin-top: 8px; }
    .ticker { position: absolute; left: 120px; right: 120px; border-radius: 16px; bottom: 120px; height: 90px; background: #8B7CFF; color: #070A12; font-size: 44px; font-weight: 700; line-height: 90px; }
    """

    static let script = """
    const B = motion.blocks;
    const S = (i) => [(i - 1) * 3, i * 3];
    motion.setup({ duration: 36, fps: 30, scenes: Array.from({ length: 12 }, (_, i) => ({ name: 'Blocks ' + (i + 1), start: i * 3, end: (i + 1) * 3 })) });

    const scenes = Array.from({ length: 12 }, (_, i) => B.scene('#s' + (i + 1), { at: i * 3, dur: 0.35, enter: i ? 'fade' : 'none', out: i === 11 ? undefined : i * 3 + 2.75, outDur: 0.25 }));
    const bg = B.aurora('#bg', { colors: ['#1D4ED8', '#7C3AED', '#0EA5E9'], base: '#070A12', alpha: 0.35 });
    const grain = B.grain('.stage', { amount: 0.05 });
    const cuts = [
      B.transition('.stage', { at: 5.5, type: 'blinds', colors: ['#8B7CFF', '#0EA5E9'] }),
      B.transition('.stage', { at: 11.5, type: 'pixels', color: '#111827' }),
      B.transition('.stage', { at: 17.5, type: 'circle', color: '#8B7CFF' }),
      B.transition('.stage', { at: 23.5, type: 'slash', colors: ['#0EA5E9', '#8B7CFF'] }),
      B.transition('.stage', { at: 29.5, type: 'shutter', color: '#0B1020' }),
      B.transition('.stage', { at: 32.5, type: 'wipe', colors: ['#FDE68A', '#8B7CFF'], dir: 'up' }),
    ];
    const parts = [
      B.scramble('#k1', { at: 0.2, dur: 1.0 }),
      B.reveal('#t1', { at: 0.5, by: 'words', style: 'rise' }),
      B.highlight('.hl', { at: 1.4, color: '#4F46E5' }),
      B.typewriter('#type', { at: 3.3, cps: 26 }),
      B.rotate('#rot', { at: 3.4, hold: 0.75, dur: 0.45 }),
      B.flap('#board', { at: 6.2, dur: 1.0 }),
      B.glitch('#glitch', { at: 6.6, dur: 0.6, reveal: true }),
      B.shine('#shine', { at: 7.2, dur: 1.0 }),
      B.outline('#outline', { at: 9.2, dur: 1.0 }),
      B.echo('#echo', { at: 9.8, dur: 0.9 }),
      B.gradient('#grad', { colors: ['#7DD3FC', '#C4B5FD', '#F9A8D4'], speed: 0.3 }),
      B.count('#money', { at: 12.3, dur: 1.4 }),
      B.odometer('#odo', { at: 12.4, dur: 1.6 }),
      B.ring('#ring', { at: 12.5, to: 0.82, label: '#pct' }),
      B.bars('.bar', { at: 15.3 }),
      B.chart('#line', { at: 15.8, dot: '#dot', area: '#area' }),
      B.draw('#logo', { at: 18.2, dur: 1.0 }),
      B.pop('#mark', { at: 18.6 }),
      B.burst('#mark', { at: 18.9, shape: 'lines', color: '#FDE68A' }),
      B.burst('#mark', { at: 19.0, shape: 'rings', color: '#8B7CFF', radius: [120, 300] }),
      B.orbit('.planet', { at: 21.2, radius: 230, speed: 0.25 }),
      B.followPath('#plane', { path: '#route', at: 21.4, dur: 2.0 }),
      B.cards('#deal .card', { at: 24.2, style: 'deal' }),
      B.cards('#stack .card', { at: 24.4, style: 'stack' }),
      B.glare('#stack .card', { at: 25.6, dur: 0.8 }),
      B.attention('#deal .card:nth-child(3)', { at: 26.0, style: 'nudge' }),
      B.dots('#dotsbg', { at: 27.1, color: 'rgba(165,180,252,0.35)', wave: 0.3 }),
      B.lowerThird('#lt', { at: 27.4 }),
      B.marquee('#ticker', { at: 27, speed: 160 }),
      B.floor('#floorbg', { at: 30.1, color: 'rgba(125,211,252,0.6)' }),
      B.stars('#starsbg', { at: 30.1, warp: [[30, 0.1], [31.5, 0.15], [32.6, 1.6, 'expoIn']] }),
      B.lines('#linesbg', { at: 30.2, color: 'rgba(196,181,253,0.25)' }),
      B.reveal('#future', { at: 30.4, by: 'chars', style: 'blur' }),
      B.particles('#partbg', { at: 33.0, links: 150, drift: 'random' }),
      B.reveal('#final', { at: 33.3, by: 'words', style: 'flip' }),
      B.confetti('.stage', { at: 34.0 }),
    ];
    const all = B.together(bg, ...scenes, ...cuts, ...parts);

    // Own motion on top of the blocks: a camera that breathes and pushes on the finale, stats that rise into place
    // with an anticipation dip, and the logo tile settling with a small counter-rotation.
    const { tween, track, set } = motion;
    function camera(t) {
      const breath = track(t, [[0, 1], [12, 1.03, 'sineInOut'], [24, 1], [33, 1.02, 'sineInOut'], [36, 1.06, 'expoOut']]);
      set('.camera', { scale: breath, y: tween(t, 33, 3, 0, -12, 'cubicOut') });
    }
    function stats(t) {
      document.querySelectorAll('#s5 .stat, #s5 .ringbox').forEach((el, i) => {
        const at = 12.2 + i * 0.08;
        set(el, { y: track(t, [[at, 60], [at + 0.15, 68, 'sineOut'], [at + 0.8, 0, 'expoOut']]), opacity: tween(t, at, 0.4, 0, 1) });
      });
    }
    function markbox(t) {
      set('.markbox', { rotate: track(t, [[18.6, -8], [19.1, 3, 'expoOut'], [19.6, 0, 'cubicInOut']]) });
    }

    motion.render(t => { all(t); camera(t); stats(t); markbox(t); grain(t); });
    """

    static let beats = """
    { "concept": "A gallery of every motion block", "personality": "bold", "principles": ["Every block once"], "duration": 36,
      "scenes": [{ "name": "Blocks 1", "start": 0, "end": 3, "purpose": "text" }],
      "beats": [{ "at": 0.5, "target": "#t1 .mk-word", "move": "mask reveal", "ease": "expoOut", "duration": 0.7 }] }
    """

    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: args.first ?? CodePaths.root.appendingPathComponent(".scratch/blocks").path).standardizedFileURL
        let fm = FileManager.default
        try? fm.removeItem(at: out)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        let quick = args.contains("--quick")

        Task { @MainActor in
            let system = DesignStore.loadSystems().first { $0.id == "builtin-neutral" }!
            let d = DesignStore.create(title: "Blocks test", kind: .motion, system: system)
            defer { try? fm.removeItem(at: d.folder) }
            try? html.write(to: d.entry, atomically: true, encoding: .utf8)
            try? css.write(to: d.folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
            try? script.write(to: d.folder.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
            try? beats.write(to: d.folder.appendingPathComponent("beats.json"), atomically: true, encoding: .utf8)
            for name in ["index.html", "styles.css", "script.js"] { try? fm.copyItem(at: d.folder.appendingPathComponent(name), to: out.appendingPathComponent(name)) }

            print("Blocks")
            let kit = (try? String(contentsOf: d.folder.appendingPathComponent(MotionKit.fileName), encoding: .utf8)) ?? ""
            check(kit.contains("motion.blocks") || kit.contains("M.blocks = B"), "the kit file carries the blocks")
            let renderer = DesignRenderer()
            guard let info = await renderer.motionLoad(d) else { check(false, "the gallery loads"); exit(1) }
            check(info.duration == 36, "the gallery loads (36 s)")
            let keys = (await renderer.eval("Object.keys(motion.blocks).join(',')") as? String ?? "").split(separator: ",").map(String.init)
            let missing = MotionBlocks.names.filter { !keys.contains($0) }
            check(missing.isEmpty, "every catalogued block exists (\(keys.count) blocks\(missing.isEmpty ? "" : ", missing: " + missing.joined(separator: ", ")))")
            let documented = MotionBlocks.names.filter { $0 != "together" && !MotionBlocks.catalog.contains($0 + "(") }
            check(documented.isEmpty, "every block is in Qwen's catalogue\(documented.isEmpty ? "" : " (missing: \(documented.joined(separator: ", ")))")")

            // Play every frame once, then read the errors.
            _ = await renderer.eval("(() => { for (let f = 0; f <= 36 * 30; f++) motion.seek(f / 30); return 1; })()")
            let errs = await renderer.eval("JSON.stringify(motion.info().errors)") as? String ?? "?"
            check(errs == "[]", "all 1080 frames render without script errors \(errs == "[]" ? "" : errs)")
            check(renderer.consoleErrors.isEmpty, "no console errors\(renderer.consoleErrors.isEmpty ? "" : ": " + renderer.consoleErrors.prefix(3).joined(separator: " | "))")

            // Same time, same pixels, for frames where canvas blocks are busy.
            var exact = true
            for t in [1.3, 5.9, 10.1, 11.9, 13.2, 16.4, 19.2, 22.5, 25.9, 28.4, 31.9, 32.9, 34.6] {
                let a = await renderer.motionFrame(at: t)
                _ = await renderer.motionFrame(at: t - 0.73)
                let b = await renderer.motionFrame(at: t)
                if a == nil || b == nil || MotionTest.pixels(a!) != MotionTest.pixels(b!) {
                    exact = false
                    for (name, img) in [("first", a!), ("second", b!)] { let rep = NSBitmapImageRep(cgImage: img); try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("differs-\(t)-\(name).png")) }
                    let probe = "(() => { const snap = () => Array.from(document.querySelectorAll('.stage *')).map(e => (e.getAttribute('style') || '') + '|' + (e.children.length ? '' : e.textContent)); motion.seek(\(t)); const x = snap(); motion.seek(\(t - 0.73)); motion.seek(\(t)); const y = snap(); const all = Array.from(document.querySelectorAll('.stage *')); const d = x.map((v, i) => v === y[i] ? null : (all[i].id || all[i].className) + ': ' + v.slice(0, 160) + ' VS ' + y[i].slice(0, 160)).filter(Boolean); return d.slice(0, 4).join(' || ') || 'DOM identical'; })()"
                    print("      differs at \(t)s: \(await renderer.eval(probe) as? String ?? "?")")
                }
            }
            check(exact, "seeking back gives the identical frame at 13 busy moments (canvas layers included)")

            print("Inspection")
            let (report, n) = await renderer.motionInspect(d)
            try? report.write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
            print(report.split(separator: "\n").prefix(40).map { "      " + $0 }.joined(separator: "\n"))
            check(!report.contains("[nondeterministic]") && !report.contains("Script errors"), "the inspection finds no real-time dependence or script errors (\(n) notes)")
            check(!report.contains("[custom]"), "a piece with its own motion on top isn't flagged as blocks-only")

            let onlyBlocks = "const B = motion.blocks;\nmotion.setup({ duration: 6, scenes: [{ name: 'a', start: 0, end: 6 }] });\nconst a = B.reveal('#t1', { at: 0.3 });\nconst b = B.count('#money', { at: 1 });\nconst c = B.aurora('#bg');\nmotion.render(t => { a(t); b(t); c(t); });\n"
            let saved = try? String(contentsOf: d.folder.appendingPathComponent("script.js"), encoding: .utf8)
            try? onlyBlocks.write(to: d.folder.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
            check(DesignRenderer.blocksOnly(d) != nil, "a script that only calls blocks is flagged [custom]")
            try? saved?.write(to: d.folder.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)

            print("Pictures")
            let pics = await renderer.motionPictures(d)
            for p in pics { try? fm.copyItem(atPath: p, toPath: out.appendingPathComponent(URL(fileURLWithPath: p).lastPathComponent).path) }
            check(!pics.isEmpty, "contact sheets render (\(pics.count))")

            if !quick {
                print("Video")
                let clock = Date()
                let mp4 = out.appendingPathComponent("gallery.mp4")
                let err = await MotionExport.export(d, to: mp4, codec: .h264, motionBlur: false, renderer: renderer)
                check(err == nil, "the gallery exports to H.264 (\(err ?? String(format: "%.0f s for 1080 frames", Date().timeIntervalSince(clock))))")
                let dur = (try? await AVURLAsset(url: mp4).load(.duration)).map(CMTimeGetSeconds) ?? 0
                check(abs(dur - 36) < 0.1, String(format: "the video is 36 s (%.2f)", dur))
            }
            print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }
}
