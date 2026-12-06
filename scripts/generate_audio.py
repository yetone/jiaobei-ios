#!/usr/bin/env python3
"""
Procedural physical-modeling audio generator for 博杯 (Jiaobei).
Synthesizes authentic rosewood Jiaobei foley, a seamless Chinese pentatonic
guzheng/xiao/bowl background loop, and bespoke outcome musical pieces for
聖筊, 笑筊, 陰筊, and 立筊.

Encodes final stereo AAC (.m4a) assets into Jiaobei/Resources/Audio/.
"""

import math
import os
import subprocess
import tempfile
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, filtfilt, lfilter

SR = 44_100
OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Jiaobei", "Resources", "Audio")


def midi_to_hz(midi: float) -> float:
    return 440.0 * (2.0 ** ((midi - 69.0) / 12.0))


def note_hz(name: str) -> float:
    """Convert note name like 'D4', 'F#5', 'Bb3' to Hz."""
    semitones = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
    base = semitones[name[0].upper()]
    idx = 1
    if len(name) > 2 and name[1] in "#b":
        base += 1 if name[1] == "#" else -1
        idx = 2
    octave = int(name[idx:])
    midi = (octave + 1) * 12 + base
    return midi_to_hz(midi)


def lowpass(sig: np.ndarray, cutoff_hz: float, order: int = 2) -> np.ndarray:
    nyq = 0.5 * SR
    b, a = butter(order, min(0.99, cutoff_hz / nyq), btype="low")
    return lfilter(b, a, sig)


def bandpass(sig: np.ndarray, low_hz: float, high_hz: float, order: int = 2) -> np.ndarray:
    nyq = 0.5 * SR
    b, a = butter(order, [max(0.001, low_hz / nyq), min(0.99, high_hz / nyq)], btype="band")
    return lfilter(b, a, sig)


def highpass(sig: np.ndarray, cutoff_hz: float, order: int = 2) -> np.ndarray:
    nyq = 0.5 * SR
    b, a = butter(order, max(0.001, cutoff_hz / nyq), btype="high")
    return lfilter(b, a, sig)


def make_pink_noise(n: int, rng: np.random.Generator) -> np.ndarray:
    white = rng.standard_normal(n)
    # Paul Kellet pink approximation
    b0 = b1 = b2 = b3 = b4 = b5 = b6 = 0.0
    out = np.empty(n, dtype=np.float64)
    # Vectorized via 1/f spectral shaping (faster & cleaner)
    spec = np.fft.rfft(white)
    freqs = np.fft.rfftfreq(n, 1.0 / SR)
    scale = 1.0 / np.maximum(freqs, 20.0) ** 0.55
    scale[0] = 0.0
    pink = np.fft.irfft(spec * scale, n=n)
    return pink / (np.std(pink) + 1e-9)


def karplus_strong_guzheng(
    freq: float,
    duration: float,
    velocity: float = 0.8,
    brightness: float = 0.62,
    pluck_pos: float = 0.19,
    decay: float = 0.9968,
    harmonic_mode: bool = False,
    rng: np.random.Generator | None = None,
) -> np.ndarray:
    """
    Extended Karplus-Strong plucked Chinese guzheng/guqin string with:
    - Fractional delay tuning (exact pitch)
    - Pluck-position comb coloration (fingernail pick timbre)
    - Frequency-dependent warm silk/nylon damping
    - Subtle wooden soundboard resonance
    """
    if rng is None:
        rng = np.random.default_rng(42)

    n_samples = int(duration * SR)
    period = SR / freq
    L = int(math.floor(period))
    frac = period - L
    if L < 4:
        return np.zeros(n_samples)

    # Excitation burst: warm pink noise + subtle pick transient
    burst = make_pink_noise(L * 2, rng)[:L]
    burst = lowpass(burst, min(9000.0, freq * (4.0 + 7.0 * brightness)), order=2)
    # Pluck position comb filter: emphasizes authentic plucked string harmonics
    pick_delay = max(1, int(round(L * pluck_pos)))
    if pick_delay < L:
        comb = np.copy(burst)
        comb[pick_delay:] -= 0.72 * burst[:-pick_delay]
        burst = comb
    # Smooth window on burst to remove click
    win = np.hanning(L)
    burst = burst * (0.35 + 0.65 * win)
    if harmonic_mode:
        # 泛音 (guqin/guzheng harmonic): purer bell-like overtone
        t_b = np.arange(L) / SR
        burst = 0.35 * burst + 0.65 * np.sin(2.0 * np.pi * freq * t_b)

    burst /= np.max(np.abs(burst)) + 1e-9

    # Feedback synthesis (start at L + 1 so pos - L - 1 >= 0)
    buf = np.zeros(n_samples + L + 4, dtype=np.float64)
    buf[1 : L + 1] = burst * velocity
    buf[0] = burst[0] * velocity

    # One-pole lowpass + linear fractional delay
    lp_a = 0.18 + 0.58 * brightness  # higher = brighter
    pitch_decay = decay ** (max(0.7, (freq / 293.66) ** 0.32))
    inv_lp = 1.0 - lp_a
    one_m_frac = 1.0 - frac

    pos = L + 1
    prev = buf[L]
    while pos < n_samples + 1:
        chunk = min(L - 1, (n_samples + 1) - pos)
        if chunk <= 0:
            break
        src0 = buf[pos - L : pos - L + chunk]
        src1 = buf[pos - L - 1 : pos - L - 1 + chunk]
        interp = one_m_frac * src0 + frac * src1
        shifted = np.empty_like(interp)
        shifted[0] = prev
        shifted[1:] = interp[:-1]
        filtered = (lp_a * interp + inv_lp * shifted) * pitch_decay
        buf[pos : pos + chunk] = filtered
        prev = interp[-1]
        pos += chunk

    sig = buf[1 : n_samples + 1]

    # Subtle wooden guzheng soundboard resonance
    body = bandpass(sig, 160.0, 420.0, order=2) * 0.16
    sig = sig + body

    # Natural pluck envelope: 3ms crisp attack, smooth tail fadeout
    attack_n = min(n_samples, int(0.003 * SR))
    sig[:attack_n] *= np.linspace(0.0, 1.0, attack_n) ** 0.7
    fade_n = min(n_samples, int(0.18 * SR))
    sig[-fade_n:] *= np.linspace(1.0, 0.0, fade_n) ** 1.5
    return sig


