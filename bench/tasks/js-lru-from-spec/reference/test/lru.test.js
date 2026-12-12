import { test } from 'node:test';
import assert from 'node:assert/strict';
import { LRUCache } from '../lru.js';

test('evicts the least recently used', () => {
  const c = new LRUCache({ max: 1 });
  c.set('a', 1).set('b', 2);
  assert.deepEqual(c.keys(), ['b']);
});
