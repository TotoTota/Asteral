const { tween, track, set } = motion;
const { aurora, reveal, burst, transition, count } = motion.blocks;

motion.setup({
  duration: 6,
  fps: 30,
  scenes: [
    { name: 'title', start: 0, end: 3.0 },
    { name: 'counter', start: 3.0, end: 6.0 },
  ],
});

const auroraBg = aurora('#aurora', {
  colors: ['#D6C8F4', '#B9E4E8', '#F7E7AE'],
  base: '#17151C',
  speed: 0.055,
  size: 0.72,
  alpha: 0.5,
});

const titleReveal = reveal('#title', {
  at: 0.35,
  by: 'chars',
  style: 'rise',
  dur: 0.5,
  stagger: 0.03,
  distance: 28,
  ease: 'expoOut',
});

const burstBehind = burst('#burst-anchor', {
  at: 1.15,
  dur: 0.8,
  count: 14,
  radius: [80, 220],
  color: '#D6C8F4',
  width: 4,
  shape: 'lines',
  seed: 7,
});

const wipe = transition('.stage', {
  at: 2.65,
  dur: 0.7,
  type: 'wipe',
  colors: ['#17151C', '#D6C8F4'],
  dir: 'right',
});

const counterNum = count('#counter', {
  at: 3.2,
  dur: 1.8,
  from: 0,
  ease: 'expoOut',
});

const captionReveal = reveal('#caption', {
  at: 3.55,
  by: 'words',
  style: 'rise',
  dur: 0.5,
  stagger: 0.05,
  distance: 24,
  ease: 'expoOut',
});

function titleOut(t) {
  const out = tween(t, 2.5, 0.45, 0, 1, 'cubicIn');
  set('#title-wrap', { y: -46 * out, opacity: 1 - out });
}

function counterStack(t) {
  const inP = tween(t, 3.1, 0.55, 0, 1, 'expoOut');
  const p = tween(t, 5.0, 0.55, 0, 1, 'expoOut');
  set('#counter-stack', { y: (1 - inP) * 36, opacity: inP, scale: 1.045 - 0.045 * p });
}

function camera(t) {
  set('.camera', { scale: track(t, [[0, 1], [6, 1.045]], 'sineInOut') });
}

motion.render(t => {
  auroraBg(t);
  camera(t);
  titleReveal(t);
  burstBehind(t);
  titleOut(t);
  wipe(t);
  counterNum(t);
  captionReveal(t);
  counterStack(t);
});