def bronze_bowl_chime(
    freq: float,
    duration: float,
    velocity: float = 0.7,
    mallet_softness: float = 0.018,
    bell_like: bool = False,
) -> np.ndarray:
    """
    Authentic temple bronze 铜磬 / 颂钵 / 古寺钟 with realistic inharmonic partials
    and gentle beating pairs.
    """
    n = int(duration * SR)
    t = np.arange(n, dtype=np.float64) / SR
    out = np.zeros(n, dtype=np.float64)

    if bell_like:
        # Deep temple bell partials
        partials = [
            (1.000, 1.00, 0.72, 0.55),
            (1.003, 0.55, 0.85, 0.0),
            (2.000, 0.48, 1.35, 0.30),
            (2.756, 0.28, 2.20, 0.80),
            (2.764, 0.16, 2.40, 0.0),
            (4.070, 0.12, 3.80, 0.15),
        ]
    else:
        # Clear singing bowl / 铜磬 partials
        partials = [
            (1.000, 1.00, 0.82, 0.90),
            (1.004, 0.45, 0.92, 0.0),
            (2.760, 0.36, 1.75, 1.60),
            (2.768, 0.18, 1.95, 0.0),
            (5.404, 0.11, 3.60, 0.40),
        ]

    for ratio, amp, damp, beat_hz in partials:
        f = freq * ratio
        if f > SR * 0.45:
            continue
        env = np.exp(-t * damp)
        if beat_hz > 0:
            env *= 0.86 + 0.14 * np.cos(2.0 * np.pi * beat_hz * t)
        out += amp * np.sin(2.0 * np.pi * f * t) * env

    # Soft felt mallet impact bloom
    attack_n = max(8, int(mallet_softness * SR))
    out[:attack_n] *= (1.0 - np.cos(np.pi * np.linspace(0.0, 1.0, attack_n))) * 0.5
    fade_n = min(n, int(0.35 * SR))
    out[-fade_n:] *= np.linspace(1.0, 0.0, fade_n) ** 2.0

    out /= np.max(np.abs(out)) + 1e-9
    return out * velocity


def bamboo_xiao_note(
    freq: float,
    duration: float,
    velocity: float = 0.22,
    rng: np.random.Generator | None = None,
) -> np.ndarray:
    """Warm, airy bamboo 洞箫 sustained breath note (used delicately in BGM pad)."""
    if rng is None:
        rng = np.random.default_rng(7)
    n = int(duration * SR)
    t = np.arange(n, dtype=np.float64) / SR

    # Gentle organic vibrato ramping in after 0.6s
    vib_depth = 0.0045 * np.clip((t - 0.5) / 1.2, 0.0, 1.0)
    phase = 2.0 * np.pi * (freq * t + (freq * vib_depth / (2.0 * np.pi * 4.4)) * np.sin(2.0 * np.pi * 4.4 * t))

    tone = (
        1.00 * np.sin(phase)
        + 0.24 * np.sin(2.0 * phase + 0.3)
        + 0.07 * np.sin(3.0 * phase + 0.7)
    )

    # Breathy air turbulence around flute formant
    breath = bandpass(make_pink_noise(n, rng), freq * 0.9, min(3200.0, freq * 3.2), order=2)
    breath /= np.std(breath) + 1e-9

    sig = tone + 0.065 * breath

    # Slow, serene swell envelope
    attack = min(0.85, duration * 0.28)
    release = min(1.2, duration * 0.35)
    env = np.ones(n, dtype=np.float64)
    a_n = max(1, int(attack * SR))
    r_n = max(1, int(release * SR))
    env[:a_n] = (1.0 - np.cos(np.pi * np.linspace(0.0, 1.0, a_n))) * 0.5
    env[-r_n:] = (1.0 + np.cos(np.pi * np.linspace(0.0, 1.0, r_n))) * 0.5

    sig = sig * env
    sig /= np.max(np.abs(sig)) + 1e-9
    return sig * velocity


