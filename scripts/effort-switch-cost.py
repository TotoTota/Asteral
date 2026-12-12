#!/usr/bin/env python3
"""Measures what switching the chat template's effort level costs the prefix cache on llama.cpp.
Restores the conversation saved by kv-acceptance.py, then sends it with thinking on at Medium, Medium again,
then Low (whose instruction sits at the very start of the system prompt). Reports prompt tokens evaluated."""
import importlib.util, json, os, sys, time
spec = importlib.util.spec_from_file_location('acc', os.path.join(os.path.dirname(__file__), 'kv-acceptance-lib.py'))
acc = importlib.util.module_from_spec(spec); spec.loader.exec_module(acc)

def prefill(messages, effort):
    body = {'model': 'asteral', 'messages': messages, 'stream': False, 'temperature': 0, 'max_tokens': 1,
            'chat_template_kwargs': {'enable_thinking': True, 'reasoning_effort': effort}}
    t = time.time(); r = json.load(acc.post('/v1/chat/completions', body)); s = time.time() - t
    return {'effort': effort, 'seconds': round(s, 1), 'evaluated': r.get('timings', {}).get('prompt_n'), 'cached': r.get('timings', {}).get('cache_n')}

p = acc.start()
json.load(acc.post('/slots/0?action=restore', {'filename': 'acceptance.bin'}))
rows = [prefill(acc.messages, 'medium'), prefill(acc.messages, 'medium'), prefill(acc.messages, 'low')]
p.terminate(); p.wait()
for r in rows: print(r, flush=True)
json.dump(rows, open(os.path.join(acc.ROOT, '.scratch', 'effort-switch.json'), 'w'), indent=2)
