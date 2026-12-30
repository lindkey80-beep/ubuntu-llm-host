#!/usr/bin/env python3
"""Generate text with a trained TinyGPT checkpoint."""

from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

import numpy as np

from tiny_gpt import CharTokenizer, TinyGPT

PROJECT_DIR = Path(__file__).resolve().parent
DEFAULT_CHECKPOINT = PROJECT_DIR / "checkpoints" / "tiny_gpt.npz"

INTERACTIVE_HELP = """\
Prompts are sent to the model as-is. Use \\n for a newline, e.g. JULIET:\\n
A blank line starts from a newline character.

Commands:
  :help              show this help
  :settings          show current generation settings
  :temp <x>          set sampling temperature (0 = greedy)
  :tokens <n>        set number of characters to generate
  :topk <k>          keep only the top k characters (0 = off)
  :seed <n>          reset the random seed
  :quit              exit
"""


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Sample text from a trained TinyGPT model.")
    parser.add_argument("--checkpoint", type=Path, default=DEFAULT_CHECKPOINT, help="model checkpoint")
    parser.add_argument("--prompt", default="ROMEO:\n", help="text to continue (one-shot mode)")
    parser.add_argument("--tokens", type=int, default=300, help="number of new characters to generate")
    parser.add_argument("--temperature", type=float, default=0.8, help="sampling temperature (0 = greedy)")
    parser.add_argument("--top-k", type=int, default=40, help="keep only the top K tokens (0 disables)")
    parser.add_argument("--seed", type=int, default=7, help="random seed")
    parser.add_argument(
        "-i",
        "--interactive",
        action="store_true",
        help="start an interactive prompt-and-generate session",
    )
    args = parser.parse_args(argv)

    if args.tokens < 0:
        parser.error("--tokens must be non-negative")
    if args.temperature < 0 or not math.isfinite(args.temperature):
        parser.error("--temperature must be a non-negative finite number")
    if args.top_k < 0:
        parser.error("--top-k must be non-negative")
    if not args.checkpoint.is_file():
        parser.error(f"checkpoint not found: {args.checkpoint} (run train.py first)")
    return args


def unknown_characters(text: str, tokenizer: CharTokenizer) -> list[str]:
    return sorted({char for char in text if char not in tokenizer.stoi})


def generate_text(
    model: TinyGPT,
    tokenizer: CharTokenizer,
    prompt: str,
    tokens: int,
    temperature: float,
    top_k: int | None,
    rng: np.random.Generator,
) -> str:
    prompt_ids = tokenizer.encode(prompt)
    output_ids = model.generate(
        prompt_ids,
        tokens,
        temperature=temperature,
        top_k=top_k,
        rng=rng,
    )
    return tokenizer.decode(output_ids)


def run_interactive(
    model: TinyGPT, tokenizer: CharTokenizer, args: argparse.Namespace
) -> int:
    tokens = args.tokens
    temperature = args.temperature
    top_k = None if args.top_k == 0 else args.top_k
    seed = args.seed
    rng = np.random.default_rng(seed)

    print("TinyGPT interactive mode")
    print(
        f"settings: tokens={tokens} temperature={temperature} "
        f"top_k={'off' if top_k is None else top_k} seed={seed}"
    )
    print("Type a prompt and press Enter. Use \\n for a newline, e.g. JULIET:\\n")
    print("Type :help for commands or :quit to exit.\n")

    while True:
        try:
            raw = input("prompt> ")
        except (EOFError, KeyboardInterrupt):
            print()
            return 0

        stripped = raw.strip()
        if stripped.startswith(":"):
            parts = stripped.split()
            command = parts[0].lower()
            argument = parts[1] if len(parts) == 2 else None

            if command in (":quit", ":exit", ":q"):
                return 0
            if command == ":help":
                print(INTERACTIVE_HELP)
                continue
            if command == ":settings":
                print(
                    f"tokens={tokens} temperature={temperature} "
                    f"top_k={'off' if top_k is None else top_k} seed={seed}"
                )
                continue
            if command in (":temp", ":temperature"):
                try:
                    if argument is None:
                        raise ValueError
                    value = float(argument)
                    if value < 0 or not math.isfinite(value):
                        raise ValueError
                except ValueError:
                    print("error: usage is :temp <non-negative number>")
                    continue
                temperature = value
                print(f"temperature = {temperature}")
                continue
            if command == ":tokens":
                try:
                    if argument is None:
                        raise ValueError
                    value = int(argument)
                    if value < 0:
                        raise ValueError
                except ValueError:
                    print("error: usage is :tokens <non-negative integer>")
                    continue
                tokens = value
                print(f"tokens = {tokens}")
                continue
            if command in (":topk", ":top-k"):
                try:
                    if argument is None:
                        raise ValueError
                    value = int(argument)
                    if value < 0:
                        raise ValueError
                except ValueError:
                    print("error: usage is :topk <non-negative integer> (0 disables)")
                    continue
                top_k = None if value == 0 else value
                print(f"top_k = {'off' if top_k is None else top_k}")
                continue
            if command == ":seed":
                try:
                    if argument is None:
                        raise ValueError
                    value = int(argument)
                    if value < 0:
                        raise ValueError
                except ValueError:
                    print("error: usage is :seed <non-negative integer>")
                    continue
                seed = value
                rng = np.random.default_rng(seed)
                print(f"seed = {seed}")
                continue
            print(f"unknown command {command!r}; type :help for a list of commands")
            continue

        if stripped:
            prompt = raw.replace("\\n", "\n")
        else:
            prompt = "\n" if "\n" in tokenizer.stoi else tokenizer.chars[0]

        unknown = unknown_characters(prompt, tokenizer)
        if unknown:
            print(
                "error: prompt contains characters outside the model's vocabulary: "
                + " ".join(repr(char) for char in unknown)
            )
            continue

        try:
            text = generate_text(
                model, tokenizer, prompt, tokens, temperature, top_k, rng
            )
        except KeyboardInterrupt:
            print("\n[generation cancelled]")
            continue
        print(text)
        if not text.endswith("\n"):
            print()
        print()


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    model, chars = TinyGPT.load(args.checkpoint)
    tokenizer = CharTokenizer(chars)

    if args.interactive:
        return run_interactive(model, tokenizer, args)

    prompt = args.prompt
    if not prompt:
        prompt = "\n" if "\n" in tokenizer.stoi else tokenizer.chars[0]
    unknown = unknown_characters(prompt, tokenizer)
    if unknown:
        print(
            "error: prompt contains characters outside the model's vocabulary: "
            + " ".join(repr(char) for char in unknown),
            file=sys.stderr,
        )
        return 1

    top_k = None if args.top_k == 0 else args.top_k
    text = generate_text(
        model,
        tokenizer,
        prompt,
        args.tokens,
        args.temperature,
        top_k,
        np.random.default_rng(args.seed),
    )
    sys.stdout.write(text)
    if not text.endswith("\n"):
        sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
