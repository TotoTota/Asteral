import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const root = path.join(import.meta.dirname, '..');

function todo(file, ...args) {
  return execFileSync('node', [path.join(root, 'todo.js'), ...args], { env: { ...process.env, TODO_FILE: file }, encoding: 'utf8' }).trim();
}

function tempFile() {
  return path.join(root, `.test-${process.pid}-${Math.random().toString(36).slice(2)}.json`);
}

test('add, list, done and remove', () => {
  const file = tempFile();
  try {
    todo(file, 'add', 'Buy', 'milk');
    todo(file, 'add', 'Call mum');
    assert.equal(todo(file, 'list'), '1. [ ] Buy milk\n2. [ ] Call mum');
    todo(file, 'done', '1');
    assert.equal(todo(file, 'list'), '2. [ ] Call mum');
    assert.equal(todo(file, 'list', '--all'), '1. [x] Buy milk\n2. [ ] Call mum');
    todo(file, 'remove', '2');
    assert.equal(todo(file, 'list'), 'Nothing to do.');
  } finally {
    fs.rmSync(file, { force: true });
  }
});
