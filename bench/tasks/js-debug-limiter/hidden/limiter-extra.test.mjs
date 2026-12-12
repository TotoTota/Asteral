import { test } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';

const lib = await import(path.join(process.env.WORKSPACE, 'index.js'));
const clock = () => { let t = 0; const now = () => t; now.advance = (ms) => { t += ms; }; return now; };

test('sliding window frees one slot at a time', () => {
  const now = clock();
  const l = new lib.RateLimiter({ limit: 2, windowMs: 100, now });
  assert.equal(l.allow('k'), true); now.advance(40);
  assert.equal(l.allow('k'), true); now.advance(40);
  assert.equal(l.allow('k'), false); now.advance(20);
  assert.equal(l.allow('k'), true);
  assert.equal(l.allow('k'), false);
  assert.equal(l.remaining('k'), 0);
});

test('two limiters with different options stay independent', () => {
  const a = new lib.RateLimiter({ limit: 1 });
  const b = new lib.RateLimiter({ windowMs: 50 });
  assert.equal(a.limit, 1);
  assert.equal(b.limit, 10);
  assert.equal(b.windowMs, 50);
  assert.equal(a.windowMs, 1000);
});

test('sync failures are retried too', async () => {
  let calls = 0;
  const v = await lib.retry(() => { if (++calls < 2) throw new Error('x'); return 'done'; }, { sleep: async () => {} });
  assert.equal(v, 'done');
});

test('a rejected promise on the last attempt rejects', async () => {
  await assert.rejects(lib.retry(() => Promise.reject(new Error('nope')), { attempts: 1, sleep: async () => {} }), /nope/);
});
