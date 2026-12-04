"""Clean the original student surveys (Qualtrics exports) into de-identified
tables that match the model output format.

Input : data/source/msu_survey_data_w1.csv, data/source/msu_survey_data_w2.csv
        (raw exports; gitignored; they contain respondent locations, timestamps
        and, in Wave 2, IP addresses)
Output: data/human/students_wave{1,2}_personas.csv   one row per kept student
        data/human/students_wave{1,2}_responses.csv  one row per student x topic, same
                                                     columns as src/silicon/parse.py output
Both outputs are gitignored. Nothing identifying is carried over: IP address,
location, timestamps, Qualtrics IDs and reCAPTCHA scores are dropped, and
students get new sequential IDs (w1_s0001, w2_s0001, ...). Waves cannot be
linked (the original survey had no cross-wave identifier).

Layouts (checked 2026-12-03)
- Wave 1: numbered columns. Consent = first "Q380"; age Q1_1, gender Q2; 24 topic
  blocks of 6 columns from Q224_1 in survey order Description 3..8, each with
  reading, yoga, study abroad, vaping (confidence, counterfactual, explanation,
  know, care, change answers); birth year Q3_1, prior statistics Q384, English Q5.
  Kept: respondents who chose "I consent..." (664 of 724).
- Wave 2: named columns. consent, age_1, gender; blocks D{3..8}{field}{A..D} with
  fields confidence_1, counterfactual, interpretation, know, care, changeans and
  A..D = supplements, meditation, science fiction, game-based learning;
  yearborn_1, causalclass, statsclass, english. Every row has consent = 1; kept:
  finished responses (473 of 505), the paper's analytic sample.
"""
from __future__ import annotations

import csv
import re
from pathlib import Path

from . import config

SOURCE = {1: config.DATA / "source" / "msu_survey_data_w1.csv",
          2: config.DATA / "source" / "msu_survey_data_w2.csv"}
HUMAN = config.DATA / "human"
SURVEY_YEAR = 2022  # Spring 2022 (Hill et al., Section 3.1)
TOPICS = {1: ["reading", "yoga", "study_abroad", "vaping"],
          2: ["supplements", "meditation", "science_fiction", "game_based_learning"]}
BLOCK_FIELDS = ["confidence", "counterfactual", "explanation", "know", "care", "change_answers"]
W2_FIELDS = ["confidence{L}_1", "counterfactual{L}", "interpretation{L}", "know{L}", "care{L}", "changeans{L}"]


def _norm(s: str) -> str:
    return re.sub(r"\s+", " ", s.replace("’", "'")).strip()


def _lookup(options: list[str]) -> dict[str, int]:
    return {_norm(o): i for i, o in enumerate(options)}


def load_raw(path: Path) -> tuple[list[str], list[list[str]]]:
    rows = list(csv.reader(path.open(newline="", encoding="utf-8-sig")))
    # Rows 2 and 3 of a Qualtrics export are question labels and import IDs.
    return rows[0], [r for r in rows[2:] if r and not r[0].startswith("{")]


