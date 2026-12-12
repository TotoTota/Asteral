export function parseDate(text) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(text || '')) return null;
  const [y, m, d] = text.split('-').map(Number);
  const date = new Date(Date.UTC(y, m - 1, d));
  return date.getUTCFullYear() === y && date.getUTCMonth() === m - 1 && date.getUTCDate() === d ? text : null;
}

export function today() {
  return parseDate(process.env.TODO_TODAY) || new Date().toISOString().slice(0, 10);
}

export const isOverdue = (item, now) => !item.done && !!item.due && item.due < now;

export function sortByDue(items) {
  return items.map((item, index) => ({ item, index }))
    .sort((a, b) => (a.item.due || '9999-99-99').localeCompare(b.item.due || '9999-99-99') || a.index - b.index)
    .map(({ item }) => item);
}
