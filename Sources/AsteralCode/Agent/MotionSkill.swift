import Foundation

/// The built-in `motion-design` skill: motion design videos in pixel-art or dithered style, written as one
/// self-contained index.html (vanilla HTML, CSS and JavaScript). It's seeded like the other built-in skills
/// (data/code/cowork/skills/motion-design/SKILL.md, user edits kept), offered in Code sessions through use_skill and
/// inlined in the prompt of Design's motion designs, where Asteral's player previews it and exports it to video.
enum MotionSkill {
    static let name = "motion-design"
    static let description = "Motion design videos in pixel-art or dithered style, coded as one self-contained index.html (vanilla HTML, CSS, JS) that Asteral can play and export to video."

    /// The skill text: the user's edited SKILL.md when there is one, else the built-in text.
    static var current: String { CoworkSkills.skill(name)?.body ?? body }

    static let body = #"""
    # Motion design: pixel art and dither

    You make short motion design videos (titles, logo stings, product teasers, explainers, loops for social) in a \#
    pixel-art or dithered style, coded by hand: ONE self-contained `index.html` with vanilla HTML, CSS and JavaScript. \#
    No libraries, no frameworks, no build step, no network, no web fonts, no CDN. Everything is drawn on a small \#
    canvas from code, frame by frame, from the time `t` in seconds.

    ## Method (in this order)
    1. Concept in three lines: the message, the one hero moment, the style (pixel art or dither) and the palette.
    2. Timing sheet, before code: duration, fps, scenes with start and end, and the 4-8 key beats with their time.
    3. Build `index.html` from the skeleton below: palette, helpers, one function per scene, `renderAt(t)`.
    4. Check frames at key times (start, each beat, the hold, the loop point) and fix what looks off.
    5. Reply in 2-4 sentences: what it shows, the key motion choices, one idea for a next pass. No code in the chat.

