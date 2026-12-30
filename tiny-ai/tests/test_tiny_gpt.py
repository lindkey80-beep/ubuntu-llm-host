"""Unit tests for TinyGPT. Run with: python -m unittest discover -s tests -v"""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np

PROJECT_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT_DIR))

from tiny_gpt import (  # noqa: E402
    AdamW,
    CharTokenizer,
    GPTConfig,
    TinyGPT,
    clip_grad_norm,
    cosine_lr,
)


def tiny_config(vocab_size: int = 7) -> GPTConfig:
    return GPTConfig(
        vocab_size=vocab_size,
        context_length=6,
        embedding_dim=8,
        num_heads=2,
        num_layers=2,
        ff_dim=12,
    )


class TokenizerTests(unittest.TestCase):
    def test_round_trip_and_sorted_vocabulary(self) -> None:
        tokenizer = CharTokenizer.from_text("banana\nsplit")
        self.assertEqual("".join(tokenizer.chars), "\nabilnpst")
        text = "banana\nsplit"
        self.assertEqual(tokenizer.decode(tokenizer.encode(text)), text)
        self.assertEqual(tokenizer.vocab_size, len(tokenizer))

    def test_custom_order_is_preserved(self) -> None:
        tokenizer = CharTokenizer("cab")
        self.assertEqual(tokenizer.encode("cab"), [0, 1, 2])
        self.assertEqual(tokenizer.decode([2, 1, 0]), "bac")

    def test_invalid_inputs(self) -> None:
        with self.assertRaises(ValueError):
            CharTokenizer("")
        with self.assertRaises(ValueError):
            CharTokenizer("aab")
        with self.assertRaises(ValueError):
            CharTokenizer.from_text("")
        tokenizer = CharTokenizer.from_text("abc")
        with self.assertRaises(ValueError):
            tokenizer.encode("abz")
        with self.assertRaises(ValueError):
            tokenizer.decode([0, 9])


