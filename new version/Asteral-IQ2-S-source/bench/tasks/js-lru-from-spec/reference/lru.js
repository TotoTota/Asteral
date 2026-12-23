export class LRUCache {
  #map = new Map(); // insertion order = least to most recently used

  constructor({ max, ttlMs = 0, now = Date.now, onEvict } = {}) {
    if (!Number.isInteger(max) || max <= 0) throw new RangeError('max must be a positive integer');
    Object.assign(this, { max, ttlMs, now, onEvict });
  }

  #expired(entry) {
    return entry.ttl > 0 && this.now() - entry.at >= entry.ttl;
  }

  #purge() {
    for (const [key, entry] of this.#map) {
      if (this.#expired(entry)) { this.#map.delete(key); this.onEvict?.(key, entry.value, 'expire'); }
    }
  }

  #live(key) {
    this.#purge();
    return this.#map.get(key);
  }

  set(key, value, { ttlMs = this.ttlMs } = {}) {
    this.#purge();
    this.#map.delete(key);
    this.#map.set(key, { value, at: this.now(), ttl: ttlMs });
    if (this.#map.size > this.max) {
      const [oldest, entry] = this.#map.entries().next().value;
      this.#map.delete(oldest);
      this.onEvict?.(oldest, entry.value, 'evict');
    }
    return this;
  }

  get(key) {
    const entry = this.#live(key);
    if (!entry) return undefined;
    this.#map.delete(key);
    this.#map.set(key, entry);
    return entry.value;
  }

  peek(key) { return this.#live(key)?.value; }
  has(key) { return this.#live(key) !== undefined; }

  delete(key) {
    const entry = this.#live(key);
    if (!entry) return false;
    this.#map.delete(key);
    this.onEvict?.(key, entry.value, 'delete');
    return true;
  }

  clear() {
    this.#purge();
    const entries = [...this.#map];
    this.#map.clear();
    for (const [key, entry] of entries) this.onEvict?.(key, entry.value, 'delete');
  }

  get size() { this.#purge(); return this.#map.size; }
  keys() { this.#purge(); return [...this.#map.keys()].reverse(); }
}
