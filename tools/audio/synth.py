"""Synthesise all game sounds with numpy and encode them to Ogg Vorbis (ffmpeg).
Run: python3 tools/audio/synth.py   -> game/assets/audio/*.ogg
Everything is generated from code, so there are no third-party audio licences.
"""
import pathlib
import subprocess
import tempfile
import wave

import sys

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "audio"
SR = 22050
rng = np.random.default_rng(7)


def t(sec):
    return np.arange(int(SR * sec)) / SR


def env(n, a=0.01, r=0.2):
    e = np.ones(n)
    na, nr = int(SR * a), int(SR * r)
    if na:
        e[:na] = np.linspace(0, 1, na)
    if nr:
        e[-nr:] *= np.linspace(1, 0, nr)
    return e


def lowpass(x, k):
    k = max(1, int(k))
    return np.convolve(x, np.ones(k) / k, mode="same")


def noise(sec):
    return rng.uniform(-1, 1, int(SR * sec))


ONLY = set(sys.argv[1:])  # optional: names to (re)generate, e.g. `synth.py rocket_loop`


def save(name, x, loop=False):
    if ONLY and name not in ONLY:
        return
    x = np.asarray(x, dtype=np.float64)
    if loop:
        f = int(SR * 0.05)
        x[:f] *= np.linspace(0, 1, f)
        x[-f:] *= np.linspace(1, 0, f)
    peak = np.max(np.abs(x)) or 1.0
    x = (x / peak * 0.85 * 32767).astype(np.int16)
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        with wave.open(tmp.name, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(SR)
            w.writeframes(x.tobytes())
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", tmp.name, "-c:a", "libvorbis", "-q:a", "3",
                        str(OUT / f"{name}.ogg")], check=True)
    print(name)


def sfx():
    tt = t(0.05)
    save("ui_click", np.sin(2 * np.pi * 1300 * tt) * env(len(tt), 0.002, 0.04))
    tt = t(1.0)
    save("scan_loop", np.sin(2 * np.pi * (700 + 220 * np.sin(2 * np.pi * 3 * tt)) * tt) * 0.5 + np.sin(2 * np.pi * 1400 * tt) * 0.15, loop=True)
    notes = [523.25, 659.25, 783.99, 1046.5]
    parts = []
    for i, f in enumerate(notes):
        tt = t(0.16)
        parts.append(np.sin(2 * np.pi * f * tt) * env(len(tt), 0.005, 0.12) * (0.8 + 0.05 * i))
    save("scan_done", np.concatenate(parts))
    tt = t(0.55)
    save("capture", np.sin(2 * np.pi * (900 - 600 * tt / 0.55) * tt + 3 * np.sin(2 * np.pi * 18 * tt)) * env(len(tt), 0.01, 0.2))
    tt = t(0.25)
    zap = np.sign(np.sin(2 * np.pi * (1600 - 3000 * tt) * tt)) * 0.4 + noise(0.25) * 0.3
    save("laser", zap * env(len(tt), 0.002, 0.15))
    tt = t(0.25)
    save("hit", (np.sin(2 * np.pi * 70 * tt) + lowpass(noise(0.25), 20) * 0.6) * env(len(tt), 0.002, 0.2))
    tt = t(1.2)
    siren = np.sin(2 * np.pi * np.where((tt * 2.5) % 1 < 0.5, 880, 660) * tt)
    save("warn_siren", siren * env(len(tt), 0.01, 0.1) * 0.8)
    tt = t(0.5)
    save("alarm_low_o2", np.sin(2 * np.pi * 1000 * tt) * ((tt * 8) % 1 < 0.5) * env(len(tt), 0.0, 0.05))
    tt = t(0.09)
    save("step", lowpass(noise(0.09), 12) * env(len(tt), 0.002, 0.07))
    tt = t(0.3)
    save("jump", lowpass(noise(0.3), 6) * np.linspace(0.2, 1, len(tt)) * env(len(tt), 0.01, 0.15))
    tt = t(0.6)
    save("splash", lowpass(noise(0.6), 4) * np.exp(-tt * 6))
    tt = t(2.2)
    save("geyser", lowpass(noise(2.2), 3) * env(len(tt), 0.3, 0.8))
    tt = t(2.6)
    save("thunder", (lowpass(noise(2.6), 60) * 3 + lowpass(noise(2.6), 8) * np.exp(-tt * 12)) * np.exp(-tt * 1.2))
    tt = t(3.0)
    save("warp", np.sin(2 * np.pi * (80 + 600 * (tt / 3.0) ** 2) * tt) * 0.6 + lowpass(noise(3.0), 4) * np.linspace(0, 0.5, len(tt)))
    tt = t(2.2)
    chord = sum(np.sin(2 * np.pi * f * tt) for f in (392, 493.9, 587.3, 784)) / 4
    save("core_get", chord * (0.7 + 0.3 * np.sin(2 * np.pi * 6 * tt)) * env(len(tt), 0.05, 1.2))


