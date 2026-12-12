"""Compares the refactored package with the original module on many inputs."""
import importlib.util
import pathlib
import sys

here = pathlib.Path(__file__).parent
spec = importlib.util.spec_from_file_location("original_reports", here / "original_reports.py")
original = importlib.util.module_from_spec(spec)
spec.loader.exec_module(original)

import reports  # the agent's package, from the workspace

assert pathlib.Path(reports.__file__).name == "__init__.py", f"reports is not a package: {reports.__file__}"

samples = [
    pathlib.Path("samples/q1.csv").read_text() if pathlib.Path("samples/q1.csv").exists() else "",
    "region,product,units,revenue\nWest,Tent,1,199.99\nWest,Tent,2,399.98\n<Lab & Co>,Stove,1000000,1234567.891\n",
    "region,product,units,revenue\n",
    "region,product,units\nA,B,1\n",
    "region,product,units,revenue\nA,B,1,2\nA,B,x,2\n",
]


def outcome(fn, *args, **kwargs):
    try:
        return ("ok", fn(*args, **kwargs))
    except Exception as e:  # compare the message and type too
        return ("error", type(e).__name__, str(e))


failures = 0
for i, text in enumerate(samples):
    for by in ("region", "product", "store"):
        for fmt in ("text", "markdown", "html", "pdf"):
            for title in (None, "Q1 <final>"):
                a = outcome(original.build_report, text, by=by, fmt=fmt, title=title)
                b = outcome(reports.build_report, text, by=by, fmt=fmt, title=title)
                if a != b:
                    failures += 1
                    if failures <= 3:
                        print(f"sample {i} by={by} fmt={fmt} title={title}:\n  expected {a!r}\n  got      {b!r}")
    rows = outcome(original.parse_csv, text)
    if rows != outcome(reports.parse_csv, text):
        failures += 1
        print(f"parse_csv differs on sample {i}")
    if rows[0] == "ok":
        s = original.summarize(rows[1])
        for name in ("render_text", "render_markdown", "render_html"):
            if outcome(getattr(original, name), s) != outcome(getattr(reports, name), s):
                failures += 1
                print(f"{name} differs on sample {i}")
sys.exit(1 if failures else 0)
