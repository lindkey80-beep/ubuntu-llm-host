#!/usr/bin/env python3
"""Train the tiny character-level GPT on a plain-text file."""

from __future__ import annotations

import argparse
import sys
import time
from pathlib import Path

import numpy as np

from tiny_gpt import AdamW, CharTokenizer, GPTConfig, TinyGPT, clip_grad_norm, cosine_lr

PROJECT_DIR = Path(__file__).resolve().parent
DEFAULT_DATA = PROJECT_DIR / "data" / "input.txt"
DEFAULT_OUT = PROJECT_DIR / "checkpoints" / "tiny_gpt.npz"


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Train a tiny character-level Transformer language model from scratch."
    )
    parser.add_argument("--data", type=Path, default=DEFAULT_DATA, help="training text file")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="checkpoint output path")
    parser.add_argument("--steps", type=int, default=3000, help="number of optimizer steps")
    parser.add_argument("--batch-size", type=int, default=24, help="sequences per batch")
    parser.add_argument("--context-length", type=int, default=64, help="tokens per sequence")
    parser.add_argument("--embed-dim", type=int, default=96, help="embedding width")
    parser.add_argument("--heads", type=int, default=4, help="attention heads")
    parser.add_argument("--layers", type=int, default=2, help="Transformer blocks")
    parser.add_argument("--ff-dim", type=int, default=384, help="MLP hidden width")
    parser.add_argument("--lr", type=float, default=3e-3, help="peak learning rate")
    parser.add_argument("--min-lr-ratio", type=float, default=0.03, help="final LR as a fraction of --lr")
    parser.add_argument("--warmup", type=int, default=100, help="linear warmup steps")
    parser.add_argument("--weight-decay", type=float, default=0.01, help="AdamW weight decay")
    parser.add_argument("--grad-clip", type=float, default=1.0, help="global gradient norm clip")
    parser.add_argument("--eval-interval", type=int, default=250, help="steps between evaluations")
    parser.add_argument("--eval-batches", type=int, default=20, help="batches per evaluation")
    parser.add_argument("--log-interval", type=int, default=50, help="steps between progress logs")
    parser.add_argument("--sample-tokens", type=int, default=180, help="sample length after training (0 disables)")
    parser.add_argument("--seed", type=int, default=1337, help="random seed")
    args = parser.parse_args(argv)

    positive_ints = {
        "steps": args.steps,
        "batch_size": args.batch_size,
        "context_length": args.context_length,
        "embed_dim": args.embed_dim,
        "heads": args.heads,
        "layers": args.layers,
        "ff_dim": args.ff_dim,
        "eval_interval": args.eval_interval,
        "eval_batches": args.eval_batches,
    }
    for name, value in positive_ints.items():
        if value < 1:
            parser.error(f"--{name.replace('_', '-')} must be positive")
    if args.lr <= 0:
        parser.error("--lr must be positive")
    if args.warmup < 0:
        parser.error("--warmup must be non-negative")
    for name, value in {
        "weight_decay": args.weight_decay,
        "grad_clip": args.grad_clip,
        "min_lr_ratio": args.min_lr_ratio,
        "log_interval": args.log_interval,
        "sample_tokens": args.sample_tokens,
    }.items():
        if value < 0:
            parser.error(f"--{name.replace('_', '-')} must be non-negative")
    if not 0 < args.min_lr_ratio <= 1:
        parser.error("--min-lr-ratio must be in (0, 1]")
    if args.embed_dim % args.heads != 0:
        parser.error("--embed-dim must be divisible by --heads")
    if not args.data.is_file():
        parser.error(f"data file not found: {args.data}")
    return args


def get_batch(
    data: np.ndarray, batch_size: int, context_length: int, rng: np.random.Generator
) -> tuple[np.ndarray, np.ndarray]:
    starts = rng.integers(0, len(data) - context_length, size=batch_size)
    x = np.stack([data[start : start + context_length] for start in starts])
    y = np.stack([data[start + 1 : start + 1 + context_length] for start in starts])
    return x, y


