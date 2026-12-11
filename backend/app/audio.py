"""Reassembly and validation of uploaded audio.

Watch audio arrives as an ordered list of `onData` ByteArrays. How Garmin
frames those buffers (one continuous OGG stream? a WAV header in the first
buffer only? header size fields left at zero while streaming?) is NOT stated
in the docs and must be established on hardware. This module therefore:

* concatenates chunks in sequence order,
* for WAV, rewrites the RIFF/data size fields to the real lengths, or wraps
  headerless LPCM in a header built from the declared format,
* validates structure, and with ffprobe when it is installed.
"""
from __future__ import annotations

import json
import shutil
import struct
import subprocess
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable, List, Optional

SUPPORTED_SOURCES = {
    # (container, codec)
    ("ogg", "opus"),
    ("wav", "lpcm"),
    ("m4a", "aac"),  # Track B: iPhone companion
}


class AudioValidationError(ValueError):
    pass


def assemble(chunks: Iterable[bytes]) -> bytes:
    return b"".join(chunks)


def build_wav_header(data_len: int, sample_rate: int, channels: int, bits: int = 16) -> bytes:
    byte_rate = sample_rate * channels * bits // 8
    block_align = channels * bits // 8
    return (
        b"RIFF"
        + struct.pack("<I", 36 + data_len)
        + b"WAVE"
        + b"fmt "
        + struct.pack("<IHHIIHH", 16, 1, channels, sample_rate, byte_rate, block_align, bits)
        + b"data"
        + struct.pack("<I", data_len)
    )


def normalize_wav(data: bytes, sample_rate: int, channels: int) -> bytes:
    """Return a well-formed WAV file.

    * Headerless LPCM -> wrapped with a header from the declared format.
    * RIFF with stale/streaming size fields -> sizes rewritten.
    """
    if not data.startswith(b"RIFF"):
        if len(data) % (2 * channels):
            data = data[: len(data) - (len(data) % (2 * channels))]
        return build_wav_header(len(data), sample_rate, channels) + data

    if len(data) < 12 or data[8:12] != b"WAVE":
        raise AudioValidationError("RIFF without WAVE marker")

    buf = bytearray(data)
    pos = 12
    while pos + 8 <= len(buf):
        cid = bytes(buf[pos : pos + 4])
        size = struct.unpack_from("<I", buf, pos + 4)[0]
        if cid == b"data":
            real = len(buf) - (pos + 8)
            struct.pack_into("<I", buf, pos + 4, real)
            struct.pack_into("<I", buf, 4, len(buf) - 8)
            return bytes(buf)
        pos += 8 + size + (size & 1)
    raise AudioValidationError("WAV has no data chunk")


@dataclass
class ValidationResult:
    ok: bool
    container: str
    size_bytes: int
    duration_s: Optional[float] = None
    codec_name: Optional[str] = None
    sample_rate: Optional[int] = None
    channels: Optional[int] = None
    probe: str = "structural"  # structural | ffprobe
    problems: List[str] = field(default_factory=list)

    def as_dict(self) -> dict:
        return {
            "ok": self.ok,
            "container": self.container,
            "size_bytes": self.size_bytes,
            "duration_s": self.duration_s,
            "codec_name": self.codec_name,
            "sample_rate": self.sample_rate,
            "channels": self.channels,
            "probe": self.probe,
            "problems": self.problems,
        }


def structural_check(data: bytes, container: str, sample_rate: int, channels: int) -> ValidationResult:
    res = ValidationResult(ok=True, container=container, size_bytes=len(data))
    if not data:
        res.ok = False
        res.problems.append("empty")
        return res
    if container == "ogg":
        if not data.startswith(b"OggS"):
            res.ok = False
            res.problems.append("missing OggS capture pattern")
        if b"OpusHead" not in data[:512]:
            res.problems.append("OpusHead not found in first page")
    elif container == "wav":
        if not data.startswith(b"RIFF"):
            res.ok = False
            res.problems.append("missing RIFF header")
        else:
            data_len = len(data) - 44
            res.duration_s = round(data_len / (sample_rate * channels * 2), 3)
            res.sample_rate, res.channels, res.codec_name = sample_rate, channels, "pcm_s16le"
    elif container == "m4a":
        if data[4:8] != b"ftyp":
            res.ok = False
            res.problems.append("missing ftyp box")
    return res


def ffprobe_available() -> bool:
    return shutil.which("ffprobe") is not None


def ffprobe(path: Path) -> dict:
    out = subprocess.run(
        [
            "ffprobe", "-v", "error", "-print_format", "json",
            "-show_format", "-show_streams", str(path),
        ],
        capture_output=True,
        timeout=20,
        check=False,
    )
    if out.returncode != 0:
        raise AudioValidationError(f"ffprobe failed: {out.stderr.decode(errors='replace')[:300]}")
    return json.loads(out.stdout)


def ffprobe_decode_errors(path: Path) -> str:
    """Fully decode the file and return any decoder errors (empty = clean)."""
    out = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-f", "null", "-"],
        capture_output=True,
        timeout=60,
        check=False,
    )
    return out.stderr.decode(errors="replace").strip()


def validate(path: Path, container: str, sample_rate: int, channels: int) -> ValidationResult:
    data = path.read_bytes()
    res = structural_check(data, container, sample_rate, channels)
    if not res.ok or not ffprobe_available():
        return res
    res.probe = "ffprobe"
    try:
        info = ffprobe(path)
    except AudioValidationError as exc:
        res.ok = False
        res.problems.append(str(exc))
        return res
    streams = [s for s in info.get("streams", []) if s.get("codec_type") == "audio"]
    if not streams:
        res.ok = False
        res.problems.append("no audio stream")
        return res
    s = streams[0]
    res.codec_name = s.get("codec_name")
    res.sample_rate = int(s["sample_rate"]) if s.get("sample_rate") else None
    res.channels = s.get("channels")
    dur = info.get("format", {}).get("duration") or s.get("duration")
    res.duration_s = round(float(dur), 3) if dur else None
    if shutil.which("ffmpeg"):
        errs = ffprobe_decode_errors(path)
        if errs:
            res.ok = False
            res.problems.append(f"decode errors: {errs[:300]}")
    return res
