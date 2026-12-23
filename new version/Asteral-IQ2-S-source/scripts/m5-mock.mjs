// Scripted stand-in for Asteral's gateway, used by `AsteralCode --m5-test <dir>`.
// Each scenario is picked by a keyword in the turn's first user message; the step is the number of tool results
// since then. Every request is logged (numbers and hashes only) to <log>.
import http from 'node:http';
import crypto from 'node:crypto';
import fs from 'node:fs';
const port = Number(process.argv[2] || 7777);
const log = process.argv[3];
const hash = (s) => crypto.createHash('sha256').update(typeof s === 'string' ? s : JSON.stringify(s || '')).digest('hex').slice(0, 12);
const call = (id, name, args) => ({ index: 0, id, type: 'function', function: { name, arguments: JSON.stringify(args) } });
const many = (calls) => calls.map((c, i) => ({ ...c, index: i }));

const coworkFiles = ['acme', 'globex', 'initech'].flatMap((c) => ['contract.docx', 'invoice.xlsx', 'notes.md', 'report.pdf', 'data.csv', 'memo.txt', 'brief.docx']
  .filter((f) => !(c === 'initech' && f === 'brief.docx')).map((f) => `${c}-${f}`));
const scenarios = {
  // Cowork tasks: each step's brief names its step, so these keys come before 'm5 staged' (the task text is in every brief).
  'Do step 1 of 2': [() => many([call('n0', 'find', { text: 'Invoice' }), call('n2', 'find', { name: '*.md' }),
                                 call('n1', 'note', { text: 'Three invoices, 1200 each, 3600 in total.' })]), null],
  'Do step 2 of 2': [
    () => [call('u1', 'use_skill', { name: 'docx' }), call('w1', 'write_document', { path: 'overview.md', format: 'md', content: '# Overview\n\n| Invoice | Amount |\n|---|---|\n| A | 1200 |\n| B | 1200 |\n| C | 1200 |\n\nTotal 3600.' })].map((c, i) => ({ ...c, index: i })),
    () => [call('w2', 'read_document', { path: 'overview.md' })],
    () => [call('w3', 'edit_document', { path: 'overview.md', edits: [{ old_string: 'Total 3600.', new_string: 'Total: 3600 (three invoices).' }] })],
    null],
  'Check the work': [() => many([call('k1', 'read_document', { path: 'overview.md' }), call('k2', 'look_at', { path: 'overview.md' })]), null],
  // Code plan mode: explore, plan, then (after approval) a reply that only talks, so the harness nudges it to act.
  'm5 plan': [
    () => [call('p0', 'read_file', { path: 'f.txt' })],
    () => [call('p1', 'exit_plan_mode', { plan: '1. Change hello to bye in f.txt' })],
    null,
    () => [call('p2', 'edit_file', { path: 'f.txt', edits: [{ old_string: 'hello', new_string: 'bye' }] })],
    null,
  ],
  // One conversation: a question is answered, small work is done at once, three or more steps run one by one.
  'Do step 1 of 3': [() => [call('g1', 'note', { text: 'Three invoices.' })], null],
  'Do step 2 of 3': [() => [call('g2', 'write_document', { path: 'list.md', format: 'md', content: '# List' })], null],
  'Do step 3 of 3': [() => [call('g3', 'write_document', { path: 'letter.md', format: 'md', content: '# Letter' })], null],
  'm5 flow ask': [null],
  'm5 flow small': [() => [call('q1', 'write_document', { path: 'new.md', format: 'md', content: '# New' })],
                    () => [call('q2', 'edit_document', { path: 'new.md', edits: [{ old_string: '# New', new_string: '# Newer' }] })],
                    () => [call('q3', 'edit_document', { path: 'invoices.md', edits: [{ old_string: 'Invoice A', new_string: 'Invoice 1' }] })], null],
  'm5 flow big': [() => [call('q4', 'todo_write', { todos: ['Read the invoices', 'Write list.md', 'Write letter.md'].map((content) => ({ content, status: 'pending' })) })], null],
  'm5 staged': [
    () => many([call('t0', 'read_document', { path: 'invoices.md' }),
                call('t1', 'todo_write', { todos: [{ content: 'Read the invoices', status: 'pending' }, { content: 'Write overview.md', status: 'pending' }] })]),
    () => [call('t2', 'exit_plan_mode', { plan: '1. Read the invoices\n2. Write overview.md with a table and the total' })],
    null,
  ],
  'm5 rewind': [
    () => many(['f1.txt', 'f2.txt', 'f3.txt', 'f4.txt', 'f5.txt'].map((f, i) => call('r' + i, 'read_file', { path: f }))),
    () => many(['f1.txt', 'f2.txt', 'f3.txt', 'f4.txt', 'f5.txt'].map((f, i) => call('e' + i, 'edit_file', { path: f, old_string: 'line one', new_string: 'LINE ONE edited' }))),
    () => [call('b1', 'bash', { command: 'mkdir -p gen/deep && printf new > gen/deep/new.txt && rm old.bin && printf more >> f1.txt && cp f2.txt f2.bak && rm -r olddir', description: 'shuffle files' })],
  ],
  'm5 memory': [
    () => [call('m1', 'read_file', { path: 'sub/inner.txt' })],
    () => [call('m2', 'read_file', { path: 'sub/inner.txt' })],
  ],
  'm5 effort': [],
  'm5 video': [() => [call('vd', 'describe_video', { path: 'clip.mp4', question: 'When does it turn blue?' })], null],
  'm5 cowork': [
    () => many([call('c0', 'search_documents', { query: 'client' }), call('c1', 'read_document', { path: 'acme-notes.md' })]),
    () => many(['Acme', 'Globex', 'Initech'].map((c, i) => call('f' + i, 'make_folder', { path: c }))),
    () => many(coworkFiles.map((f, i) => call('m' + i, 'move_file', { from: f, to: f.split('-')[0][0].toUpperCase() + f.split('-')[0].slice(1) + '/' + f }))),
    () => many(['Acme', 'Globex', 'Initech'].map((c, i) => call('s' + i, 'write_document', { path: `${c}/${c} summary.docx`, format: 'docx',
      content: `# ${c} summary\n\n${c} is a client with a contract, an invoice and a report.\n\n- Contract signed\n- Invoice **open**\n\n| Item | Amount |\n|---|---|\n| Invoice | 1200 |` }))),
    null,
  ],
  'm5 preview': [
    () => [call('p0', 'read_file', { path: 'style.css' })],
    () => [call('p1', 'edit_file', { path: 'style.css', old_string: 'color: red', new_string: 'color: blue' })],
    () => [call('p2', 'preview_screenshot', { url: 'index.html', mode: 'element', selector: 'h1' })],
    () => [call('p3', 'preview_screenshot', { url: 'index.html', mode: 'full', width: 'phone' })],
    null,
  ],
  // null = answer without tools (ends the inner loop, so the end-of-turn checks run).
  'm5 verify': [
    () => [call('v0', 'read_file', { path: 'app.py' })],
    () => [call('v1', 'edit_file', { path: 'app.py', old_string: 'x = 1', new_string: 'x = (' })],
    () => [call('v2', 'edit_file', { path: 'app.py', old_string: 'x = (', new_string: 'x = 1' })],
    null,
    () => [call('v3', 'edit_file', { path: 'app.py', old_string: 'x = 1', new_string: 'x = 2' })],
    null,
    () => [call('v4', 'edit_file', { path: 'app.py', old_string: 'BUG = True\n', new_string: '' })],
    null,
  ],
};

