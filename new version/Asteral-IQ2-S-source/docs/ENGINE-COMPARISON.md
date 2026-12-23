# Comparing Splash and llama.cpp

Asteral launches separate executables. Splash is installed under
`data/engines/splash-1.9.1/` and llama.cpp under a model-specific
`data/engines/llama-…/` directory. The engine log records the executable
and its arguments. Auto selects Splash when installed and supported; Inkling
and looped Qwen use llama.cpp. Select an engine explicitly in Settings to
compare it.

The supplied project's previous engine log showed Splash running Glimmer
IQ3_XXS with `q4_gs32_zpf16`, a DFlash2 draft and vision enabled. One short
request reported 55.9 tok/s and 4.1 tokens/cycle. The default now prefers
`int8` KV where it fits. In Settings → Splash, enable “Prefer 4-bit KV cache”
to reproduce the earlier KV format and compare after restarting. The log does not establish a sustained speed or
explain the earlier manual 30–40 tok/s measurement.

## Repeatable comparison

1. Select the same model and context, vision setting, memory ceiling and effort.
   Start one engine at a time. Note whether llama.cpp's draft is enabled and
   whether layers moved to the CPU. Splash always uses a draft in this app.
2. Run the following against the engine port shown in Settings (default 7778).

   ```sh
   python3 scripts/compare-inference.py --label "Splash, IQ3_XXS" > splash.json
   ```

3. Switch to llama.cpp, restart, and repeat with a different label.

   ```sh
   python3 scripts/compare-inference.py --label "llama.cpp, IQ3_XXS" > llama.json
   ```

The script performs one warm-up and three timed requests. End-to-end throughput
includes prompt processing and server overhead. Engine-reported decode speed
is included when the server supplies it. Prefix caching can affect repeated
requests, so compare like with like and inspect individual samples. A short
prompt does not measure long-context performance. The output contains no
generated text.

## Glimmer IQ2_S

Select “Muse Glimmer 1.5 · 30B · GSQ-RCO IQ2_S” in Settings or open More
models in Asteral Code. The new entry pins the published file and SHA-256
at the same revision as IQ3_XXS. It shares the projector and drafts with
the existing Glimmer entry. Splash prepares its own Q8_0-embedding copy
on first use. Actual throughput and Splash compatibility with this quant
require testing on the target Mac.
