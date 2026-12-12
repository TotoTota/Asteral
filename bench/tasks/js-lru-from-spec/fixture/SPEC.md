# LRUCache

`import { LRUCache } from './lru.js'`

## Constructor

`new LRUCache({ max, ttlMs = 0, now = Date.now, onEvict })`

- `max`: the most entries kept; a positive integer, otherwise throw a `RangeError`.
- `ttlMs`: default time to live in milliseconds; `0` means entries never expire.
- `now`: a function returning the current time in milliseconds (tests pass a fake clock).
- `onEvict(key, value, reason)`: optional; called whenever an entry leaves the cache, with `reason` one of
  `'evict'` (pushed out by `max`), `'expire'` (its time to live passed) or `'delete'` (removed by `delete`/`clear`).

## Methods

- `set(key, value, { ttlMs } = {})` returns the cache. Inserting or updating makes the key the most recently used.
  A per-entry `ttlMs` overrides the default. Updating an existing key never calls `onEvict`. When the cache then holds
  more than `max` entries, the least recently used one is evicted.
- `get(key)` returns the value or `undefined` and makes the key the most recently used.
- `peek(key)` returns the value or `undefined` without changing recency.
- `has(key)` returns a boolean without changing recency.
- `delete(key)` returns whether the key existed.
- `clear()` removes everything, calling `onEvict` for each entry from least to most recently used.
- `size` (a getter) is the number of live entries.
- `keys()` returns an array of live keys from most to least recently used.

## Expiry

An entry expires once `now() - setTime >= ttl`. Expired entries are never returned or counted: every method treats
them as absent, removes them, and calls `onEvict(key, value, 'expire')` for each one it removes.