def rosewood_clack(
    base_freq: float = 690.0,
    duration: float = 0.16,
    velocity: float = 0.85,
    rng: np.random.Generator | None = None,
) -> np.ndarray:
    """
    Physical modal synthesis of a dense carved rosewood 筊杯 hitting wood/mat.
    Crisp, warm, organic hardwood knock — zero synthetic beepiness.
    """
    if rng is None:
        rng = np.random.default_rng(101)
    n = int(duration * SR)
    t = np.arange(n, dtype=np.float64) / SR

    # Dense carved hardwood body modes (inharmonic crescent block ratios)
    modes = [
        (0.42, 0.28, 34.0),   # hollow cavity thump (~290 Hz)
        (1.00, 1.00, 46.0),   # primary wood body ring (~690 Hz)
        (1.57, 0.62, 68.0),   # secondary bending mode
        (2.34, 0.38, 95.0),   # upper hardwood crispness
        (3.52, 0.18, 135.0),  # surface sheen
        (4.85, 0.08, 185.0),  # sharp grain transient
    ]

    body = np.zeros(n, dtype=np.float64)
    for ratio, amp, damp in modes:
        f = base_freq * ratio
        # Slight downward pitch bend during first 4ms (contact compression)
        phase_bend = 0.018 * f * (1.0 - np.exp(-t / 0.003)) * 0.003
        phi0 = rng.uniform(0, 2.0 * np.pi)
        body += amp * np.sin(2.0 * np.pi * f * t + phase_bend + phi0) * np.exp(-t * damp)

    # Crisp 2ms hardwood contact click transient
    noise = bandpass(rng.standard_normal(n), 750.0, 4200.0, order=2)
    click = noise * np.exp(-t * 360.0) * 0.65

    # Soft low surface thud (pillow/table impact)
    thud = np.sin(2.0 * np.pi * 145.0 * t * np.exp(-t * 14.0)) * np.exp(-t * 48.0) * 0.25

    sig = body + click + thud
    attack_n = max(4, int(0.0014 * SR))
    sig[:attack_n] *= np.linspace(0.0, 1.0, attack_n)
    fade_n = min(n, int(0.025 * SR))
    sig[-fade_n:] *= np.linspace(1.0, 0.0, fade_n)

    sig /= np.max(np.abs(sig)) + 1e-9
    return sig * velocity


def wooden_fish_tap(freq: float = 490.0, velocity: float = 0.45, rng: np.random.Generator | None = None) -> np.ndarray:
    """Gentle hollow 木鱼 tap for rhythmic accents."""
    if rng is None:
        rng = np.random.default_rng(202)
    n = int(0.18 * SR)
    t = np.arange(n, dtype=np.float64) / SR
    sig = (
        1.0 * np.sin(2.0 * np.pi * freq * t) * np.exp(-t * 30.0)
        + 0.45 * np.sin(2.0 * np.pi * freq * 1.48 * t) * np.exp(-t * 58.0)
        + 0.16 * np.sin(2.0 * np.pi * freq * 2.65 * t) * np.exp(-t * 110.0)
    )
    click = bandpass(rng.standard_normal(n), 900.0, 3000.0, order=2) * np.exp(-t * 320.0) * 0.35
    sig += click
    attack_n = int(0.0018 * SR)
    sig[:attack_n] *= np.linspace(0.0, 1.0, attack_n)
    sig /= np.max(np.abs(sig)) + 1e-9
    return sig * velocity


def rosewood_settle_rattle(base_freq: float = 680.0, rng: np.random.Generator | None = None) -> np.ndarray:
    """
    Authentic crescent Jiaobei rocking/settling rattle on landing:
    4-5 progressively faster, softer wooden taps as the curved block comes to rest.
    """
    if rng is None:
        rng = np.random.default_rng(303)
    duration = 0.65
    out = np.zeros(int(duration * SR), dtype=np.float64)
    hits = [
        (0.000, 1.00, 1.00),
        (0.118, 0.56, 1.04),
        (0.204, 0.34, 1.08),
        (0.264, 0.18, 1.13),
        (0.305, 0.09, 1.17),
    ]
    for t0, vel, pitch_mul in hits:
        tap = rosewood_clack(base_freq=base_freq * pitch_mul, duration=0.14, velocity=vel, rng=rng)
        start = int(t0 * SR)
        end = min(len(out), start + len(tap))
        out[start:end] += tap[: end - start]
    return out


