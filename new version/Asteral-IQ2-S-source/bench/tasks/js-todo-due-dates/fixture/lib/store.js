import fs from 'node:fs';

const file = () => process.env.TODO_FILE || 'todos.json';

export function load() {
  try {
    return JSON.parse(fs.readFileSync(file(), 'utf8'));
  } catch {
    return { nextId: 1, items: [] };
  }
}

export function save(db) {
  fs.writeFileSync(file(), JSON.stringify(db, null, 2));
}

export function add(db, text) {
  const item = { id: db.nextId++, text, done: false };
  db.items.push(item);
  return item;
}

export function complete(db, id) {
  const item = db.items.find((i) => i.id === id);
  if (!item) throw new Error(`no todo with id ${id}`);
  item.done = true;
  return item;
}

export function remove(db, id) {
  const before = db.items.length;
  db.items = db.items.filter((i) => i.id !== id);
  if (db.items.length === before) throw new Error(`no todo with id ${id}`);
}
