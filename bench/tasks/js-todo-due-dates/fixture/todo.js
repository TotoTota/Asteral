#!/usr/bin/env node
import * as store from './lib/store.js';
import { formatList } from './lib/format.js';

function fail(message) {
  process.stderr.write(`error: ${message}\n`);
  process.exit(1);
}

const [command, ...args] = process.argv.slice(2);
const db = store.load();

switch (command) {
  case 'add': {
    const text = args.filter((a) => !a.startsWith('--')).join(' ').trim();
    if (!text) fail('nothing to add');
    const item = store.add(db, text);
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
    console.log(formatList(db.items.filter((i) => all || !i.done)));
    break;
  }
  default:
    fail('usage: todo <add|done|remove|list> ...');
}
