"""Common request/result types and the adapter interface."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Iterator


@dataclass
class Request:
    custom_id: str            # run|model|wave|persona|turn
    model: dict               # entry from config/models.yaml
    prefix: str               # shared system text (cacheable)
    persona: str              # per-persona system text
    messages: list[dict]      # [{"role": "user"|"assistant", "content": str}, ...]
    schema: dict              # JSON schema for the answer
    cache_key: str            # groups requests that share `prefix`


@dataclass
class Usage:
    input_tokens: int = 0         # uncached input tokens billed at the input price
    cache_read_tokens: int = 0
    cache_write_tokens: int = 0
    output_tokens: int = 0        # includes thinking tokens where the vendor bills them as output
    thinking_tokens: int = 0      # informational (already inside output_tokens)


@dataclass
class Result:
    custom_id: str
    text: str = ""
    stop_reason: str = ""
    model_returned: str = ""
    usage: Usage = field(default_factory=Usage)
    error: str | None = None      # transport/API error after the SDK's own retries
    refused: bool = False
    raw: dict = field(default_factory=dict)


class Adapter:
    vendor = ""

    def call(self, req: Request) -> Result:
        """One synchronous request (Standard mode)."""
        raise NotImplementedError

    def submit_batch(self, reqs: list[Request]) -> str:
        """Submit a batch; return its ID."""
        raise NotImplementedError

    def batch_done(self, batch_id: str) -> bool:
        raise NotImplementedError

    def batch_results(self, batch_id: str) -> Iterator[Result]:
        raise NotImplementedError
