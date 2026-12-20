"""Provider-agnostic model adapter protocol and offline mock adapter."""

from .base import ModelAdapter
from .mock_adapter import MockAdapter
from .openai_compat import OpenAICompatibleAdapter

__all__ = ["ModelAdapter", "MockAdapter", "OpenAICompatibleAdapter"]
