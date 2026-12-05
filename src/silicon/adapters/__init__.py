from .base import Adapter, Request, Result, Usage


def get_adapter(vendor: str) -> Adapter:
    if vendor == "anthropic":
        from .anthropic_adapter import AnthropicAdapter
        return AnthropicAdapter()
    if vendor == "gemini":
        from .gemini_adapter import GeminiAdapter
        return GeminiAdapter()
    if vendor == "mistral":
        from .mistral_adapter import MistralAdapter
        return MistralAdapter()
    if vendor == "local":
        from .local_adapter import LocalAdapter
        return LocalAdapter()
    raise ValueError(f"unknown vendor {vendor!r}")


__all__ = ["Adapter", "Request", "Result", "Usage", "get_adapter"]
