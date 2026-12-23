// Scripted engine for `AsteralCode --btw-test <workspace>` (port 7777).
import http from 'node:http';
const frame = (delta, extra = {}) => `data: ${JSON.stringify({ choices: [{ index: 0, delta, ...extra }] })}\n\n`;
http.createServer((req, res) => {
  let raw = ''; req.on('data', (c) => (raw += c));
  req.on('end', async () => {
    if (req.url.startsWith('/v1/models')) { res.writeHead(200); return res.end(JSON.stringify({ data: [{ id: 'mock', max_model_len: 135168 }] })); }
    if (req.url.startsWith('/health')) { res.writeHead(200); return res.end('{"status":"ok"}'); }
    const b = JSON.parse(raw);
    const last = b.messages[b.messages.length - 1];
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    if (typeof last.content === 'string' && last.content.includes('<side-question>')) {
      console.log(`btw request: ${b.messages.length} messages, tools=${(b.tools || []).length}, effort=${b.reasoning_effort}, sameSystem=${b.messages[0].content.length}`);
      res.write(frame({ reasoning_content: 'Checking pyproject. ' }));
      res.write(frame({ content: 'Python 3.9 or newer.' }));
    } else {
      console.log(`main request: ${b.messages.length} messages, system=${b.messages[0].content.length}`);
      for (let i = 0; i < 30; i++) { res.write(frame({ content: 'working ' })); await new Promise((r) => setTimeout(r, 100)); }
    }
    res.write(frame({}, { finish_reason: 'stop' }));
    res.end('data: [DONE]\n\n');
  });
}).listen(7777, '127.0.0.1');
