import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DEFAULTS, RateLimiter, withDefaults } from '../index.js';

const clock = (start = 0) => { let t = start; const now = () => t; now.advance = (ms) => { t += ms; }; return now; };

test('allows up to the limit', () => {
  const now = clock();
  const limiter = new RateLimiter({ limit: 3, windowMs: 1000, now });
  assert.deepEqual([1, 2, 3, 4].map(() => limiter.allow('a')), [true, true, true, false]);
});

test('keys are independent', () => {
  const limiter = new RateLimiter({ limit: 1, windowMs: 1000, now: clock() });
  assert.equal(limiter.allow('a'), true);
  assert.equal(limiter.allow('b'), true);
  assert.equal(limiter.allow('a'), false);
});

test('a hit exactly windowMs ago no longer counts', () => {
  const now = clock();
  const limiter = new RateLimiter({ limit: 1, windowMs: 1000, now });
  assert.equal(limiter.allow('a'), true);
  now.advance(1000);
  assert.equal(limiter.allow('a'), true);
});

test('remaining counts down', () => {
  const now = clock();
  const limiter = new RateLimiter({ limit: 2, windowMs: 500, now });
  assert.equal(limiter.remaining('a'), 2);
  limiter.allow('a');
  assert.equal(limiter.remaining('a'), 1);
});

test('withDefaults does not change DEFAULTS', () => {
  const a = withDefaults({ limit: 99 });
  assert.equal(a.limit, 99);
  assert.equal(DEFAULTS.limit, 10);
  assert.equal(withDefaults().limit, 10);
});
