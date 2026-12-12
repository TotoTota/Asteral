import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseDate, sortByDue } from '../lib/due.js';

test('parseDate accepts real days only', () => {
  assert.equal(parseDate('2026-02-28'), '2026-02-28');
  assert.equal(parseDate('2026-02-30'), null);
});

test('sortByDue puts undated last', () => {
  assert.deepEqual(sortByDue([{ id: 1 }, { id: 2, due: '2026-01-01' }]).map((i) => i.id), [2, 1]);
});
