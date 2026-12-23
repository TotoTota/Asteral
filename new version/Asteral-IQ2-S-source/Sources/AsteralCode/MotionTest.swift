import AppKit
import AVFoundation
import CryptoKit
import Foundation

/// `--motion-test [dir]`: the motion workspace end to end, headlessly and without the model. A hand-written piece
/// and a deliberately flawed one go through the motion player, the inspection, the pictures for the model and the video
/// export. Outputs land in <dir> (default .scratch/motion inside the Asteral folder); the test designs are removed.
enum MotionTest {
    nonisolated(unsafe) static var failures = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }

    static let html = """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <title>Tidewater launch</title>
      <link rel="stylesheet" href="design-system.css">
      <link rel="stylesheet" href="asteral-runtime.css">
      <link rel="stylesheet" href="styles.css">
    </head>
    <body data-kind="motion">
      <div class="stage" data-size="1920x1080">
        <div class="camera">
          <section class="scene" id="hook">
            <p id="kicker">Introducing Tidewater</p>
            <h1 id="headline">Tides and currents, even offline.</h1>
          </section>
          <section class="scene" id="product">
            <svg id="curve" viewBox="0 0 900 360" width="900" height="360"><path id="tide" d="M10 250 C 130 250 170 80 310 80 S 490 290 610 290 S 790 110 890 110"/></svg>
            <ul id="features">
              <li class="row"><b>48 h</b> tide forecast</li>
              <li class="row"><b>Live</b> current arrows</li>
              <li class="row"><b>0 bars</b> of signal needed</li>
            </ul>
          </section>
          <section class="scene" id="logo">
            <div id="mark"><svg viewBox="0 0 100 100" width="100" height="100"><path id="wave" d="M14 58 C 30 40 42 40 50 52 S 70 66 86 46"/></svg></div>
            <h2 id="wordmark">Tidewater</h2>
            <p id="tagline">Sail on the right tide.</p>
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
    .stage { background: #0E2233; color: #F3EFE6; font-family: -apple-system, "SF Pro Display", system-ui, sans-serif; }
    .camera { position: absolute; inset: 0; }
    .scene { position: absolute; inset: 0; padding: 180px 200px; box-sizing: border-box; }
    #hook { display: flex; flex-direction: column; justify-content: center; }
    #kicker { margin: 0 0 28px; font-size: 34px; font-weight: 600; letter-spacing: .14em; text-transform: uppercase; color: #7FD1C7; }
    #headline { margin: 0; font-size: 128px; line-height: 1.04; font-weight: 700; letter-spacing: -0.02em; max-width: 1400px; }
    #product { display: grid; grid-template-columns: 900px 1fr; gap: 120px; align-items: center; }
    #tide { fill: none; stroke: #7FD1C7; stroke-width: 10; stroke-linecap: round; }
    #features { list-style: none; margin: 0; padding: 0; display: grid; gap: 40px; font-size: 52px; color: #C9D6DF; }
    #features b { color: #F3EFE6; margin-right: 14px; }
    #logo { display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; }
    #mark { width: 150px; height: 150px; border-radius: 75px; background: #7FD1C7; display: grid; place-items: center; margin-bottom: 40px; }
    #wave { fill: none; stroke: #0E2233; stroke-width: 9; stroke-linecap: round; }
    #wordmark { margin: 0; font-size: 132px; font-weight: 700; letter-spacing: -0.02em; }
    #tagline { margin: 24px 0 0; font-size: 44px; color: #C9D6DF; }
    """

    static let script = """
    const { tween, envelope, set, split, drawPath } = motion;

    motion.setup({ duration: 9, fps: 30, scenes: [
      { name: 'hook', start: 0, end: 3.4 },
      { name: 'product', start: 3.4, end: 6.4 },
      { name: 'logo', start: 6.4, end: 9 },
    ] });

    const words = split('#headline', 'words');
    const letters = split('#wordmark', 'chars');

    function camera(t) {
      // a slow 3% push keeps holds alive, settling before the final hold
      set('.camera', { scale: tween(t, 0, 8, 1, 1.03, 'sineOut'), origin: '50% 50%' });
    }

    function hook(t) {
      set('#kicker', { y: tween(t, 0.1, 0.6, 28, 0, 'expoOut'), opacity: tween(t, 0.1, 0.4, 0, 1) });
      words.forEach((w, i) => set(w, { y: tween(t, 0.3 + i * 0.06, 0.8, 110, 0, 'expoOut') + '%' }));
      const out = tween(t, 3.05, 0.35, 0, 1, 'cubicIn');
      set('#hook', { y: -50 * out, opacity: 1 - out });
    }

    function product(t) {
      set('#product', { opacity: envelope(t, 3.3, 0.3, 6.05, 0.35) , y: -40 * tween(t, 6.05, 0.35, 0, 1, 'cubicIn') });
      drawPath('#tide', tween(t, 3.45, 1.2, 0, 1, 'cubicInOut'));
      document.querySelectorAll('#features .row').forEach((r, i) => {
        const s = 4.25 + i * 0.09;
        set(r, { x: tween(t, s, 0.6, 40, 0, 'expoOut'), opacity: tween(t, s, 0.4, 0, 1) });
      });
    }

    function logo(t) {
      set('#logo', { opacity: t < 6.3 ? 0 : 1 });
      set('#mark', { scale: tween(t, 6.35, 0.7, 0.85, 1, 'backOut'), opacity: tween(t, 6.35, 0.3, 0, 1) });
      drawPath('#wave', tween(t, 6.55, 0.7, 0, 1, 'cubicOut'));
      letters.forEach((l, i) => set(l, { y: tween(t, 6.55 + i * 0.025, 0.7, 110, 0, 'expoOut') + '%' }));
      set('#tagline', { y: tween(t, 7.05, 0.6, 24, 0, 'expoOut'), opacity: tween(t, 7.05, 0.4, 0, 1) });
    }

    motion.render(t => { camera(t); hook(t); product(t); logo(t); });
    """

    static let beats = """
    {
      "concept": "Offline tide predictions for small-boat sailors; calm confidence; hero: the tide curve drawing itself",
      "personality": "elegant",
      "principles": ["Ease-out entrances, ease-in exits", "One focal point at a time", "Overlap scenes by 0.1s"],
      "duration": 9,
      "scenes": [{"name": "hook", "start": 0, "end": 3.4}, {"name": "product", "start": 3.4, "end": 6.4}, {"name": "logo", "start": 6.4, "end": 9}],
      "beats": [
        {"at": 0.1, "target": "#kicker", "move": "rise 28px + fade", "ease": "expoOut", "duration": 0.6},
        {"at": 0.3, "target": "#headline .mk-word", "move": "mask reveal, 60 ms stagger", "ease": "expoOut", "duration": 0.8},
        {"at": 3.45, "target": "#tide", "move": "curve draws itself", "ease": "cubicInOut", "duration": 1.2},
        {"at": 4.25, "target": "#features .row", "move": "slide in 40px, 90 ms stagger", "ease": "expoOut", "duration": 0.6},
        {"at": 6.35, "target": "#mark", "move": "scale up with overshoot", "ease": "backOut", "duration": 0.7},
        {"at": 7.05, "target": "#tagline", "move": "rise + fade", "ease": "expoOut", "duration": 0.6}
      ]
    }
    """

    /// Every mistake the inspection should catch, in one piece.
    static let flawedScript = """
    const { tween, set, $$ } = motion;
    motion.setup({ duration: 6, fps: 30, scenes: [{ name: 'a', start: 0, end: 3 }, { name: 'b', start: 3, end: 6 }] });
    motion.render(t => {
      set('#hook', { opacity: 1 }); set('#product', { opacity: 1 }); set('#logo', { opacity: 1 });
      set('#kicker', { x: (Date.now() % 997) / 10 });
      set('#headline', { opacity: t > 1.2 && t < 1.7 ? 1 : 0 });
      $$('#features .row').forEach(r => set(r, { x: tween(t, 3.5, 1.0, -300, 0, 'linear'), opacity: tween(t, 3.5, 0.2, 0, 1) }));
      set('#tagline', { opacity: t > 4.6 ? 1 : 0 });
    });
    """

    static let flawedBeats = """
    {"beats": [{"at": 1.0, "target": "#tagline", "move": "fade in"}, {"at": 2.0, "target": "#nothing-here", "move": "rise"}]}
    """

    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: args.first ?? CodePaths.root.appendingPathComponent(".scratch/motion").path).standardizedFileURL
        let fm = FileManager.default
        try? fm.removeItem(at: out)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)

        Task { @MainActor in
            let system = DesignStore.loadSystems().first { $0.id == "builtin-neutral" }!
            let good = DesignStore.create(title: "Motion test (good)", kind: .motion, system: system)
            let bad = DesignStore.create(title: "Motion test (flawed)", kind: .motion, system: system)
            defer { try? fm.removeItem(at: good.folder); try? fm.removeItem(at: bad.folder) }

            print("Setup")
            check(fm.fileExists(atPath: good.folder.appendingPathComponent(MotionKit.fileName).path), "a new motion design gets the motion player")
            let starter = (try? String(contentsOf: good.entry, encoding: .utf8)) ?? ""
            check(starter.contains("class=\"stage\"") && starter.range(of: "asteral-runtime.js")!.lowerBound < starter.range(of: MotionKit.fileName)!.lowerBound
                  && !starter.contains("script.js") && !MotionKit.js.contains("motion.blocks"),
                  "the starter has a stage and loads runtime then player; no blocks, no script.js")
            DesignStore.installRuntime(in: good.folder, system: system)
            check(DesignStore.isMotion(good.folder), "installing the runtime again recognises a motion design")
            let prompt = DesignPrompt.build(design: good, system: system, canSee: true)
            check(prompt.contains("renderAt") && prompt.contains("Bayer") && prompt.contains("# Skill: motion-design") && !prompt.contains("interactions (prototypes) only"),
                  "motion designs get the motion-design skill in their prompt, not the page prompt")
            check(CoworkSkills.skill("motion-design") != nil && SystemPrompt.build(workspace: Workspace(root: out), mode: .ask, checks: []).contains("motion-design")
                  && ToolCatalog.definitions(mode: .ask).contains { ($0["function"] as? [String: Any])?["name"] as? String == "use_skill" },
                  "the motion-design skill is installed and offered in Code sessions")
            let tools = ToolCatalog.designDefinitions(canSee: true, motion: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
            check(tools.contains("inspect_motion") && tools.contains("look_at_motion") && !tools.contains("inspect_design"), "motion sessions get inspect_motion and look_at_motion (\(tools.joined(separator: ",")))")

            for (d, js, b) in [(good, script, beats), (bad, flawedScript, flawedBeats)] {
                try? html.write(to: d.entry, atomically: true, encoding: .utf8)
                try? css.write(to: d.folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
                try? js.write(to: d.folder.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
                try? b.write(to: d.folder.appendingPathComponent("beats.json"), atomically: true, encoding: .utf8)
            }

            print("Inspection")
            let renderer = DesignRenderer()
            var clock = Date()
            let (goodReport, goodIssues) = await renderer.motionInspect(good)
            let goodSeconds = Date().timeIntervalSince(clock)
            print(goodReport.split(separator: "\n").map { "      " + $0 }.joined(separator: "\n"))
            try? goodReport.write(to: out.appendingPathComponent("good-report.txt"), atomically: true, encoding: .utf8)
            for kind in ["nondeterministic", "pop", "linear", "no-stagger", "reading", "beat", "dead-time", "no-settle", "static", "clipped", "off-frame"] {
                check(!goodReport.contains("[\(kind)]"), "the well-made piece has no [\(kind)] issue")
            }
            check(goodReport.contains("Played 9.00s at 30 fps") && goodReport.contains("3 scenes"), "the report states duration, fps and scenes")
            check(goodSeconds < 30, String(format: "inspection is quick enough (%.1f s, %d issues)", goodSeconds, goodIssues))

            let (badReport, badIssues) = await renderer.motionInspect(bad)
            print(badReport.split(separator: "\n").map { "      " + $0 }.joined(separator: "\n"))
            try? badReport.write(to: out.appendingPathComponent("flawed-report.txt"), atomically: true, encoding: .utf8)
            check(badReport.contains("[nondeterministic]"), "catches frames that depend on real time (Date.now)")
            check(badReport.contains("[pop]"), "catches text that pops in without a transition")
            check(badReport.contains("[reading]") && badReport.contains("Tides and currents"), "catches text on screen too briefly to read")
            check(badReport.contains("[no-stagger]"), "catches elements starting at the same moment")
            check(badReport.contains("[linear]"), "catches linear movement")
            check(badReport.contains("#tagline") && badReport.contains("actually starts at 4.6"), "compares a beat with when it really plays")
            check(badReport.contains("#nothing-here") && badReport.contains("matches nothing"), "flags beats that target missing elements")
            check(badIssues > goodIssues, "the flawed piece scores worse (\(badIssues) vs \(goodIssues))")

            print("Pictures for the model")
            let pics = await renderer.motionPictures(good)
            check(pics.count >= 2 && pics.allSatisfy { fm.fileExists(atPath: $0) }, "contact sheets and a motion-path picture are rendered (\(pics.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")))")
            for p in pics { try? fm.copyItem(atPath: p, toPath: out.appendingPathComponent(URL(fileURLWithPath: p).lastPathComponent).path) }
            let stills = await renderer.motionPictures(good, times: [1.5, 7.8])
            check(stills.count == 2, "specific moments render as single frames")

            // Same t, same pixels (the clock is exact).
            _ = await renderer.motionLoad(good)
            let a = await renderer.motionFrame(at: 4.6), b0 = await renderer.motionFrame(at: 1.0), b = await renderer.motionFrame(at: 4.6)
            check(a != nil && b0 != nil && b != nil && pixels(a!) == pixels(b!) && pixels(a!) != pixels(b0!), "seeking back to a time gives the identical frame; other times differ")

            print("Canvas")
            await renderer.load(good, width: 1280, height: 860)
            try? await Task.sleep(nanoseconds: 600_000_000)
            let bar = await renderer.eval("!!document.getElementById('asteral-motion-bar') && document.querySelectorAll('.asteral-motion-scene').length") as? Int
            check(bar == 3, "the canvas shows the timeline with the three scenes")
            let playing = await renderer.eval("motion.playing") as? Bool ?? false
            check(playing, "the canvas starts playing on open")
            if let img = await renderer.snapshot(), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("canvas.png"))
            }

            print("Video export (AVFoundation)")
            clock = Date()
            let mp4 = out.appendingPathComponent("tidewater.mp4")
            let err = await MotionExport.export(good, to: mp4, codec: .h264, motionBlur: false, renderer: renderer)
            let mp4Seconds = Date().timeIntervalSince(clock)
            check(err == nil, "H.264 export finishes (\(err ?? String(format: "%.1f s for 270 frames", mp4Seconds)))")
            let asset = AVURLAsset(url: mp4)
            let duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            let track = try? await asset.loadTracks(withMediaType: .video).first
            let size = track == nil ? .zero : ((try? await track!.load(.naturalSize)) ?? .zero)
            check(abs(duration - 9) < 0.1 && size == CGSize(width: 1920, height: 1080), String(format: "the MP4 is 9 s at 1920×1080 (%.2f s, %.0f×%.0f)", duration, size.width, size.height))

            clock = Date()
            let blurred = out.appendingPathComponent("tidewater-blur.mp4")
            let errBlur = await MotionExport.export(good, to: blurred, codec: .h264, motionBlur: true, range: 6.2...7.4, renderer: renderer)
            check(errBlur == nil, "motion-blurred export works (\(errBlur ?? String(format: "%.1f s for 36 frames × 5 samples", Date().timeIntervalSince(clock))))")

            let mov = out.appendingPathComponent("tidewater.mov")
            let errMov = await MotionExport.export(good, to: mov, codec: .prores, motionBlur: false, range: 0...1, renderer: renderer)
            let movTrack = try? await AVURLAsset(url: mov).loadTracks(withMediaType: .video).first
            let fmt = movTrack == nil ? nil : (try? await movTrack!.load(.formatDescriptions))?.first
            check(errMov == nil && fmt.map { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_AppleProRes4444 } == true, "ProRes 4444 export works")
            let errHevc = await MotionExport.export(good, to: out.appendingPathComponent("tidewater-hevc.mp4"), codec: .hevc, motionBlur: false, range: 0...1, renderer: renderer)
            check(errHevc == nil, "HEVC export works")

            print("Pixel piece (motion-design skill)")
            let pixel = DesignStore.create(title: "Pixel test", kind: .motion, system: system)
            defer { try? fm.removeItem(at: pixel.folder) }
            try? pixelPiece().write(to: pixel.entry, atomically: true, encoding: .utf8)
            try? pixelPiece().write(to: out.appendingPathComponent("pixel-piece.html"), atomically: true, encoding: .utf8)
            let pinfo = await renderer.motionLoad(pixel)
            check(pinfo?.duration == 6 && pinfo?.fps == 30 && pinfo?.scenes.count == 3 && pinfo?.hasRender == true,
                  "the player adopts window.MOTION and window.renderAt")
            let (pixReport, pixIssues) = await renderer.motionInspect(pixel)
            print(pixReport.split(separator: "\n").map { "      " + $0 }.joined(separator: "\n"))
            check(pixIssues == 0 && renderer.consoleErrors.isEmpty, "the skill's snippets run and the piece passes the checks (\(pixIssues) issues, \(renderer.consoleErrors.prefix(2)))")
            let p1 = await renderer.motionFrame(at: 2.2), p0 = await renderer.motionFrame(at: 0.4), p2 = await renderer.motionFrame(at: 2.2)
            check(p1 != nil && p2 != nil && p0 != nil && pixels(p1!) == pixels(p2!) && pixels(p1!) != pixels(p0!), "pixel frames are exact for the same t")
            for t in [0.4, 2.2, 4.9] {
                if let cg = await renderer.motionFrame(at: t) {
                    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("pixel-\(t).png"))
                }
            }
            let pixErr = await MotionExport.export(pixel, to: out.appendingPathComponent("pixel.mp4"), codec: .h264, motionBlur: false, range: 0...1, renderer: renderer)
            check(pixErr == nil, "a pixel piece exports to video")
            let flat = DesignStore.create(title: "Pixel flat", kind: .motion, system: system)
            defer { try? fm.removeItem(at: flat.folder) }
            try? pixelPiece(broken: true).write(to: flat.entry, atomically: true, encoding: .utf8)
            let (flatReport, _) = await renderer.motionInspect(flat)
            check(flatReport.contains("[nondeterministic]"), "a canvas piece using Math.random is caught")

            print(failures == 0 ? "\nAll motion checks passed. Outputs in \(out.path)" : "\n\(failures) motion check(s) failed. Outputs in \(out.path)")
            for d in [good, bad, pixel, flat] { DesignStore.delete(d) } // exit() skips the defers
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }

    /// A small piece written the way the motion-design skill teaches, built from the skill's own code snippets.
    static func pixelPiece(broken: Bool = false) -> String {
        let blocks = MotionSkill.body.components(separatedBy: "```js\n").dropFirst().map { $0.components(separatedBy: "```")[0] }
        return """
        <!doctype html><html lang="en"><head><meta charset="utf-8"><title>Pixel test</title><link rel="stylesheet" href="asteral-runtime.css">
        <style>html,body{margin:0}.stage{position:relative;width:1920px;height:1080px;overflow:hidden;background:#0d0b14}
        #screen{display:block;width:100%;height:100%;image-rendering:pixelated}</style></head><body data-kind="motion">
        <div class="stage" data-size="1920x1080"><canvas id="screen" width="320" height="180"></canvas></div>
        <script src="asteral-runtime.js"></script><script src="asteral-motion.js"></script>
        <script>
        (() => {
        'use strict';
        \(blocks.joined(separator: "\n"))
        window.MOTION = { duration: 6, fps: 30, width: 1920, height: 1080, loop: false, scenes: [
          { name: 'hook', start: 0, end: 1.5 }, { name: 'build', start: 1.5, end: 4.5 }, { name: 'payoff', start: 4.5, end: 6 } ] };
        const R = rng(7), stars = Array.from({ length: 40 }, () => [R() * W, R() * H * 0.6]);
        window.renderAt = t => {
          t = clamp(t, 0, MOTION.duration);
          for (let y = 0, i = 0; y < H; y++) for (let x = 0; x < W; x++, i++) lum[i] = 0.1 + 0.6 * (y / H) * seg(t, 0, 2) \(broken ? "+ Math.random() * 0.3" : "");
          ditherOrdered([0, 1, 2, 3]);
          stars.forEach(([x, y], k) => { if (hash(k, Math.floor(t * 4)) > 0.3) rect(x, y, 1, 1, 4); });
          disc(tw(t, 0, 1.2, -20, 250, E.outBack), 50, 14, 6);
          line(0, 150, W, 150 - px(tw(t, 1.5, 1, 0, 20)), 5);
          const title = 'PIXEL 01';
          text(title, (W - textWidth(title, 3)) / 2, tw(t, 1.5, 0.6, H + 10, 70, E.outBack), 7, 3);
          if (t > 4.5) { const msg = 'HELLO, WORLD!'; text(msg.slice(0, Math.floor(seg(t, 4.5, 0.6, E.linear) * msg.length)), 100, 120, 5); }
          if (t > 4.5) for (let y = 0; y < 8; y++) for (let x = 0; x < 8; x++) if (dissolveMask(x, y, seg(t, 4.5, 1))) rect(300 + x, 10 + y, 1, 1, 7);
        };
        })();
        </script></body></html>
        """
    }

    /// SHA-256 of every pixel (Data's own hash only reads the first bytes).
    static func pixels(_ img: CGImage) -> String {
        guard let data = img.dataProvider?.data as Data? else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
