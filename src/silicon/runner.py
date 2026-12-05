"""Run a manifest through one or more models, turn by turn.

Design
- One SQLite file per run (data/state/<run_id>.sqlite) holds one row per
  request: custom_id = run|model|wave|persona|turn, status pending -> submitted
  -> done | failed | blocked, attempts, batch_id, the reply, cost.
- A shared ledger (data/state/spend_ledger.sqlite) records every billed result
  across all runs; the budget guard sums it per vendor against
  config/models.yaml budgets_usd and refuses to submit work that could cross the cap.
- Raw request metadata + full responses are appended to
  data/raw/<run_id>/<model>.jsonl.gz and never rewritten.
- Turn k of a conversation needs the reply to turn k-1, so each model runs
  turn 1 for all personas, then turn 2, ... In batch mode each turn is one batch.
- Restarting with the same run_id resumes: finished rows are skipped, and rows
  waiting on a submitted batch are collected from that batch, not resubmitted.
"""
from __future__ import annotations

import gzip
import json
import sqlite3
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import asdict
from pathlib import Path

from . import config, pricing, prompts
from .adapters import Request, Result, get_adapter

MAX_ATTEMPTS = 3          # first try + 2 retries for content-level failures
POLL_SECONDS = 30
QUOTA_WAIT = 120          # seconds to wait after a quota refusal on batch submission
QUOTA_RETRIES = 30        # i.e. keep trying for about an hour
SYNC_CHUNK = 50           # budget is re-checked between chunks in sync mode


class BudgetExceeded(RuntimeError):
    pass


def _connect(path: Path) -> sqlite3.Connection:
    path.parent.mkdir(parents=True, exist_ok=True)
    # Several runner processes may share one run database (e.g. one per model) and
    # all share the spend ledger: wait up to 60 s for a lock instead of failing.
    con = sqlite3.connect(path, check_same_thread=False, isolation_level=None, timeout=60)
    con.execute("PRAGMA busy_timeout=60000")
    con.execute("PRAGMA journal_mode=WAL")
    return con


class Ledger:
    def __init__(self):
        self.con = _connect(config.STATE / "spend_ledger.sqlite")
        self.con.execute("""CREATE TABLE IF NOT EXISTS spend (
            custom_id TEXT PRIMARY KEY, run_id TEXT, vendor TEXT, model TEXT,
            batch INTEGER, usd REAL, ts REAL)""")
        self.lock = threading.Lock()

    def add(self, custom_id, run_id, vendor, model, batch, usd):
        with self.lock:
            # One row per billed attempt: suffix the attempt time so retries are all counted.
            self.con.execute("INSERT INTO spend VALUES (?,?,?,?,?,?,?)",
                             (f"{custom_id}@{time.time():.6f}", run_id, vendor, model, int(batch), usd, time.time()))

    def spent(self, vendor: str) -> float:
        return self.con.execute("SELECT COALESCE(SUM(usd),0) FROM spend WHERE vendor=?", (vendor,)).fetchone()[0]


