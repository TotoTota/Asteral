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