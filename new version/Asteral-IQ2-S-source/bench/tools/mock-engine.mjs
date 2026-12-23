// A scripted stand-in for Asteral's endpoint, used to test the benchmark runner itself without a model.
// It "solves" each task by applying the task's reference solution, so every run should pass.
// Usage: node bench/tools/mock-engine.mjs 7777
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';

const tasksRoot = path.join(import.meta.dirname, '..', 'tasks');
const tasks = fs.readdirSync(tasksRoot).filter((id) => fs.existsSync(path.join(tasksRoot, id, 'task.json')))
  .map((id) => ({ id, ...JSON.parse(fs.readFileSync(path.join(tasksRoot, id, 'task.json'), 'utf8')) }));

function sse(res, chunks, usage) {
  res.writeHead(200, { 'Content-Type': 'text/event-stream' });
  for (const delta of chunks) res.write(`data: ${JSON.stringify({ choices: [{ index: 0, delta, finish_reason: null }] })}\n\n`);
  res.write(`data: ${JSON.stringify({ choices: [{ index: 0, delta: {}, finish_reason: chunks.some((c) => c.tool_calls) ? 'tool_calls' : 'stop' }] })}\n\n`);
  res.write(`data: ${JSON.stringify({ choices: [], usage })}\n\n`);
  res.end('data: [DONE]\n\n');
}

function reply(body, res) {
  const text = JSON.stringify(body.messages);
  const usage = { prompt_tokens: Math.round(text.length / 3.3), completion_tokens: 40 };
  if (!body.tools || !body.tools.length) {
    return sse(res, 'This code wires a local model into a desktop app.'.split(' ').map((w) => ({ content: w + ' ' })), usage);
  }
  const user = body.messages.find((m) => m.role === 'user');
  const content = typeof user?.content === 'string' ? user.content : JSON.stringify(user?.content);
  const task = tasks.find((t) => content.includes(t.prompt.slice(0, 60)));
  const toolResults = body.messages.filter((m) => m.role === 'tool').length;
  if (!task || toolResults > 0) {
    return sse(res, [{ content: 'Done. I changed billing/policies/tiers.py, api/serializers.py, web/src/pricing/plans.ts and docs/pricing.md where relevant, and checked the result.' }], usage);
  }
  const ref = path.join(tasksRoot, task.id, 'reference');
  let calls;
  if (body.tools.some((t) => t.function?.name === 'inspect_design')) {
    calls = ['index.html', 'styles.css', 'tweaks.json'].map((f, i) => ({ index: i, id: `call_${i}`, type: 'function',
      function: { name: 'write_file', arguments: JSON.stringify({ path: f, content: fs.readFileSync(path.join(ref, f), 'utf8') }) } }));
  } else {
    const command = `cp -R '${ref}/.' . && if [ -f .bench-delete ]; then xargs rm -rf < .bench-delete; rm -f .bench-delete; fi`;
    calls = [{ index: 0, id: 'call_0', type: 'function', function: { name: 'bash', arguments: JSON.stringify({ command, description: 'apply the fix' }) } }];
  }
  return sse(res, [{ reasoning_content: 'Applying the known solution.' }, { tool_calls: calls }], usage);
}

http.createServer((req, res) => {
  let raw = '';
  req.on('data', (c) => { raw += c; });
  req.on('end', () => {
    const json = (o) => { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(o)); };
    if (req.url.startsWith('/health')) return json({ status: 'ok', engine: 'running' });
    if (req.url.startsWith('/v1/models')) return json({ data: [{ id: 'asteral', root: 'mock-engine', context_length: 135168, input_modalities: ['text'] }] });
    if (req.url.startsWith('/v1/chat/completions')) return setTimeout(() => reply(JSON.parse(raw), res), 150);
    res.writeHead(404); res.end();
  });
}).listen(Number(process.argv[2] || 7777), '127.0.0.1', () => console.log('mock engine ready'));