class Run:
    def __init__(self, run_id: str, manifest_path: Path, waves=(1, 2), limit: int | None = None):
        self.run_id = run_id
        self.meta, rows = _read_manifest(manifest_path)
        rows = [r for r in rows if r["wave"] in waves]
        if limit:  # first `limit` personas of each wave
            rows = [r for w in waves for r in [x for x in rows if x["wave"] == w][:limit]]
        self.rows = {r["persona_id"]: r for r in rows}
        self.version = prompts.prompt_version()
        if self.meta.get("prompt_version") and self.meta["prompt_version"] != self.version:
            print(f"NOTE: manifest was built with prompt version {self.meta['prompt_version']}; "
                  f"current templates are {self.version}. Rows record the current version.")
        self.con = _connect(config.STATE / f"{run_id}.sqlite")
        self.con.execute("""CREATE TABLE IF NOT EXISTS calls (
            custom_id TEXT PRIMARY KEY, run_id TEXT, model TEXT, vendor TEXT, wave INTEGER,
            persona_id TEXT, turn INTEGER, topic TEXT, status TEXT, attempts INTEGER DEFAULT 0,
            batch_id TEXT, error TEXT, text TEXT, answer TEXT, stop_reason TEXT, model_returned TEXT,
            usage TEXT, cost_usd REAL DEFAULT 0, prompt_version TEXT, mode TEXT, updated REAL)""")
        self.con.execute("""CREATE TABLE IF NOT EXISTS run_meta (key TEXT PRIMARY KEY, value TEXT)""")
        self.con.execute("INSERT OR REPLACE INTO run_meta VALUES ('manifest', ?)",
                         (Path(manifest_path).as_posix(),))  # forward slashes on every OS
        self.ledger = Ledger()
        self.lock = threading.Lock()

    # ------------------------------------------------------------ helpers
    @staticmethod
    def cid(model_key, wave, persona_id, turn, run_id):
        return f"{run_id}|{model_key}|{wave}|{persona_id}|{turn}"

    def _row(self, custom_id):
        cur = self.con.execute("SELECT * FROM calls WHERE custom_id=?", (custom_id,))
        r = cur.fetchone()
        return dict(zip([d[0] for d in cur.description], r)) if r else None

    def _ensure_rows(self, model: dict, turn: int):
        for p in self.rows.values():
            topic = p["topic_order"][turn - 1]
            self.con.execute(
                """INSERT OR IGNORE INTO calls (custom_id, run_id, model, vendor, wave, persona_id, turn,
                   topic, status, prompt_version, updated) VALUES (?,?,?,?,?,?,?,?, 'pending', ?, ?)""",
                (self.cid(model["key"], p["wave"], p["persona_id"], turn, self.run_id), self.run_id,
                 model["key"], model["vendor"], p["wave"], p["persona_id"], turn, topic, self.version, time.time()))

    def _history(self, model_key: str, p: dict, upto_turn: int) -> list[dict] | None:
        """Messages for turns 1..upto_turn; None if an earlier turn has no valid reply."""
        msgs = []
        for k in range(1, upto_turn + 1):
            topic = p["topic_order"][k - 1]
            msgs.append({"role": "user", "content": prompts.user_turn(
                p["wave"], topic, p["condition"], k, p["option_perms"][topic])})
            if k < upto_turn:
                prev = self._row(self.cid(model_key, p["wave"], p["persona_id"], k, self.run_id))
                if not prev or prev["status"] != "done":
                    return None
                msgs.append({"role": "assistant", "content": prev["text"]})
        return msgs

    def _request(self, model: dict, p: dict, turn: int) -> Request | None:
        msgs = self._history(model["key"], p, turn)
        if msgs is None:
            return None
        return Request(custom_id=self.cid(model["key"], p["wave"], p["persona_id"], turn, self.run_id),
                       model=model, prefix=prompts.prefix(p["wave"]), persona=prompts.persona_block(p),
                       messages=msgs, schema=prompts.answer_schema(),
                       cache_key=f"w{p['wave']}-{self.version}")

    def _log_raw(self, model_key: str, req: Request | None, res: Result, mode: str):
        d = config.RAW / self.run_id
        d.mkdir(parents=True, exist_ok=True)
        rec = {"ts": time.time(), "custom_id": res.custom_id, "mode": mode, "prompt_version": self.version,
               "n_messages": len(req.messages) if req else None, "result": asdict(res)}
        with self.lock, gzip.open(d / f"{model_key}.jsonl.gz", "at") as f:
            f.write(json.dumps(rec) + "\n")

    def _record(self, model: dict, res: Result, mode: str, req: Request | None = None):
        batch = mode == "batch"
        usd = pricing.cost_usd(res.usage, model, batch) if not res.error else 0.0
        if usd:
            self.ledger.add(res.custom_id, self.run_id, model["vendor"], model["key"], batch, usd)
        self._log_raw(model["key"], req, res, mode)
        row = self._row(res.custom_id)
        attempts = (row["attempts"] or 0) + 1
        if res.error:
            answer, problem = None, f"error: {res.error}"
        elif res.refused:
            answer, problem = None, f"refused: {res.stop_reason}"
        else:
            answer, problem = prompts.validate_answer(res.text)
        if answer is not None:
            status = "done"
        else:
            status = "failed" if attempts >= MAX_ATTEMPTS else "pending"
        with self.lock:
            self.con.execute(
                """UPDATE calls SET status=?, attempts=?, error=?, text=?, answer=?, stop_reason=?,
                   model_returned=?, usage=?, cost_usd=cost_usd+?, mode=?, batch_id=NULL, updated=?
                   WHERE custom_id=?""",
                (status, attempts, problem, res.text, json.dumps(answer) if answer else None, res.stop_reason,
                 res.model_returned, json.dumps(asdict(res.usage)), usd, mode, time.time(), res.custom_id))

    def _check_budget(self, model: dict, reqs: list[Request], batch: bool):
        vendor = model["vendor"]
        cap = config.models_config()["budgets_usd"][vendor]
        avg_in = sum(sum(len(m["content"]) for m in r.messages) + len(r.prefix) + len(r.persona)
                     for r in reqs) / max(len(reqs), 1) / 3.0   # ~3 characters per token, conservative
        est = pricing.estimate_usd(len(reqs), int(avg_in), model, batch,
                                   output_tokens_each=model.get("est_output_tokens", 100))
        spent = self.ledger.spent(vendor)
        if spent + est > cap:
            raise BudgetExceeded(
                f"{vendor}: spent ${spent:.2f} + next submission up to ${est:.2f} would exceed the "
                f"${cap:.2f} cap in config/models.yaml. Raise the cap deliberately to continue.")
        return est

    # ------------------------------------------------------------ execution
    def run_model(self, model_key: str, mode: str = "sync"):
        model = config.model(model_key)
        adapter = get_adapter(model["vendor"])
        print(f"\n== {model_key} ({mode}) run={self.run_id} prompt={self.version}")
        for turn in range(1, 5):
            self._ensure_rows(model, turn)
            while True:
                if mode == "batch":
                    self._collect_open_batches(adapter, model, turn)
                todo = self.con.execute(
                    "SELECT custom_id, persona_id FROM calls WHERE model=? AND turn=? AND run_id=? AND status='pending'",
                    (model_key, turn, self.run_id)).fetchall()
                todo = [pid for _, pid in todo if pid in self.rows]
                if not todo:
                    break
                reqs, blocked = [], []
                for pid in todo:
                    r = self._request(model, self.rows[pid], turn)
                    (reqs.append(r) if r else blocked.append(pid))
                for pid in blocked:  # an earlier turn failed: this conversation can't continue
                    self.con.execute("UPDATE calls SET status='blocked', error='earlier turn failed' "
                                     "WHERE custom_id=?", (self.cid(model_key, self.rows[pid]["wave"], pid, turn, self.run_id),))
                if not reqs:
                    break
                if mode == "batch":
                    # Large turns go out as successive smaller batches (Gemini caps the
                    # tokens in active batches; one full turn-4 batch exceeds it).
                    size = config.models_config().get("batch_max_requests", {}).get(model["vendor"], len(reqs))
                    for i in range(0, len(reqs), size):
                        self._submit_batch(adapter, model, reqs[i:i + size])
                else:
                    self._run_sync(adapter, model, reqs)
            self._report(model_key, turn)

    def _run_sync(self, adapter, model, reqs):
        workers = config.models_config()["concurrency"][model["vendor"]]
        for i in range(0, len(reqs), SYNC_CHUNK):
            chunk = reqs[i:i + SYNC_CHUNK]
            self._check_budget(model, chunk, batch=False)
            # Save each result as soon as it arrives, so one slow request can't hold back the others.
            with ThreadPoolExecutor(max_workers=workers) as pool:
                futures = {pool.submit(adapter.call, req): req for req in chunk}
                for fut in as_completed(futures):
                    req = futures[fut]
                    try:
                        res = fut.result()
                    except Exception as e:  # an adapter bug must not kill the run
                        res = Result(custom_id=req.custom_id, error=f"{type(e).__name__}: {str(e)[:200]}")
                    self._record(model, res, "sync", req)

    def _submit_batch(self, adapter, model, reqs):
        self._check_budget(model, reqs, batch=True)
        for attempt in range(QUOTA_RETRIES + 1):
            try:
                batch_id = adapter.submit_batch(reqs)
                break
            except Exception as e:  # quota refusals: wait for capacity instead of stopping
                quota = any(k in str(e) for k in ("429", "RESOURCE_EXHAUSTED", "rate_limit"))
                if not quota or attempt == QUOTA_RETRIES:
                    raise
                print(f"   quota refusal ({str(e)[:80]}...); retrying in {QUOTA_WAIT}s "
                      f"[{attempt + 1}/{QUOTA_RETRIES}]")
                time.sleep(QUOTA_WAIT)
        print(f"   submitted batch {batch_id} ({len(reqs)} requests)")
        self.con.executemany("UPDATE calls SET status='submitted', batch_id=?, updated=? WHERE custom_id=?",
                             [(batch_id, time.time(), r.custom_id) for r in reqs])
        self._collect_open_batches(adapter, model, None)

    def _collect_open_batches(self, adapter, model, turn):
        open_ids = [b for (b,) in self.con.execute(
            "SELECT DISTINCT batch_id FROM calls WHERE model=? AND run_id=? AND status='submitted'",
            (model["key"], self.run_id)).fetchall() if b]
        for batch_id in open_ids:
            while not adapter.batch_done(batch_id):
                print(f"   waiting for batch {batch_id} ...")
                time.sleep(POLL_SECONDS)
            seen = set()
            for res in adapter.batch_results(batch_id):
                if self._row(res.custom_id):
                    self._record(model, res, "batch")
                    seen.add(res.custom_id)
            # Anything the batch didn't return goes back to pending (counts as an attempt).
            for (cid,) in self.con.execute("SELECT custom_id FROM calls WHERE batch_id=? AND status='submitted'",
                                           (batch_id,)).fetchall():
                if cid not in seen:
                    self._record(model, Result(custom_id=cid, error="missing from batch results"), "batch")

    def _report(self, model_key, turn):
        counts = dict(self.con.execute(
            "SELECT status, COUNT(*) FROM calls WHERE model=? AND turn=? AND run_id=? GROUP BY status",
            (model_key, turn, self.run_id)).fetchall())
        cost = self.con.execute("SELECT COALESCE(SUM(cost_usd),0) FROM calls WHERE model=? AND run_id=?",
                                (model_key, self.run_id)).fetchone()[0]
        print(f"   turn {turn}: {counts}  | run cost so far ${cost:.4f}")


def _read_manifest(path: Path):
    from .personas import read_manifest
    return read_manifest(path)
