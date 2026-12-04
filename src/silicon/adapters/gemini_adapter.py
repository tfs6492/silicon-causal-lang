"""Google Gemini: generate_content and inline Batch mode."""
from __future__ import annotations

from typing import Iterator

from google import genai
from google.genai import errors, types

from .. import config
from .base import Adapter, Request, Result, Usage

# Without a timeout a request Google never answers blocks a run forever (seen 2026-12-03).
REQUEST_TIMEOUT_MS = 120_000

REFUSAL_REASONS = {"SAFETY", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "RECITATION"}


class GeminiAdapter(Adapter):
    vendor = "gemini"

    def __init__(self):
        config.require_key("GEMINI_API_KEY")
        self.client = genai.Client(
            http_options=types.HttpOptions(timeout=REQUEST_TIMEOUT_MS,
                                         retry_options=types.HttpRetryOptions(attempts=5)))

    @staticmethod
    def _contents(req: Request) -> list[types.Content]:
        return [types.Content(role="model" if m["role"] == "assistant" else "user",
                              parts=[types.Part(text=m["content"])])
                for m in req.messages]

    @staticmethod
    def _config(req: Request) -> types.GenerateContentConfig:
        # No temperature: deprecated and ignored on Gemini 3.x; vendor defaults for all models.
        return types.GenerateContentConfig(
            system_instruction=req.prefix + "\n\n" + req.persona,
            response_mime_type="application/json",
            response_json_schema=req.schema,
            thinking_config=types.ThinkingConfig(thinking_level=req.model["thinking"]),
            max_output_tokens=req.model["max_tokens"],
        )

    @staticmethod
    def _to_result(custom_id: str, resp: types.GenerateContentResponse) -> Result:
        u = resp.usage_metadata
        prompt = (u.prompt_token_count or 0) if u else 0
        cached = (u.cached_content_token_count or 0) if u else 0
        thoughts = (u.thoughts_token_count or 0) if u else 0
        cand = resp.candidates[0] if resp.candidates else None
        reason = cand.finish_reason.name if cand and cand.finish_reason else ""
        if not cand and resp.prompt_feedback and resp.prompt_feedback.block_reason:
            reason = str(resp.prompt_feedback.block_reason)
        try:
            text = resp.text or ""
        except ValueError:
            text = ""
        return Result(
            custom_id=custom_id, text=text, stop_reason=reason,
            model_returned=resp.model_version or "",
            refused=reason in REFUSAL_REASONS or (not cand and bool(reason)),
            # Gemini bills thinking at the output price: count it as output.
            usage=Usage(input_tokens=prompt - cached, cache_read_tokens=cached,
                        output_tokens=((u.candidates_token_count or 0) if u else 0) + thoughts,
                        thinking_tokens=thoughts),
            raw=resp.model_dump(mode="json", exclude_none=True))

    def call(self, req: Request) -> Result:
        try:
            resp = self.client.models.generate_content(
                model=req.model["model_id"], contents=self._contents(req), config=self._config(req))
        except errors.APIError as e:
            return Result(custom_id=req.custom_id, error=f"{e.code}: {e.message}")
        except Exception as e:  # timeouts and connection errors after the SDK's retries
            return Result(custom_id=req.custom_id, error=f"{type(e).__name__}: {str(e)[:200]}")
        return self._to_result(req.custom_id, resp)

    def submit_batch(self, reqs: list[Request]) -> str:
        src = [types.InlinedRequest(contents=self._contents(r), config=self._config(r),
                                    metadata={"custom_id": r.custom_id}) for r in reqs]
        job = self.client.batches.create(model=reqs[0].model["model_id"], src=src)
        return job.name

    def batch_done(self, batch_id: str) -> bool:
        state = self.client.batches.get(name=batch_id).state.name
        return state in {"JOB_STATE_SUCCEEDED", "JOB_STATE_FAILED", "JOB_STATE_CANCELLED",
                         "JOB_STATE_EXPIRED", "JOB_STATE_PARTIALLY_SUCCEEDED"}

    def batch_results(self, batch_id: str) -> Iterator[Result]:
        job = self.client.batches.get(name=batch_id)
        responses = (job.dest.inlined_responses or []) if job.dest else []
        for item in responses:
            cid = (item.metadata or {}).get("custom_id", "")
            if item.error:
                yield Result(custom_id=cid, error=f"batch error: {item.error}")
            else:
                yield self._to_result(cid, item.response)
