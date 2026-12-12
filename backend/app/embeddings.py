"""Search by meaning for synced thoughts (ADR 0022).

OpenAI `text-embedding-3-small` (POST /v1/embeddings, `dimensions` supported on -3 models),
cut to 512 dimensions. The docs don't say vectors are unit length, so they are normalised
here and a dot product is the cosine. Only thoughts the person chose to sync are embedded,
lazily at search time, in bounded batches. Vectors are stored per thought with a hash of the
text they were made from, so an edited thought (an answer arrived) is embedded again."""
from __future__ import annotations

import hashlib
import logging
import re
from typing import Optional, Protocol, Sequence

import httpx
import numpy as np

log = logging.getLogger("agentflow.embeddings")
DIMS = 512
BATCH = 128
MAX_CHARS = 6000          # well under the 8192-token input limit


class Embedder(Protocol):
    name: str

    def embed(self, texts: Sequence[str]) -> np.ndarray: ...


def normalise(m: np.ndarray) -> np.ndarray:
    n = np.linalg.norm(m, axis=1, keepdims=True)
    n[n == 0] = 1.0
    return (m / n).astype(np.float32)


class OpenAIEmbedder:
    URL = "https://api.openai.com/v1/embeddings"

    def __init__(self, api_key: str, model: str = "text-embedding-3-small") -> None:
        self.api_key, self.model, self.name = api_key, model, model

    def embed(self, texts: Sequence[str]) -> np.ndarray:
        r = httpx.post(self.URL, timeout=20, headers={"Authorization": f"Bearer {self.api_key}"},
                       json={"model": self.model, "input": [t[:MAX_CHARS] for t in texts], "dimensions": DIMS})
        if r.status_code != 200:
            raise RuntimeError(f"embeddings HTTP {r.status_code}")
        data = sorted(r.json()["data"], key=lambda d: d["index"])
        return normalise(np.array([d["embedding"] for d in data], dtype=np.float32))


class MockEmbedder:
    """Tests only: words hashed into buckets, with a few synonyms sharing a bucket."""
    name = "mock"
    SAME = {"run": "running", "jog": "running", "tempo": "running", "pace": "running", "marathon": "running",
            "dentist": "health", "doctor": "health", "milk": "grocery", "groceries": "grocery", "eggs": "grocery"}

    def embed(self, texts: Sequence[str]) -> np.ndarray:
        out = np.zeros((len(texts), DIMS), dtype=np.float32)
        for i, t in enumerate(texts):
            for w in re.findall(r"[a-z]+", t.lower()):
                w = self.SAME.get(w.rstrip("s"), self.SAME.get(w, w))
                out[i, int(hashlib.md5(w.encode()).hexdigest(), 16) % DIMS] += 1.0
        return normalise(out)


def make_embedder(kind: str, api_key: str) -> Optional[Embedder]:
    if kind == "openai" and api_key:
        return OpenAIEmbedder(api_key)
    if kind == "mock":
        return MockEmbedder()
    return None


def source_text(text: str, result: Optional[str]) -> str:
    return text if not result else f"{text}\n\nAnswer: {result}"


def text_hash(s: str) -> str:
    return hashlib.sha256(s.encode("utf-8")).hexdigest()


def to_blob(v: np.ndarray) -> bytes:
    return v.astype(np.float32).tobytes()


def from_blob(b: bytes) -> np.ndarray:
    return np.frombuffer(b, dtype=np.float32)
