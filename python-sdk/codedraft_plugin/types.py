"""
Shared data types for the CodeDraft plugin protocol.

All positions are 0-based, UTF-16 code-unit counts (matching the LSP / CodeDraft wire
format). Ranges are [start, end).
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any


# ---------------------------------------------------------------------------
# Positions & ranges
# ---------------------------------------------------------------------------

@dataclass
class Position:
    """0-based line + UTF-16 character offset."""

    line: int
    character: int

    @classmethod
    def from_dict(cls, d: dict[str, Any]) -> "Position":
        return cls(line=d["line"], character=d["character"])

    def to_dict(self) -> dict[str, Any]:
        return {"line": self.line, "character": self.character}


@dataclass
class Range:
    """Half-open [start, end) range."""

    start: Position
    end: Position

    @classmethod
    def from_dict(cls, d: dict[str, Any]) -> "Range":
        return cls(
            start=Position.from_dict(d["start"]),
            end=Position.from_dict(d["end"]),
        )

    def to_dict(self) -> dict[str, Any]:
        return {"start": self.start.to_dict(), "end": self.end.to_dict()}


# ---------------------------------------------------------------------------
# Edit
# ---------------------------------------------------------------------------

@dataclass
class TextEdit:
    """A single replacement edit."""

    range: Range
    new_text: str

    def to_dict(self) -> dict[str, Any]:
        return {"range": self.range.to_dict(), "newText": self.new_text}


# ---------------------------------------------------------------------------
# Results from host requests
# ---------------------------------------------------------------------------

@dataclass
class GetTextResult:
    text: str
    version: int


@dataclass
class ApplyEditResult:
    applied: bool
    """False means the version was stale — re-fetch before retrying."""


@dataclass
class DocumentInfo:
    uri: str
    display_name: str
    syntax_name: str

    @classmethod
    def from_dict(cls, d: dict[str, Any]) -> "DocumentInfo":
        return cls(
            uri=d["uri"],
            display_name=d["displayName"],
            syntax_name=d["syntaxName"],
        )


# ---------------------------------------------------------------------------
# Event payloads (host → plugin notifications)
# ---------------------------------------------------------------------------

@dataclass
class DidChangeTextDocumentParams:
    document_uri: str
    version: int
    changes: list[dict[str, Any]] = field(default_factory=list)


@dataclass
class DidChangeSelectionParams:
    document_uri: str
    selections: list[dict[str, Any]] = field(default_factory=list)


@dataclass
class DidSaveTextDocumentParams:
    document_uri: str
