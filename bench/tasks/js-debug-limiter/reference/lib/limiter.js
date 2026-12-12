export const DEFAULTS = { limit: 10, windowMs: 1000 };

export function withDefaults(options = {}) {
  return { ...DEFAULTS, ...options };
}

export class RateLimiter {
  constructor(options = {}) {
    const { limit, windowMs } = withDefaults(options);
    this.limit = limit;
    this.windowMs = windowMs;
    this.now = options.now || (() => Date.now());
    this.hits = new Map();
  }

  recent(key) {
    const t = this.now();
    return (this.hits.get(key) || []).filter((h) => t - h < this.windowMs);
  }

  allow(key) {
    const recent = this.recent(key);
    if (recent.length >= this.limit) {
      this.hits.set(key, recent);
      return false;
    }
    recent.push(this.now());
    this.hits.set(key, recent);
    return true;
  }

  remaining(key) {
    return Math.max(0, this.limit - this.recent(key).length);
  }
}
