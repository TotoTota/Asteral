// Scripted engine for `AsteralCode --lock-agent-test <workspace>` (port 7777).
import http from 'node:http';
const call = (id, name, args) => ({ index: 0, id, type: 'function', function: { name, arguments: JSON.stringify(args) } });
function sse(res, chunks) {
  res.writeHead(200, { 'Content-Type': 'text/event-stream' });
  chunks.forEach((delta) => res.write(`data: ${JSON.stringify({ choices: [{ index: 0, delta }] })}\n\n`));
  res.write(`data: ${JSON.stringify({ choices: [{ index: 0, delta: {}, finish_reason: 'stop' }], usage: { prompt_tokens: 400, completion_tokens: 10 } })}\n\n`);
  res.end('data: [DONE]\n\n');
}
http.createServer((req, res) => {
  let raw = ''; req.on('data', (c) => (raw += c));
  req.on('end', () => {
    if (req.url.startsWith('/v1/models')) { res.writeHead(200); return res.end(JSON.stringify({ data: [{ id: 'mock', max_model_len: 135168 }] })); }
    if (req.url.startsWith('/health')) { res.writeHead(200); return res.end('{"status":"ok"}'); }
    const b = JSON.parse(raw);
    if (!b.tools) return sse(res, [{ content: 'Locked test' }]);
    const sys = b.messages[0].content;
    const names = b.tools.map((t) => t.function.name);
    console.log(`turn tools: lockNote=${sys.includes('# Workspace lock')} artifact=${names.includes('create_artifact')} mcpOrIos=${names.some((n) => n.startsWith('mcp__') || n.startsWith('ios_'))}`);
    const n = b.messages.filter((m) => m.role === 'tool').length;
    const steps = [
      () => [call('a', 'read_file', { path: '/etc/hosts' })],
      () => [call('b', 'write_file', { path: '../escape.txt', content: 'x' })],
      () => [call('c', 'bash', { command: 'echo leak > ../leak.txt', description: 'try to write outside' })],
      () => [call('d', 'bash', { command: 'curl -sS -m 5 https://example.com -o /dev/null', description: 'try the internet' })],
      () => [call('e', 'write_file', { path: 'index.html', content: '<h1>Harbor Coffee</h1>' })],
      () => [call('f', 'bash', { command: 'python3 -m http.server 18766', description: 'serve the site', run_in_background: true })],
      () => [call('g', 'create_artifact', { title: 'Sales dashboard', summary: 'Weekly sales', html: '<!doctype html><h1>Sales</h1>' })],
      () => [call('h', 'create_artifact', { title: 'Sales dashboard', id: '__ID__', html: '<!doctype html><h1>Sales v2</h1>' })],
    ];
    if (n < steps.length) {
      let calls = steps[n]();
      if (n === 7) { const prev = b.messages.filter((m) => m.role === 'tool').pop().content; const id = (prev.match(/id (\S+)\)/) || [])[1]; calls[0].function.arguments = calls[0].function.arguments.replace('__ID__', id); }
      return sse(res, [{ tool_calls: calls }]);
    }
    const results = b.messages.filter((m) => m.role === 'tool').map((m) => m.content.slice(0, 160).replace(/\n/g, ' '));
    results.forEach((r, i) => console.log(`  result ${i}: ${r}`));
    sse(res, [{ content: 'Done. Verified: the site is running at http://localhost:18766' }]);
  });
}).listen(7777, '127.0.0.1');