def stereo_place(buf: np.ndarray, sig: np.ndarray, start_sec: float, pan: float = 0.0, gain: float = 1.0) -> None:
    """Mix mono signal into stereo buffer [2, N] using constant-power panning (-1 L .. +1 R)."""
    start = int(round(start_sec * SR))
    if start < 0 or start >= buf.shape[1]:
        return
    end = min(buf.shape[1], start + len(sig))
    seg = sig[: end - start] * gain
    angle = (pan + 1.0) * (np.pi / 4.0)
    buf[0, start:end] += seg * math.cos(angle)
    buf[1, start:end] += seg * math.sin(angle)


def stereo_hall_reverb(stereo: np.ndarray, wet: float = 0.28, decay_rt60: float = 2.4) -> np.ndarray:
    """
    Lush warm temple hall stereo reverb (4 parallel damped combs + 2 allpasses per channel
    with decorrelated prime delays for wide organic stereo bloom).
    """
    n = stereo.shape[1]
    out = np.zeros_like(stereo)

    comb_delays_l = [1553, 1823, 2111, 2417]
    comb_delays_r = [1601, 1879, 2161, 2467]
    ap_delays_l = [347, 113]
    ap_delays_r = [379, 131]

    for ch, (combs, aps) in enumerate([(comb_delays_l, ap_delays_l), (comb_delays_r, ap_delays_r)]):
        # Cross-feed slight opposite channel for natural room diffusion
        x = 0.78 * stereo[ch] + 0.22 * stereo[1 - ch]
        acc = np.zeros(n, dtype=np.float64)
        for d in combs:
            g = 10.0 ** (-3.0 * (d / SR) / max(0.3, decay_rt60))
            # Warm low-passed feedback comb using scipy lfilter on simplified IIR:
            # H(z) = z^-d / (1 - g*(0.72 + 0.28*z^-1)*z^-d)
            b = np.zeros(d + 1)
            b[d] = 1.0
            a = np.zeros(d + 2)
            a[0] = 1.0
            a[d] = -g * 0.74
            a[d + 1] = -g * 0.26
            acc += lfilter(b, a, x)
        acc *= 0.25

        # Two series allpass diffusers
        for d in aps:
            g_ap = 0.55
            b = np.zeros(d + 1)
            b[0] = -g_ap
            b[d] = 1.0
            a = np.zeros(d + 1)
            a[0] = 1.0
            a[d] = -g_ap
            acc = lfilter(b, a, acc)

        # Warm high-frequency rolloff on reverb tail
        acc = lowpass(acc, 4200.0, order=2)
        out[ch] = (1.0 - wet) * stereo[ch] + wet * acc

    return out


