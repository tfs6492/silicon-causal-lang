"""Cost of one result from its usage and config/models.yaml prices."""
from __future__ import annotations

from .adapters.base import Usage


def cost_usd(usage: Usage, model: dict, batch: bool) -> float:
    p = model["price"]
    # Claude cache writes: 1-hour TTL in batch mode, 5-minute otherwise.
    write_price = p.get("cache_write_1h" if batch else "cache_write_5m", p["input"])
    total = (usage.input_tokens * p["input"]
             + usage.cache_read_tokens * p["cached"]
             + usage.cache_write_tokens * write_price
             + usage.output_tokens * p["output"]) / 1e6
    return total * (0.5 if batch else 1.0)


def estimate_usd(n_requests: int, input_tokens_each: int, model: dict, batch: bool,
                 output_tokens_each: int = 400) -> float:
    """Upper-bound estimate before submitting: no cache discount, generous output."""
    p = model["price"]
    total = n_requests * (input_tokens_each * p["input"] + output_tokens_each * p["output"]) / 1e6
    return total * (0.5 if batch else 1.0)
