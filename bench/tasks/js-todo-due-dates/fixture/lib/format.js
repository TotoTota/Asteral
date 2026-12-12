export function formatItem(item) {
  return `${item.id}. [${item.done ? 'x' : ' '}] ${item.text}`;
}

export function formatList(items) {
  return items.length ? items.map(formatItem).join('\n') : 'Nothing to do.';
}
