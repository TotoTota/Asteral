// Tidewater — 20 s product explainer. Calm, confident, premium.
// One easing family: expoOut in, cubicIn out; backOut only on the tide-point pops.

const { tween, track, ease, set, split, drawPath, stagger } = motion;

motion.setup({
  duration: 20,
  fps: 30,
  scenes: [
    { name: 'hook', start: 0, end: 3.5 },
    { name: 'problem', start: 3.5, end: 7.5 },
    { name: 'product', start: 7.5, end: 12.5 },
    { name: 'proof', start: 12.5, end: 16.5 },
    { name: 'logo', start: 16.5, end: 20 },
  ],
});

// Splits, once, outside render.
const hookWords = split('#hook-line', 'words');
const probWords = [...split('#problem-line-1', 'words'), ...split('#problem-line-2', 'words')];
const brand = split('#wordmark', 'chars');

// Tide curve geometry (viewBox 1920x700): highs at x 430 and 1560 (y 120), low at x 960 (y 560).
const POP_TIMES = [9.9, 10.45, 11.0];

function hook(t) {
  const push = tween(t, 0.3, 3.4, 1, 1.045, 'sineInOut'); // slow camera push keeps the hold alive
  const out = tween(t, 3.2, 0.3, 0, 1, 'cubicIn'); // push left into the problem scene
  set('#hook .camera', { scale: push, x: -520 * out, opacity: 1 - out });

  hookWords.forEach((w, i) =>
    set(w, { y: tween(t, stagger(i, 0.07, 0.45), 0.7, 110, 0, 'expoOut') + '%' })
  );

  const rule = tween(t, 2.55, 0.55, 0, 1, 'expoOut'); // small secondary accent after the line lands
  set('#hook-rule', { scaleX: rule, opacity: Math.min(1, rule * 2) });
}

function problem(t) {
  const out = tween(t, 7.2, 0.3, 0, 1, 'cubicIn');
  set('#problem .camera', { x: -640 * out, opacity: 1 - out });

  set('#phone', {
    y: tween(t, 3.55, 0.7, 70, 0, 'expoOut'),
    opacity: tween(t, 3.55, 0.7, 0, 1, 'expoOut'),
  });

  probWords.forEach((w, i) => {
    const s = stagger(i, 0.1, 4.3);
    set(w, {
      y: tween(t, s, 0.7, 90, 0, 'expoOut'),
      opacity: tween(t, s, 0.7, 0, 1, 'expoOut'),
    });
  });

  // Signal bars drain one by one, weakest first, to zero.
  for (let i = 0; i < 5; i++) {
    set('#bars .bar:nth-child(' + (5 - i) + ')', {
      opacity: 1 - tween(t, 5.1 + i * 0.45, 0.3, 0, 1, 'cubicIn'),
    });
  }
}

function product(t) {
  const out = tween(t, 12.3, 0.3, 0, 1, 'cubicIn');
  set('#product .camera', { x: -700 * out, opacity: 1 - out });

  drawPath('#tide-path', tween(t, 7.45, 2.3, 0, 1, 'sineInOut')); // the hero move: curve draws itself

  set('#product-kicker', {
    opacity: tween(t, 7.85, 0.6, 0, 1, 'expoOut'),
    y: tween(t, 7.85, 0.6, 24, 0, 'expoOut'),
  });

  for (let i = 0; i < 3; i++) {
    const s = POP_TIMES[i];
    set('#tide-point-' + (i + 1), {
      scale: tween(t, s, 0.45, 0.55, 1, 'backOut'), // small overshoot on each pop
      opacity: Math.min(1, tween(t, s, 0.12, 0, 1, 'expoOut')),
    });
    set('#tide-label-' + (i + 1), {
      y: tween(t, s + 0.05, 0.4, 26, 0, 'expoOut'),
      opacity: tween(t, s + 0.05, 0.4, 0, 1, 'expoOut'),
    });
  }
}

function proof(t) {
  const out = tween(t, 16.2, 0.45, 0, 1, 'cubicIn'); // fade under the incoming wipe
  set('#proof .camera', { opacity: 1 - out });

  for (let i = 0; i < 3; i++) {
    const s = stagger(i, 0.14, 12.45);
    set('#stat-' + (i + 1), {
      y: tween(t, s, 0.65, 90, 0, 'expoOut'),
      opacity: tween(t, s, 0.65, 0, 1, 'expoOut'),
    });
  }

  set('#stat-1-num', { text: Math.round(tween(t, 13.2, 1.0, 0, 48, 'expoOut')) });
  set('#stat-2-num', { text: Math.round(tween(t, 13.35, 1.2, 0, 2400, 'expoOut')).toLocaleString('en-US') });
}

function logo(t) {
  const push = tween(t, 16.9, 1.0, 1, 1.02, 'sineInOut'); // gentle push, still by 17.9
  set('#logo .camera', { scale: push });

  set('#logo-mark', {
    scale: tween(t, 16.85, 0.7, 0.82, 1, 'expoOut'),
    opacity: tween(t, 16.85, 0.6, 0, 1, 'expoOut'),
  });

  brand.forEach((c, i) =>
    set(c, { y: tween(t, stagger(i, 0.04, 17.15), 0.5, 110, 0, 'expoOut') + '%' })
  );

  set('#tagline', {
    opacity: tween(t, 17.6, 0.4, 0, 1, 'expoOut'),
    y: tween(t, 17.6, 0.4, 24, 0, 'expoOut'),
  });
}

function wipe(t) {
  // Aqua panel covers the screen left-to-right, then reveals the logo right-to-left.
  set('#wipe', { x: track(t, [[16.15, -1920], [16.75, 0, 'cubicInOut'], [17.35, 1920, 'cubicInOut']]) });
}

motion.render(t => {
  hook(t);
  problem(t);
  product(t);
  proof(t);
  logo(t);
  wipe(t);
});
