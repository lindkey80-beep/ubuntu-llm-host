"""A tiny decoder-only Transformer language model, implemented from scratch in NumPy."""

from __future__ import annotations

import json
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

import numpy as np


@dataclass(frozen=True)
class GPTConfig:
    """Architecture hyperparameters for the model."""

    vocab_size: int
    context_length: int = 64
    embedding_dim: int = 96
    num_heads: int = 4
    num_layers: int = 2
    ff_dim: int = 384

    def __post_init__(self) -> None:
        if self.vocab_size < 2:
            raise ValueError("vocab_size must be at least 2")
        for name in ("context_length", "embedding_dim", "num_heads", "num_layers", "ff_dim"):
            if getattr(self, name) < 1:
                raise ValueError(f"{name} must be positive")
        if self.embedding_dim % self.num_heads != 0:
            raise ValueError("embedding_dim must be divisible by num_heads")

    def to_dict(self) -> dict[str, int]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "GPTConfig":
        fields = ("vocab_size", "context_length", "embedding_dim", "num_heads", "num_layers", "ff_dim")
        return cls(**{name: int(data[name]) for name in fields})


def _layer_norm_forward(
    x: np.ndarray, gamma: np.ndarray, beta: np.ndarray, eps: float = 1e-5
) -> tuple[np.ndarray, tuple[np.ndarray, np.ndarray, np.ndarray]]:
    mean = x.mean(axis=-1, keepdims=True)
    var = ((x - mean) ** 2).mean(axis=-1, keepdims=True)
    inv_std = 1.0 / np.sqrt(var + eps)
    x_hat = (x - mean) * inv_std
    out = x_hat * gamma + beta
    return out, (x_hat, inv_std, gamma)


