"""Speech-to-text providers behind one interface.

`MockTranscriber` is for automated tests only. Its output is labelled so it
can never be mistaken for a real transcription in validation records.
"""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Optional, Protocol

import httpx

MIME = {"ogg": "audio/ogg", "wav": "audio/wav", "m4a": "audio/mp4"}


@dataclass
class TranscriptionResult:
    text: str
    provider: str
    model: str
    language: Optional[str] = None
    is_mock: bool = False


class TranscriptionError(RuntimeError):
    pass


class Transcriber(Protocol):
    def transcribe(self, path: Path, container: str, prompt: Optional[str] = None,
                   keywords: Optional[list[str]] = None) -> TranscriptionResult: ...


def clean_keywords(words: list[str]) -> list[str]:
    """gpt-transcribe `keywords`: one line each, no '<', '>', CR or LF (OpenAI reference)."""
    out = []
    for w in words:
        w = " ".join(str(w).split()).replace("<", "").replace(">", "")
        if w and w not in out:
            out.append(w[:40])
    return out[:50]


def vocabulary_prompt(words: list[str]) -> Optional[str]:
    """Spelling hints for names and terms (OpenAI: "Use a prompt to improve recognition of
    names, acronyms ... or recording-specific vocabulary")."""
    return ("Vocabulary: " + ", ".join(words))[:600] if words else None


class MockTranscriber:
    def __init__(self, text: str = "[MOCK] transcription placeholder") -> None:
        self.text = text
        self.calls = 0

    def transcribe(self, path: Path, container: str, prompt: Optional[str] = None,
                   keywords: Optional[list[str]] = None) -> TranscriptionResult:
        self.calls += 1
        self.last_prompt = prompt
        self.last_keywords = keywords
        return TranscriptionResult(text=self.text, provider="mock", model="mock", is_mock=True)


class WhisperTranscriber:
    """OpenAI audio transcription endpoint. The API key never leaves the server."""

    URL = "https://api.openai.com/v1/audio/transcriptions"

    def __init__(self, api_key: str, model: str = "gpt-transcribe", timeout_s: float = 60.0) -> None:
        if not api_key:
            raise TranscriptionError("OPENAI_API_KEY is not set")
        self.api_key = api_key
        self.model = model
        self.timeout_s = timeout_s

    def transcribe(self, path: Path, container: str, prompt: Optional[str] = None,
                   keywords: Optional[list[str]] = None) -> TranscriptionResult:
        data: dict = {"model": self.model, "response_format": "json"}
        if self.model.startswith("gpt-transcribe") and keywords:
            # gpt-transcribe takes the word list as `keywords` (form field keywords[]). Checked
            # live 2026-12-12: names spelled exactly, where a "Vocabulary:" prompt missed one.
            data["keywords[]"] = clean_keywords(keywords)
        elif prompt:
            data["prompt"] = prompt   # older models (gpt-4o-mini-transcribe, retired 2027-02-26)
        with path.open("rb") as fh:
            files = {"file": (f"audio.{container}", fh, MIME.get(container, "application/octet-stream"))}
            try:
                resp = httpx.post(
                    self.URL,
                    headers={"Authorization": f"Bearer {self.api_key}"},
                    data=data,
                    files=files,
                    timeout=self.timeout_s,
                )
            except httpx.HTTPError as exc:
                raise TranscriptionError(f"transport error: {exc.__class__.__name__}") from exc
        if resp.status_code != 200:
            raise TranscriptionError(f"provider returned {resp.status_code}: {resp.text[:200]}")
        body = resp.json()
        langs = body.get("languages") or []        # gpt-transcribe: [{"code": "en"}]
        language = body.get("language") or (langs[0].get("code") if langs and isinstance(langs[0], dict) else None)
        return TranscriptionResult(text=body.get("text", ""), provider="openai", model=self.model, language=language)


def make_transcriber(kind: str, api_key: str, model: str) -> Transcriber:
    if kind == "mock":
        return MockTranscriber()
    if kind == "whisper":
        return WhisperTranscriber(api_key=api_key, model=model)
    raise ValueError(f"unknown transcriber: {kind}")
