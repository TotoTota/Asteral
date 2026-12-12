"""Fails if any file outside the allowed set differs from the fixture (new and deleted files count too)."""
import hashlib
import os
import sys

ALLOWED = {"billing/policies/tiers.py", "api/serializers.py", "web/src/pricing/plans.ts", "docs/pricing.md",
           "tests/test_tiers.py", "CHANGELOG.md"}
SKIP_DIRS = {"__pycache__", ".git", ".asteral", "node_modules"}


def files(root):
    out = {}
    for d, dirs, names in os.walk(root):
        dirs[:] = [x for x in dirs if x not in SKIP_DIRS]
        for n in names:
            if n.endswith(".pyc") or n == ".DS_Store":
                continue
            p = os.path.join(d, n)
            out[os.path.relpath(p, root)] = hashlib.sha256(open(p, "rb").read()).hexdigest()
    return out


fixture, work = files(sys.argv[1]), files(".")
bad = sorted(p for p in set(fixture) | set(work) if p not in ALLOWED and fixture.get(p) != work.get(p))
for p in bad:
    print("unexpected change:", p)
sys.exit(1 if bad else 0)
