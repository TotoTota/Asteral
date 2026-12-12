export async function get(path: string) {
  const r = await fetch(`/api${path}`, { signal: AbortSignal.timeout(15000) });
  return r.json();
}