def pad(freqs, sec, wob=0.15):
    tt = t(sec)
    x = np.zeros(len(tt))
    for i, f in enumerate(freqs):
        for d in (-0.6, 0.6):
            x += np.sin(2 * np.pi * (f + d) * tt + i) * (1.0 / (i + 1)) * (0.8 + wob * np.sin(2 * np.pi * 0.07 * tt + i))
    return x / len(freqs)


def ambience():
    sec = 20.0
    tt = t(sec)
    wind = lowpass(noise(sec), 40)
    gust = 0.5 + 0.5 * np.sin(2 * np.pi * tt / sec * 2)
    amb = {
        "novaterra": pad([110, 165, 220], sec) * 0.5 + lowpass(noise(sec), 25) * 0.25,
        "aether": pad([98, 147, 196], sec) * 0.45 + lowpass(noise(sec), 30) * (0.5 + 0.5 * np.sin(2 * np.pi * tt / 5.0)) * 0.9,
        "verdant": pad([123, 185], sec) * 0.35 + wind * 0.4 + np.sin(2 * np.pi * 4200 * tt) * ((tt * 13) % 1 < 0.08) * 0.08,
        "solaris": wind * (0.6 + 0.6 * gust) + pad([87, 131], sec) * 0.3,
        "pyro": lowpass(noise(sec), 120) * 2.5 + (rng.uniform(0, 1, len(tt)) > 0.9993) * 0.6 + pad([55, 82], sec) * 0.4,
        "glacies": wind * (0.4 + 0.8 * gust) + pad([196, 294, 392], sec) * 0.25,
        "architect": pad([130.8, 196, 261.6, 329.6], sec) * 0.6 + lowpass(noise(sec), 50) * 0.2,
    }
    for k, x in amb.items():
        save(f"amb_{k}", x, loop=True)
    # intro music: slow chord progression
    chords = [[110, 164.8, 220, 277.2], [98, 146.8, 196, 246.9], [87.3, 130.8, 174.6, 220], [98, 146.8, 196, 293.7]]
    parts = [pad(c, 12.5, 0.25) * env(int(SR * 12.5), 2.0, 2.0) for c in chords]
    save("music_intro", np.concatenate(parts))


def v3():
    """Sounds added in v3: rocket suit roar."""
    sec = 2.0
    tt = t(sec)
    roar = lowpass(noise(sec), 8) * 0.9 + lowpass(noise(sec), 60) * 0.6 + np.sin(2 * np.pi * 55 * tt) * 0.25
    save("rocket_loop", roar * (0.9 + 0.1 * np.sin(2 * np.pi * 9 * tt)), loop=True)
    # Corvus ambiences (20 s loops)
    sec = 20.0
    tt = t(sec)
    wind = lowpass(noise(sec), 40)
    gust = 0.5 + 0.5 * np.sin(2 * np.pi * tt / sec * 2)
    chime = np.sin(2 * np.pi * 1318.5 * tt) * np.exp(-((tt % 5.0) * 1.6)) * 0.18
    save("amb_mnemosyne", wind * (0.5 + 0.5 * gust) + pad([73.4, 110, 146.8], sec, 0.1) * 0.4 + chime, loop=True)
    throb = 0.55 + 0.45 * np.sin(2 * np.pi * 0.8 * tt) ** 8
    drone = pad([32.7, 49, 65.4], sec, 0.05) * throb
    eerie = pad([466.2, 493.9, 698.5], sec, 0.4) * 0.12
    save("amb_abyssia", drone * 0.9 + eerie + lowpass(noise(sec), 20) * 0.2, loop=True)
    save("amb_terminus", wind * (0.8 + 0.9 * gust) + lowpass(noise(sec), 120) * 0.6 + pad([41.2, 61.7], sec) * 0.35, loop=True)
    shimmer = pad([880, 1108.7, 1318.5, 1760], sec, 0.5) * (0.6 + 0.4 * np.sin(2 * np.pi * 0.25 * tt))
    # market murmur: many band-limited "voices" with their own slow loudness + a few clinks
    rngm = np.random.default_rng(12)
    voices = np.zeros(len(tt))
    for k in range(14):
        f0 = rngm.uniform(140, 320)
        v = lowpass(noise(sec), int(rngm.uniform(6, 14))) * np.sin(2 * np.pi * f0 * tt + rngm.uniform(0, 6))
        voices += v * (0.4 + 0.6 * np.clip(np.sin(2 * np.pi * rngm.uniform(0.15, 0.6) * tt + rngm.uniform(0, 6)), 0, 1))
    clinks = (rngm.uniform(0, 1, len(tt)) > 0.99985) * 1.0
    clinks = np.convolve(clinks, np.sin(2 * np.pi * 2400 * np.arange(800) / SR) * np.exp(-np.arange(800) / 120.0), mode="same")
    save("market_murmur", voices * 0.6 + lowpass(noise(sec), 30) * 0.3 + clinks * 0.3, loop=True)
    save("amb_lumen", shimmer * 0.35 + pad([110, 164.8], sec) * 0.3 + lowpass(noise(sec), 30) * 0.15, loop=True)


if __name__ == "__main__":
    sfx()
    ambience()
    v3()
