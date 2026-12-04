"""Render the survey as a system prompt plus one user turn per topic.

Layout (stable content first, so vendors can cache the prefix):
  system = shared instructions + wave block   <- identical for every persona in a wave
         + persona block                      <- per persona
  user turn k = study k's vignette (assigned condition) + its six questions
  assistant turn k = the model's JSON answer (appended before turn k+1)
"""
from __future__ import annotations

import hashlib
import json
import random

from . import config

QUESTION_KEYS = ["confidence", "counterfactual", "explanation", "know", "care", "change_answers"]


def _template(name: str) -> str:
    return (config.CONFIG / "prompts" / name).read_text().strip()


def prefix(wave: int) -> str:
    """Shared, cacheable part of the system prompt for one wave."""
    return _template("shared.txt") + "\n\n" + _template(f"wave{wave}.txt")


def persona_block(p: dict) -> str:
    gender_phrase = {
        "Male": "male", "Female": "female",
        "Non-binary / third gender": "non-binary", "Other": "a gender not listed here",
        "Prefer not to say": "a gender you prefer not to share",
    }[p["gender"]]
    english = ("English is your primary language." if p["english_primary"]
               else "English is not your primary language.")
    prior = ("You have taken a statistics class before this one." if p["prior_stats"]
             else "You have not taken a statistics class before this one.")
    # Asked only in Wave 2: a previous course in causal inference, econometrics or program evaluation.
    causal = ""
    if "causal_class" in p:
        causal = (" You have previously taken a course on causal inference, econometrics, or program evaluation."
                  if p["causal_class"] else
                  " You have not taken a course on causal inference, econometrics, or program evaluation.")
    return _template("persona.txt").format(
        age=p["age"], gender_phrase=gender_phrase, english_sentence=english,
        prior_stats_sentence=prior, causal_class_sentence=causal).strip()


def option_permutation(rng: random.Random, n: int) -> list[int]:
    """Display order of a multiple-choice question (Qualtrics randomized it)."""
    order = list(range(n))
    rng.shuffle(order)
    return order


def topic(wave: int, topic_id: str) -> dict:
    for t in config.wave_config(wave)["topics"]:
        if t["id"] == topic_id:
            return t
    raise KeyError(topic_id)


def user_turn(wave: int, topic_id: str, condition: str, position: int, perms: dict) -> str:
    """Text of one survey page: vignette + six numbered questions.

    perms maps "counterfactual"/"explanation" to the display order of their
    canonical options (list of canonical indices).
    """
    t = topic(wave, topic_id)
    q = t["questions"]
    scales = config.vignettes()["scales"]
    lines = [f"Study {position} of 4", "", t["vignettes"][condition].strip(), ""]

    lo, hi = q["confidence"]["labels"]
    lines += [f"1. {q['confidence']['text'].strip()}",
              f"   Slider from 0 ({lo}) to 100 ({hi}).", ""]

    def mc(num: int, key: str, options: list[str], order: list[int] | None = None):
        order = order if order is not None else list(range(len(options)))
        lines.append(f"{num}. {q[key]['text'].strip()}")
        for shown, canonical in enumerate(order, start=1):
            lines.append(f"   {shown}. {options[canonical]}")
        lines.append("")

    mc(2, "counterfactual", q["counterfactual"]["options"], perms["counterfactual"])
    mc(3, "explanation", q["explanation"]["options"], perms["explanation"])
    mc(4, "know", scales["know"]["options"])
    mc(5, "care", scales["care"]["options"])
    mc(6, "change_answers", scales["change_answers"]["options"])
    return "\n".join(lines).rstrip()


def answer_schema() -> dict:
    """JSON schema for one page's answer (numbers as displayed)."""
    return {
        "type": "object",
        "properties": {
            "confidence": {"type": "integer", "description": "0 to 100"},
            "counterfactual": {"type": "integer", "enum": [1, 2, 3, 4]},
            "explanation": {"type": "integer", "enum": [1, 2, 3, 4]},
            "know": {"type": "integer", "enum": [1, 2, 3, 4, 5]},
            "care": {"type": "integer", "enum": [1, 2, 3, 4, 5]},
            "change_answers": {"type": "integer", "enum": [1, 2]},
        },
        "required": QUESTION_KEYS,
        "additionalProperties": False,
    }


def validate_answer(text: str) -> tuple[dict | None, str | None]:
    """Parse and range-check a reply. Returns (answer, error)."""
    try:
        start, end = text.index("{"), text.rindex("}") + 1
        a = json.loads(text[start:end])
    except (ValueError, json.JSONDecodeError):
        return None, "unparseable"
    limits = {"confidence": (0, 100), "counterfactual": (1, 4), "explanation": (1, 4),
              "know": (1, 5), "care": (1, 5), "change_answers": (1, 2)}
    for k, (lo, hi) in limits.items():
        v = a.get(k)
        if isinstance(v, float) and v.is_integer():
            v = int(v)
        if not isinstance(v, int) or isinstance(v, bool) or not lo <= v <= hi:
            return None, f"out_of_range:{k}"
        a[k] = v
    return {k: a[k] for k in limits}, None


def prompt_version() -> str:
    """Hash of the rendered text the models see (not of config comments or analysis codes)."""
    h = hashlib.sha256()
    h.update(_template("persona.txt").encode())
    h.update(json.dumps(answer_schema(), sort_keys=True).encode())
    for w in config.vignettes()["waves"]:
        wave = w["wave"]
        h.update(prefix(wave).encode())
        for t in w["topics"]:
            identity = {k: list(range(len(t["questions"][k]["options"]))) for k in ("counterfactual", "explanation")}
            for cond in t["vignettes"]:
                h.update(user_turn(wave, t["id"], cond, t["order"], identity).encode())
    return h.hexdigest()[:10]
