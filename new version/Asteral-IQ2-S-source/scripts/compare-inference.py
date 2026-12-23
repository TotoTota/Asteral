#!/usr/bin/env python3
"""Measure a running Asteral engine directly. Run once per engine with identical settings."""
import argparse
import json
import statistics
import time
import urllib.request

PROMPT = ("Explain how a binary search works, then give a Python implementation "
          "and discuss its time and space complexity.")


def model_id(base):
    with urllib.request.urlopen(base.rstrip("/") + "/v1/models", timeout=15) as response:
        models = json.load(response).get("data", [])
    if not models:
        raise ValueError("The engine returned no models.")
    return models[0]["id"]


def run(base, tokens, effort, model, prompt):
    body = {
        "model": model, "messages": [{"role": "user", "content": prompt}],
        "temperature": 0, "max_tokens": tokens, "stream": False,
        "chat_template_kwargs": {"reasoning_effort": effort},
    }
    request = urllib.request.Request(
        base.rstrip("/") + "/v1/chat/completions",
        data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    start = time.perf_counter()
    with urllib.request.urlopen(request, timeout=600) as response:
        result = json.load(response)
    elapsed = time.perf_counter() - start
    count = result.get("usage", {}).get("completion_tokens")
    timings = result.get("timings") or {}
    return {"seconds": round(elapsed, 3), "completion_tokens": count,
            "end_to_end_tok_s": round(count / elapsed, 2) if count else None,
            "engine_decode_tok_s": timings.get("predicted_per_second"),
            "engine_timings": timings or None}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="http://127.0.0.1:7778")
    parser.add_argument("--label", required=True, help="Record engine and settings")
    parser.add_argument("--repeat", type=int, default=3)
    parser.add_argument("--tokens", type=int, default=256)
    parser.add_argument("--effort", default="low")
    parser.add_argument("--prompt-file", help="Read a representative prompt from a UTF-8 file")
    args = parser.parse_args()
    if args.repeat < 1 or args.tokens < 1:
        parser.error("--repeat and --tokens must be positive")
    if args.prompt_file:
        from pathlib import Path
        prompt = Path(args.prompt_file).read_text(encoding="utf-8")
    else:
        prompt = PROMPT
    model = model_id(args.base)
    run(args.base, args.tokens, args.effort, model, prompt)  # warm-up
    samples = [run(args.base, args.tokens, args.effort, model, prompt) for _ in range(args.repeat)]
    speeds = [s["end_to_end_tok_s"] for s in samples if s["end_to_end_tok_s"]]
    print(json.dumps({"label": args.label, "samples": samples,
                      "median_end_to_end_tok_s": statistics.median(speeds) if speeds else None},
                     indent=2))


if __name__ == "__main__":
    main()
