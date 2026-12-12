# Asteral benchmark

Measures how well and how fast the local model works through Asteral Code, on tasks with hidden, automatic checks.

```bash
scripts/bench.sh                      # all tasks at Medium and XHigh, plus the speed test
scripts/bench.sh --effort medium      # quicker: one effort
scripts/bench.sh --validate           # check the tasks themselves, no model needed
```

Start the engine in Asteral first. A full run takes roughly 1–3 hours, depending on the model's speed.
The report opens as `data/bench/reports/<time>/index.html`; each run's workspace, transcript and check output
are in `data/bench/runs/<time>/`.

## What it measures

**Speed:** one request per prompt size (1K, 8K, 32K and 64K tokens of real code) at low effort: the wait for the
first token, how fast the prompt is read in, and how fast the answer is written.

**Agent tasks:** each task starts from a small project, goes to Asteral Code's agent in Accept edits mode
(installs, network access and writes outside the workspace are blocked; everything else is allowed), then the
task's hidden checks score the result.

| Task | Kind | What passing takes |
| --- | --- | --- |
| `py-invoice-rounding` | Bug fix (Python) | Exact Decimal amounts per the README's rules, on cases the agent never sees |
| `js-todo-due-dates` | Feature (Node) | A CLI feature that matches the spec, including sorting, edge dates and errors |
| `py-split-reports` | Refactor (Python) | A module split into a package, duplication removed, output byte-identical |
| `js-debug-limiter` | Debugging (Node) | Failing tests fixed without touching the tests, plus hidden edge cases |
| `py-write-tests` | Testing (Python) | Tests that catch at least 4 of 6 planted bugs (mutation testing) |
| `py-navigate-pricing` | Codebase navigation | One value changed in four places across 46 files, distractors untouched |
| `js-lru-from-spec` | New code (Node) | A module built from a written spec, scored by hidden tests |
| `design-pitch-deck` | Design | 5 slides, clean layout inspection, real content; screenshots to judge by eye |

A task passes when every required check passes; bonus checks only add to the score. The report also shows time,
model requests, tokens written, the largest prompt, tool calls, automatic fix rounds and compactions.

To see what verification is worth on your Mac, run the same tasks with it off and on, and compare the reports:

```bash
scripts/bench.sh --effort medium --verify none --label "no verification"
scripts/bench.sh --effort medium --verify full --label "checks, tests and final review"
```

Results vary from run to run. Use `--repeat 3` before drawing conclusions from one task.

## Adding your own task

Real tasks from your own work tell you the most. Create `bench/tasks/<id>/` with:

- `task.json`: `{"title", "category", "language", "prompt", "timeoutMinutes"}`
- `fixture/`: the starting project (copied fresh for every run)
- `check.sh`: runs in the finished workspace. Source the helpers and call `check` for each check:
  ```sh
  . "$BENCH_LIB/check-lib.sh"
  check "hidden tests pass" required python3 -m unittest discover -s "$TASK_DIR/hidden" -t "$TASK_DIR/hidden"
  check "added a test" bonus test -f tests/test_new.py
  finish
  ```
  `$TASK_DIR` is the task folder (keep hidden tests in `hidden/`), `$WORK_TMP` a scratch folder and
  `$ANSWER_FILE` the agent's final answer.
- `reference/` (optional): files of a correct solution laid over the fixture (`.bench-delete` lists files to
  remove). `--validate` then proves the checks fail on the fixture and pass on the reference.

For a design task, set `"kind": "design"`, `"designKind"` (slides, prototype, landing, onepager, wireframe, social),
`"designSystem"` and `"checks": {"frames", "mustContain", "minTweaks"}`.

`tools/mock-engine.mjs` is a scripted stand-in for the model that applies each reference solution. It's only for
testing the runner itself: `node bench/tools/mock-engine.mjs 7777`, with Asteral closed.
