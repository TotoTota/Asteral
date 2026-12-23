export function formatItem(item, now) {
  let line = `${item.id}. [${item.done ? 'x' : ' '}] ${item.text}`;
  if (item.due) line += ` (due ${item.due})`;
  if (item.due && now && !item.done && item.due < now) line += ' [overdue]';
  return line;
}

export function formatList(items, now) {
  return items.length ? items.map((i) => formatItem(i, now)).join('\n') : 'Nothing to do.';
}
