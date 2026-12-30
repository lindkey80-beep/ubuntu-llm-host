"""TinyGPT: a small character-level Transformer written from scratch in NumPy."""

from .model import GPTConfig, TinyGPT
from .optim import AdamW, clip_grad_norm, cosine_lr
from .tokenizer import CharTokenizer

__all__ = [
    "AdamW",
    "CharTokenizer",
    "GPTConfig",
    "TinyGPT",
    "clip_grad_norm",
    "cosine_lr",
]
__version__ = "0.1.0"