def _respondents(wave: int, header: list[str], data: list[list[str]]):
    """Yield (row, demographics, {(condition_index, topic_index): [6 raw answers]}) for kept rows."""
    h = {name: i for i, name in enumerate(header)}  # first occurrence wins for duplicated names
    if wave == 1:
        consent, first = header.index("Q380"), header.index("Q224_1")
        for r in data:
            if not r[consent].startswith("I consent"):
                continue
            demo = {"age": r[h["Q1_1"]], "gender": r[h["Q2"]], "birth": r[h["Q3_1"]],
                    "prior_stats": r[h["Q384"]], "english": r[h["Q5"]]}
            blocks = {(b // 4, b % 4): [r[first + 6 * b + k] for k in range(6)] for b in range(24)}
            yield demo, blocks
    else:
        for r in data:
            if r[h["Finished"]] != "True":
                continue
            demo = {"age": r[h["age_1"]], "gender": r[h["gender"]], "birth": r[h["yearborn_1"]],
                    "prior_stats": r[h["statsclass"]], "english": r[h["english"]],
                    "causal_class": r[h["causalclass"]]}
            blocks = {(D - 3, t): [r[h[f"D{D}" + f.format(L=L)]] for f in W2_FIELDS]
                      for D in range(3, 9) for t, L in enumerate("ABCD")}
            yield demo, blocks


def clean(wave: int, path: Path | None = None) -> dict:
    header, data = load_raw(path or SOURCE[wave])
    v = config.vignettes()
    conditions = [c["id"] for c in v["conditions"]]
    assert [c["survey_block"] for c in v["conditions"]] == [f"Description {i}" for i in range(3, 9)]
    cond_info = {c["id"]: c for c in v["conditions"]}
    scales = v["scales"]
    topics = TOPICS[wave]
    q = {t["id"]: t["questions"] for t in config.wave_config(wave)["topics"]}
    maps = {t: {"counterfactual": _lookup(q[t]["counterfactual"]["options"]),
                "explanation": _lookup(q[t]["explanation"]["options"])} for t in topics}
    scale_maps = {k: _lookup(scales[k]["options"]) for k in ("know", "care", "change_answers")}

    stats = {"wave": wave, "rows": len(data), "kept": 0, "unmapped": [], "age_birthyear_mismatch": 0}
    personas, responses = [], []
    for demo, blocks in _respondents(wave, header, data):
        stats["kept"] += 1
        sid = f"w{wave}_s{stats['kept']:04d}"
        answered = sorted(k for k, vals in blocks.items() if vals[0].strip())
        conds = {conditions[c] for c, _ in answered}
        if len(answered) != 4 or len(conds) != 1:
            raise ValueError(f"{sid}: expected 4 topics in one condition, got {answered}")
        cond = conds.pop()
        age = int(float(demo["age"]))
        birth = demo["birth"].strip()
        mismatch = bool(birth) and abs((SURVEY_YEAR - int(float(birth))) - age) > 1
        stats["age_birthyear_mismatch"] += mismatch
        p = {"persona_id": sid, "wave": wave, "age": age, "gender": demo["gender"],
             "english_primary": demo["english"] == "Yes", "prior_stats": demo["prior_stats"] == "Yes",
             "condition": cond, "age_birthyear_mismatch": int(mismatch), "persona_source": f"msu_wave{wave}"}
        if wave == 2:
            p["causal_class"] = demo["causal_class"] == "Yes"
        for pos, key in enumerate(answered, start=1):
            topic = topics[key[1]]
            vals = dict(zip(BLOCK_FIELDS, blocks[key]))

            def code(kind, table):
                k = _norm(vals[kind])
                if not k:
                    return None
                if k not in table:
                    stats["unmapped"].append((kind, topic, k[:80]))
                    return None
                return table[k]

            cf = code("counterfactual", maps[topic]["counterfactual"])
            ex = code("explanation", maps[topic]["explanation"])
            kn, ca, ch = (code(k, scale_maps[k]) for k in ("know", "care", "change_answers"))
            conf = vals["confidence"].strip()
            responses.append({
                "run_id": f"students_wave{wave}", "model": "students", "vendor": "human",
                "model_returned": "", "prompt_version": "", "status": "done", "attempts": 1, "error": "",
                "wave": wave, "persona_id": sid, "persona_source": p["persona_source"], "age": age,
                "gender": p["gender"], "english_primary": int(p["english_primary"]),
                "prior_stats": int(p["prior_stats"]), "condition": cond,
                "condition_label": cond_info[cond]["label"], "implied_causality": cond_info[cond]["implied_causality"],
                # Topic order was fixed in the original survey (A-D / reading..vaping).
                "topic": topic, "topic_position": pos,
                "causal_attribution": int(round(float(conf))) if conf else None,
                "counterfactual_code": v["counterfactual_codes"][topic][cf] if cf is not None else None,
                "counterfactual_text": q[topic]["counterfactual"]["options"][cf] if cf is not None else None,
                "explanation_code": v["explanation_codes"][topic][ex] if ex is not None else None,
                "explanation_text": q[topic]["explanation"]["options"][ex] if ex is not None else None,
                "know": kn + 1 if kn is not None else None,
                "know_label": scales["know"]["options"][kn] if kn is not None else None,
                "care": ca + 1 if ca is not None else None,
                "care_label": scales["care"]["options"][ca] if ca is not None else None,
                "change_answers": scales["change_answers"]["options"][ch] if ch is not None else None,
                "input_tokens": None, "cache_read_tokens": None, "cache_write_tokens": None,
                "output_tokens": None, "cost_usd": 0,
            })
        personas.append(p)
    stats["personas"], stats["responses"] = personas, responses
    return stats


def write(stats: dict) -> tuple[Path, Path]:
    from .parse import COLUMNS
    HUMAN.mkdir(parents=True, exist_ok=True)
    w = stats["wave"]
    pp, rp = HUMAN / f"students_wave{w}_personas.csv", HUMAN / f"students_wave{w}_responses.csv"
    with pp.open("w", newline="") as f:
        out = csv.DictWriter(f, fieldnames=list(stats["personas"][0].keys()))
        out.writeheader()
        out.writerows(stats["personas"])
    with rp.open("w", newline="") as f:
        out = csv.DictWriter(f, fieldnames=COLUMNS)
        out.writeheader()
        out.writerows(stats["responses"])
    return pp, rp


def read_personas(wave: int = 1) -> list[dict]:
    path = HUMAN / f"students_wave{wave}_personas.csv"
    if not path.exists():
        raise FileNotFoundError(f"{path} not found: run scripts/clean_student_data.py first")
    out = []
    for r in csv.DictReader(path.open()):
        p = {"persona_id": r["persona_id"], "wave": int(r["wave"]), "age": int(r["age"]),
             "gender": r["gender"], "english_primary": r["english_primary"] == "True",
             "prior_stats": r["prior_stats"] == "True", "condition": r["condition"],
             "persona_source": r["persona_source"]}
        if "causal_class" in r:
            p["causal_class"] = r["causal_class"] == "True"
        out.append(p)
    return out
