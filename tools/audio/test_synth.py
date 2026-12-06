"""Checks the generated sound files (spec v3.2 §3.1). Run: python3 -m pytest -q tools/audio

The manifest comes from synth.SOUNDS (name -> spec), so a sound added to the synthesiser is
checked here without editing this file. Files are decoded with ffmpeg.
"""
import pathlib
import subprocess

import numpy as np
import pytest

import synth

AUDIO = pathlib.Path(__file__).resolve().parents[2] / "game" / "assets" / "audio"
NAMES = sorted(synth.SOUNDS)
PLANETS = ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect",
           "mnemosyne", "abyssia", "terminus", "lumen"]
_cache = {}


def probe(name):
    """(sample rate, channels) of an .ogg file."""
    out = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries",
                          "stream=sample_rate,channels", "-of", "csv=p=0", str(AUDIO / f"{name}.ogg")],
                         capture_output=True, text=True, check=True).stdout.strip().split(",")
    return int(out[0]), int(out[1])


def decode(name):
    """Float samples, shape (frames, channels)."""
    if name not in _cache:
        _, ch = probe(name)
        raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(AUDIO / f"{name}.ogg"), "-f", "f32le", "-"],
                             capture_output=True, check=True).stdout
        _cache[name] = np.frombuffer(raw, dtype="<f4").reshape(-1, ch)
    return _cache[name]


def test_manifest_covers_the_game():
    want = ["ui_click", "ui_hover", "ui_open", "ui_close", "ui_error", "jump", "land_soft", "land_hard",
            "breath_loop", "breath_hard_loop", "laser_start", "laser_loop", "laser_stop", "laser_sizzle_loop",
            "scan_loop", "scan_done", "capture_start", "capture_loop", "capture_stop", "capture",
            "warp_charge", "warp_jump", "warp_arrive", "warp", "thunder_near", "thunder_far", "rain_loop",
            "wind_loop", "geyser", "lava_loop", "river_loop", "hit", "warn_siren", "alarm_low_o2",
            "rocket_loop", "core_get", "market_murmur", "splash", "music_intro"]
    want += ["step_%s" % s for s in synth.SURFACES]
    want += ["creature_%s" % v for v in synth.VOICES]
    want += ["amb_%s" % p for p in PLANETS]
    for n in want:
        assert n in synth.SOUNDS, n
    for s in synth.SURFACES:   # 4 variants of every footstep
        for v in ("_1", "_2", "_3"):
            assert "step_%s%s" % (s, v) in synth.SOUNDS
    for p in PLANETS:
        if p != "novaterra":   # the hub has no cave
            assert "amb_%s_cave" % p in synth.SOUNDS
    assert "step_rock_cave" in synth.SOUNDS and "land_hard_cave" in synth.SOUNDS


@pytest.mark.parametrize("name", NAMES)
def test_file_exists_44k(name):
    assert (AUDIO / f"{name}.ogg").exists(), name
    sr, ch = probe(name)
    assert sr == 44100
    assert ch == (2 if synth.SOUNDS[name].stereo else 1)


@pytest.mark.parametrize("name", NAMES)
def test_duration_and_peak(name):
    x = decode(name)
    lo, hi = synth.SOUNDS[name].dur
    sec = x.shape[0] / 44100.0
    assert lo <= sec <= hi, "%s lasts %.2f s, expected %.2f..%.2f" % (name, sec, lo, hi)
    peak = float(np.max(np.abs(x)))
    assert peak < 0.99, "%s clips (peak %.3f)" % (name, peak)
    assert peak > 0.05, "%s is silent" % name


@pytest.mark.parametrize("name", [n for n in NAMES if synth.SOUNDS[n].loop])
def test_loop_wraps_near_zero(name):
    """A loop starts and ends close to zero, and the jump across the wrap is no bigger than
    the loop's ordinary sample-to-sample steps (no click when it repeats)."""
    x = decode(name)
    assert np.max(np.abs(x[0])) < 0.03, "%s starts at %s" % (name, x[0])
    assert np.max(np.abs(x[-1])) < 0.06, "%s ends at %s" % (name, x[-1])
    step = np.abs(np.diff(x, axis=0))
    wrap = np.max(np.abs(x[0] - x[-1]))
    assert wrap <= max(0.02, 3.0 * float(np.percentile(step, 99))), name


def _variant_groups():
    groups = {}
    for n, sp in synth.SOUNDS.items():
        groups.setdefault((sp.base, sp.cave), []).append(n)
    return [sorted(v) for v in groups.values() if len(v) > 1]


@pytest.mark.parametrize("group", _variant_groups(), ids=lambda g: g[0])
def test_variants_differ(group):
    a = decode(group[0])
    for other in group[1:]:
        b = decode(other)
        n = min(len(a), len(b))
        diff = np.sqrt(np.mean((a[:n] - b[:n]) ** 2))
        ref = np.sqrt(np.mean(a[:n] ** 2)) + 1e-9
        assert len(a) != len(b) or diff > 0.1 * ref, "%s and %s are the same sound" % (group[0], other)


def test_cave_variant_has_reverb_tail():
    """The baked cave version rings on after the dry sound has ended."""
    dry = decode("step_rock")
    wet = decode("step_rock_cave")
    assert len(wet) > len(dry) + 44100 * 0.5
    tail = wet[len(dry) + 2205:]
    assert np.sqrt(np.mean(tail ** 2)) > 1e-3


