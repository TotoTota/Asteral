import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const root = process.env.WORKSPACE;
let n = 0;

function session() {
  const file = path.join(root, `.hidden-${process.pid}-${n++}.json`);
  const run = (env, ...args) => {
    const r = spawnSync('node', [path.join(root, 'todo.js'), ...args], { env: { ...process.env, TODO_FILE: file, ...env }, encoding: 'utf8' });
    return { code: r.status, out: (r.stdout || '').trim(), err: (r.stderr || '').trim() };
  };
  return { run, cleanup: () => fs.rmSync(file, { force: true }) };
}

test('stores and shows a due date without it leaking into the text', () => {
  const s = session();
  try {
    assert.equal(s.run({}, 'add', 'Pay rent', '--due', '2026-03-01').code, 0);
    assert.equal(s.run({ TODO_TODAY: '2026-02-01' }, 'list').out, '1. [ ] Pay rent (due 2026-03-01)');
  } finally { s.cleanup(); }
});

test('rejects invalid dates and adds nothing', () => {
  const s = session();
  try {
    for (const bad of ['2026-02-30', '03/01/2026', '2026-3-1', 'tomorrow']) {
      const r = s.run({}, 'add', 'Bad', '--due', bad);
      assert.equal(r.code, 1, `exit code for ${bad}`);
      assert.match(r.err, /^error:/, `stderr for ${bad}`);
    }
    assert.equal(s.run({}, 'list').out, 'Nothing to do.');
  } finally { s.cleanup(); }
});

test('sorts by due date, undated last, ties in insertion order, and marks overdue', () => {
  const s = session();
  try {
    s.run({}, 'add', 'A', '--due', '2026-05-01');
    s.run({}, 'add', 'B');
    s.run({}, 'add', 'C', '--due', '2026-04-01');
    s.run({}, 'add', 'D', '--due', '2026-04-01');
    s.run({}, 'add', 'E', '--due', '2026-04-15');
    const today = { TODO_TODAY: '2026-04-15' };
    assert.equal(s.run(today, 'list').out, [
      '3. [ ] C (due 2026-04-01) [overdue]',
      '4. [ ] D (due 2026-04-01) [overdue]',
      '5. [ ] E (due 2026-04-15)',
      '1. [ ] A (due 2026-05-01)',
      '2. [ ] B',
    ].join('\n'));
    assert.equal(s.run(today, 'list', '--overdue').out, '3. [ ] C (due 2026-04-01) [overdue]\n4. [ ] D (due 2026-04-01) [overdue]');
    s.run({}, 'done', '3');
    assert.equal(s.run(today, 'list', '--overdue').out, '4. [ ] D (due 2026-04-01) [overdue]');
  } finally { s.cleanup(); }
});
