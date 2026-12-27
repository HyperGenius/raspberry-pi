"""Reads UTF-8 text files aloud with Irodori-TTS v5. Called by ConvertTo-Speech.ps1 with the Python of Irodori-TTS.

Loads the model once and writes one audio file per text file. Prints one JSON line per file with the timing and memory.
"""
import argparse
import contextlib
import json
import re
import sys
import time
from pathlib import Path

EXTENSIONS = {"wav": ("WAV", "PCM_16"), "mp3": ("MP3", "MPEG_LAYER_III"), "opus": ("OGG", "OPUS")}
# Irodori-TTS takes [..] and <..> for annotation tags and does not read them, and its NFKC normalization turns the
# full-width forms back into them. The text is data, so use Japanese quotation marks and angle brackets instead.
BRACKETS = str.maketrans("[]<>\uff3b\uff3d\uff1c\uff1e", "\u300c\u300d\u3008\u3009" * 2)


def load_readings(path):
    """'term<TAB>reading' per line; # starts a comment line. Longer terms win. A term made of ASCII does not match inside
    a word, but it matches after a digit (250ms)."""
    readings = {}
    for number, line in enumerate(Path(path).read_text(encoding="utf-8-sig").splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        term, separator, reading = line.partition("\t")
        if not separator or not term.strip() or not reading.strip():
            sys.exit(f"{path}:{number}: need term<TAB>reading")
        readings[term.strip().lower()] = reading.strip()
    if not readings:
        return lambda text: text
    pattern = "|".join(
        (r"(?<![A-Za-z])" if t[0].isascii() and t[0].isalnum() else "")
        + re.escape(t)
        + (r"(?![A-Za-z0-9])" if t[-1].isascii() and t[-1].isalnum() else "")
        for t in sorted(readings, key=len, reverse=True)
    )
    regex = re.compile(pattern, re.IGNORECASE)
    return lambda text: regex.sub(lambda m: readings[m.group().lower()], text)


def normalize_numbers(text):
    """12,000 -> 12000, $5 -> 5 dollars, v1.2 -> version 1.2 (in Japanese). They were misread or dropped."""
    text = re.sub(r"(?<=\d),(?=\d{3}(?!\d))", "", text)
    text = re.sub(r"\$(\d+(?:\.\d+)?)", "\\1\u30c9\u30eb", text)
    return re.sub(r"(?<![A-Za-z0-9])[vV](?=\d)", "\u30d0\u30fc\u30b8\u30e7\u30f3", text)


def prepare_text(text, apply_readings):
    return apply_readings(normalize_numbers(text.strip())).translate(BRACKETS)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("texts", nargs="+", type=Path)
    parser.add_argument("--irodori-dir", required=True)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--format", choices=EXTENSIONS, default="mp3")
    parser.add_argument("--device", choices=["cuda", "cpu"], default="cuda")
    parser.add_argument("--checkpoint", default="Aratako/Irodori-TTS-v5-Small")
    parser.add_argument("--readings", type=Path)
    parser.add_argument("--ref-wav")
    parser.add_argument("--voice-caption")
    parser.add_argument("--style-caption")
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()

    # The libraries print warnings to stdout. Keep it for the JSON lines.
    results = sys.stdout
    with contextlib.redirect_stdout(sys.stderr):
        run(args, results)


def run(args, results):
    sys.path.insert(0, args.irodori_dir)
    import psutil
    import soundfile
    import torch
    from irodori_tts.inference_runtime import InferenceRuntime, RuntimeKey, SamplingRequest, download_hf_checkpoint

    apply_readings = load_readings(args.readings) if args.readings else lambda text: text
    gpu = args.device == "cuda"
    precision = "fp16" if gpu else "fp32"
    started = time.perf_counter()
    runtime = InferenceRuntime.from_key(
        RuntimeKey(
            checkpoint=str(download_hf_checkpoint(args.checkpoint)),
            model_device=args.device,
            codec_device=args.device,
            model_precision=precision,
            codec_precision=precision,
            low_vram=gpu,  # 3.5 GB instead of 9.6 GB at about the same speed, so that Amatsukaze can share the GPU
        )
    )
    print(json.dumps({"load_seconds": round(time.perf_counter() - started, 2)}), file=results, flush=True)

    args.output_dir.mkdir(parents=True, exist_ok=True)
    container, subtype = EXTENSIONS[args.format]
    for path in args.texts:
        text = prepare_text(path.read_text(encoding="utf-8-sig"), apply_readings)
        if not text:
            sys.exit(f"The text file is empty: {path}")
        started = time.perf_counter()
        # A reference clip and a voice caption are mutually exclusive.
        result = runtime.synthesize(
            SamplingRequest(
                text=text,
                ref_wav=args.ref_wav,
                voice_caption=None if args.ref_wav else args.voice_caption,
                style_caption=args.style_caption,
                seed=args.seed,
            )
        )
        elapsed = time.perf_counter() - started
        output = args.output_dir / f"{path.stem}.{args.format}"
        # Write under another name first, so that a file with the final name is always complete.
        partial = output.with_name(output.name + ".part")
        audio = result.audio.detach().float().cpu().clamp(-1, 1).T.numpy()
        soundfile.write(str(partial), audio, result.sample_rate, format=container, subtype=subtype)
        partial.replace(output)
        seconds = audio.shape[0] / result.sample_rate
        print(
            json.dumps(
                {
                    "output": str(output),
                    "chars": len(text),
                    "audio_seconds": round(seconds, 2),
                    "elapsed_seconds": round(elapsed, 2),
                    "rtf": round(elapsed / seconds, 3),
                    "bytes": output.stat().st_size,
                    "peak_vram_mib": round(torch.cuda.max_memory_reserved() / 2**20) if gpu else 0,
                    "peak_ram_mib": round(psutil.Process().memory_info().peak_wset / 2**20),
                }
            ),
            file=results,
            flush=True,
        )


if __name__ == "__main__":
    main()
