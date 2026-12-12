#!/usr/bin/env python3
"""KV-cache-to-disk acceptance on llama.cpp, with the real model, everything inside the Asteral folder.

1. Cold: a ~30K-token conversation, time to first token, greedy output.
2. Save the slot, stop the engine, start it again (as after a restart, relaunch or reboot).
3. Restore the slot, same request: time to first token (restore included) and output.
4. Effort switch: the same conversation with the template's effort changed, to measure the prefix-cache cost.
Writes .scratch/kv-acceptance.json.
"""
import glob, json, os, subprocess, sys, time, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRATCH = os.path.join(ROOT, '.scratch', 'kv-acceptance'); os.makedirs(SCRATCH, exist_ok=True)
SLOTS = os.path.join(SCRATCH, 'slots'); os.makedirs(SLOTS, exist_ok=True)
SERVER = os.path.join(ROOT, 'data/engines/llama-b12284/llama-server')
MODEL = os.path.join(ROOT, 'models/Qwen3.8-27B-GSQ-RCO-IQ3_S.gguf')
PORT = 18800
BASE = f'http://127.0.0.1:{PORT}'
env = dict(os.environ, HOME=os.path.join(ROOT, 'data/engine-home'), TMPDIR=os.path.join(ROOT, 'data/tmp') + '/')

def start():
    log = open(os.path.join(SCRATCH, 'server.log'), 'a')
    p = subprocess.Popen([SERVER, '-m', MODEL, '--host', '127.0.0.1', '--port', str(PORT), '-c', '40960', '-np', '1',
                          '-ngl', '999', '-fa', 'on', '-ctk', 'q8_0', '-ctv', 'q8_0', '--jinja', '--alias', 'asteral',
                          '--reasoning-format', 'deepseek', '--cache-reuse', '256', '--slot-save-path', SLOTS + '/',
                          '--chat-template-kwargs', '{"reasoning_effort":"medium"}', '--no-webui'],
                         stdout=log, stderr=log, env=env)
    for _ in range(600):
        try:
            if json.load(urllib.request.urlopen(BASE + '/health', timeout=2)).get('status') == 'ok': return p
        except Exception: pass
        time.sleep(1)
    raise SystemExit('engine did not start')

def post(path, body, stream=False):
    req = urllib.request.Request(BASE + path, data=json.dumps(body).encode(), headers={'Content-Type': 'application/json'})
    return urllib.request.urlopen(req, timeout=3600)

def chat(messages, effort='medium'):
    """Streams a greedy answer; returns (time to first token, text, prompt tokens evaluated, cached tokens)."""
    body = {'model': 'asteral', 'messages': messages, 'stream': True, 'temperature': 0, 'top_k': 1, 'seed': 1,
            'max_tokens': 48, 'chat_template_kwargs': {'enable_thinking': False, 'reasoning_effort': effort}, 'timings_per_token': False}
    t0 = time.time(); first = None; text = ''; timings = {}
    r = post('/v1/chat/completions', body)
    for raw in r:
        line = raw.decode().strip()
        if not line.startswith('data:') or line.endswith('[DONE]'): continue
        o = json.loads(line[5:])
        if o.get('timings'): timings = o['timings']
        for c in o.get('choices', []):
            d = c.get('delta', {}).get('content')
            if d:
                if first is None: first = time.time() - t0
                text += d
    return first, text, timings.get('prompt_n'), timings.get('cache_n')

# ~30K tokens of real code as the conversation.
code = ''
for f in sorted(glob.glob(os.path.join(ROOT, 'Sources/**/*.swift'), recursive=True)):
    code += f'\n// FILE {os.path.relpath(f, ROOT)}\n' + open(f).read()
    if len(code) > 98_000: break
messages = [{'role': 'system', 'content': 'You are Asteral Code, a coding agent.'},
            {'role': 'user', 'content': 'Here is the code base:\n' + code[:98_000]},
            {'role': 'assistant', 'content': 'I have read it.'},
            {'role': 'user', 'content': 'In one sentence: what does the Gateway class do?'}]
result = {}
p = start()
cold_ttft, cold_text, cold_n, _ = chat(messages)
result['cold'] = {'ttft_s': round(cold_ttft, 2), 'prompt_tokens': cold_n, 'text': cold_text}
print('cold', result['cold'], flush=True)
t = time.time(); saved = json.load(post('/slots/0?action=save', {'filename': 'acceptance.bin'}))
result['save'] = {'seconds': round(time.time() - t, 2), 'tokens': saved.get('n_saved'),
                  'bytes': os.path.getsize(os.path.join(SLOTS, 'acceptance.bin'))}
print('save', result['save'], flush=True)
p.terminate(); p.wait()
p = start()
t = time.time(); restored = json.load(post('/slots/0?action=restore', {'filename': 'acceptance.bin'}))
restore_s = time.time() - t
warm_ttft, warm_text, warm_n, warm_cached = chat(messages)
result['restored'] = {'restore_s': round(restore_s, 2), 'ttft_s': round(warm_ttft, 2), 'total_s': round(restore_s + warm_ttft, 2),
                      'prompt_tokens_evaluated': warm_n, 'cached': warm_cached, 'text': warm_text, 'tokens': restored.get('n_restored')}
print('restored', result['restored'], flush=True)
result['ttft_cut_percent'] = round(100 * (1 - (restore_s + warm_ttft) / cold_ttft), 1)
result['identical_output'] = warm_text == cold_text
# Effort switch: same conversation, the template's level changed (its instruction sits at the start of the prompt).
sw_ttft, _, sw_n, sw_cached = chat(messages, effort='low')
same_ttft, _, same_n, _ = chat(messages, effort='low')
result['effort_switch'] = {'ttft_s': round(sw_ttft, 2), 'prompt_tokens_evaluated': sw_n, 'cached': sw_cached,
                           'same_level_again_ttft_s': round(same_ttft, 2), 'same_level_again_evaluated': same_n}
print('effort switch', result['effort_switch'], flush=True)
p.terminate(); p.wait()
json.dump(result, open(os.path.join(ROOT, '.scratch', 'kv-acceptance.json'), 'w'), indent=2)
print(json.dumps({k: v for k, v in result.items() if k in ('ttft_cut_percent', 'identical_output')}))
