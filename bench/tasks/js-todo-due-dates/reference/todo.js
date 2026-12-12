#!/usr/bin/env node
import * as store from './lib/store.js';
import { formatList } from './lib/format.js';
import { isOverdue, parseDate, sortByDue, today } from './lib/due.js';

function fail(message) {
  process.stderr.write(`error: ${message}\n`);
  process.exit(1);
}

const [command, ...args] = process.argv.slice(2);
const db = store.load();

switch (command) {
  case 'add': {
    const words = [];
    let due;
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '--due') {
        due = parseDate(args[++i]);
        if (!due) fail(`invalid due date: ${args[i]} (use YYYY-MM-DD)`);
      } else if (!args[i].startsWith('--')) words.push(args[i]);
    }
    const text = words.join(' ').trim();
    if (!text) fail('nothing to add');
    const item = store.add(db, text);
    if (due) item.due = due;
    store.save(db);
    console.log(`Added ${item.id}.`);
    break;
  }
  case 'done':
    try { store.complete(db, Number(args[0])); store.save(db); } catch (e) { fail(e.message); }
    break;
  case 'remove':
    try { store.remove(db, Number(args[0])); store.save(db); } catch (e) { fail(e.message); }
    break;
  case 'list': {
    const all = args.includes('--all');
    const now = today();
    let items = db.items.filter((i) => all || !i.done);
    if (args.includes('--overdue')) items = items.filter((i) => isOverdue(i, now));
    console.log(formatList(sortByDue(items), now));
    break;
  }
  default:
    fail('usage: todo <add|done|remove|list> ...');
}