def _layer_norm_backward(
    dout: np.ndarray, cache: tuple[np.ndarray, np.ndarray, np.ndarray]
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    x_hat, inv_std, gamma = cache
    dim = x_hat.shape[-1]
    reduce_axes = tuple(range(dout.ndim - 1))
    dgamma = np.sum(dout * x_hat, axis=reduce_axes)
    dbeta = np.sum(dout, axis=reduce_axes)
    dx_hat = dout * gamma
    dx = (inv_std / dim) * (
        dim * dx_hat
        - np.sum(dx_hat, axis=-1, keepdims=True)
        - x_hat * np.sum(dx_hat * x_hat, axis=-1, keepdims=True)
    )
    return dx, dgamma, dbeta


_GELU_C = math.sqrt(2.0 / math.pi)
_GELU_K = 0.044715


def _gelu_forward(x: np.ndarray) -> tuple[np.ndarray, tuple[np.ndarray, np.ndarray]]:
    inner = _GELU_C * (x + _GELU_K * x**3)
    tanh_inner = np.tanh(inner)
    return 0.5 * x * (1.0 + tanh_inner), (x, tanh_inner)


def _gelu_backward(dout: np.ndarray, cache: tuple[np.ndarray, np.ndarray]) -> np.ndarray:
    x, tanh_inner = cache
    sech2 = 1.0 - tanh_inner**2
    d_inner = _GELU_C * (1.0 + 3.0 * _GELU_K * x**2)
    return dout * (0.5 * (1.0 + tanh_inner) + 0.5 * x * sech2 * d_inner)


def _softmax_cross_entropy(logits: np.ndarray, targets: np.ndarray) -> tuple[float, np.ndarray]:
    """Mean cross-entropy loss and its gradient with respect to logits."""
    vocab_size = logits.shape[-1]
    flat_logits = logits.reshape(-1, vocab_size)
    flat_targets = targets.reshape(-1)
    count = flat_targets.size

    shifted = flat_logits - flat_logits.max(axis=-1, keepdims=True)
    exp_logits = np.exp(shifted)
    probs = exp_logits / exp_logits.sum(axis=-1, keepdims=True)
    log_probs = shifted - np.log(exp_logits.sum(axis=-1, keepdims=True))
    loss = -log_probs[np.arange(count), flat_targets].mean()

    dlogits = probs
    dlogits[np.arange(count), flat_targets] -= 1.0
    dlogits /= count
    return float(loss), dlogits.reshape(logits.shape)


class TinyGPT:
    """Character-level GPT with pre-LayerNorm blocks and a learned positional embedding."""

    def __init__(self, config: GPTConfig, seed: int = 1337, dtype: Any = np.float32) -> None:
        self.config = config
        self.dtype = np.dtype(dtype)
        self.params = self._init_params(np.random.default_rng(seed))
        self._causal_mask = np.triu(
            np.ones((config.context_length, config.context_length), dtype=bool), k=1
        )

    def _init_params(self, rng: np.random.Generator) -> dict[str, np.ndarray]:
        cfg = self.config
        dim = cfg.embedding_dim
        dtype = self.dtype

        def normal(shape: tuple[int, ...], std: float = 0.02) -> np.ndarray:
            return rng.normal(0.0, std, size=shape).astype(dtype)

        residual_std = 0.02 / math.sqrt(2.0 * cfg.num_layers)
        params: dict[str, np.ndarray] = {
            "tok_emb": normal((cfg.vocab_size, dim)),
            "pos_emb": normal((cfg.context_length, dim)),
        }
        for layer in range(cfg.num_layers):
            prefix = f"blocks.{layer}"
            params[f"{prefix}.ln1.gamma"] = np.ones(dim, dtype=dtype)
            params[f"{prefix}.ln1.beta"] = np.zeros(dim, dtype=dtype)
            for name in ("q", "k", "v"):
                params[f"{prefix}.attn.w_{name}"] = normal((dim, dim))
                params[f"{prefix}.attn.b_{name}"] = np.zeros(dim, dtype=dtype)
            params[f"{prefix}.attn.w_o"] = normal((dim, dim), residual_std)
            params[f"{prefix}.attn.b_o"] = np.zeros(dim, dtype=dtype)
            params[f"{prefix}.ln2.gamma"] = np.ones(dim, dtype=dtype)
            params[f"{prefix}.ln2.beta"] = np.zeros(dim, dtype=dtype)
            params[f"{prefix}.mlp.w1"] = normal((dim, cfg.ff_dim))
            params[f"{prefix}.mlp.b1"] = np.zeros(cfg.ff_dim, dtype=dtype)
            params[f"{prefix}.mlp.w2"] = normal((cfg.ff_dim, dim), residual_std)
            params[f"{prefix}.mlp.b2"] = np.zeros(dim, dtype=dtype)
        params["ln_f.gamma"] = np.ones(dim, dtype=dtype)
        params["ln_f.beta"] = np.zeros(dim, dtype=dtype)
        params["head.w"] = normal((dim, cfg.vocab_size))
        params["head.b"] = np.zeros(cfg.vocab_size, dtype=dtype)
        return params

    def num_parameters(self) -> int:
        return int(sum(param.size for param in self.params.values()))

    def forward(self, token_ids: np.ndarray) -> tuple[np.ndarray, dict[str, Any]]:
        """Run a forward pass. token_ids has shape (batch, sequence_length)."""
        x = np.asarray(token_ids, dtype=np.int64)
        if x.ndim != 2:
            raise ValueError("token_ids must have shape (batch, sequence_length)")
        batch_size, seq_len = x.shape
        if seq_len < 1 or seq_len > self.config.context_length:
            raise ValueError(
                f"sequence length must be between 1 and {self.config.context_length}, got {seq_len}"
            )

        cfg = self.config
        p = self.params
        dim = cfg.embedding_dim
        heads = cfg.num_heads
        head_dim = dim // heads
        scale = 1.0 / math.sqrt(head_dim)
        mask = self._causal_mask[:seq_len, :seq_len]

        h = p["tok_emb"][x] + p["pos_emb"][:seq_len]
        layers_cache: list[dict[str, Any]] = []

        for layer in range(cfg.num_layers):
            prefix = f"blocks.{layer}"
            ln1, ln1_cache = _layer_norm_forward(
                h, p[f"{prefix}.ln1.gamma"], p[f"{prefix}.ln1.beta"]
            )
            q = ln1 @ p[f"{prefix}.attn.w_q"] + p[f"{prefix}.attn.b_q"]
            k = ln1 @ p[f"{prefix}.attn.w_k"] + p[f"{prefix}.attn.b_k"]
            v = ln1 @ p[f"{prefix}.attn.w_v"] + p[f"{prefix}.attn.b_v"]
            q = q.reshape(batch_size, seq_len, heads, head_dim).transpose(0, 2, 1, 3)
            k = k.reshape(batch_size, seq_len, heads, head_dim).transpose(0, 2, 1, 3)
            v = v.reshape(batch_size, seq_len, heads, head_dim).transpose(0, 2, 1, 3)

            scores = (q @ k.transpose(0, 1, 3, 2)) * scale
            scores = np.where(mask, -np.inf, scores)
            scores = scores - scores.max(axis=-1, keepdims=True)
            exp_scores = np.exp(scores)
            probs = exp_scores / exp_scores.sum(axis=-1, keepdims=True)

            attn = probs @ v
            attn_flat = attn.transpose(0, 2, 1, 3).reshape(batch_size, seq_len, dim)
            attn_out = attn_flat @ p[f"{prefix}.attn.w_o"] + p[f"{prefix}.attn.b_o"]
            h = h + attn_out

            ln2, ln2_cache = _layer_norm_forward(
                h, p[f"{prefix}.ln2.gamma"], p[f"{prefix}.ln2.beta"]
            )
            mlp_in = ln2 @ p[f"{prefix}.mlp.w1"] + p[f"{prefix}.mlp.b1"]
            mlp_act, gelu_cache = _gelu_forward(mlp_in)
            mlp_out = mlp_act @ p[f"{prefix}.mlp.w2"] + p[f"{prefix}.mlp.b2"]
            h = h + mlp_out

            layers_cache.append(
                {
                    "ln1": ln1,
                    "ln1_cache": ln1_cache,
                    "q": q,
                    "k": k,
                    "v": v,
                    "probs": probs,
                    "attn_flat": attn_flat,
                    "ln2": ln2,
                    "ln2_cache": ln2_cache,
                    "mlp_act": mlp_act,
                    "gelu_cache": gelu_cache,
                }
            )

        h_norm, ln_f_cache = _layer_norm_forward(
            h, p["ln_f.gamma"], p["ln_f.beta"]
        )
        logits = h_norm @ p["head.w"] + p["head.b"]
        cache = {
            "x": x,
            "seq_len": seq_len,
            "layers": layers_cache,
            "h_norm": h_norm,
            "ln_f_cache": ln_f_cache,
        }
        return logits, cache

    def backward(self, dlogits: np.ndarray, cache: dict[str, Any]) -> dict[str, np.ndarray]:
        """Backpropagate dL/dlogits through the network."""
        cfg = self.config
        p = self.params
        grads: dict[str, np.ndarray] = {}
        x = cache["x"]
        batch_size, seq_len = x.shape
        dim = cfg.embedding_dim
        heads = cfg.num_heads
        head_dim = dim // heads
        scale = 1.0 / math.sqrt(head_dim)

        h_norm = cache["h_norm"]
        dlogits_flat = dlogits.reshape(-1, cfg.vocab_size)
        grads["head.w"] = h_norm.reshape(-1, dim).T @ dlogits_flat
        grads["head.b"] = dlogits_flat.sum(axis=0)
        dh = (dlogits_flat @ p["head.w"].T).reshape(batch_size, seq_len, dim)
        dh, dgamma, dbeta = _layer_norm_backward(dh, cache["ln_f_cache"])
        grads["ln_f.gamma"] = dgamma
        grads["ln_f.beta"] = dbeta

        for layer in range(cfg.num_layers - 1, -1, -1):
            prefix = f"blocks.{layer}"
            lc = cache["layers"][layer]

            # MLP branch: h2 = h1 + mlp(ln2(h1))
            dmlp_flat = dh.reshape(-1, dim)
            grads[f"{prefix}.mlp.w2"] = lc["mlp_act"].reshape(-1, cfg.ff_dim).T @ dmlp_flat
            grads[f"{prefix}.mlp.b2"] = dmlp_flat.sum(axis=0)
            dmlp_act = (dmlp_flat @ p[f"{prefix}.mlp.w2"].T).reshape(
                batch_size, seq_len, cfg.ff_dim
            )
            dmlp_in = _gelu_backward(dmlp_act, lc["gelu_cache"])
            dmlp_in_flat = dmlp_in.reshape(-1, cfg.ff_dim)
            grads[f"{prefix}.mlp.w1"] = lc["ln2"].reshape(-1, dim).T @ dmlp_in_flat
            grads[f"{prefix}.mlp.b1"] = dmlp_in_flat.sum(axis=0)
            dln2 = (dmlp_in_flat @ p[f"{prefix}.mlp.w1"].T).reshape(batch_size, seq_len, dim)
            dh_ln2, dgamma, dbeta = _layer_norm_backward(dln2, lc["ln2_cache"])
            grads[f"{prefix}.ln2.gamma"] = dgamma
            grads[f"{prefix}.ln2.beta"] = dbeta
            dh = dh + dh_ln2

            # Attention branch: h1 = h0 + attn(ln1(h0))
            dattn_flat = dh.reshape(-1, dim)
            grads[f"{prefix}.attn.w_o"] = lc["attn_flat"].reshape(-1, dim).T @ dattn_flat
            grads[f"{prefix}.attn.b_o"] = dattn_flat.sum(axis=0)
            dattn = (dattn_flat @ p[f"{prefix}.attn.w_o"].T).reshape(
                batch_size, seq_len, heads, head_dim
            ).transpose(0, 2, 1, 3)

            probs = lc["probs"]
            q, k, v = lc["q"], lc["k"], lc["v"]
            dv = probs.transpose(0, 1, 3, 2) @ dattn
            dprobs = dattn @ v.transpose(0, 1, 3, 2)
            dscores = probs * (dprobs - np.sum(dprobs * probs, axis=-1, keepdims=True))
            dq = (dscores @ k) * scale
            dk = (dscores.transpose(0, 1, 3, 2) @ q) * scale

            dq_flat = dq.transpose(0, 2, 1, 3).reshape(batch_size, seq_len, dim)
            dk_flat = dk.transpose(0, 2, 1, 3).reshape(batch_size, seq_len, dim)
            dv_flat = dv.transpose(0, 2, 1, 3).reshape(batch_size, seq_len, dim)
            ln1_flat = lc["ln1"].reshape(-1, dim)
            grads[f"{prefix}.attn.w_q"] = ln1_flat.T @ dq_flat.reshape(-1, dim)
            grads[f"{prefix}.attn.b_q"] = dq_flat.reshape(-1, dim).sum(axis=0)
            grads[f"{prefix}.attn.w_k"] = ln1_flat.T @ dk_flat.reshape(-1, dim)
            grads[f"{prefix}.attn.b_k"] = dk_flat.reshape(-1, dim).sum(axis=0)
            grads[f"{prefix}.attn.w_v"] = ln1_flat.T @ dv_flat.reshape(-1, dim)
            grads[f"{prefix}.attn.b_v"] = dv_flat.reshape(-1, dim).sum(axis=0)

            dln1 = (
                dq_flat @ p[f"{prefix}.attn.w_q"].T
                + dk_flat @ p[f"{prefix}.attn.w_k"].T
                + dv_flat @ p[f"{prefix}.attn.w_v"].T
            )
            dh_ln1, dgamma, dbeta = _layer_norm_backward(dln1, lc["ln1_cache"])
            grads[f"{prefix}.ln1.gamma"] = dgamma
            grads[f"{prefix}.ln1.beta"] = dbeta
            dh = dh + dh_ln1

        grads["tok_emb"] = np.zeros_like(p["tok_emb"])
        np.add.at(grads["tok_emb"], x, dh)
        grads["pos_emb"] = np.zeros_like(p["pos_emb"])
        grads["pos_emb"][:seq_len] = dh.sum(axis=0)
        return grads

    def loss(self, token_ids: np.ndarray, targets: np.ndarray) -> float:
        """Compute mean next-token cross-entropy loss without backpropagation."""
        logits, _ = self.forward(token_ids)
        loss, _ = _softmax_cross_entropy(logits, targets)
        return loss

    def loss_and_grads(
        self, token_ids: np.ndarray, targets: np.ndarray
    ) -> tuple[float, dict[str, np.ndarray]]:
        """Compute mean next-token cross-entropy loss and gradients for one batch."""
        logits, cache = self.forward(token_ids)
        loss, dlogits = _softmax_cross_entropy(logits, targets)
        return loss, self.backward(dlogits, cache)

    def generate(
        self,
        token_ids: list[int] | np.ndarray,
        max_new_tokens: int,
        temperature: float = 1.0,
        top_k: int | None = None,
        rng: np.random.Generator | None = None,
    ) -> list[int]:
        """Autoregressively sample new token IDs after the supplied prompt IDs."""
        if max_new_tokens < 0:
            raise ValueError("max_new_tokens must be non-negative")
        if temperature < 0:
            raise ValueError("temperature must be non-negative (0 means greedy)")
        if top_k is not None and top_k < 1:
            raise ValueError("top_k must be a positive integer or None")

        ids = [int(token) for token in token_ids]
        if not ids:
            raise ValueError("token_ids must contain at least one token")
        if any(token < 0 or token >= self.config.vocab_size for token in ids):
            raise ValueError("token_ids contains an ID outside the vocabulary")
        if rng is None:
            rng = np.random.default_rng()

        for _ in range(max_new_tokens):
            context = np.array([ids[-self.config.context_length :]], dtype=np.int64)
            logits, _ = self.forward(context)
            last_logits = logits[0, -1].astype(np.float64)

            if temperature == 0:
                next_id = int(np.argmax(last_logits))
            else:
                last_logits = last_logits / temperature
                if top_k is not None:
                    k = min(top_k, last_logits.size)
                    threshold = np.partition(last_logits, -k)[-k]
                    last_logits = np.where(last_logits < threshold, -np.inf, last_logits)
                last_logits -= last_logits.max()
                probs = np.exp(last_logits)
                probs /= probs.sum()
                next_id = int(rng.choice(last_logits.size, p=probs))
            ids.append(next_id)
        return ids

    def save(self, path: str | Path, chars: str) -> None:
        """Save parameters, config, and tokenizer vocabulary to a compressed .npz file."""
        destination = Path(path)
        destination.parent.mkdir(parents=True, exist_ok=True)
        payload: dict[str, Any] = {key: value for key, value in self.params.items()}
        payload["config_json"] = np.array(json.dumps(self.config.to_dict()))
        payload["chars"] = np.array(chars)
        with destination.open("wb") as handle:
            np.savez_compressed(handle, **payload)

    @classmethod
    def load(cls, path: str | Path) -> tuple["TinyGPT", str]:
        """Load a checkpoint saved by save(). Returns (model, vocabulary_chars)."""
        with np.load(Path(path), allow_pickle=False) as data:
            config = GPTConfig.from_dict(json.loads(str(data["config_json"].item())))
            chars = str(data["chars"].item())
            model = cls(config)
            for key, value in model.params.items():
                if key not in data.files:
                    raise ValueError(f"checkpoint is missing parameter {key!r}")
                loaded = data[key]
                if loaded.shape != value.shape:
                    raise ValueError(
                        f"parameter {key!r} has shape {loaded.shape}, expected {value.shape}"
                    )
                model.params[key] = loaded.astype(np.float32, copy=True)
        return model, chars