const server = http.createServer((req, res) => {
  let raw = ''; req.on('data', (c) => (raw += c));
  req.on('end', () => {
    if (req.url.startsWith('/v1/models')) { res.writeHead(200); return res.end(JSON.stringify({ data: [{ id: 'mock', max_model_len: 135168, input_modalities: ['text', 'image'] }] })); }
    if (req.url.startsWith('/health')) { res.writeHead(200); return res.end('{"status":"ok"}'); }
    const b = JSON.parse(raw || '{}');
    const msgs = b.messages || [];
    const users = msgs.map((m, i) => [m, i]).filter(([m]) => m.role === 'user');
    const lastUser = users.length ? users[users.length - 1] : [{ content: '' }, 0];
    // The turn's first user message (verify feedback and image follow-ups don't start a scenario).
    const turnStart = [...users].reverse().find(([m]) => typeof m.content === 'string' && Object.keys(scenarios).some((k) => m.content.includes(k))) || lastUser;
    const text = typeof turnStart[0].content === 'string' ? turnStart[0].content : '';
    const key = Object.keys(scenarios).find((k) => text.includes(k));
    const toolsSince = msgs.slice(turnStart[1]).filter((m) => m.role === 'tool').length;
    const steps = key ? scenarios[key] : [];
    // Steps advance per assistant tool batch, not per tool result.
    const batches = msgs.slice(turnStart[1]).filter((m) => m.role === 'assistant').length;
    const entry = { scenario: key || null, step: batches, messages: msgs.length, tools: (b.tools || []).length, effort: b.reasoning_effort,
                    override: req.headers['x-asteral-effort-override'] || null, system: hash(msgs[0] && msgs[0].content),
                    lastTool: msgs.length && msgs[msgs.length - 1].role === 'tool' ? String(msgs[msgs.length - 1].content).slice(0, 400) : null,
                    lastUser: typeof lastUser[0].content === 'string' ? lastUser[0].content.slice(0, 300)
                      : (lastUser[0].content || []).filter((p) => p.type === 'text').map((p) => p.text).join(' ').slice(0, 300),
                    images: Array.isArray(lastUser[0].content) ? lastUser[0].content.filter((p) => p.type === 'image_url').length : 0 };
    if (log) fs.appendFileSync(log, JSON.stringify(entry) + '\n');
    const headers = { 'Content-Type': 'text/event-stream' };
    if (b.reasoning_effort === 'auto') { headers['X-Asteral-Effort'] = (req.headers['x-asteral-effort-override'] || 'xhigh') + '; auto'; }
    res.writeHead(200, headers);
    const send = (delta, extra = {}) => res.write(`data: ${JSON.stringify({ choices: [{ index: 0, delta, ...extra }] })}\n\n`);
    const userParts = msgs.filter((m) => m.role === 'user').flatMap((m) => Array.isArray(m.content) ? m.content : [{ type: 'text', text: m.content }]);
    const images = userParts.filter((p) => p.type === 'image_url').length;
    const allText = userParts.filter((p) => p.type === 'text').map((p) => p.text).join(' ');
    if (images > 0 && (!b.tools || !b.tools.length)) send({ content: `PART with ${images} frames: a colored screen, then a moving test pattern.` });
    else if (allText.includes('These are notes on consecutive parts')) send({ content: `FINAL from ${(allText.match(/\n\[\d\d:/g) || []).length} notes and the transcript.` });
    else if (!b.tools || !b.tools.length) send({ content: 'Mock title' });
    else if (batches < steps.length && steps[batches]) send({ tool_calls: steps[batches]() });
    else if (batches < steps.length) { send({ content: 'Done for now.' }); }
    else send({ content: `Done (${key || 'chat'}).` });
    res.write(`data: ${JSON.stringify({ choices: [{ index: 0, delta: {}, finish_reason: 'stop' }], usage: { prompt_tokens: 500, completion_tokens: 12 } })}\n\n`);
    res.end('data: [DONE]\n\n');
  });
});
server.keepAliveTimeout = 120_000;
server.headersTimeout = 125_000;
server.listen(port, '127.0.0.1', () => console.log('m5 mock on', port));
