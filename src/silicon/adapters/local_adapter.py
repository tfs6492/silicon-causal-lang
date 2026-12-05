"""Local model served through an OpenAI-compatible endpoint (LM Studio or llama-server).

Sampling: like every other adapter, this sends NO sampling parameters (no temperature,
top_p, top_k, min_p, seed), so the server's own defaults apply. This matches the
"vendor default sampling" rule in planning-docs/backend_plan.md section 7. The effective
server defaults should be written down in the methods; see scripts/local_server.ps1.

Thinking: Qwen-family chat templates reason by default. `thinking: disabled` in
config/models.yaml sends reasoning_effort="none" (LM Studio). Any reasoning the
server still returns is kept in the raw log (reasoning_content) and counted in
Usage.thinking_tokens when the server reports it.
"""
from __future__ import annotations

import os
from typing import Iterator

from .base import Adapter, Request, Result, Usage


class LocalAdapter(Adapter):
    vendor = "local"

    def __init__(self):
        from openai import OpenAI
        self.client = OpenAI(base_url=os.environ.get("LOCAL_BASE_URL", "http://localhost:1234/v1"),
                             api_key=os.environ.get("LOCAL_API_KEY", "local"),
                             timeout=float(os.environ.get("LOCAL_TIMEOUT_S", "600")), max_retries=2)

    @staticmethod
    def _messages(req: Request) -> list[dict]:
        return [{"role": "system", "content": req.prefix + "\n\n" + req.persona}, *req.messages]

    @staticmethod
    def _extra_body(req: Request) -> dict:
        body: dict = {}
        if req.model.get("thinking") == "disabled":
            # LM Studio ignores chat_template_kwargs.enable_thinking (tested 2026-12-05: the
            # model still reasoned); reasoning_effort="none" is what turns reasoning off.
            body["reasoning_effort"] = "none"
        return body

    @staticmethod
    def _usage(u) -> Usage:
        if u is None:
            return Usage()
        details = getattr(u, "prompt_tokens_details", None)
        cached = (getattr(details, "cached_tokens", 0) or 0) if details else 0
        cdet = getattr(u, "completion_tokens_details", None)
        thinking = (getattr(cdet, "reasoning_tokens", 0) or 0) if cdet else 0
        return Usage(input_tokens=(u.prompt_tokens or 0) - cached, cache_read_tokens=cached,
                     output_tokens=u.completion_tokens or 0, thinking_tokens=thinking)

    def call(self, req: Request) -> Result:
        try:
            resp = self.client.chat.completions.create(
                model=req.model["model_id"], messages=self._messages(req),
                max_tokens=req.model["max_tokens"],
                response_format={"type": "json_schema",
                                 "json_schema": {"name": "answer", "schema": req.schema, "strict": True}},
                extra_body=self._extra_body(req))
        except Exception as e:  # connection errors, timeouts and API errors after the SDK's retries
            return Result(custom_id=req.custom_id, error=f"{type(e).__name__}: {str(e)[:300]}")
        choice = resp.choices[0]
        return Result(custom_id=req.custom_id, text=choice.message.content or "",
                      stop_reason=str(choice.finish_reason), model_returned=resp.model or "",
                      usage=self._usage(resp.usage), raw=resp.model_dump(mode="json"))

    def submit_batch(self, reqs: list[Request]) -> str:
        raise NotImplementedError("the local model runs in sync mode only (no batch API)")

    def batch_done(self, batch_id: str) -> bool:
        raise NotImplementedError

    def batch_results(self, batch_id: str) -> Iterator[Result]:
        raise NotImplementedError
