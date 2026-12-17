#!/usr/bin/env python3
"""Run one disposable Turkish MultiVSR update on a preprocessed face clip."""

import argparse
import importlib
import os
import sys
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream", type=Path, required=True)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--encoder", type=Path, required=True)
    parser.add_argument("--video", type=Path, required=True)
    parser.add_argument("--transcript", required=True)
    args = parser.parse_args()

    upstream, checkpoint, encoder, video = (
        path.resolve() for path in (args.upstream, args.checkpoint, args.encoder, args.video)
    )
    for path in (upstream / "inference.py", checkpoint, encoder, video):
        if not path.is_file():
            parser.error(f"Missing file: {path}")
    transcript = args.transcript.strip()
    if not transcript or "<|" in transcript:
        parser.error("Provide a nonempty plain-text Turkish transcript.")

    import torch
    import torch.nn.functional as F

    if not torch.cuda.is_available():
        parser.error("Enable a CUDA GPU in the Colab runtime.")

    # Upstream parses arguments at import time.
    sys.argv = [str(upstream / "inference.py"), "--device", "cuda",
                "--ckpt_path", str(checkpoint), "--visual_encoder_ckpt_path", str(encoder),
                "--fpath", str(video), "--lang_id", "tr", "--fp16", "true"]
    sys.path.insert(0, str(upstream))
    os.chdir(upstream)
    vsr = importlib.import_module("inference")

    torch.manual_seed(42)
    torch.cuda.reset_peak_memory_stats()
    model, visual_encoder = vsr.load_models(vsr.args)
    model.requires_grad_(False)
    visual_encoder.requires_grad_(False)

    with torch.no_grad(), torch.autocast("cuda", dtype=torch.float16):
        faces = vsr.read_video(str(video))
        features = visual_encoder(faces)
        source_mask = torch.ones(1, 1, features.shape[1], device="cuda", dtype=torch.long)
        memory, source_mask = model.encode(features, source_mask)
    del faces, features, visual_encoder
    memory = memory.float()

    tokens = vsr.tokenizer.encode(
        f"<|startoftranscript|><|tr|><|transcribe|><|notimestamps|>{transcript}<|endoftext|>"
    )
    sequence = torch.tensor(tokens, device="cuda", dtype=torch.long).unsqueeze(0)
    decoder_input, targets = sequence[:, :-1], sequence[:, 1:].reshape(-1)
    size = decoder_input.shape[1]
    causal_mask = torch.ones(1, size, size, device="cuda", dtype=torch.bool).tril()

    block = model.decoder.layers[-1]
    block.requires_grad_(True)
    optimizer = torch.optim.SGD(block.parameters(), lr=1e-4)

    def loss():
        with torch.autocast("cuda", dtype=torch.float16):
            logits = model.decode(memory, source_mask, decoder_input, causal_mask)
            return F.cross_entropy(logits.float(), targets)

    initial_loss = loss()
    if not torch.isfinite(initial_loss).item():
        raise RuntimeError("Training loss is not finite.")
    initial_loss.backward()
    grad_norm = torch.nn.utils.clip_grad_norm_(block.parameters(), 1.0, error_if_nonfinite=True)
    if grad_norm.item() == 0:
        raise RuntimeError("No gradient reached the final decoder block.")
    optimizer.step()
    optimizer.zero_grad(set_to_none=True)
    with torch.no_grad():
        final_loss = loss()
    if not torch.isfinite(final_loss).item():
        raise RuntimeError("Loss after the update is not finite.")

    print(f"TRAIN_SMOKE_OK loss_before={initial_loss.item():.4f} "
          f"loss_after={final_loss.item():.4f} grad_norm={grad_norm.item():.4f} "
          f"peak_cuda_gib={torch.cuda.max_memory_allocated() / 2**30:.2f}")


if __name__ == "__main__":
    main()
