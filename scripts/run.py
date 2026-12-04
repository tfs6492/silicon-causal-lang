"""Run a manifest through models, then (optionally) write the clean table.

    # small sync test on 3 personas per wave
    .venv/bin/python scripts/run.py --manifest data/manifests/pilot.jsonl --run-id pilot_v1 \
        --models haiku-5-5,mistral-small-4 --limit 3

    # full pilot via batch APIs, resumable (re-run the same command after an interruption)
    .venv/bin/python scripts/run.py --manifest data/manifests/pilot.jsonl --run-id pilot_v1 \
        --models haiku-5-5,gemini-3-1-flash-lite --mode batch

Spending is capped per vendor by budgets_usd in config/models.yaml.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

import yaml  # noqa: E402

from silicon import config, prompts  # noqa: E402
from silicon.parse import parse_run  # noqa: E402
from silicon.runner import BudgetExceeded, Run  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--manifest", required=True, type=Path)
    ap.add_argument("--run-id", required=True)
    ap.add_argument("--models", required=True, help="comma-separated keys from config/models.yaml")
    ap.add_argument("--mode", choices=["sync", "batch"], default="sync")
    ap.add_argument("--waves", default="1,2")
    ap.add_argument("--limit", type=int, default=None, help="only the first N personas per wave")
    ap.add_argument("--no-parse", action="store_true")
    ap.add_argument("--allow-unfrozen", action="store_true",
                    help="run even if the prompt differs from config/frozen.yaml (tests only)")
    a = ap.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9-]+(_[A-Za-z0-9-]+)*", a.run_id):
        sys.exit("run-id may contain letters, digits, '-' and single '_' only")

    frozen = yaml.safe_load((config.CONFIG / "frozen.yaml").read_text())["prompt_version"]
    current = prompts.prompt_version()
    if current != frozen:
        msg = (f"prompt version {current} differs from the frozen version {frozen} (config/frozen.yaml): "
               "the prompt templates or survey text have changed since the freeze.")
        if not a.allow_unfrozen:
            sys.exit(f"REFUSING TO RUN: {msg}\nRevert the change, or pass --allow-unfrozen for a test run.")
        print(f"WARNING: {msg} Running anyway (--allow-unfrozen).")

    run = Run(a.run_id, a.manifest, waves=tuple(int(w) for w in a.waves.split(",")), limit=a.limit)
    try:
        for key in a.models.split(","):
            run.run_model(key.strip(), a.mode)
    except BudgetExceeded as e:
        print(f"\nSTOPPED: {e}")
    except KeyboardInterrupt:
        print("\nINTERRUPTED: re-run the same command to resume.")
    except Exception as e:  # e.g. a vendor refusing a batch submission; state is kept
        print(f"\nSTOPPED by {type(e).__name__}: {str(e)[:500]}\nRe-run the same command to resume.")
    finally:
        if not a.no_parse:
            parse_run(a.run_id)


if __name__ == "__main__":
    main()
