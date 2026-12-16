"""MCP stdio message framing.

The stdio transport sends one UTF-8 JSON-RPC value per newline. This module
only handles framing and JSON decoding; it does not implement the MCP tool
surface.
"""

from __future__ import annotations

import json
from typing import BinaryIO, Iterator


class FrameError(ValueError):
    """A malformed or unsafe stdio frame."""


def encode_message(message: object) -> bytes:
    payload = json.dumps(message, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if b"\n" in payload or b"\r" in payload:
        raise FrameError("JSON message contains an unescaped newline")
    return payload + b"\n"


def decode_messages(stream: BinaryIO, *, max_bytes: int = 8 * 1024 * 1024) -> Iterator[object]:
    """Yield JSON messages until EOF, rejecting unsafe or malformed frames."""
    while True:
        line = stream.readline()
        if line == b"":
            return
        payload = line.rstrip(b"\r\n")
        if len(payload) > max_bytes:
            raise FrameError("JSON line exceeds configured limit")
        try:
            yield json.loads(payload.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise FrameError("payload is not UTF-8 JSON") from exc


def decode_one(data: bytes, *, max_bytes: int = 8 * 1024 * 1024) -> object:
    import io

    messages = decode_messages(io.BytesIO(data), max_bytes=max_bytes)
    try:
        message = next(messages)
    except StopIteration as exc:
        raise FrameError("no message") from exc
    try:
        next(messages)
    except StopIteration:
        return message
    raise FrameError("more than one message")

