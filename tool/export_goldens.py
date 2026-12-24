"""Reference arrays from librosa and the Python PoC, for the Dart port's golden tests.

Run with the PoC's own Python, from the jazam folder:

    ../chord_display_poc/venv/Scripts/python.exe tool/export_goldens.py

The PoC and chordomatic are not public. Both are expected next to the jazam folder.

Reads the PoC and chordomatic folders (nothing is written there) and writes test/goldens/.
test/goldens/local/ holds what is not meant to be committed (the audio as 22.05 kHz mono
float WAV); the tests that need those files skip when they are missing.
"""

from __future__ import annotations

import base64
import json
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
POC = ROOT.parent / "chord_display_poc"
CHORDOMATIC = ROOT.parent / "chordomatic"
OUT = ROOT / "test" / "goldens"
SONGS = ("hwZNL7QVJjE", "Nuanwn3v-2I", "wn_-vS_ybdg")  # video ids

sys.path.insert(0, str(POC))
sys.path.insert(0, str(CHORDOMATIC))


def f32(array) -> str:
    return base64.b64encode(np.ascontiguousarray(array, dtype="<f4").tobytes()).decode("ascii")


def export_timeline(song: str) -> None:
    import librosa
    import soundfile as sf

    import chordomatic as cm

    y, _ = librosa.load(CHORDOMATIC / "downloads" / f"{song}.wav", sr=cm.SR, mono=True)
    (OUT / "local").mkdir(parents=True, exist_ok=True)
    sf.write(OUT / "local" / f"{song}.wav", y, cm.SR, subtype="FLOAT")
    duration = len(y) / cm.SR

    # The steps of livechords.timeline.build, keeping what it throws away.
    y_harm, y_perc = librosa.effects.hpss(y)
    onset = librosa.onset.onset_strength(y=y_perc, sr=cm.SR, hop_length=cm.HOP)
    tempo, beat_frames = cm.track_beats(y_perc, duration)
    tuning = librosa.estimate_tuning(y=y_harm, sr=cm.SR, bins_per_octave=36)
    chroma = librosa.feature.chroma_cqt(y=y_harm, sr=cm.SR, hop_length=cm.HOP, bins_per_octave=36)
    cqt = np.abs(librosa.cqt(y_harm, sr=cm.SR, hop_length=cm.HOP, n_bins=252, bins_per_octave=36, tuning=tuning))
    tonic, mode = cm.estimate_key(chroma)
    n_frames = chroma.shape[1]
    bounds = librosa.util.fix_frames(beat_frames, x_min=0, x_max=n_frames)
    beat_chroma = librosa.util.sync(chroma, bounds, aggregate=np.median, pad=False)
    rms = librosa.util.fix_length(librosa.feature.rms(y=y_harm, hop_length=cm.HOP)[0], size=n_frames)
    beat_rms = librosa.util.sync(rms[np.newaxis], bounds, aggregate=np.mean, pad=False)[0]
    times = librosa.frames_to_time(bounds, sr=cm.SR, hop_length=cm.HOP)
    times[-1] = duration
    probs = cm.chord_probabilities(beat_chroma, beat_rms, cm.diatonic_chords(tonic, mode))
    transition = librosa.sequence.transition_loop(len(cm.CHORD_LABELS), cm.SELF_TRANSITION)
    states = librosa.sequence.viterbi_discriminative(probs, transition)
    decoded = [cm.CHORD_LABELS[state] for state in states]

    # The PoC's cached timeline must be what these steps give, or the goldens prove nothing.
    cached = POC / "cache" / "timeline" / f"{song}.npz"
    if cached.is_file():
        from livechords import timeline as tl

        reference = tl.load(cached)
        assert np.allclose(reference.times, times) and np.allclose(reference.chroma, beat_chroma, atol=1e-5), song
        assert reference.decoded == decoded, song

    excerpt_at = 10 * cm.SR
    cqt_frames = [n_frames // 5, n_frames // 2, (4 * n_frames) // 5]
    golden = {
        "song": song,
        "samples": int(len(y)),
        "duration": duration,
        "tempo": float(tempo),
        "tuning": float(tuning),
        "key": f"{cm.PITCHES[tonic]} {mode}",
        "frames": int(n_frames),
        "beat_frames": [int(f) for f in beat_frames],
        "bounds": [int(b) for b in bounds],
        "times": [float(t) for t in times],
        "decoded": decoded,
        "onset": f32(onset),
        "rms": f32(rms),
        "chroma": f32(chroma),  # 12 x frames, row after row
        "beat_chroma": f32(beat_chroma),  # 12 x intervals
        "beat_rms": f32(beat_rms),
        "harmonic_at": excerpt_at,
        "harmonic": f32(y_harm[excerpt_at : excerpt_at + 4096]),
        "cqt_frames": cqt_frames,
        "cqt": f32(cqt[:, cqt_frames].T),  # one row of 252 magnitudes per frame
    }
    (OUT / f"timeline_{song}.json").write_text(json.dumps(golden), encoding="utf-8")
    print(f"{song}: {duration:.1f} s, {tempo:.2f} BPM, {len(beat_frames)} beats, tuning {tuning:+.2f}, key {golden['key']}")


def export_shazam(song: str = "hwZNL7QVJjE", start: float = 60.0, seconds: float = 8.0) -> None:
    """The signature shazamio's own generator makes of a 16 kHz cut, to compare peak by peak."""
    import asyncio

    import soundfile as sf
    from scipy.signal import resample_poly
    from shazamio_core import Recognizer

    y, sr = sf.read(OUT / "local" / f"{song}.wav", dtype="float32")
    cut = resample_poly(y[int(start * sr) : int((start + seconds) * sr)], 320, 441)  # 22050 -> 16000
    path = OUT / "local" / "shazam_cut.wav"
    sf.write(path, np.clip(cut, -1, 1), 16000, subtype="PCM_16")

    async def sign():
        return await Recognizer(segment_duration_seconds=12).recognize_bytes(value=path.read_bytes(), options=None)

    signature = asyncio.run(sign()).signature
    golden = {"song": song, "start": start, "seconds": seconds, "samples": int(signature.samples), "uri": signature.uri}
    (OUT / "shazam_signature.json").write_text(json.dumps(golden), encoding="utf-8")
    print(f"shazam: {len(signature.uri)} characters of signature for {seconds:.0f} s at {start:.0f} s of {song}")


def export_sync(song: str = "hwZNL7QVJjE", trials: int = 40, seed: int = 0) -> None:
    """Cuts degraded the way spikes/s4_sync.py --offline does it ("room: speaker + echo + noise
    at 0 dB"), and where the PoC's fingerprint puts each of them."""
    import soundfile as sf

    sys.path.insert(0, str(POC / "spikes"))
    import s4_sync as s4
    from livechords.fingerprint import ReferenceIndex

    audio, sr = s4.load_mono(CHORDOMATIC / "downloads" / f"{song}.wav")
    index = ReferenceIndex(audio, sr)
    rng = np.random.default_rng(seed)
    cuts = []
    for i in range(trials):
        start = float(rng.uniform(1, index.duration - 9))
        clean = audio[int(start * sr) : int((start + 8.0) * sr)]
        query = s4.mix(s4.room_echo(s4.small_speaker(clean, sr), sr, rng), s4.pink_noise(len(clean), rng), 0.0)
        match = index.locate(query, sr)
        name = f"sync_{song}_{i:02d}.wav"
        sf.write(OUT / "local" / name, query, sr, subtype="FLOAT")
        cuts.append({
            "file": name,
            "start": start,
            "offset": match.offset if match else None,
            "votes": match.votes if match else 0,
            "runner_up": match.runner_up if match else 0,
            "confident": bool(match and match.confident),
        })
    golden = {
        "song": song,
        "sr": sr,
        "landmarks": int(len(index.hashes)),
        "hash_sum": int(index.hashes.sum()),
        "anchor_sum": int(index.anchors.sum()),
        "cuts": cuts,
    }
    (OUT / f"sync_{song}.json").write_text(json.dumps(golden), encoding="utf-8")
    good = sum(1 for c in cuts if c["offset"] is not None and abs(c["offset"] - c["start"]) <= 0.05)
    print(f"sync: {len(index.hashes)} landmarks; PoC locates {good} of {trials} room cuts within 50 ms")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / ".gitignore").write_text("local/\n", encoding="utf-8")
    wanted = sys.argv[1:] or ["timeline", "shazam", "sync"]
    if "timeline" in wanted:
        for song in SONGS:
            export_timeline(song)
    if "shazam" in wanted:
        export_shazam()
    if "sync" in wanted:
        export_sync()


if __name__ == "__main__":
    main()