def master_and_export(stereo: np.ndarray, filename: str, target_peak_db: float = -1.5, bitrate: int = 160000) -> dict:
    """Apply clean sub-rumble filter, gentle soft limiter, normalize, and encode to stereo .m4a."""
    os.makedirs(OUT_DIR, exist_ok=True)
    # Remove sub-32Hz DC/rumble
    for ch in range(2):
        stereo[ch] = highpass(stereo[ch], 32.0, order=2)

    # Gentle soft limiting if needed
    peak = float(np.max(np.abs(stereo))) + 1e-9
    target_linear = 10.0 ** (target_peak_db / 20.0)
    stereo = stereo * (target_linear / peak)
    # Soft safety ceiling
    stereo = np.tanh(stereo * 1.02) / math.tanh(1.02) * target_linear

    pcm = np.clip(stereo.T * 32767.0, -32768.0, 32767.0).astype(np.int16)
    rms_db = 20.0 * math.log10(float(np.sqrt(np.mean(stereo ** 2))) + 1e-9)
    peak_db = 20.0 * math.log10(float(np.max(np.abs(stereo))) + 1e-9)

    out_path = os.path.join(OUT_DIR, filename)
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        wav_path = tmp.name
    try:
        wavfile.write(wav_path, SR, pcm)
        subprocess.run(
            ["afconvert", "-f", "m4af", "-d", "aac", "-b", str(bitrate), wav_path, out_path],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    finally:
        if os.path.exists(wav_path):
            os.remove(wav_path)

    return {
        "file": filename,
        "duration_s": round(stereo.shape[1] / SR, 2),
        "size_kb": round(os.path.getsize(out_path) / 1024.0, 1),
        "peak_db": round(peak_db, 1),
        "rms_db": round(rms_db, 1),
    }


# ==============================================================================
# Asset Builders
# ==============================================================================

def build_sfx_launch() -> dict:
    rng = np.random.default_rng(11)
    dur = 0.36
    buf = np.zeros((2, int(dur * SR)), dtype=np.float64)
    n = buf.shape[1]
    t = np.arange(n) / SR
    # Soft airy upward wrist-toss whoosh + gentle finger release wood tick
    whoosh_noise = bandpass(make_pink_noise(n, rng), 320.0, 1450.0, order=2)
    whoosh_env = np.sin(np.pi * np.clip(t / 0.24, 0, 1)) ** 1.6 * np.exp(-t * 5.0)
    whoosh = whoosh_noise * whoosh_env * 0.42
    stereo_place(buf, whoosh, 0.0, pan=0.0, gain=0.8)

    tiny_tick = rosewood_clack(base_freq=860.0, duration=0.07, velocity=0.32, rng=rng)
    stereo_place(buf, tiny_tick, 0.018, pan=-0.08, gain=0.55)

    buf = stereo_hall_reverb(buf, wet=0.14, decay_rt60=0.8)
    return master_and_export(buf, "sfx_launch.m4a", target_peak_db=-5.0)


def build_sfx_clacks() -> list[dict]:
    results = []
    configs = [
        ("sfx_clack_1.m4a", 675.0, 21),
        ("sfx_clack_2.m4a", 735.0, 22),
        ("sfx_clack_3.m4a", 625.0, 23),
    ]
    for name, freq, seed in configs:
        rng = np.random.default_rng(seed)
        buf = np.zeros((2, int(0.42 * SR)), dtype=np.float64)
        tap = rosewood_clack(base_freq=freq, duration=0.18, velocity=0.95, rng=rng)
        stereo_place(buf, tap, 0.005, pan=rng.uniform(-0.12, 0.12), gain=1.0)
        buf = stereo_hall_reverb(buf, wet=0.18, decay_rt60=0.9)
        results.append(master_and_export(buf, name, target_peak_db=-2.0))
    return results


def build_sfx_land_cup1() -> dict:
    """First cup settled: realistic rosewood rocking rattle + warm single guzheng harmonic (A4/D5)."""
    rng = np.random.default_rng(31)
    dur = 1.85
    buf = np.zeros((2, int(dur * SR)), dtype=np.float64)

    rattle = rosewood_settle_rattle(base_freq=690.0, rng=rng)
    stereo_place(buf, rattle, 0.005, pan=-0.18, gain=0.95)

    # Gentle confirmation plucked harmonic note
    plucked = karplus_strong_guzheng(
        note_hz("D5"), duration=1.45, velocity=0.52, brightness=0.58, harmonic_mode=True, rng=rng
    )
    stereo_place(buf, plucked, 0.24, pan=0.15, gain=0.72)

    buf = stereo_hall_reverb(buf, wet=0.26, decay_rt60=1.8)
    return master_and_export(buf, "sfx_land_cup1.m4a", target_peak_db=-2.0)


def build_bgm_temple_zen() -> dict:
    """
    36-second mathematically seamless loop in D Major Pentatonic (D E F# A B):
    Serene temple courtyard guzheng melody + whisper-soft bamboo xiao breath pad
    + occasional distant singing bowl harmonic.
    """
    rng = np.random.default_rng(777)
    loop_sec = 36.0
    tail_sec = 6.0
    total_sec = loop_sec + tail_sec
    buf = np.zeros((2, int(total_sec * SR)), dtype=np.float64)

    # 1. Whisper-soft bamboo xiao breath chords (slow harmonic movement over 36s)
    pad_events = [
        (0.0, 9.5, "D3", 0.16, -0.25),
        (0.4, 9.0, "A3", 0.13, 0.25),
        (9.0, 9.5, "B2", 0.14, -0.20),
        (9.5, 9.0, "F#3", 0.12, 0.22),
        (18.0, 9.5, "E3", 0.14, -0.22),
        (18.5, 9.0, "B3", 0.11, 0.25),
        (27.0, 9.2, "A2", 0.15, -0.25),
        (27.5, 8.8, "E3", 0.12, 0.20),
    ]
    for t0, dur, n_name, vel, pan in pad_events:
        xiao = bamboo_xiao_note(note_hz(n_name), duration=dur, velocity=vel, rng=rng)
        stereo_place(buf, xiao, t0, pan=pan, gain=0.75)

    # 2. Distant singing bowl breathing gently every 12 seconds
    for t0, n_name, pan in [(0.8, "D4", -0.35), (12.8, "A4", 0.35), (24.8, "F#4", -0.20)]:
        bowl = bronze_bowl_chime(note_hz(n_name), duration=7.5, velocity=0.22, mallet_softness=0.045)
        stereo_place(buf, bowl, t0, pan=pan, gain=0.70)

    # 3. Delicate unhurried guzheng pentatonic phrasing (4 serene 9-second phrases)
    # Format: (time_sec, note_name, velocity, brightness, harmonic_mode, pan)
    melody = [
        # Phrase 1 (0 - 9s): D 宫 opening — spacious & welcoming
        (0.50, "D3", 0.44, 0.45, False, -0.30),
        (0.68, "A3", 0.38, 0.50, False, -0.15),
        (0.86, "D4", 0.48, 0.55, False, 0.05),
        (2.10, "F#4", 0.52, 0.58, False, 0.18),
        (3.45, "E4", 0.44, 0.52, False, 0.10),
        (4.20, "D4", 0.46, 0.50, False, 0.00),
        (5.60, "A4", 0.54, 0.62, False, 0.28),
        (6.90, "F#4", 0.42, 0.52, True,  0.22),
        (7.95, "E4", 0.36, 0.48, False, 0.08),

        # Phrase 2 (9 - 18s): Gentle B 羽 reflection
        (9.30, "B2", 0.42, 0.42, False, -0.35),
        (9.52, "F#3", 0.36, 0.48, False, -0.18),
        (9.75, "D4", 0.48, 0.54, False, 0.05),
        (11.15, "B4", 0.50, 0.60, False, 0.32),
        (12.25, "A4", 0.46, 0.55, False, 0.25),
        (13.60, "F#4", 0.44, 0.52, False, 0.15),
        (14.80, "E4", 0.40, 0.50, False, 0.05),
        (16.10, "D4", 0.45, 0.48, True,  -0.05),

        # Phrase 3 (18 - 27s): Flowing breeze upward bloom
        (18.40, "E3", 0.42, 0.44, False, -0.28),
        (18.62, "B3", 0.38, 0.50, False, -0.10),
        (18.85, "E4", 0.46, 0.54, False, 0.10),
        (20.15, "F#4", 0.48, 0.56, False, 0.18),
        (21.10, "A4", 0.52, 0.60, False, 0.26),
        (22.40, "D5", 0.54, 0.64, False, 0.36),
        (23.75, "B4", 0.44, 0.56, False, 0.28),
        (25.10, "A4", 0.42, 0.52, True,  0.20),

        # Phrase 4 (27 - 36s): Calm return home to D 宫
        (27.30, "A2", 0.44, 0.42, False, -0.34),
        (27.54, "E3", 0.36, 0.48, False, -0.18),
        (27.78, "A3", 0.40, 0.52, False, -0.02),
        (29.00, "F#4", 0.48, 0.55, False, 0.16),
        (30.35, "E4", 0.44, 0.50, False, 0.08),
        (31.80, "D4", 0.50, 0.52, False, 0.00),
        (33.30, "A4", 0.38, 0.55, True,  0.24),
        (34.55, "D5", 0.34, 0.58, True,  0.30),
    ]
    for t0, n_name, vel, bright, harm, pan in melody:
        dur = 4.6 if not harm else 3.8
        s = karplus_strong_guzheng(
            note_hz(n_name),
            duration=dur,
            velocity=vel,
            brightness=bright,
            harmonic_mode=harm,
            decay=0.9974,
            rng=rng,
        )
        stereo_place(buf, s, t0, pan=pan, gain=0.92)

    # Apply lush temple hall reverb
    buf = stereo_hall_reverb(buf, wet=0.34, decay_rt60=2.8)

    # Circularly fold the 6-second reverb tail back onto the loop start -> 100% seamless loop!
    loop_n = int(loop_sec * SR)
    tail_n = buf.shape[1] - loop_n
    looped = np.copy(buf[:, :loop_n])
    looped[:, :tail_n] += buf[:, loop_n:]

    return master_and_export(looped, "bgm_temple_zen.m4a", target_peak_db=-3.0, bitrate=160000)


def build_outcome_shengjiao() -> dict:
    """
    聖筊（一平一凸 · 允准大吉）:
    Crisp rosewood settle + luminous bronze 铜磬 + joyful ascending D-pentatonic guzheng arpeggio
    landing on a warm, radiant major pentatonic chord with harmonic sparkle.
    """
    rng = np.random.default_rng(1001)
    dur = 5.4
    buf = np.zeros((2, int(dur * SR)), dtype=np.float64)

    # 1. Realistic wooden settle
    rattle = rosewood_settle_rattle(base_freq=700.0, rng=rng)
    stereo_place(buf, rattle, 0.005, pan=0.14, gain=0.92)

    # 2. Radiant temple 铜磬 chime on D5 + warm bass support D3
    chime = bronze_bowl_chime(note_hz("D5"), duration=4.8, velocity=0.68, mallet_softness=0.015)
    stereo_place(buf, chime, 0.26, pan=0.0, gain=0.88)

    bass = karplus_strong_guzheng(note_hz("D3"), duration=4.4, velocity=0.65, brightness=0.52, decay=0.9978, rng=rng)
    stereo_place(buf, bass, 0.28, pan=-0.25, gain=0.85)

    # 3. Graceful ascending guzheng sweep (刮奏琶音) -> open, auspicious bloom!
    sweep_notes = [
        (0.32, "D4",  0.54, -0.28),
        (0.41, "E4",  0.56, -0.18),
        (0.50, "F#4", 0.60, -0.08),
        (0.59, "A4",  0.64,  0.04),
        (0.68, "B4",  0.62,  0.14),
        (0.78, "D5",  0.74,  0.22),
        (0.95, "F#5", 0.72,  0.30),
        (1.18, "A5",  0.66,  0.36),
    ]
    for t0, n_name, vel, pan in sweep_notes:
        s = karplus_strong_guzheng(
            note_hz(n_name), duration=3.8, velocity=vel, brightness=0.68, decay=0.9975, rng=rng
        )
        stereo_place(buf, s, t0, pan=pan, gain=0.85)

    # 4. Warm closing harmonic resonance
    harm_d6 = karplus_strong_guzheng(note_hz("D6"), duration=3.2, velocity=0.42, brightness=0.72, harmonic_mode=True, rng=rng)
    stereo_place(buf, harm_d6, 1.48, pan=-0.18, gain=0.75)

    pad = bamboo_xiao_note(note_hz("A4"), duration=3.6, velocity=0.18, rng=rng)
    stereo_place(buf, pad, 0.60, pan=0.0, gain=0.65)

    buf = stereo_hall_reverb(buf, wet=0.32, decay_rt60=2.6)
    return master_and_export(buf, "outcome_shengjiao.m4a", target_peak_db=-1.5)


def build_outcome_xiaojiao() -> dict:
    """
    笑筊（两平朝上 · 神明含笑）:
    Playful, light-hearted, whimsical pentatonic bounce with wooden fish accents
    resolving on an open, smiling suspended interval (E4 + A4).
    """
    rng = np.random.default_rng(1002)
    dur = 4.4
    buf = np.zeros((2, int(dur * SR)), dtype=np.float64)

    rattle = rosewood_settle_rattle(base_freq=740.0, rng=rng)
    stereo_place(buf, rattle, 0.005, pan=0.12, gain=0.90)

    # Playful wooden fish rhythmic double-tap
    stereo_place(buf, wooden_fish_tap(520.0, 0.45, rng), 0.34, pan=-0.22, gain=0.65)
    stereo_place(buf, wooden_fish_tap(610.0, 0.40, rng), 0.56, pan=0.22, gain=0.58)

    # Light, smiling, slightly questioning pentatonic motif ending on open E4/A4
    phrase = [
        (0.32, "A4",  0.62, 0.68, False, -0.15),
        (0.49, "B4",  0.58, 0.70, False,  0.00),
        (0.66, "D5",  0.68, 0.72, False,  0.22),
        (0.88, "B4",  0.56, 0.66, False,  0.08),
        (1.06, "A4",  0.60, 0.64, False, -0.05),
        (1.28, "F#4", 0.54, 0.60, False, -0.18),
        (1.52, "E4",  0.64, 0.62, False,  0.12),   # open questioning Shang note
        (1.56, "A4",  0.46, 0.66, True,  -0.16),   # gentle smiling harmonic
        (1.88, "B4",  0.40, 0.68, True,   0.25),   # light upward twinkle
    ]
    for t0, n_name, vel, bright, harm, pan in phrase:
        s = karplus_strong_guzheng(
            note_hz(n_name), duration=2.4, velocity=vel, brightness=bright, harmonic_mode=harm, decay=0.9966, rng=rng
        )
        stereo_place(buf, s, t0, pan=pan, gain=0.88)

    buf = stereo_hall_reverb(buf, wet=0.26, decay_rt60=1.9)
    return master_and_export(buf, "outcome_xiaojiao.m4a", target_peak_db=-1.8)


def build_outcome_yinjiao() -> dict:
    """
    陰筊（两凸朝上 · 机缘未至）:
    Dignified, grounded, contemplative ancient temple bell + low mellow guqin
    descending minor-pentatonic phrase (B 羽 mode). Calm and solemn, never harsh.
    """
    rng = np.random.default_rng(1003)
    dur = 5.2
    buf = np.zeros((2, int(dur * SR)), dtype=np.float64)

    # Deeper, firmer covered-cup thud
    rattle = rosewood_settle_rattle(base_freq=575.0, rng=rng)
    stereo_place(buf, rattle, 0.005, pan=0.10, gain=0.92)

    # Solemn deep temple bell on B2
    bell = bronze_bowl_chime(note_hz("B2"), duration=4.7, velocity=0.78, mallet_softness=0.032, bell_like=True)
    stereo_place(buf, bell, 0.24, pan=0.0, gain=0.92)

    # Slow contemplative guqin descending notes in B 羽 (F#4 -> E4 -> D4 -> B3)
    phrase = [
        (0.45, "F#4", 0.54, 0.44,  0.18),
        (0.95, "E4",  0.50, 0.42,  0.05),
        (1.48, "D4",  0.52, 0.40, -0.08),
        (2.05, "B3",  0.62, 0.38, -0.20),
        (2.12, "B2",  0.58, 0.35,  0.00),
    ]
    for t0, n_name, vel, bright, pan in phrase:
        s = karplus_strong_guzheng(
            note_hz(n_name),
            duration=3.2,
            velocity=vel,
            brightness=bright,
            pluck_pos=0.34,  # mellow guqin finger pluck
            decay=0.9974,
            rng=rng,
        )
        stereo_place(buf, s, t0, pan=pan, gain=0.86)

    xiao = bamboo_xiao_note(note_hz("B3"), duration=3.4, velocity=0.18, rng=rng)
    stereo_place(buf, xiao, 0.90, pan=0.12, gain=0.65)

    buf = stereo_hall_reverb(buf, wet=0.36, decay_rt60=2.9)
    return master_and_export(buf, "outcome_yinjiao.m4a", target_peak_db=-1.8)


def build_outcome_lijiao() -> dict:
    """
    立筊（侧立不倒 · 罕见奇兆）:
    Ethereal, wondrous dual resonant singing bowls + crystalline harmonic cascade
    across three octaves.
    """
    rng = np.random.default_rng(1004)
    dur = 5.8
    buf = np.zeros((2, int(dur * SR)), dtype=np.float64)

    tap = rosewood_clack(base_freq=760.0, duration=0.16, velocity=0.88, rng=rng)
    stereo_place(buf, tap, 0.005, pan=0.0, gain=0.90)

    # Dual ethereal bowls in open fifth (A4 + E5)
    bowl1 = bronze_bowl_chime(note_hz("A4"), duration=5.2, velocity=0.62, mallet_softness=0.025)
    bowl2 = bronze_bowl_chime(note_hz("E5"), duration=5.0, velocity=0.52, mallet_softness=0.025)
    stereo_place(buf, bowl1, 0.22, pan=-0.30, gain=0.88)
    stereo_place(buf, bowl2, 0.42, pan=0.30, gain=0.82)

    # Crystalline guzheng harmonic shimmer ascending across 3 octaves
    shimmer = [
        (0.35, "D4",  0.50, -0.35),
        (0.55, "A4",  0.54, -0.20),
        (0.76, "E5",  0.58, -0.05),
        (0.98, "F#5", 0.56,  0.10),
        (1.20, "A5",  0.60,  0.22),
        (1.45, "D6",  0.56,  0.34),
        (1.85, "A5",  0.42, -0.15),
    ]
    for t0, n_name, vel, pan in shimmer:
        s = karplus_strong_guzheng(
            note_hz(n_name), duration=3.8, velocity=vel, brightness=0.76, harmonic_mode=True, decay=0.9978, rng=rng
        )
        stereo_place(buf, s, t0, pan=pan, gain=0.82)

    pad = bamboo_xiao_note(note_hz("D4"), duration=4.5, velocity=0.20, rng=rng)
    stereo_place(buf, pad, 0.40, pan=0.0, gain=0.70)

    buf = stereo_hall_reverb(buf, wet=0.40, decay_rt60=3.2)
    return master_and_export(buf, "outcome_lijiao.m4a", target_peak_db=-1.5)


def main():
    stats = []
    stats.append(build_sfx_launch())
    stats.extend(build_sfx_clacks())
    stats.append(build_sfx_land_cup1())
    stats.append(build_bgm_temple_zen())
    stats.append(build_outcome_shengjiao())
    stats.append(build_outcome_xiaojiao())
    stats.append(build_outcome_yinjiao())
    stats.append(build_outcome_lijiao())

    print("Generated audio assets in:", OUT_DIR)
    total_kb = 0.0
    for s in stats:
        total_kb += s["size_kb"]
        print(
            f"  - {s['file']:24s} | {s['duration_s']:5.2f}s | {s['size_kb']:6.1f} KB "
            f"| peak {s['peak_db']:+5.1f} dB | rms {s['rms_db']:+5.1f} dB"
        )
    print(f"Total audio bundle size: {total_kb:.1f} KB")


if __name__ == "__main__":
    main()
