"""Character-level tokenizer used by the tiny language model."""

from __future__ import annotations

from collections.abc import Iterable, Sequence


class CharTokenizer:
    """Maps individual characters to integer token IDs and back."""

    def __init__(self, chars: str | Iterable[str]) -> None:
        ordered = list(chars)
        if not ordered:
            raise ValueError("vocabulary must not be empty")
        if len(set(ordered)) != len(ordered):
            raise ValueError("vocabulary contains duplicate characters")
        self.chars = ordered
        self.stoi = {char: index for index, char in enumerate(ordered)}
        self.itos = {index: char for index, char in enumerate(ordered)}

    @classmethod
    def from_text(cls, text: str) -> "CharTokenizer":
        if not text:
            raise ValueError("cannot build a tokenizer from empty text")
        return cls(sorted(set(text)))

    @property
    def vocab_size(self) -> int:
        return len(self.chars)

    def encode(self, text: str) -> list[int]:
        try:
            return [self.stoi[char] for char in text]
        except KeyError as exc:
            raise ValueError(f"unknown character {exc.args[0]!r}") from None

    def decode(self, token_ids: Sequence[int] | Iterable[int]) -> str:
        try:
            return "".join(self.itos[int(token)] for token in token_ids)
        except KeyError as exc:
            raise ValueError(f"unknown token ID {exc.args[0]!r}") from None

    def __len__(self) -> int:
        return len(self.chars)
