"""Smoke test: one survey page on every model, plus a full 4-turn conversation
(one Wave 1 and one Wave 2 persona) on the cheapest model of each vendor.

    .venv/bin/python scripts/smoke_test.py [--models key1,key2] [--full key1,key2]

Costs well under $0.10 in total. Writes a report to data/smoke/.
"""
from __future__ import annotations

import argparse
import json
import random
import sys
import time
from dataclasses import asdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from silicon import config, personas, pricing, prompts  # noqa: E402
from silicon.adapters import Request, get_adapter  # noqa: E402

ALL = [m["key"] for m in config.models_config()["models"]]
FULL_DEFAULT = ["haiku-5-5", "gemini-3-1-flash-lite", "mistral-small-4"]


def conversation(adapter, model: dict, row: dict, turns: int, tag: str) -> list[dict]:
    wave = row["wave"]
    messages, out = [], []
    for k, topic_id in enumerate(row["topic_order"][:turns], start=1):
        messages.append({"role": "user", "content": prompts.user_turn(
            wave, topic_id, row["condition"], k, row["option_perms"][topic_id])})
        req = Request(custom_id=f"smoke|{model['key']}|{wave}|{row['persona_id']}|{k}", model=model,
                      prefix=prompts.prefix(wave), persona=prompts.persona_block(row),
                      messages=list(messages), schema=prompts.answer_schema(),
                      cache_key=f"w{wave}-{prompts.prompt_version()}")
        t0 = time.time()
        res = adapter.call(req)
        answer, problem = (None, res.error) if res.error else prompts.validate_answer(res.text)
        out.append({"model": model["key"], "test": tag, "wave": wave, "turn": k, "topic": topic_id,
                    "condition": row["condition"], "seconds": round(time.time() - t0, 1),
                    "ok": answer is not None, "problem": problem, "refused": res.refused,
                    "stop_reason": res.stop_reason, "model_returned": res.model_returned,
                    "text": res.text[:300], "usage": asdict(res.usage),
                    "cost_usd": round(pricing.cost_usd(res.usage, model, batch=False), 6)})
        print(f"  {model['key']:<22} {tag:<5} w{wave} turn {k}: "
              f"{'OK ' + json.dumps(answer) if answer else 'FAIL ' + str(problem)}  "
              f"[in {res.usage.input_tokens} / cache r{res.usage.cache_read_tokens} "
              f"w{res.usage.cache_write_tokens} / out {res.usage.output_tokens} "
              f"(think {res.usage.thinking_tokens})]")
        if answer is None:
            break
        messages.append({"role": "assistant", "content": res.text})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", default=",".join(ALL))
    ap.add_argument("--full", default=",".join(FULL_DEFAULT))
    args = ap.parse_args()

    rng = random.Random(20261201)
    rows = []
    for wave in (1, 2):
        rows += personas.assign(personas.sample_personas_from_marginals(wave, 1, rng), wave, rng)

    report, adapters = [], {}
    for key in args.models.split(","):
        model = config.model(key)
        adapters.setdefault(model["vendor"], get_adapter(model["vendor"]))
        report += conversation(adapters[model["vendor"]], model, rows[0], 1, "page")
    for key in args.full.split(","):
        model = config.model(key)
        for row in rows:
            report += conversation(adapters.setdefault(model["vendor"], get_adapter(model["vendor"])),
                                   model, row, 4, "full")

    out = config.DATA / "smoke"
    out.mkdir(parents=True, exist_ok=True)
    path = out / f"smoke_{time.strftime('%Y%m%d_%H%M%S')}.json"
    path.write_text(json.dumps({"prompt_version": prompts.prompt_version(), "results": report}, indent=2))
    ok = sum(r["ok"] for r in report)
    print(f"\n{ok}/{len(report)} pages OK; total cost ${sum(r['cost_usd'] for r in report):.4f}; report: {path}")


if __name__ == "__main__":
    main()