class ModelTests(unittest.TestCase):
    def test_forward_shape_and_initial_loss(self) -> None:
        config = tiny_config()
        model = TinyGPT(config, seed=1)
        x = np.array([[1, 2, 3, 4], [4, 3, 2, 1]], dtype=np.int64)
        y = np.array([[2, 3, 4, 5], [3, 2, 1, 0]], dtype=np.int64)
        logits, _ = model.forward(x)
        self.assertEqual(logits.shape, (2, 4, config.vocab_size))
        self.assertTrue(np.all(np.isfinite(logits)))
        loss = model.loss(x, y)
        # A freshly initialized model should be close to uniform guessing: ln(vocab_size).
        self.assertAlmostEqual(loss, float(np.log(config.vocab_size)), delta=0.5)
        self.assertEqual(model.num_parameters(), sum(p.size for p in model.params.values()))

    def test_context_length_is_causal_and_enforced(self) -> None:
        config = tiny_config()
        model = TinyGPT(config, seed=2)
        x1 = np.array([[1, 2, 3, 4, 5]], dtype=np.int64)
        x2 = np.array([[1, 2, 3, 4, 6]], dtype=np.int64)
        logits1, _ = model.forward(x1)
        logits2, _ = model.forward(x2)
        # Positions 0..3 cannot see the final token, so their logits must be identical.
        np.testing.assert_allclose(logits1[0, :4], logits2[0, :4], rtol=0, atol=1e-6)

        too_long = np.zeros((1, config.context_length + 1), dtype=np.int64)
        with self.assertRaises(ValueError):
            model.forward(too_long)
        with self.assertRaises(ValueError):
            model.forward(np.zeros(4, dtype=np.int64))

    def test_gradients_match_finite_differences(self) -> None:
        config = GPTConfig(
            vocab_size=5,
            context_length=4,
            embedding_dim=8,
            num_heads=2,
            num_layers=2,
            ff_dim=12,
        )
        model = TinyGPT(config, seed=42, dtype=np.float64)
        rng = np.random.default_rng(0)
        x = rng.integers(0, config.vocab_size, size=(2, 4))
        y = rng.integers(0, config.vocab_size, size=(2, 4))
        _, grads = model.loss_and_grads(x, y)
        self.assertEqual(set(grads), set(model.params))

        eps = 1e-6
        for name, param in model.params.items():
            self.assertEqual(grads[name].shape, param.shape)
            flat = param.reshape(-1)
            indices = sorted({0, flat.size // 2, flat.size - 1})
            for index in indices:
                original = flat[index]
                flat[index] = original + eps
                loss_plus = model.loss(x, y)
                flat[index] = original - eps
                loss_minus = model.loss(x, y)
                flat[index] = original
                numeric = (loss_plus - loss_minus) / (2.0 * eps)
                analytic = grads[name].reshape(-1)[index]
                self.assertTrue(
                    np.isclose(numeric, analytic, rtol=1e-4, atol=1e-7),
                    msg=f"{name}[{index}]: numeric={numeric}, analytic={analytic}",
                )

    def test_training_step_reduces_loss_on_fixed_batch(self) -> None:
        config = GPTConfig(
            vocab_size=6,
            context_length=8,
            embedding_dim=16,
            num_heads=2,
            num_layers=1,
            ff_dim=24,
        )
        model = TinyGPT(config, seed=3)
        rng = np.random.default_rng(4)
        x = rng.integers(0, config.vocab_size, size=(4, 8))
        y = rng.integers(0, config.vocab_size, size=(4, 8))
        optimizer = AdamW(model.params, lr=1e-2, weight_decay=0.0)
        initial_loss = model.loss(x, y)
        for _ in range(60):
            _, grads = model.loss_and_grads(x, y)
            clip_grad_norm(grads, 1.0)
            optimizer.step(grads)
        final_loss = model.loss(x, y)
        self.assertLess(final_loss, initial_loss * 0.75)

    def test_generate_shapes_prefix_and_determinism(self) -> None:
        config = tiny_config()
        model = TinyGPT(config, seed=5)
        prompt = [1, 2, 3, 4, 5, 6, 0]  # Longer than context_length; should be cropped internally.
        out1 = model.generate(prompt, 10, temperature=0)
        out2 = model.generate(prompt, 10, temperature=0)
        self.assertEqual(len(out1), len(prompt) + 10)
        self.assertEqual(out1[: len(prompt)], prompt)
        self.assertEqual(out1, out2)
        self.assertTrue(all(0 <= token < config.vocab_size for token in out1))

        sampled1 = model.generate(prompt, 12, temperature=1.0, top_k=3, rng=np.random.default_rng(9))
        sampled2 = model.generate(prompt, 12, temperature=1.0, top_k=3, rng=np.random.default_rng(9))
        self.assertEqual(sampled1, sampled2)

        self.assertEqual(model.generate(prompt, 0, temperature=0.5), prompt)
        with self.assertRaises(ValueError):
            model.generate([], 3)
        with self.assertRaises(ValueError):
            model.generate([999], 3)
        with self.assertRaises(ValueError):
            model.generate(prompt, -1)
        with self.assertRaises(ValueError):
            model.generate(prompt, 3, top_k=0)

    def test_save_load_round_trip(self) -> None:
        config = tiny_config()
        model = TinyGPT(config, seed=6)
        chars = "\nabcdef"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "nested" / "model.npz"
            model.save(path, chars)
            self.assertTrue(path.is_file())
            loaded, loaded_chars = TinyGPT.load(path)
        self.assertEqual(loaded_chars, chars)
        self.assertEqual(loaded.config, config)
        for name, param in model.params.items():
            np.testing.assert_array_equal(loaded.params[name], param)
        x = np.array([[1, 2, 3, 4]], dtype=np.int64)
        np.testing.assert_array_equal(loaded.forward(x)[0], model.forward(x)[0])


class OptimizerTests(unittest.TestCase):
    def test_cosine_schedule_warmup_and_decay(self) -> None:
        self.assertAlmostEqual(cosine_lr(0, 100, 1.0, 0.1, 10), 0.1)
        self.assertAlmostEqual(cosine_lr(9, 100, 1.0, 0.1, 10), 1.0)
        self.assertAlmostEqual(cosine_lr(55, 100, 1.0, 0.1, 10), 0.55)
        self.assertAlmostEqual(cosine_lr(100, 100, 1.0, 0.1, 10), 0.1)

    def test_clip_grad_norm(self) -> None:
        grads = {"a": np.array([3.0, 4.0]), "b": np.array([0.0])}
        norm = clip_grad_norm(grads, max_norm=1.0)
        self.assertAlmostEqual(norm, 5.0)
        new_norm = float(np.sqrt(sum(np.sum(g**2) for g in grads.values())))
        self.assertAlmostEqual(new_norm, 1.0, places=5)

        small = {"a": np.array([0.3, 0.4])}
        self.assertAlmostEqual(clip_grad_norm(small, max_norm=10.0), 0.5)
        np.testing.assert_allclose(small["a"], [0.3, 0.4])

    def test_adamw_updates_and_weight_decay(self) -> None:
        params = {"w": np.array([[1.0, -1.0]]), "b": np.array([0.0])}
        optimizer = AdamW(params, lr=0.1, weight_decay=0.5)
        grads = {"w": np.array([[1.0, 0.0]]), "b": np.array([0.0])}
        optimizer.step(grads)
        # The matrix parameter moves down and is decayed; the 1D bias is not decayed.
        self.assertLess(params["w"][0, 0], 0.9)
        self.assertGreater(params["w"][0, 1], -1.0)
        self.assertEqual(params["b"][0], 0.0)
        self.assertEqual(optimizer.step_count, 1)


class CliIntegrationTests(unittest.TestCase):
    def test_train_then_generate_on_small_corpus(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            data_path = tmp_path / "corpus.txt"
            data_path.write_text("hello world\n" * 20, encoding="utf-8")
            checkpoint = tmp_path / "model.npz"

            train = subprocess.run(
                [
                    sys.executable,
                    str(PROJECT_DIR / "train.py"),
                    "--data", str(data_path),
                    "--out", str(checkpoint),
                    "--steps", "3",
                    "--batch-size", "2",
                    "--context-length", "4",
                    "--embed-dim", "8",
                    "--heads", "2",
                    "--layers", "1",
                    "--ff-dim", "16",
                    "--warmup", "1",
                    "--eval-interval", "2",
                    "--eval-batches", "1",
                    "--log-interval", "0",
                    "--sample-tokens", "0",
                ],
                cwd=tmp_path,
                capture_output=True,
                text=True,
                timeout=60,
            )
            self.assertEqual(train.returncode, 0, msg=train.stderr)
            self.assertTrue(checkpoint.is_file())

            generate = subprocess.run(
                [
                    sys.executable,
                    str(PROJECT_DIR / "generate.py"),
                    "--checkpoint", str(checkpoint),
                    "--prompt", "hello",
                    "--tokens", "12",
                    "--temperature", "0.8",
                    "--top-k", "5",
                    "--seed", "1",
                ],
                cwd=tmp_path,
                capture_output=True,
                text=True,
                timeout=60,
            )
            self.assertEqual(generate.returncode, 0, msg=generate.stderr)
            self.assertTrue(generate.stdout.startswith("hello"))
            self.assertGreaterEqual(len(generate.stdout), len("hello") + 12)

            bad_prompt = subprocess.run(
                [
                    sys.executable,
                    str(PROJECT_DIR / "generate.py"),
                    "--checkpoint", str(checkpoint),
                    "--prompt", "HELLO",
                    "--tokens", "5",
                ],
                cwd=tmp_path,
                capture_output=True,
                text=True,
                timeout=60,
            )
            self.assertEqual(bad_prompt.returncode, 1)
            self.assertIn("outside the model's vocabulary", bad_prompt.stderr)

            interactive = subprocess.run(
                [
                    sys.executable,
                    str(PROJECT_DIR / "generate.py"),
                    "--checkpoint", str(checkpoint),
                    "--interactive",
                    "--tokens", "6",
                    "--top-k", "5",
                    "--seed", "1",
                ],
                input="hello\n:temp 0\n:tokens 6\n:settings\nhello\n:quit\n",
                cwd=tmp_path,
                capture_output=True,
                text=True,
                timeout=60,
            )
            self.assertEqual(interactive.returncode, 0, msg=interactive.stderr)
            self.assertIn("TinyGPT interactive mode", interactive.stdout)
            self.assertIn("temperature = 0.0", interactive.stdout)
            self.assertIn("tokens=6 temperature=0.0 top_k=5 seed=1", interactive.stdout)
            self.assertGreaterEqual(interactive.stdout.count("hello"), 2)


if __name__ == "__main__":
    unittest.main()
