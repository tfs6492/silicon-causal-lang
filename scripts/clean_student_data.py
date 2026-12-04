"""Clean the original student surveys (both waves) into de-identified tables.

    .venv/bin/python scripts/clean_student_data.py

Reads data/source/msu_survey_data_w1.csv and msu_survey_data_w2.csv, writes
data/human/ (both gitignored). Prints only aggregate checks, never individual
responses.
"""
from __future__ import annotations

import collections
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from silicon import students  # noqa: E402


def main():
    for wave in (1, 2):
        if not students.SOURCE[wave].exists():
            print(f"wave {wave}: {students.SOURCE[wave]} not found, skipped")
            continue
        s = students.clean(wave)
        if s["unmapped"]:
            print(f"wave {wave}: ANSWERS THAT DON'T MATCH config/vignettes.yaml (fix before using):")
            for k, n in collections.Counter(s["unmapped"]).most_common():
                print(f"  {n:>4} x {k}")
            sys.exit(1)
        pp, rp = students.write(s)
        ps = s["personas"]
        print(f"\nwave {wave}: rows in export {s['rows']}; students kept {s['kept']}")
        print(f"  conditions: {dict(sorted(collections.Counter(p['condition'] for p in ps).items()))}")
        print(f"  age vs birth-year mismatch (>1 year, survey year {students.SURVEY_YEAR}): "
              f"{s['age_birthyear_mismatch']} (flagged, not dropped)")
        if wave == 2:
            print(f"  previous causal inference / econometrics course: {sum(p['causal_class'] for p in ps)}")
        print(f"  missing confidence answers: {sum(r['causal_attribution'] is None for r in s['responses'])}")
        print(f"  wrote {pp.name}, {rp.name}")


if __name__ == "__main__":
    main()
