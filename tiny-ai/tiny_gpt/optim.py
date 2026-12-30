"""Optimizer and learning-rate helpers for training TinyGPT."""

from __future__ import annotations

import math
from collections.abc import Mapping

import numpy as np


def clip_grad_norm(grads: Mapping[str, np.ndarray], max_norm: float) -> float:
    """Scale gradients in-place so their global L2 norm does not exceed max_norm."""
    total_sq = 0.0
    for grad in grads.values():
        total_sq += float(np.sum(grad.astype(np.float64) ** 2))
    total_norm = math.sqrt(total_sq)
    if max_norm > 0 and total_norm > max_norm:
        scale = max_norm / (total_norm + 1e-6)
        for grad in grads.values():
            grad *= scale
    return total_norm


def cosine_lr(
    step: int, total_steps: int, max_lr: float, min_lr: float, warmup_steps: int
) -> float:
    """Linear warmup followed by cosine decay. step is zero-based."""
    if warmup_steps > 0 and step < warmup_steps:
        return max_lr * float(step + 1) / float(warmup_steps)
    decay_steps = max(1, total_steps - warmup_steps)
    progress = min(1.0, max(0.0, float(step - warmup_steps) / decay_steps))
    return min_lr + 0.5 * (max_lr - min_lr) * (1.0 + math.cos(math.pi * progress))


class AdamW:
    """Adam with decoupled weight decay (applied to matrix parameters only)."""

    def __init__(
        self,
        params: Mapping[str, np.ndarray],
        lr: float = 3e-3,
        betas: tuple[float, float] = (0.9, 0.999),
        eps: float = 1e-8,
        weight_decay: float = 0.01,
    ) -> None:
        self.params = params
        self.lr = lr
        self.beta1, self.beta2 = betas
        self.eps = eps
        self.weight_decay = weight_decay
        self.step_count = 0
        self.m = {key: np.zeros_like(value) for key, value in params.items()}
        self.v = {key: np.zeros_like(value) for key, value in params.items()}

    def step(self, grads: Mapping[str, np.ndarray], lr: float | None = None) -> None:
        """Apply one update using the current gradients."""
        self.step_count += 1
        learning_rate = self.lr if lr is None else lr
        bias_correction1 = 1.0 - self.beta1**self.step_count
        bias_correction2 = 1.0 - self.beta2**self.step_count

        for key, param in self.params.items():
            grad = grads[key]
            m = self.m[key]
            v = self.v[key]
            m *= self.beta1
            m += (1.0 - self.beta1) * grad
            v *= self.beta2
            v += (1.0 - self.beta2) * (grad * grad)
            m_hat = m / bias_correction1
            v_hat = v / bias_correction2
            if self.weight_decay > 0 and param.ndim >= 2:
                param *= 1.0 - learning_rate * self.weight_decay
            param -= learning_rate * m_hat / (np.sqrt(v_hat) + self.eps)
