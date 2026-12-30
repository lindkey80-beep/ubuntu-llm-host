# TinyGPT

A small character-level AI language model written from scratch in Python + NumPy. No PyTorch, TensorFlow, or GPU required.

It is a decoder-only Transformer (GPT-style) with **242,561 parameters** that learns to predict the next character from the included public-domain Shakespeare corpus, then generates new text one character at a time. A pre-trained checkpoint is included so you can generate immediately.

> This is a tiny research/learning model, not an instruction-following chatbot. It continues text in the style of its training corpus.

## Quick start

```bash
cd tiny-ai
python3 -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install -r requirements.txt

python generate.py --prompt "ROMEO:" --tokens 300
```

Example output from the included checkpoint (`--prompt "ROMEO:" --tokens 300 --seed 7`):

```text
ROMEO:
What, then goods our made with Richall drinks
The pardon with against it brows by his gone:
O tell you the grief;
That I thing desiression.

HENRY BOLINGBROKE:
What so you cannot with a be did coldier.

LADY ANNE:
If could not to thou rest hence good of the
Is done the stright.

KING RICHARD 
```

Useful generation options:

```bash
python generate.py --prompt $'JULIET:\n' --tokens 250 --temperature 0.7 --top-k 40 --seed 7
python generate.py --prompt "To be or not to be" --tokens 200 --temperature 0.6 --top-k 30 --seed 7
```

- `--temperature`: lower = safer/more repetitive, higher = more random (`0` = greedy).
- `--top-k`: sample only from the K most likely next characters (`0` disables).
- `--seed`: makes sampling reproducible.

### Interactive mode

Try prompts yourself in a prompt-and-generate session:

```bash
python generate.py --interactive
```

```text
TinyGPT interactive mode
settings: tokens=300 temperature=0.8 top_k=40 seed=7
Type a prompt and press Enter. Use \n for a newline, e.g. JULIET:\n
Type :help for commands or :quit to exit.

prompt> ROMEO:
...
prompt> :temp 0.7
temperature = 0.7
prompt> :tokens 150
tokens = 150
prompt> JULIET:\n
...
prompt> :quit
```

Type `:help` inside the session to see all commands (`:temp`, `:tokens`, `:topk`, `:seed`, `:settings`, `:quit`). Use `\n` in a prompt to insert a newline, and press `Ctrl+C` or `Ctrl+D` to exit. Initial generation settings come from the normal flags, e.g. `python generate.py -i --tokens 200 --temperature 0.7`.

## Train it yourself

The included checkpoint was produced by the default command:

```bash
python train.py
```

This trains on `data/input.txt` (Tiny Shakespeare, ~1.1 MB), holds out the last 10% for validation, and saves the best-validation checkpoint to `checkpoints/tiny_gpt.npz`. The included checkpoint was produced with these settings in **286 seconds (~4.8 minutes)** on a 4-core CPU: **validation loss 1.6672**, **training loss 1.4668** (random guessing would be `ln(65) ≈ 4.17`). A sample is printed at the end.

Customize the run with flags:

```bash
python train.py \
  --steps 3000 --batch-size 24 --context-length 64 \
  --embed-dim 96 --heads 4 --layers 2 --ff-dim 384 \
  --lr 3e-3 --warmup 100 --weight-decay 0.01 --seed 1337 \
  --out checkpoints/tiny_gpt.npz
```

Run `python train.py --help` for every option. Training prints a loss line every 50 steps and evaluates every 250 steps.

### Train on your own text

Put any UTF-8 plain text in a file and point `--data` at it:

```bash
python train.py --data my_notes.txt --out checkpoints/my_model.npz --steps 1500
python generate.py --checkpoint checkpoints/my_model.npz --prompt "Once upon a time" --tokens 300
```

The vocabulary is built from the characters in that file, so a checkpoint only works with text using the same characters. Keep the file reasonably large (tens of kilobytes or more) and adjust `--context-length` / `--steps` for your data.

## How it works

```text
character IDs
   │
   ▼
token embedding + learned position embedding        (64-token context, 96 dims)
   │
   ▼
┌──────────────────────────────────────────────┐
│ ×2 Transformer block                         │
│   LayerNorm → 4-head causal self-attention   │
│   residual add                               │
│   LayerNorm → Linear(96→384) → GELU → Linear(384→96) │
│   residual add                               │
└──────────────────────────────────────────────┘
   │
   ▼
LayerNorm → Linear(96 → 65 vocab) → next-character probabilities
```

- **Tokenizer:** character-level (`tiny_gpt/tokenizer.py`); the Shakespeare corpus has 65 unique characters.
- **Attention:** causal multi-head self-attention with a lower-triangular mask so position `t` can only see positions `≤ t`.
- **Training:** mean softmax cross-entropy, AdamW (decoupled weight decay on matrices), global gradient-norm clipping, linear warmup + cosine learning-rate decay.
- **Backpropagation:** every gradient (embeddings, LayerNorm, attention, GELU MLP, output head) is implemented by hand in NumPy in `tiny_gpt/model.py`. A finite-difference gradient check is part of the test suite.
- **Checkpoint:** a compressed `.npz` file holding the weights, model config, and vocabulary. Loading does not require pickle.

Default architecture: `vocab=65`, `context=64`, `embedding_dim=96`, `heads=4`, `layers=2`, `ff_dim=384` → **242,561 parameters** (~0.9 MB checkpoint).

## Project layout

```text
tiny-ai/
├── generate.py              # generate text from a checkpoint
├── train.py                 # train a model from a text file
├── requirements.txt
├── data/
│   └── input.txt            # Tiny Shakespeare corpus (~1.1 MB)
├── checkpoints/
│   └── tiny_gpt.npz         # pre-trained checkpoint
├── tiny_gpt/
│   ├── model.py             # Transformer forward pass, manual backward pass, sampling, save/load
│   ├── tokenizer.py         # character tokenizer
│   └── optim.py             # AdamW, cosine schedule, gradient clipping
└── tests/
    └── test_tiny_gpt.py     # unit + gradient-check tests
```

## Tests

```bash
python -m unittest discover -s tests -v
```

The 13 tests cover tokenization, causal masking, finite-difference gradient checking, loss reduction during optimization, deterministic generation, save/load round-tripping, optimizer helpers, and a train-then-generate CLI integration run on a small temporary corpus.

## Limitations

- At ~240K parameters and character-level tokenization, it produces Shakespeare-flavored text and short coherent phrases, not reliable long-form plot or facts.
- It has no chat or instruction tuning; prompts are simply text to continue.
- Generation uses a 64-character context window, so it cannot stay consistent over long passages.
- Training is CPU-friendly but not instant; larger `--embed-dim`, `--layers`, or `--steps` improve quality at the cost of time.

## Data credit

`data/input.txt` is the Tiny Shakespeare dataset (the plays of William Shakespeare, public domain), using the compilation from Andrej Karpathy's [`char-rnn`](https://github.com/karpathy/char-rnn) repository.
