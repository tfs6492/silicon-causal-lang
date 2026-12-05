"""Turn a run's state DB + manifest into the long analysis table.

One row per model x wave x persona x topic, including rows with no valid
answer (status failed/blocked/pending), so missingness can be analyzed.
"""
from __future__ import annotations

import csv
import json
import sqlite3
from pathlib import Path

from . import config
from .personas import read_manifest

COLUMNS = [
    "run_id", "model", "vendor", "model_returned", "prompt_version", "status", "attempts", "error",
    "wave", "persona_id", "persona_source", "age", "gender", "english_primary", "prior_stats",
    "condition", "condition_label", "implied_causality", "topic", "topic_position",
    "causal_attribution", "counterfactual_code", "counterfactual_text", "explanation_code",
    "explanation_text", "know", "know_label", "care", "care_label", "change_answers",
    "input_tokens", "cache_read_tokens", "cache_write_tokens", "output_tokens", "cost_usd",
]


def parse_run(run_id: str, out: Path | None = None) -> Path:
    db = config.STATE / f"{run_id}.sqlite"
    con = sqlite3.connect(db)
    manifest = con.execute("SELECT value FROM run_meta WHERE key='manifest'").fetchone()[0]
    # Runs started on Windows store the path with backslashes; accept either
    # separator, and resolve relative paths against the project root.
    mpath = Path(manifest.replace("\\", "/"))
    if not mpath.is_absolute():
        mpath = config.ROOT / mpath
    _, rows = read_manifest(mpath)
    personas = {r["persona_id"]: r for r in rows}

    v = config.vignettes()
    cond = {c["id"]: c for c in v["conditions"]}
    scales = v["scales"]
    topics = {t["id"]: t for w in v["waves"] for t in w["topics"]}
    models = {m["key"]: m for m in config.models_config()["models"]}

    cur = con.execute("SELECT * FROM calls WHERE run_id=? ORDER BY model, wave, persona_id, turn", (run_id,))
    names = [d[0] for d in cur.description]
    out = out or config.CLEAN / f"{run_id}_responses.csv"
    out.parent.mkdir(parents=True, exist_ok=True)
    n = 0
    with out.open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=COLUMNS)
        w.writeheader()
        for rec in cur:
            c = dict(zip(names, rec))
            p = personas[c["persona_id"]]
            t = topics[c["topic"]]
            usage = json.loads(c["usage"]) if c["usage"] else {}
            row = {
                "run_id": run_id, "model": c["model"], "vendor": models[c["model"]]["vendor"],
                "model_returned": c["model_returned"], "prompt_version": c["prompt_version"],
                "status": c["status"], "attempts": c["attempts"], "error": c["error"],
                "wave": c["wave"], "persona_id": c["persona_id"], "persona_source": p.get("persona_source"),
                "age": p["age"], "gender": p["gender"], "english_primary": int(p["english_primary"]),
                "prior_stats": int(p["prior_stats"]), "condition": p["condition"],
                "condition_label": cond[p["condition"]]["label"],
                "implied_causality": cond[p["condition"]]["implied_causality"],
                "topic": c["topic"], "topic_position": c["turn"],
                "input_tokens": usage.get("input_tokens"), "cache_read_tokens": usage.get("cache_read_tokens"),
                "cache_write_tokens": usage.get("cache_write_tokens"), "output_tokens": usage.get("output_tokens"),
                "cost_usd": round(c["cost_usd"] or 0, 6),
            }
            if c["status"] == "done" and c["answer"]:
                a = json.loads(c["answer"])
                perm = p["option_perms"][c["topic"]]
                q = t["questions"]
                # Displayed option number (1-based) -> canonical index -> code and text
                cf = perm["counterfactual"][a["counterfactual"] - 1]
                ex = perm["explanation"][a["explanation"] - 1]
                row.update({
                    "causal_attribution": a["confidence"],
                    "counterfactual_code": v["counterfactual_codes"][c["topic"]][cf],
                    "counterfactual_text": q["counterfactual"]["options"][cf],
                    "explanation_code": v["explanation_codes"][c["topic"]][ex],
                    "explanation_text": q["explanation"]["options"][ex],
                    "know": a["know"], "know_label": scales["know"]["options"][a["know"] - 1],
                    "care": a["care"], "care_label": scales["care"]["options"][a["care"] - 1],
                    "change_answers": scales["change_answers"]["options"][a["change_answers"] - 1],
                })
            w.writerow(row)
            n += 1
    print(f"wrote {n} rows to {out}")
    return out