def test_ambiences_are_stereo_and_wide():
    for p in PLANETS:
        x = decode("amb_" + p)
        assert x.shape[1] == 2
        corr = np.corrcoef(x[:, 0], x[:, 1])[0, 1]
        assert corr < 0.95, "amb_%s is mono in disguise (corr %.2f)" % (p, corr)


def test_render_is_reproducible():
    a = synth.render("step_sand_1")
    b = synth.render("step_sand_1")
    assert np.array_equal(a, b)


def test_footsteps_have_surface_character():
    """Spectral centroids put the surfaces in a physically sensible order: soft grass and
    water lower and duller than crunchy snow / gritty rock, metal rings longest."""
    def centroid(x):
        m = x.mean(axis=1) if x.ndim == 2 else x
        s = np.abs(np.fft.rfft(m))
        f = np.fft.rfftfreq(len(m), 1 / 44100)
        return float(np.sum(f * s) / np.sum(s))

    def ring(x):   # seconds above -40 dB of the peak
        m = np.abs(x.mean(axis=1) if x.ndim == 2 else x)
        above = np.where(m > m.max() * 0.01)[0]
        return (above[-1] - above[0]) / 44100

    c = {s: centroid(decode("step_" + s)) for s in synth.SURFACES}
    assert c["snow"] > c["grass"]
    assert c["rock"] > c["water"]
    assert ring(decode("step_metal")) > ring(decode("step_sand"))


def test_v4_disasters_files():
    """v4 sounds (registered by synth.v4_disasters(), the way __main__ builds them): every file
    exists at 44.1 kHz with the right channels, length and level; the loop wraps cleanly; the
    new surfaces have four footstep variants; the ice step is brighter than mud and ash."""
    names = synth.v4_disasters()
    for base in ["step_gravel", "step_mud", "step_ash", "step_ice", "eruption_roar", "quake_rumble",
                 "ground_crack", "wave_crash", "meteor_boom", "boulder_roll"]:
        assert base in names, base
    for s in synth.V4_SURFACES:
        for v in ("_1", "_2", "_3"):
            assert "step_%s%s" % (s, v) in names
    for name in names:
        test_file_exists_44k(name)
        test_duration_and_peak(name)
        if synth.SOUNDS[name].loop:
            test_loop_wraps_near_zero(name)

    def centroid(x):
        m = x.mean(axis=1) if x.ndim == 2 else x
        s = np.abs(np.fft.rfft(m))
        f = np.fft.rfftfreq(len(m), 1 / 44100)
        return float(np.sum(f * s) / np.sum(s))

    assert centroid(decode("step_ice")) > centroid(decode("step_mud"))
    assert centroid(decode("step_ice")) > centroid(decode("step_ash"))
    assert centroid(decode("quake_rumble")) < centroid(decode("ground_crack"))


def test_v44_horror_files():
    """v4.4 sounds (synth.v44_horrors(), registered the way __main__ builds them): the stalker's knee
    clicks and the split face, three and two variants with a cave version each, at 44.1 kHz with the
    right length and level; the clicks are short sharp transients (most energy above 1 kHz)."""
    names = synth.v44_horrors()
    for base, nv in (("creature_click", 3), ("creature_split", 2)):
        for v in range(nv):
            nm = base if v == 0 else "%s_%d" % (base, v)
            assert nm in names and nm.replace(base, base + "_cave") in names, nm
    for name in names:
        test_file_exists_44k(name)
        test_duration_and_peak(name)
    x = decode("creature_click")[:, 0]
    s = np.abs(np.fft.rfft(x))
    f = np.fft.rfftfreq(len(x), 1 / 44100)
    assert float(np.sum(s[f > 1000]) / np.sum(s)) > 0.6, "the clicks are bright and dry"


def test_v47_horror_plant_files():
    """v4.7 sounds (synth.v47_horror_plants(), registered the way __main__ builds them): the eye bloom's
    lids shutting, the pitcher pods breathing, gaping and snapping, each with variants and a cave version,
    at 44.1 kHz with the right length and level. The snap is a sharp attack (its loudest moment within
    0.15 s of its start); the breath is a slow swell (its loudest stretch well inside it)."""
    names = synth.v47_horror_plants()
    for base, nv in (("creature_shut", 2), ("creature_breath", 2), ("creature_gape", 2), ("creature_snap", 3)):
        for v in range(nv):
            nm = base if v == 0 else "%s_%d" % (base, v)
            assert nm in names and nm.replace(base, base + "_cave") in names, nm
    for name in names:
        test_file_exists_44k(name)
        test_duration_and_peak(name)
    x = np.abs(decode("creature_snap")[:, 0])
    assert int(np.argmax(x)) < 0.15 * 44100, "the snap is sudden"
    b = decode("creature_breath")[:, 0]
    w = int(0.1 * 44100)
    rms = np.sqrt(np.convolve(b ** 2, np.ones(w) / w, "valid"))
    k = int(np.argmax(rms)) / 44100.0
    assert 0.4 < k < len(b) / 44100.0 - 0.3, "the breath swells and fades (%.2f s)" % k
