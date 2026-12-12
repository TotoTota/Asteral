import { test } from 'node:test';
import assert from 'node:assert/strict';
import { retry } from '../index.js';

test('returns the first success', async () => {
  assert.equal(await retry(() => 'ok', { sleep: async () => {} }), 'ok');
});

test('retries async failures with exponential backoff', async () => {
  const waits = [];
  let calls = 0;
  const value = await retry(async (attempt) => {
    calls++;
    if (attempt < 3) throw new Error(`fail ${attempt}`);
    return attempt;
  }, { attempts: 4, delayMs: 50, sleep: async (ms) => { waits.push(ms); } });
  assert.equal(value, 3);
  assert.equal(calls, 3);
  assert.deepEqual(waits, [50, 100]);
});

test('rethrows the last error', async () => {
  await assert.rejects(retry(async (n) => { throw new Error(`boom ${n}`); }, { attempts: 2, sleep: async () => {} }), /boom 2/);
});