def estimate_loss(
    model: TinyGPT,
    data: np.ndarray,
    batch_size: int,
    context_length: int,
    eval_batches: int,
    eval_seed: int,
) -> float:
    rng = np.random.default_rng(eval_seed)
    losses = []
    for _ in range(eval_batches):
        x, y = get_batch(data, batch_size, context_length, rng)
        losses.append(model.loss(x, y))
    return float(np.mean(losses))


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    text = args.data.read_text(encoding="utf-8")
    if not text:
        print(f"error: data file is empty: {args.data}", file=sys.stderr)
        return 1

    tokenizer = CharTokenizer.from_text(text)
    data = np.array(tokenizer.encode(text), dtype=np.int64)
    minimum_tokens = 10 * (args.context_length + 2)
    if len(data) < minimum_tokens:
        print(
            f"error: need at least {minimum_tokens} characters so the train/validation split both "
            f"fit a {args.context_length}-token context, got {len(data)}",
            file=sys.stderr,
        )
        return 1

    split = int(len(data) * 0.9)
    train_data, val_data = data[:split], data[split:]
    config = GPTConfig(
        vocab_size=tokenizer.vocab_size,
        context_length=args.context_length,
        embedding_dim=args.embed_dim,
        num_heads=args.heads,
        num_layers=args.layers,
        ff_dim=args.ff_dim,
    )
    model = TinyGPT(config, seed=args.seed)
    optimizer = AdamW(model.params, lr=args.lr, weight_decay=args.weight_decay)
    rng = np.random.default_rng(args.seed + 1)
    min_lr = args.lr * args.min_lr_ratio
    eval_seed = args.seed + 2

    print(
        f"TinyGPT | {model.num_parameters():,} parameters | vocab {tokenizer.vocab_size} | "
        f"{len(train_data):,} train chars | {len(val_data):,} val chars",
        flush=True,
    )
    print(
        f"config: layers={config.num_layers} dim={config.embedding_dim} heads={config.num_heads} "
        f"ff={config.ff_dim} context={config.context_length} | batch={args.batch_size} steps={args.steps}",
        flush=True,
    )

    tokens_per_step = args.batch_size * args.context_length
    best_val = float("inf")
    train_start = time.perf_counter()
    log_time = train_start
    logged_step = 0

    for step in range(args.steps):
        lr = cosine_lr(step, args.steps, args.lr, min_lr, args.warmup)
        x, y = get_batch(train_data, args.batch_size, args.context_length, rng)
        loss, grads = model.loss_and_grads(x, y)
        clip_grad_norm(grads, args.grad_clip)
        optimizer.step(grads, lr=lr)

        completed = step + 1
        is_last = completed == args.steps
        should_log = (
            args.log_interval > 0
            and (completed == 1 or completed % args.log_interval == 0 or is_last)
        )
        if should_log:
            now = time.perf_counter()
            elapsed = max(now - log_time, 1e-9)
            tokens_per_second = (completed - logged_step) * tokens_per_step / elapsed
            print(
                f"step {completed:5d}/{args.steps} | loss {loss:.4f} | lr {lr:.2e} | "
                f"{tokens_per_second:,.0f} tok/s",
                flush=True,
            )
            log_time = now
            logged_step = completed

        if completed % args.eval_interval == 0 or is_last:
            train_loss = estimate_loss(
                model, train_data, args.batch_size, args.context_length, args.eval_batches, eval_seed
            )
            val_loss = estimate_loss(
                model, val_data, args.batch_size, args.context_length, args.eval_batches, eval_seed
            )
            marker = ""
            if val_loss < best_val:
                best_val = val_loss
                model.save(args.out, "".join(tokenizer.chars))
                marker = "  *saved*"
            print(
                f"eval  {completed:5d}/{args.steps} | train {train_loss:.4f} | val {val_loss:.4f} | "
                f"best val {best_val:.4f}{marker}",
                flush=True,
            )

    elapsed_total = time.perf_counter() - train_start
    print(
        f"\nBest checkpoint: {args.out} (val loss {best_val:.4f}, {elapsed_total:.1f}s total)",
        flush=True,
    )

    if args.sample_tokens > 0:
        prompt = "ROMEO:\n"
        prompt_ids = [tokenizer.stoi[char] for char in prompt if char in tokenizer.stoi]
        if not prompt_ids:
            prompt_ids = [0]
        sample = model.generate(
            prompt_ids,
            args.sample_tokens,
            temperature=0.8,
            top_k=40,
            rng=np.random.default_rng(args.seed + 3),
        )
        print("\nSample:\n" + "-" * 60)
        print(tokenizer.decode(sample))
        print("-" * 60)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
