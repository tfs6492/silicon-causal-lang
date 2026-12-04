"""Mistral (incl. GLM and DeepSeek hosted by Mistral): chat completions and Batch API."""
from __future__ import annotations

import json
from typing import Iterator

from mistralai.client import Mistral, errors, models
from mistralai.client.utils import BackoffStrategy, RetryConfig

from .. import config
from .base import Adapter, Request, Result, Usage

RETRY = RetryConfig("backoff", BackoffStrategy(1_000, 60_000, 2.0, 600_000), True)


class MistralAdapter(Adapter):
    vendor = "mistral"

    def __init__(self):
        self.client = Mistral(api_key=config.require_key("MISTRAL_API_KEY"), retry_config=RETRY,
                              timeout_ms=120_000)

    @staticmethod
    def _messages(req: Request) -> list[dict]:
        return [{"role": "system", "content": req.prefix + "\n\n" + req.persona}, *req.messages]

    @staticmethod
    def _extra(req: Request) -> dict:
        extra = {"prompt_cache_key": req.cache_key}
        if req.model.get("thinking"):
            extra["reasoning_effort"] = req.model["thinking"]
        return extra

    @staticmethod
    def _usage(u) -> Usage:
        if u is None:
            return Usage()
        get = (lambda o, k: o.get(k) if isinstance(o, dict) else getattr(o, k, None))
        details = get(u, "prompt_tokens_details")
        cached = (get(details, "cached_tokens") or 0) if details else 0
        prompt = get(u, "prompt_tokens") or 0
        return Usage(input_tokens=prompt - cached, cache_read_tokens=cached,
                     output_tokens=get(u, "completion_tokens") or 0)

    def call(self, req: Request) -> Result:
        try:
            resp = self.client.chat.complete(
                model=req.model["model_id"], messages=self._messages(req),
                max_tokens=req.model["max_tokens"],
                response_format=models.ResponseFormat(
                    type="json_schema",
                    json_schema=models.JSONSchema(name="answer", schema_definition=req.schema, strict=True)),
                **self._extra(req))
        except (errors.SDKError, errors.HTTPValidationError, errors.NoResponseError,
                errors.ResponseValidationError) as e:
            return Result(custom_id=req.custom_id, error=f"{type(e).__name__}: {str(e)[:300]}")
        except Exception as e:  # timeouts and connection errors after the SDK's retries
            return Result(custom_id=req.custom_id, error=f"{type(e).__name__}: {str(e)[:300]}")
        choice = resp.choices[0]
        content = choice.message.content
        if isinstance(content, list):  # chunked content: keep text parts only
            content = "".join(getattr(c, "text", "") for c in content)
        return Result(custom_id=req.custom_id, text=content or "",
                      stop_reason=str(choice.finish_reason), model_returned=resp.model,
                      usage=self._usage(resp.usage), raw=resp.model_dump(mode="json"))

    def submit_batch(self, reqs: list[Request]) -> str:
        body = lambda r: {
            "messages": self._messages(r), "max_tokens": r.model["max_tokens"],
            "response_format": {"type": "json_schema",
                                "json_schema": {"name": "answer", "schema": r.schema, "strict": True}},
            **self._extra(r)}
        job = self.client.batch.jobs.create(
            endpoint="/v1/chat/completions", model=reqs[0].model["model_id"],
            requests=[{"custom_id": r.custom_id, "body": body(r)} for r in reqs])
        return job.id

    def batch_done(self, batch_id: str) -> bool:
        status = str(self.client.batch.jobs.get(job_id=batch_id).status)
        return any(s in status for s in ("SUCCESS", "FAILED", "TIMEOUT_EXCEEDED", "CANCELLED"))

    def batch_results(self, batch_id: str) -> Iterator[Result]:
        job = self.client.batch.jobs.get(job_id=batch_id)
        for file_id, is_error in ((job.output_file, False), (job.error_file, True)):
            if not file_id:
                continue
            for line in self.client.files.download(file_id=file_id).text.splitlines():
                if not line.strip():
                    continue
                rec = json.loads(line)
                cid = rec.get("custom_id", "")
                resp = rec.get("response") or {}
                body = resp.get("body") or {}
                if is_error or rec.get("error") or resp.get("status_code", 200) >= 400:
                    yield Result(custom_id=cid, error=f"batch error: {rec.get('error') or body}"[:500])
                    continue
                choice = body["choices"][0]
                yield Result(custom_id=cid, text=choice["message"].get("content") or "",
                             stop_reason=str(choice.get("finish_reason")),
                             model_returned=body.get("model", ""), usage=self._usage(body.get("usage")),
                             raw=body)
