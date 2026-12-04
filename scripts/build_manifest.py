"""Build a run manifest: personas, condition assignment, topic order, option order.

Personas are the real students of each wave (each keeps their own wording
condition) unless --source marginals, which draws placeholder personas from
the paper's Table 1 (use it for tests that must not send real students'
covariates to an API).

    # pilot: 60 students per wave, balanced across conditions
    .venv/bin/python scripts/build_manifest.py --name pilot --n1 60 --n2 60 --seed 101
    # main run: every kept student (664 + 473)
    .venv/bin/python scripts/build_manifest.py --name main --n1 all --n2 all --seed 202
    # robustness: same students, topic order randomized
    .venv/bin/python scripts/build_manifest.py --name robustness --n1 all --n2 all --seed 303 --randomize-topic-order

Run scripts/clean_student_data.py first.
"""
from __future__ import annotations

import argparse
import collections
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from silicon import personas  # noqa: E402


def size(x: str) -> int | None:
    return None if x == "all" else int(x)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True)
    ap.add_argument("--n1", required=True, help="Wave 1 personas: a number, 'all', or 0 to skip")
    ap.add_argument("--n2", required=True, help="Wave 2 personas: a number, 'all', or 0 to skip")
    ap.add_argument("--seed", type=int, required=True)
    ap.add_argument("--randomize-topic-order", action="store_true")
    ap.add_argument("--source", choices=["students", "marginals"], default="students")
    a = ap.parse_args()
    waves = {w: size(n) for w, n in ((1, a.n1), (2, a.n2)) if n != "0"}
    if a.source == "marginals" and None in waves.values():
        sys.exit("'all' needs --source students")
    path = personas.build_manifest(a.name, waves, a.seed, a.randomize_topic_order, a.source)
    _, rows = personas.read_manifest(path)
    print(f"wrote {path}")
    for wave in sorted(waves):
        rs = [r for r in rows if r["wave"] == wave]
        src = collections.Counter(r["persona_source"] for r in rs)
        print(f"  wave {wave}: {len(rs)} personas {dict(src)}; "
              f"conditions {dict(sorted(collections.Counter(r['condition'] for r in rs).items()))}")


if __name__ == "__main__":
    main()