    ## The contract (playback, scrubbing and video export)
    - `<body data-kind="motion">`, and `<div class="stage" data-size="1920x1080">` directly inside it holds one \#
    `<canvas id="screen">`. Vertical: `data-size="1080x1920"`; square: `data-size="1080x1080"`. Page and body \#
    backgrounds stay unset (Asteral's canvas shows the stage on its own background); the stage sets the color.
    - `window.MOTION = { duration, fps, width, height, loop, scenes: [{ name, start, end }] }`. Scenes are back to \#
    back and end at `duration`.
    - `window.renderAt = t => { ... }` draws the frame at `t` seconds. It is a pure function of `t`: the same `t` always \#
    gives the same pixels, whatever was drawn before. Frames are rendered out of order (scrubbing, export, motion \#
    checks), so never keep state between calls and never read the clock. No `Date.now`, `performance.now`, `setTimeout`, \#
    `setInterval` or `Math.random` inside rendering: use the seeded random below.
    - The file plays on its own when opened in a browser (a small loop at the end calls `renderAt`), and stops its own \#
    loop when Asteral's player is present (`window.motion.__kit`). `?t=3.2` in the address shows a still of that moment.
    - In an Asteral Design motion project (the folder has `asteral-motion.js`), keep \#
    `<link rel="stylesheet" href="asteral-runtime.css">` in the head and `<script src="asteral-runtime.js">` and \#
    `<script src="asteral-motion.js">` before your own script, and never edit those files. The player then reads \#
    `MOTION`, drives `renderAt` for the timeline, Present and video export (MP4 H.264 or HEVC, ProRes MOV): it seeks \#
    to `t = frame / fps` for every frame and captures the 1920x1080 stage. Outside Design (a code project), drop those \#
    three lines; the file is fully standalone.
    - Heavy simulations (particles that collide, cellular automata, fluid): step with a fixed `dt` from `t = 0` up to \#
    the frame, and cache checkpoints (every second) so a seek re-simulates only from the nearest checkpoint. Simple \#
    particles are computed in closed form: `x = x0 + vx * t`, `y = y0 + vy * t + 0.5 * g * t * t`.

    ## Format
    - Logical resolution, scaled by a whole number to the stage: 320x180 (x6 to 1920x1080, the default), 384x216 (x5), \#
    480x270 (x4); vertical 180x320 (x6); square 180x180 (x6) or 216x216 (x5). Never a fractional scale.
    - `canvas.width/height` = the logical size; CSS `width: 100%; height: 100%; image-rendering: pixelated`; \#
    `ctx.imageSmoothingEnabled = false`. Draw with `fillRect` and `ImageData` only: `arc`, `stroke`, `drawImage` with \#
    scaling and text rendering anti-alias and add colors outside the palette.
    - fps: 30 by default, 24 for a filmic or hand-animated feel. Character and object drawings animate "on twos" \#
    (a new drawing every 2 frames: `onTwos(t)`); camera moves and scrolling may move every frame.
    - Duration: 6-15 s. Loops: everything at `t = duration` equals `t = 0` (periodic motion with periods that divide \#
    the duration, scenes that return to the first frame).
    - Performance: about 4 ms a frame at most. One `ImageData` and one `Float32Array` allocated once, reused every frame, \#
    one `putImageData` per frame; no allocations inside per-pixel loops; per-pixel work only at the logical resolution.

    ## Style A: pixel art
    - Palette: 4-16 colors, defined once. Every pixel is a palette color: no alpha blending, no gradients, no \#
    anti-aliasing. Fake transparency, shading and glow with dithering or with an extra ramp color.
    - Ramps go dark to light and shift hue (shadows cooler and more saturated, highlights warmer and lighter). One \#
    accent color, used sparingly, for the hero.
    - Whole pixels: compute positions in floats, ease them, then snap with `px()` at the very end. Lines are 1 px; \#
    circles and lines use the integer helpers (`disc`, `line`), never canvas paths.
    - Motion in whole pixels: slow moves stutter (0.3 px a frame becomes a jump every 3 frames). Keep moving things at \#
    1 px a frame or faster, or hold and step on purpose; eased moves are fine because they are mostly fast.
    - Animation principles at pixel scale: anticipation 2-4 frames before a big move, a 1-2 frame smear (a stretched \#
    shape) on fast moves, squash and stretch by whole pixels, a 1-2 frame hold on impact, then a settle. Idle life is \#
    a 1 px bob or a blink on a 2-4 drawing cycle.
    - Palette cycling is the classic pixel effect: rotate the colors of a ramp by `Math.floor(t * rate)` for water, \#
    fire, neon, a shimmering logo. Cheap and loops perfectly.
    - Screen shake: offset everything by whole pixels, amplitude 1-3 px, decaying over 6-10 frames.

    ## Style B: dither
    - Compute a continuous value field per pixel in a `Float32Array` (0 dark to 1 light): gradients, lit 3D shapes \#
    (a sphere's `nx * lx + ny * ly + nz * lz`), noise, soft shadows, glows. Then quantize it to a 2-6 color ramp with \#
    dithering into `ImageData`, and draw crisp pixel elements (text, UI) on top.
    - Ordered (Bayer) dithering is stable from frame to frame: the default for motion. Error diffusion \#
    (Floyd-Steinberg, Atkinson) looks richer in a still but crawls and shimmers when anything moves: use it for a held \#
    frame, a deliberate "boiling" texture, or a still poster.
    - 1-bit (ink + paper) is the boldest look; 3-4 levels of one hue is the most legible. Push contrast before \#
    dithering (`v = (v - 0.5) * 1.3 + 0.5`) or midtones turn to mush.
    - The pattern is anchored to the screen. When a background scrolls, offset the Bayer lookup by the camera \#
    (`ox`, `oy`) so its texture travels with it instead of swimming.
    - Signature transition: the dither dissolve. Scene B shows where `bayer[y % 8][x % 8] < p`, as `p` goes 0 to 1 \#
    over 0.4-0.8 s. Also good: block wipes in 8 px steps, an iris with a pixel edge, a scanline reveal.

    ## Code: palette, timeline, random

    ```js
    const W = 320, H = 180;
    const PAL = ['#0d0b14', '#2a2140', '#5b3f8c', '#9a7fd1', '#d6c8f4', '#f4f1ea', '#ffb86b', '#ff6b8a'];
    const RGB = PAL.map(h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16)));

    const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
    const lerp = (a, b, p) => a + (b - a) * p;
    const E = {
      linear: p => p,
      inCubic: p => p * p * p,
      outCubic: p => 1 - (1 - p) ** 3,
      inOutCubic: p => p < 0.5 ? 4 * p * p * p : 1 - (-2 * p + 2) ** 3 / 2,
      outExpo: p => p >= 1 ? 1 : 1 - 2 ** (-10 * p),
      outBack: p => 1 + 2.70158 * (p - 1) ** 3 + 1.70158 * (p - 1) ** 2,
    };
    const seg = (t, start, dur, ease = E.outCubic) => ease(clamp((t - start) / dur));      // 0 → 1
    const tw = (t, start, dur, from, to, ease) => lerp(from, to, seg(t, start, dur, ease));
    const keys = (t, k) => {                     // k = [[time, value, ease?], ...], times ascending
      if (t <= k[0][0]) return k[0][1];
      for (let i = 1; i < k.length; i++) if (t <= k[i][0])
        return lerp(k[i - 1][1], k[i][1], (k[i][2] || E.inOutCubic)((t - k[i - 1][0]) / (k[i][0] - k[i - 1][0])));
      return k[k.length - 1][1];
    };
    const px = Math.round;                        // snap to whole pixels last, never before easing
    const onTwos = (t, fps = 30) => Math.floor(t * fps / 2) * 2 / fps;
    const blink = (t, hz = 2) => Math.floor(t * hz) % 2 === 0;

    // Seeded randomness: the same seed gives the same numbers on every frame.
    const rng = seed => () => { seed |= 0; seed = seed + 0x6D2B79F5 | 0; let x = Math.imul(seed ^ seed >>> 15, 1 | seed);
      x = x + Math.imul(x ^ x >>> 7, 61 | x) ^ x; return ((x ^ x >>> 14) >>> 0) / 4294967296; };
    const hash = (x, y, s = 0) => { let h = Math.imul(x | 0, 374761393) + Math.imul(y | 0, 668265263) + Math.imul(s, 2246822519);
      h = Math.imul(h ^ h >>> 13, 1274126177); return ((h ^ h >>> 16) >>> 0) / 4294967296; };
    ```

    ## Code: pixels, Bayer and error diffusion

    ```js
    const cv = document.getElementById('screen');
    const ctx = cv.getContext('2d', { alpha: false, willReadFrequently: true });
    ctx.imageSmoothingEnabled = false;
    const img = ctx.createImageData(W, H), buf = img.data;
    const lum = new Float32Array(W * H);            // the value field for dithering, 0..1

    const rect = (x, y, w, h, c) => { ctx.fillStyle = PAL[c]; ctx.fillRect(px(x), px(y), px(w), px(h)); };
    const disc = (cx, cy, r, c) => { ctx.fillStyle = PAL[c]; cx = px(cx); cy = px(cy);
      for (let y = -r; y <= r; y++) { const w = Math.floor(Math.sqrt(r * r - y * y + r * 0.8)); ctx.fillRect(cx - w, cy + y, w * 2 + 1, 1); } };
    const line = (x0, y0, x1, y1, c) => { ctx.fillStyle = PAL[c]; x0 = px(x0); y0 = px(y0); x1 = px(x1); y1 = px(y1);
      const dx = Math.abs(x1 - x0), dy = -Math.abs(y1 - y0), sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1; let e = dx + dy;
      for (;;) { ctx.fillRect(x0, y0, 1, 1); if (x0 === x1 && y0 === y1) break; const e2 = 2 * e;
        if (e2 >= dy) { e += dy; x0 += sx; } if (e2 <= dx) { e += dx; y0 += sy; } } };

    // Bayer threshold matrix (n = 2, 4 or 8), values in (0, 1).
    function bayer(n) {
      let m = [[0]];
      for (let s = 1; s < n; s *= 2) {
        const k = [];
        for (let y = 0; y < 2 * s; y++) { k[y] = [];
          for (let x = 0; x < 2 * s; x++) k[y][x] = 4 * m[y % s][x % s] + [[0, 2], [3, 1]][(y / s) | 0][(x / s) | 0]; }
        m = k;
      }
      return m.map(r => r.map(v => (v + 0.5) / (n * n)));
    }
    const B8 = bayer(8);

    // Ordered dither: lum (0..1) → ramp (palette indices, dark → light), written into img.
    function ditherOrdered(ramp, ox = 0, oy = 0) {
      const L = ramp.length - 1;
      for (let y = 0, i = 0; y < H; y++) {
        const row = B8[(((y + oy) % 8) + 8) % 8];
        for (let x = 0; x < W; x++, i++) {
          const v = clamp(lum[i]) * L, base = Math.floor(v);
          const c = RGB[ramp[Math.min(L, base + (v - base > row[(((x + ox) % 8) + 8) % 8] ? 1 : 0))]];
          buf[i * 4] = c[0]; buf[i * 4 + 1] = c[1]; buf[i * 4 + 2] = c[2]; buf[i * 4 + 3] = 255;
        }
      }
      ctx.putImageData(img, 0, 0);
    }

    // Error diffusion, serpentine: 'fs' (Floyd-Steinberg) or 'atkinson' (lighter, higher contrast, keeps 6/8 of the error).
    const err = new Float32Array(W * H);
    function ditherDiffuse(ramp, kind = 'atkinson') {
      const L = ramp.length - 1;
      err.set(lum);
      const add = (x, y, e) => { if (x >= 0 && x < W && y < H) err[y * W + x] += e; };
      for (let y = 0; y < H; y++) {
        const ltr = y % 2 === 0, d = ltr ? 1 : -1;
        for (let k = 0; k < W; k++) {
          const x = ltr ? k : W - 1 - k, i = y * W + x;
          const q = Math.round(clamp(err[i]) * L), e = err[i] - q / L, c = RGB[ramp[q]];
          buf[i * 4] = c[0]; buf[i * 4 + 1] = c[1]; buf[i * 4 + 2] = c[2]; buf[i * 4 + 3] = 255;
          if (kind === 'fs') { add(x + d, y, e * 7 / 16); add(x - d, y + 1, e * 3 / 16); add(x, y + 1, e * 5 / 16); add(x + d, y + 1, e / 16); }
          else { const a = e / 8; add(x + d, y, a); add(x + 2 * d, y, a); add(x - d, y + 1, a); add(x, y + 1, a); add(x + d, y + 1, a); add(x, y + 2, a); }
        }
      }
      ctx.putImageData(img, 0, 0);
    }

    // Dither dissolve between two scenes: draw A, then B only where the threshold is below p.
    const dissolveMask = (x, y, p) => B8[y & 7][x & 7] < p;
    ```

    ## Code: pixel font (5x7, drawn with fillRect)
    Each glyph is 7 rows; each row is one base-32 digit whose 5 bits are the pixels, left pixel = 16. Lowercase is \#
    drawn as uppercase. Advance 6 px (1 px spacing), line height 9 px. Scale only by whole numbers (1, 2, 3).

    ```js
    const FONT = {
      A: 'ehhvhhh', B: 'uhhuhhu', C: 'ehggghe', D: 'sihhhis', E: 'vgguggv', F: 'vgguggg', G: 'ehgnhhf', H: 'hhhvhhh',
      I: 'e44444e', J: '72222ic', K: 'hikokih', L: 'ggggggv', M: 'hrllhhh', N: 'hhpljhh', O: 'ehhhhhe', P: 'uhhuggg',
      Q: 'ehhhlid', R: 'uhhukih', S: 'fgge11u', T: 'v444444', U: 'hhhhhhe', V: 'hhhhha4',
      W: 'hhhllla', X: 'hha4ahh', Y: 'hha4444', Z: 'v1248gv',
      0: 'ehjlphe', 1: '4c4444e', 2: 'eh1248v', 3: 'v2421he', 4: '26aiv22', 5: 'vgu11he', 6: '68guhhe', 7: 'v124888',
      8: 'ehhehhe', 9: 'ehhf12c', ' ': '0000000', '.': '00000cc', ',': '0000c48', '!': '4444404', '?': 'eh12404',
      '-': '000v000', ':': '0cc0cc0', '/': '01248g0', "'": '4480000', '+': '044v440', '%': 'op248j3',
    };
    const textWidth = (s, k = 1) => (s.length * 6 - 1) * k;
    function text(s, x, y, c, k = 1) {
      ctx.fillStyle = PAL[c]; x = px(x); y = px(y);
      for (const ch of s.toUpperCase()) {
        const g = FONT[ch] || FONT['?'];
        for (let r = 0; r < 7; r++) { const bits = parseInt(g[r], 32);
          for (let col = 0; col < 5; col++) if (bits >> (4 - col) & 1) ctx.fillRect(x + col * k, y + r * k, k, k); }
        x += 6 * k;
      }
    }
    ```
    Type rules: titles at 4x to 8x (long lines 3x), supporting text at 2x, small labels at 1x; a 1 px drop shadow in the darkest color under light text; reveal \#
    letter by letter at 20-40 characters a second (`s.slice(0, Math.floor(seg(t, start, dur, E.linear) * s.length))`) \#
    with a blinking block cursor; keep text 8 px or more from the edges (title-safe).

    ## Skeleton: index.html
    Start from this structure (replace the scene content with your own concept; keep the contract parts).

    ```html
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <title>Piece title</title>
    <link rel="stylesheet" href="asteral-runtime.css">   <!-- Asteral Design projects only -->
    <style>
      html, body { margin: 0; }
      .stage { position: relative; width: 1920px; height: 1080px; overflow: hidden; background: #0d0b14; }
      #screen { display: block; width: 100%; height: 100%; image-rendering: pixelated; }
    </style>
    </head>
    <body data-kind="motion">
    <div class="stage" data-size="1920x1080"><canvas id="screen" width="320" height="180"></canvas></div>
    <script src="asteral-runtime.js"></script>   <!-- Asteral Design projects only -->
    <script src="asteral-motion.js"></script>    <!-- Asteral Design projects only -->
    <script>
    (() => {
      'use strict';
      // 1. palette, helpers, pixels, dither and font from the snippets above

      window.MOTION = { duration: 8, fps: 30, width: 1920, height: 1080, loop: true, scenes: [
        { name: 'hook', start: 0, end: 2 }, { name: 'build', start: 2, end: 6 }, { name: 'payoff', start: 6, end: 8 },
      ] };

      function sky(t) {                          // dithered background: a slow vertical gradient that breathes
        for (let y = 0, i = 0; y < H; y++) for (let x = 0; x < W; x++, i++)
          lum[i] = 0.15 + 0.5 * (y / H) + 0.05 * Math.sin(t * Math.PI * 2 / MOTION.duration + x * 0.03);
        ditherOrdered([0, 1, 2, 3]);
      }
      function hook(t) { /* the first second must already move: a strong silhouette enters */ }
      function build(t) { /* 2-3 beats that develop the idea */ }
      function payoff(t) { /* the message or logo lands, overshoots a pixel or two, settles and holds */ }

      window.renderAt = t => {
        t = clamp(t, 0, MOTION.duration);
        sky(t);
        hook(t); build(t); payoff(t);        // each scene draws only inside its own time range
      };

      // Standalone playback; Asteral's player drives renderAt itself. ?t=3.2 shows a still.
      const still = new URLSearchParams(location.search).get('t');
      const fit = () => { if (window.motion && window.motion.__kit) return;
        const st = document.querySelector('.stage'), s = Math.min(innerWidth / 1920, innerHeight / 1080);
        document.body.style.cssText = 'background:#000;overflow:hidden;height:100vh';
        st.style.transformOrigin = '0 0';
        st.style.transform = `translate(${(innerWidth - 1920 * s) / 2}px, ${(innerHeight - 1080 * s) / 2}px) scale(${s})`; };
      if (!(window.motion && window.motion.__kit)) {
        fit(); addEventListener('resize', fit);
        if (still !== null) renderAt(+still);
        else { let t0 = null; const tick = now => {
          if (window.motion && window.motion.__kit) return;
          if (t0 === null) t0 = now;
          const d = MOTION.duration, raw = (now - t0) / 1000, t = MOTION.loop ? raw % d : Math.min(raw, d);
          renderAt(Math.floor(t * MOTION.fps) / MOTION.fps);   // same frames as the export
          requestAnimationFrame(tick); };
          requestAnimationFrame(tick); }
      }
    })();
    </script>
    </body>
    </html>
    ```

    ## Art direction (what separates a good piece from a flat one)
    - Big: the hero fills at least 40% of the frame's width or height. A title of 1-4 words uses 4x-8x. Check that it fits: `textWidth(s, k) <= W - 16`.
    - Three layers: a background that drifts slowly, a midground that supports, one hero. The background stays low in contrast so the hero reads at once.
    - Something new happens at least every 1.5 s: an entrance, an impact, a transition or a reveal. The only still moment is the reading hold.
    - Every landing gets a reaction: shake, ring, burst or a 2-frame flash. Keep the biggest one for the payoff.
    - Show the idea with a picture (a sprite or a dithered shape that acts it out), not only with words.
    - Change the composition between scenes: center, then off-center, then close-up. Join scenes with `transition`, never a bare cut to the same layout.

    ## Code: ready-made effects
    Copy the ones you use. All are pure functions of `t`.

    ```js
    const center = (s, y, c, k = 1) => { const x = (W - textWidth(s, k)) / 2; text(s, x + k, y + k, 0, k); text(s, x, y, c, k); };

    // Screen shake after an impact at `at`: add the result to x or y of foreground elements.
    const shake = (t, at, amp = 3) => t < at || t > at + 0.3 ? 0 : px(Math.sin((t - at) * 90) * amp * (1 - (t - at) / 0.3));

    // A big word that drops from above and lands exactly at `at`.
    function slam(t, at, s, y, c, k = 5) {
      if (t < at - 0.2) return;
      center(s, tw(t, at - 0.2, 0.2, -8 * k, y, E.inCubic) + shake(t, at), c, k);
    }

    // Particles thrown out from (x, y) at `at`.
    function burst(t, at, x, y, c, n = 40, seed = 1) {
      const a = t - at; if (a < 0 || a > 0.8) return;
      const r = rng(seed), size = a < 0.4 ? 2 : 1;
      for (let i = 0; i < n; i++) { const ang = r() * Math.PI * 2, v = 40 + r() * 140;
        rect(x + Math.cos(ang) * v * a, y + Math.sin(ang) * v * a + 90 * a * a, size, size, c); }
    }

    // Shockwave ring growing to radius R.
    function ring(t, at, x, y, c, R = 90) {
      if (t < at || t > at + 0.45) return;
      const r = tw(t, at, 0.45, 4, R, E.outExpo), n = Math.ceil(r * 7);
      for (let i = 0; i < n; i++) rect(x + Math.cos(i / n * Math.PI * 2) * r, y + Math.sin(i / n * Math.PI * 2) * r, 1, 1, c);
    }

    // Sprite from strings: '.' is transparent, a hex digit is a palette index. k = whole-number scale.
    function sprite(rows, x, y, k = 1) {
      rows.forEach((row, j) => [...row].forEach((ch, i) => {
        if (ch !== '.') rect(px(x) + i * k, px(y) + j * k, k, k, parseInt(ch, 16)); }));
    }

    // Dither dissolve from scene a to scene b. Each scene paints the whole frame.
    function transition(t, at, dur, a, b) {
      if (t < at) return a(t);
      if (t >= at + dur) return b(t);
      a(t); const from = ctx.getImageData(0, 0, W, H).data;
      b(t); const to = ctx.getImageData(0, 0, W, H), p = (t - at) / dur;
      for (let y = 0, i = 0; y < H; y++) for (let x = 0; x < W; x++, i += 4)
        if (!dissolveMask(x, y, p)) for (let n = 0; n < 4; n++) to.data[i + n] = from[i + n];
      ctx.putImageData(to, 0, 0);
    }
    ```

    ## Worked example: three scenes, 8 s, looping
    It shows the structure and the level of energy. Write your own concept, sprite, words and palette; don't copy these.

    ```js
    const STAR = ['...6...', '..666..', '6665666', '.66666.', '..666..', '.66.66.', '66...66'];
    const D = 8;
    const back = (t, base) => {
      for (let y = 0, i = 0; y < H; y++) for (let x = 0; x < W; x++, i++)
        lum[i] = base + 0.45 * (y / H) + 0.06 * Math.sin(t * Math.PI * 2 / D + x * 0.03);
      ditherOrdered([0, 1, 2, 3]);
    };
    const hook = t => { back(t, 0.1); ring(t, 0.4, 160, 90, 6); burst(t, 0.4, 160, 90, 6); slam(t, 0.4, 'NOVA', 70, 5, 8); };
    const build = t => { back(t, 0.25);
      sprite(STAR, 132, tw(t, 2.1, 0.6, 190, 40, E.outBack) + Math.sin(t * Math.PI), 8);
      slam(t, 3.2, 'THINKS LOCAL', 130, 5, 3); };
    const payoff = t => { back(t, 0.05); ring(t, 6.2, 160, 80, 7, 140); burst(t, 6.2, 160, 80, 7, 60, 2);
      slam(t, 6.2, 'ASTERAL', 62, 5, 6); if (t > 6.6) center('YOUR MAC. YOUR AI.', 124, 6, 2); };
    window.renderAt = t => {
      t = clamp(t, 0, D);
      if (t < 4) transition(t, 2, 0.4, hook, build);
      else if (t < D - 0.4) transition(t, 5.6, 0.4, build, payoff);
      else transition(t, D - 0.4, 0.4, payoff, () => hook(0));   // loop back to the first frame
    };
    ```

    ## Self-review (once, before you reply)
    Look at the start, each beat, the middle of each transition and the hold (with `look_at_motion` when you have it). For each, ask: Is there one obvious focal point? Is it big enough to read on a phone? Does the text stand out from what is behind it? Is anything overlapping or cut off? Would a viewer keep watching? Fix the weakest answer, not just the errors.

    ## Story and timing
    - Hook (0-1.5 s): motion in the very first frames, one bold shape or word, high contrast. No slow fade from black.
    - Build (the middle): 2-3 beats, one idea on screen at a time, each beat starting before the previous settles \#
    (overlap 20-40%). Related items enter 2-4 frames apart.
    - Payoff (last 1.5-2.5 s): the logo or message lands with the piece's single biggest move, settles, and holds \#
    still long enough to read (0.4 s + 0.25 s per word at least). For loops, the hold flows back into the first frame.
    - Easing: entrances ease out (outCubic, outExpo, outBack for a pop), exits ease in and take about 70% of the \#
    entrance time, moves between two rests ease in-out. Never linear, except constant drifts, scrolling and cycles.
    - Durations at 30 fps: small moves 9-15 frames, big moves and transitions 15-24 frames, the hero up to 36 frames.

    ## Palettes (original; pick one, or build your own ramp)
    - Nightshade 8: `#0d0b14 #2a2140 #5b3f8c #9a7fd1 #d6c8f4 #f4f1ea #ffb86b #ff6b8a`
    - Paper 1-bit: ink `#1b1a1f`, paper `#e9e4d8`
    - Phosphor 4: `#0a1a0f #1f5c3a #4fbf6f #c8ffd0`
    - Ember 6: `#1a1033 #4a1f5c #9c2f5e #e8604c #f5a65b #fde3a7`
    - Tide 5: `#0b1d2a #134e5e #2f8f9d #8fd3c7 #f2f7e1`

    ## Video export notes
    - Export motion blur off: it averages frames, smears the pixels and invents colors. Pixel art is crisp by design.
    - H.264 softens tiny saturated details: prefer the x6 or x5 scale, HEVC or ProRes for the cleanest pixels, and avoid \#
    lone 1 px saturated red or blue dots on dark backgrounds.
    - Optional CRT feel: scanlines as a static CSS overlay on the stage (`.stage::after` with a repeating linear \#
    gradient, 6 px period at x6). It is captured by the export and costs nothing; keep it subtle (8-15% dark).

    ## Checklist before you reply
    - [ ] One index.html; no libraries, no network, no fonts or images loaded from anywhere.
    - [ ] `MOTION` declared with duration, fps, size, loop and scenes that add up; `renderAt(t)` defined on `window`.
    - [ ] `renderAt` is pure: same t, same pixels; no clock, timers or `Math.random`; seeded `rng`/`hash` only.
    - [ ] Integer scale, `image-rendering: pixelated`, smoothing off, no canvas paths or canvas text.
    - [ ] Every pixel comes from the palette (dithering, not blending); positions snapped with `px()` at the end.
    - [ ] Something moves in the first second; one focal point at a time; the payoff holds long enough to read.
    - [ ] Loops seamlessly when `loop: true` (compare the frames at 0 and at duration minus one frame).
    - [ ] Text uses the pixel font at whole-number scales, inside the 8 px safe margin.
    - [ ] A frame takes well under 4 ms; nothing allocated per pixel or per frame.
    - [ ] `<body data-kind="motion">` and the stage's `data-size`; in an Asteral Design project the Asteral stylesheet and the two Asteral script tags (before your script) are kept.
    """#
}

extension CoworkSkills {
    /// The skills list for Code sessions: skills that work with file tools (the built-in document skills need
    /// Cowork's document tools, so they stay in Cowork).
    static func codePromptSection() -> String {
        let list = enabled().filter { !$0.builtIn || [MotionSkill.name, SkillCreator.name, "frontend-design"].contains($0.name) }
        return "# Skills\nWhen a task matches one of these skills, load it with use_skill before you start that work, then follow it. Skills:\n"
            + list.map { "- \($0.name): \($0.description)" }.joined(separator: "\n")
    }
}
