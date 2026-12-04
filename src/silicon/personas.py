"""Personas, condition assignment, and the run manifest.

Persona sources
- "students" (default, both waves): one persona per kept student in the
  original survey (data/human/students_wave{1,2}_personas.csv, built by
  scripts/clean_student_data.py), keeping that student's own randomized
  wording condition. Persona IDs equal student IDs, so each model's answers
  can be compared with the student it mirrors.
- "marginals": independent draws from the Table 1 marginals of Hill et al.
  (2024), for tests that must not send real students' covariates to an API.
  Loses the correlations between covariates.
"""
from __future__ import annotations

import json
import random
from pathlib import Path

from . import config, prompts

# Table 1 of Hill et al. (2024). Gender shares renormalized to sum to 1;
# "Prefer not to say" gets the residual share.
TABLE1 = {
    1: {"age_mean": 20.1, "age_sd": 3.1, "english": 0.979, "prior_stats": 0.303,
        "gender": {"Female": 0.451, "Male": 0.523, "Non-binary / third gender": 0.020,
                   "Other": 0.003, "Prefer not to say": 0.003}},
    2: {"age_mean": 21.0, "age_sd": 7.6, "english": 0.964, "prior_stats": 0.344,
        "gender": {"Female": 0.467, "Male": 0.505, "Non-binary / third gender": 0.015,
                   "Other": 0.009, "Prefer not to say": 0.004}},
}


def sample_personas_from_marginals(wave: int, n: int, rng: random.Random) -> list[dict]:
    m = TABLE1[wave]
    genders, weights = zip(*m["gender"].items())
    out = []
    for i in range(1, n + 1):
        # Ages are right-skewed with a floor at 18 (all respondents were 18+):
        # draw 18 + half-normal-ish excess, matched to the mean.
        age = 18 + round(abs(rng.gauss(0, (m["age_mean"] - 18) * 1.2533)))
        out.append({
            "persona_id": f"w{wave}_p{i:04d}",
            "wave": wave,
            "age": int(min(age, 65)),
            "gender": rng.choices(genders, weights)[0],
            "english_primary": rng.random() < m["english"],
            "prior_stats": rng.random() < m["prior_stats"],
            "persona_source": "table1_marginals",
        })
    return out


def assign(personas: list[dict], wave: int, rng: random.Random,
           randomize_topic_order: bool = False) -> list[dict]:
    """Complete randomization of the 6 conditions within a wave (equal counts,
    remainder at random), topic order, and option display order per topic.
    Personas that already carry a condition (real students) keep it."""
    conditions = [c["id"] for c in config.vignettes()["conditions"]]
    n = len(personas)
    if all(p.get("condition") for p in personas):
        pool = [p["condition"] for p in personas]
    else:
        pool = conditions * (n // len(conditions)) + rng.sample(conditions, n % len(conditions))
        rng.shuffle(pool)
    topics = sorted(config.wave_config(wave)["topics"], key=lambda t: t["order"])
    rows = []
    for p, cond in zip(personas, pool):
        order = [t["id"] for t in topics]
        if randomize_topic_order:
            rng.shuffle(order)
        perms = {}
        for t in topics:
            q = t["questions"]
            perms[t["id"]] = {
                "counterfactual": prompts.option_permutation(rng, len(q["counterfactual"]["options"])),
                "explanation": prompts.option_permutation(rng, len(q["explanation"]["options"])),
            }
        rows.append({**p, "condition": cond, "topic_order": order, "option_perms": perms})
    return rows


def students_subset(students: list[dict], n: int | None, rng: random.Random) -> list[dict]:
    """All students, or a subset of n balanced across conditions (for pilots)."""
    if n is None or n >= len(students):
        return students
    by_cond: dict[str, list[dict]] = {}
    for s in students:
        by_cond.setdefault(s["condition"], []).append(s)
    k, extra = divmod(n, len(by_cond))
    out = []
    for i, cond in enumerate(sorted(by_cond)):
        out += rng.sample(by_cond[cond], k + (1 if i < extra else 0))
    return sorted(out, key=lambda s: s["persona_id"])


def build_manifest(name: str, n_per_wave: dict[int, int | None], seed: int,
                   randomize_topic_order: bool = False, source: str = "students") -> Path:
    """Write data/manifests/<name>.jsonl: one line per persona-wave.

    n = None with source="students" means every student of that wave."""
    from .students import read_personas
    rng = random.Random(seed)
    rows = []
    for wave, n in n_per_wave.items():
        if source == "students":
            ps = students_subset(read_personas(wave), n, rng)
        else:
            ps = sample_personas_from_marginals(wave, n, rng)
        rows += assign(ps, wave, rng, randomize_topic_order)
    config.MANIFESTS.mkdir(parents=True, exist_ok=True)
    path = config.MANIFESTS / f"{name}.jsonl"
    meta = {"_meta": {"seed": seed, "n_per_wave": n_per_wave, "randomize_topic_order": randomize_topic_order,
                      "source": source, "prompt_version": prompts.prompt_version()}}
    with path.open("w") as f:
        f.write(json.dumps(meta) + "\n")
        for r in rows:
            f.write(json.dumps(r) + "\n")
    return path


def derive_topic_shuffled(base_path: Path, name: str, seed: int) -> Path:
    """Copy a manifest, changing ONLY each persona's topic order (shuffled).

    Personas, conditions and answer-option orders stay identical to the base
    manifest (option orders are stored per topic, so they move with their
    topic), so a run on the result differs from the base run only in topic order.
    """
    base_meta, rows = read_manifest(base_path)
    rng = random.Random(seed)
    out = []
    for r in rows:
        order = list(r["topic_order"])
        rng.shuffle(order)
        out.append({**r, "topic_order": order})
    path = config.MANIFESTS / f"{name}.jsonl"
    meta = {"_meta": {**base_meta, "derived_from": Path(base_path).name, "derivation": "topic order shuffled only",
                      "topic_order_seed": seed, "randomize_topic_order": True,
                      "prompt_version": prompts.prompt_version()}}
    with path.open("w") as f:
        f.write(json.dumps(meta) + "\n")
        for r in out:
            f.write(json.dumps(r) + "\n")
    return path


def read_manifest(path: Path) -> tuple[dict, list[dict]]:
    lines = [json.loads(l) for l in Path(path).read_text().splitlines() if l.strip()]
    return lines[0]["_meta"], lines[1:]
