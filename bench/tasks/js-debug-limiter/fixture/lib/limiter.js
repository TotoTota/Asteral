export const DEFAULTS = { limit: 10, windowMs: 1000 };

export function withDefaults(options = {}) {
  return Object.assign(DEFAULTS, options);
}

export class RateLimiter {
  constructor(options = {}) {
    const { limit, windowMs } = withDefaults(options);
    this.limit = limit;
    this.windowMs = windowMs;
    this.now = options.now || (() => Date.now());
    this.hits = new Map();
  }

  allow(key) {
    const t = this.now();
    const recent = (this.hits.get(key) || []).filter((h) => t - h <= this.windowMs);
    if (recent.length > this.limit) {
      this.hits.set(key, recent);
      return false;
    }
    recent.push(t);
    this.hits.set(key, recent);
    return true;
  }

  remaining(key) {
    const t = this.now();
    const recent = (this.hits.get(key) || []).filter((h) => t - h <= this.windowMs);
    return Math.max(0, this.limit - recent.length);
  }
}
