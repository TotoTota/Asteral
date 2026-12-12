import { test } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';

const { LRUCache } = await import(path.join(process.env.WORKSPACE, 'lru.js'));
const clock = () => { let t = 1000; const now = () => t; now.advance = (ms) => { t += ms; }; return now; };
const recorder = () => { const log = []; const fn = (k, v, r) => log.push(`${k}=${v}:${r}`); fn.log = log; return fn; };

test('rejects a bad max', () => {
  for (const max of [0, -1, 1.5, '3', undefined]) assert.throws(() => new LRUCache({ max }), RangeError);
});

test('evicts the least recently used and reports it', () => {
  const onEvict = recorder();
  const c = new LRUCache({ max: 2, onEvict });
  c.set('a', 1).set('b', 2);
  c.get('a');
  c.set('c', 3);
  assert.deepEqual(c.keys(), ['c', 'a']);
  assert.deepEqual(onEvict.log, ['b=2:evict']);
  assert.equal(c.size, 2);
});

test('peek and has do not change recency', () => {
  const c = new LRUCache({ max: 2 });
  c.set('a', 1).set('b', 2);
  assert.equal(c.peek('a'), 1);
  assert.equal(c.has('a'), true);
  c.set('c', 3);
  assert.equal(c.has('a'), false);
  assert.deepEqual(c.keys(), ['c', 'b']);
});

test('updating a key keeps one entry, refreshes recency and does not evict', () => {
  const onEvict = recorder();
  const c = new LRUCache({ max: 2, onEvict });
  c.set('a', 1).set('b', 2).set('a', 10);
  assert.deepEqual(c.keys(), ['a', 'b']);
  assert.equal(c.get('a'), 10);
  assert.deepEqual(onEvict.log, []);
});

test('default and per-entry ttl', () => {
  const now = clock();
  const onEvict = recorder();
  const c = new LRUCache({ max: 5, ttlMs: 100, now, onEvict });
  c.set('a', 1);
  c.set('b', 2, { ttlMs: 0 });
  c.set('c', 3, { ttlMs: 300 });
  now.advance(99);
  assert.equal(c.get('a'), 1);
  now.advance(1);
  assert.equal(c.get('a'), undefined);
  assert.equal(c.size, 2);
  now.advance(250);
  assert.deepEqual(c.keys(), ['b']);
  assert.deepEqual(onEvict.log, ['a=1:expire', 'c=3:expire']);
});

test('expired entries count as absent everywhere', () => {
  const now = clock();
  const c = new LRUCache({ max: 3, ttlMs: 10, now });
  c.set('x', 1);
  now.advance(10);
  assert.equal(c.has('x'), false);
  assert.equal(c.peek('x'), undefined);
  assert.equal(c.delete('x'), false);
  assert.equal(c.size, 0);
});

test('delete and clear', () => {
  const onEvict = recorder();
  const c = new LRUCache({ max: 3, onEvict });
  c.set('a', 1).set('b', 2).set('c', 3);
  assert.equal(c.delete('b'), true);
  assert.equal(c.delete('b'), false);
  c.get('a');
  c.clear();
  assert.equal(c.size, 0);
  assert.deepEqual(onEvict.log, ['b=2:delete', 'c=3:delete', 'a=1:delete']);
});

test('works with object keys and undefined-free semantics', () => {
  const k = {};
  const c = new LRUCache({ max: 1 });
  c.set(k, 'v');
  assert.equal(c.get(k), 'v');
  assert.equal(c.get({}), undefined);
});
