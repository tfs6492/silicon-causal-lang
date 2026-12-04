"""Anthropic Claude: Messages API and Message Batches API."""
from __future__ import annotations

from typing import Iterator

import anthropic
from anthropic.types.message_create_params import MessageCreateParamsNonStreaming
from anthropic.types.messages.batch_create_params import Request as BatchRequest

from .. import config
from .base import Adapter, Request, Result, Usage


class AnthropicAdapter(Adapter):
    vendor = "anthropic"

    def __init__(self):
        config.require_key("ANTHROPIC_API_KEY")
        self.client = anthropic.Anthropic(max_retries=4, timeout=120.0)  # seconds; default is 10 min

    def _params(self, req: Request, batch: bool) -> dict:
        # 1-hour cache for batches (requests are spread over time), 5-minute otherwise.
        cache = {"type": "ephemeral", "ttl": "1h"} if batch else {"type": "ephemeral"}
        return dict(
            model=req.model["model_id"],
            max_tokens=req.model["max_tokens"],
            system=[
                {"type": "text", "text": req.prefix, "cache_control": cache},
                {"type": "text", "text": req.persona},
            ],
            messages=req.messages,
            thinking={"type": req.model["thinking"]},
            output_config={"format": {"type": "json_schema", "schema": req.schema}},
        )

    @staticmethod
    def _to_result(custom_id: str, msg) -> Result:
        u = msg.usage
        text = "".join(b.text for b in msg.content if b.type == "text")
        return Result(
            custom_id=custom_id, text=text, stop_reason=msg.stop_reason or "",
            model_returned=msg.model, refused=msg.stop_reason == "refusal",
            usage=Usage(input_tokens=u.input_tokens,
                        cache_read_tokens=u.cache_read_input_tokens or 0,
                        cache_write_tokens=u.cache_creation_input_tokens or 0,
                        output_tokens=u.output_tokens),
            raw=msg.model_dump(mode="json"))

    def call(self, req: Request) -> Result:
        try:
            msg = self.client.messages.create(**self._params(req, batch=False))
        except anthropic.APIStatusError as e:
            return Result(custom_id=req.custom_id, error=f"{e.status_code}: {e.message}")
        except anthropic.APIConnectionError as e:
            return Result(custom_id=req.custom_id, error=f"connection: {e}")
        return self._to_result(req.custom_id, msg)

    def submit_batch(self, reqs: list[Request]) -> str:
        batch = self.client.messages.batches.create(requests=[
            BatchRequest(custom_id=_safe_id(r.custom_id),
                         params=MessageCreateParamsNonStreaming(**self._params(r, batch=True)))
            for r in reqs])
        return batch.id

    def batch_done(self, batch_id: str) -> bool:
        return self.client.messages.batches.retrieve(batch_id).processing_status == "ended"

    def batch_results(self, batch_id: str) -> Iterator[Result]:
        for item in self.client.messages.batches.results(batch_id):
            cid = _unsafe_id(item.custom_id)
            if item.result.type == "succeeded":
                yield self._to_result(cid, item.result.message)
            else:
                err = getattr(item.result, "error", None)
                yield Result(custom_id=cid, error=f"batch {item.result.type}: {err}")


# Batch custom_id allows only [a-zA-Z0-9_-]{1,64}.
def _safe_id(cid: str) -> str:
    return cid.replace("|", "__").replace(".", "-")


def _unsafe_id(cid: str) -> str:
    return cid.replace("__", "|")
