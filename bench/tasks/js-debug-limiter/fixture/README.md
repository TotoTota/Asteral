# throttle-kit

- `new RateLimiter({ limit, windowMs, now })`: a sliding-window limiter. `allow(key)` returns true for at most
  `limit` calls per key in any `windowMs` window. A call exactly `windowMs` ago no longer counts.
- `retry(fn, { attempts = 3, delayMs = 100, sleep })`: calls `fn(attempt)` (sync or async) until it succeeds, waiting
  `delayMs * 2 ** (attempt - 1)` between attempts, and rethrows the last error.
- `withDefaults(options)`: the limiter options with defaults filled in. Never changes `DEFAULTS`.
