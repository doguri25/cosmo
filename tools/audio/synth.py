"""Synthesise every game sound from code and encode it as Ogg Vorbis (spec v3.2 §3.1).

    python3 tools/audio/synth.py                  -> game/assets/audio/*.ogg (all; stale files removed)
    python3 tools/audio/synth.py step_sand rain_loop   -> only these (a base name includes its variants)

44.1 kHz, Vorbis q6, stereo where space matters (ambiences, weather, warp, music). The sounds
are physically motivated rather than beeps:
  * granular synthesis for many small impacts (sand and snow crunch, gravel, rain, babbling water)
  * modal synthesis (damped resonances) for struck metal, glass, stone and ice
  * Minnaert bubbles (pitch-rising damped sines) for water, lava and ooze
  * source-filter voices (glottal pulse train -> formant resonators) for creatures and the crowd
  * thunder as N-waves from a tortuous lightning channel, with distance-dependent air absorption
  * a synthetic exponential-decay impulse response (frequency-dependent decay, early reflections)
    convolved into the "_cave" variants, because the web build cannot run bus reverb
Loops are built circularly (periodic noise from shaped spectra, FFT-domain filtering, events that
wrap around the end) so they repeat without a seam. Each sound has a fixed seed derived from its
name: the output is reproducible and does not depend on which other sounds are generated.
Everything is generated here: no recordings, no third-party audio.
"""
import pathlib
import subprocess
import sys
import zlib
from dataclasses import dataclass, field
from multiprocessing import Pool

import numpy as np
from scipy import signal

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "audio"
SR = 44100
PEAK = 0.891          # -1 dBFS for one-shots
LOOP_RMS = 0.12       # loops are normalised by loudness (about -18 dBFS), capped at PEAK
CAVE_TAIL = 2.6       # seconds a "_cave" variant may ring past its dry length
TAU = 2 * np.pi

SURFACES = ["sand", "rock", "snow", "grass", "metal", "water"]
VOICES = ["chirp", "trill", "growl", "screech", "rumble", "shimmer", "gurgle"]
PLANETS = ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect",
           "mnemosyne", "abyssia", "terminus", "lumen"]


@dataclass
class Spec:
    fn: object
    base: str
    var: int
    dur: tuple
    loop: bool
    stereo: bool
    cave: bool
    kw: dict = field(default_factory=dict)


SOUNDS = {}


def sound(name, dur, loop=False, variants=1, cave=False, stereo=False, **kw):
    """Registers a generator fn(r, v, **kw) -> samples ((n,) mono or (n, 2) stereo).
    Variants are name, name_1, name_2 ...; cave=True adds name_cave, name_cave_1 ... (stereo)."""
    def deco(fn):
        for v in range(variants):
            vn = name if v == 0 else "%s_%d" % (name, v)
            SOUNDS[vn] = Spec(fn, name, v, dur, loop, stereo, False, kw)
            if cave:
                cn = name + "_cave" + ("" if v == 0 else "_%d" % v)
                SOUNDS[cn] = Spec(fn, name, v, (dur[0], dur[1] + CAVE_TAIL), False, True, True, kw)
        return fn
    return deco


# ====================================================================== basic DSP
def n_of(sec):
    return int(round(sec * SR))


def tt(n):
    return np.arange(n) / SR


def sos(kind, f, order=2):
    return signal.butter(order, f, btype=kind, fs=SR, output="sos")


def lp(x, f, order=2):
    return signal.sosfilt(sos("lowpass", min(f, SR * 0.45), order), x, axis=0)


def hp(x, f, order=2):
    return signal.sosfilt(sos("highpass", f, order), x, axis=0)


def bp(x, lo, hi, order=2):
    return signal.sosfilt(sos("bandpass", (lo, min(hi, SR * 0.45)), order), x, axis=0)


def peak(x, f, q):
    b, a = signal.iirpeak(f, q, fs=SR)
    return signal.lfilter(b, a, x, axis=0)


def white(r, n):
    return r.standard_normal(n)


def shaped_noise(r, n, slope_db=-3.0, channels=1):
    """Periodic coloured noise from a shaped random spectrum (slope in dB/octave: 0 white,
    -3 pink, -6 brown). Being an inverse FFT it is circular: it loops without a seam."""
    k = n // 2 + 1
    f = np.fft.rfftfreq(n, 1 / SR)
    f[0] = f[1]
    g = (f / 1000.0) ** (slope_db / 6.0206)
    out = []
    for _ in range(channels):
        X = (r.standard_normal(k) + 1j * r.standard_normal(k)) * g
        X[0] = 0
        x = np.fft.irfft(X, n)
        out.append(x / (np.std(x) + 1e-12))
    return out[0] if channels == 1 else np.stack(out, 1)


def pink(r, n, channels=1):
    return shaped_noise(r, n, -3.0, channels)


def brown(r, n, channels=1):
    return shaped_noise(r, n, -6.0, channels)


def cshape(x, fn):
    """Circular (zero-phase) filtering: multiplies the spectrum by fn(freq_hz)."""
    n = x.shape[0]
    H = fn(np.fft.rfftfreq(n, 1 / SR))
    X = np.fft.rfft(x, axis=0)
    if x.ndim == 2:
        H = H[:, None]
    return np.fft.irfft(X * H, n, axis=0)


def cfilt(x, kind, f, order=2):
    """Circular Butterworth magnitude response (loops stay seamless)."""
    s = sos(kind, f, order)

    def H(freqs):
        _, h = signal.sosfreqz(s, worN=freqs, fs=SR)
        return np.abs(h)
    return cshape(x, H)


def cband(x, fc, octaves):
    """Circular smooth band (gaussian in log frequency)."""
    def H(f):
        f = np.maximum(f, 1.0)
        return np.exp(-0.5 * (np.log2(f / fc) / octaves) ** 2)
    return cshape(x, H)


def cconv(x, ir):
    """Circular convolution (reverb on a loop wraps its tail into the start)."""
    n = x.shape[0]
    if ir.shape[0] > n:
        ir = ir[:n]
    X = np.fft.rfft(x, axis=0)
    pad = np.zeros((n,) + ir.shape[1:])
    pad[:ir.shape[0]] = ir
    H = np.fft.rfft(pad, axis=0)
    if X.ndim == 1 and H.ndim == 2:
        X = X[:, None]
    if X.ndim == 2 and H.ndim == 1:
        H = H[:, None]
    return np.fft.irfft(X * H, n, axis=0)


def cformants(x, freqs, bws, gains=None):
    """Circular formant filter (sum of resonance magnitudes) for loops."""
    gains = gains or [1.0] * len(freqs)

    def H(f):
        h = np.zeros_like(f)
        for fc, b, g in zip(freqs, bws, gains):
            h += g / np.sqrt(1 + ((f - fc) / (b / 2)) ** 2)
        return h
    return cshape(x, H)


def cvowel(n, f0, freqs, bws, r, tilt=1.0):
    """Periodic sung vowel by additive synthesis: harmonics of f0 weighted by formant peaks.
    f0 must be a multiple of 1/loop length for the loop to stay seamless."""
    t = np.arange(n) / SR
    x = np.zeros(n)
    k = 1
    while k * f0 < 5000:
        f = k * f0
        a = sum(1 / np.sqrt(1 + ((f - fc) / (b / 2)) ** 2) for fc, b in zip(freqs, bws)) / k ** tilt
        x += a * np.sin(TAU * f * t + r.uniform(0, TAU))
        k += 1
    return x


def cenv(r, n, kmax=8, lo=0.0, hi=1.0, power=1.0, tilt=0.9):
    """Smooth random envelope that is periodic over n samples (kmax cycles at most)."""
    ph = np.arange(n) / n
    e = np.zeros(n)
    for k in range(1, kmax + 1):
        e += r.standard_normal() / k ** tilt * np.cos(TAU * k * ph + r.uniform(0, TAU))
    e = (e - e.min()) / (e.max() - e.min() + 1e-12)
    return lo + (hi - lo) * e ** power


def add(out, x, start, wrap=False):
    """Adds x into out at sample `start` (wrapping around the end for loops)."""
    n = out.shape[0]
    start = int(start)
    m = x.shape[0]
    if wrap:
        idx = (start + np.arange(m)) % n
        if m >= n:
            idx, x = idx[:n], x[:n]
        out[idx] += x
        return
    if start >= n or start + m <= 0:
        return
    a, b = max(0, start), min(n, start + m)
    out[a:b] += x[a - start:b - start]


def pan(x, p):
    """Equal-power pan of a mono signal, p in -1 (left) .. 1 (right)."""
    a = (np.clip(p, -1, 1) + 1) * np.pi / 4
    return np.stack([x * np.cos(a), x * np.sin(a)], 1)


def stereo(x):
    return x if x.ndim == 2 else np.stack([x, x], 1)


def mono(x):
    return x if x.ndim == 1 else x.mean(axis=1)


def env_exp(n, attack, decay):
    t = tt(n)
    return (1 - np.exp(-t / max(attack, 1e-5))) * np.exp(-t / max(decay, 1e-5))


def env_ar(n, attack, release, curve=2.0):
    """Rise over `attack` s, hold, fall over the last `release` s (raised-sine edges)."""
    e = np.ones(n)
    na, nr = min(n, n_of(attack)), min(n, n_of(release))
    if na:
        e[:na] = np.sin(np.linspace(0, np.pi / 2, na)) ** curve
    if nr:
        e[n - nr:] *= np.cos(np.linspace(0, np.pi / 2, nr)) ** curve
    return e


def hann_burst(r, sec, lo=None, hi=None):
    n = max(8, n_of(sec))
    x = white(r, n) * np.hanning(n)
    if lo and hi:
        x = bp(x, lo, hi)
    return x


def damped(f, tau, sec, phase=0.0, glide=0.0, attack=0.0004):
    """Damped sinusoid (one mode); glide = relative frequency change per second."""
    n = n_of(sec)
    t = tt(n)
    freq = f * (1 + glide * t)
    ph = TAU * np.cumsum(freq) / SR + phase
    return np.sin(ph) * np.exp(-t / tau) * (1 - np.exp(-t / attack))


def modal(r, freqs, taus, amps, sec, detune=0.0):
    """Struck object: sum of damped modes with random phases (and optional detune)."""
    x = np.zeros(n_of(sec))
    for f, d, a in zip(freqs, taus, amps):
        f2 = f * (1 + r.uniform(-detune, detune))
        if f2 < SR * 0.45:
            x += a * damped(f2, d, sec, r.uniform(0, TAU))
    return x


def bubble(f0, amp=1.0, rise=0.1, sec=None):
    """Minnaert bubble: a damped sine whose pitch rises as the bubble nears the surface
    (decay rate after van den Doel: d = 0.13 f + 0.0072 f^1.5)."""
    d = 0.13 * f0 + 0.0072 * f0 ** 1.5
    d = d * 0.35      # a little longer ring than the strict model: audible "plink"
    if sec is None:
        sec = min(0.3, 7.0 / d)
    n = max(8, n_of(sec))
    t = tt(n)
    freq = f0 * (1 + rise * d * t)
    return amp * np.sin(TAU * np.cumsum(freq) / SR) * np.exp(-d * t) * (1 - np.exp(-t / 0.0006))


def grains(r, n, t0, t1, rate, shape=(1.2, 2.5), sigma=0.6):
    """Impulse train: Poisson onsets in [t0, t1] (beta-shaped density), log-normal amplitudes."""
    count = r.poisson(max(0.0, rate * (t1 - t0)))
    imp = np.zeros(n)
    if count == 0:
        return imp
    times = t0 + (t1 - t0) * r.beta(shape[0], shape[1], count)
    idx = (times * SR).astype(int)
    amps = r.lognormal(0, sigma, count) * r.choice([-1.0, 1.0], count)
    ok = idx < n
    np.add.at(imp, idx[ok], amps[ok])
    return imp


def conv(x, k):
    return signal.fftconvolve(x, k)[:x.shape[0]]


def saw(phase):
    return 2.0 * (phase % 1.0) - 1.0


def glottal(f0, r=None, jitter=0.0, shimmer=0.0):
    """Voice source: band-limited-ish pulse train following the f0 curve (Hz per sample)."""
    f = np.asarray(f0, float)
    if r is not None and jitter > 0:
        f = f * (1 + jitter * lp(r.standard_normal(len(f)), 40) * 4)
    ph = np.cumsum(f) / SR
    x = saw(ph) - lp(saw(ph), 30)       # zero-mean saw
    x = lp(x, 3800, 2)                  # spectral tilt of the glottis
    if r is not None and shimmer > 0:
        x *= 1 + shimmer * lp(r.standard_normal(len(f)), 30) * 4
    return x


def formants(x, freqs, bws, gains=None):
    """Parallel formant resonators (vocal tract)."""
    gains = gains or [1.0] * len(freqs)
    y = np.zeros_like(x)
    for f, b, g in zip(freqs, bws, gains):
        y += g * peak(x, f, f / b)
    return y


def contour(r, n, start, mid, end):
    """Pitch contour start -> mid -> end (smooth)."""
    t = np.linspace(0, 1, n)
    c = start + (mid - start) * np.sin(np.pi * np.minimum(t * 2, 1) / 2) ** 2
    c = np.where(t > 0.5, mid + (end - mid) * np.sin(np.pi * (t - 0.5)) ** 2, c)
    return c


# ====================================================================== space
def make_ir(r, t60=2.0, predelay=0.012, early=10, early_span=0.05, hf_damp=0.45, sec=None, width=1.0):
    """Synthetic room impulse response, stereo: early reflections + exponentially decaying
    noise whose high bands die faster (air and wall absorption)."""
    sec = sec or t60 * 1.1
    n = n_of(sec)
    t = tt(n)
    ir = np.zeros((n, 2))
    bands = [("lowpass", 300, 1.15), ("bandpass", (300, 1500), 1.0), ("bandpass", (1500, 5000), 0.8),
             ("highpass", 5000, hf_damp)]
    late_on = 1 - np.exp(-np.maximum(t - predelay, 0) / 0.025)
    late_on[t < predelay] = 0
    common = white(r, n)
    for c in range(2):
        noise = common * (1 - width) + white(r, n) * width
        acc = np.zeros(n)
        for kind, f, k in bands:
            acc += signal.sosfilt(sos(kind, f, 2), noise) * np.exp(-6.91 * t / (t60 * k))
        ir[:, c] = acc * late_on * 0.5
        for _ in range(early):
            d = predelay * 0.4 + r.uniform(0, early_span)
            i = n_of(d)
            if i < n:
                ir[i, c] += r.uniform(0.3, 0.9) * r.choice([-1, 1]) * np.exp(-d / 0.08)
    ir /= np.sqrt(np.sum(ir ** 2, axis=0, keepdims=True)) + 1e-12
    return ir


_CAVE_IR = None


def cave_ir():
    global _CAVE_IR
    if _CAVE_IR is None:
        _CAVE_IR = make_ir(np.random.default_rng(1601), t60=2.3, predelay=0.018, early=14,
                           early_span=0.09, hf_damp=0.4, sec=CAVE_TAIL)
    return _CAVE_IR


def reverb(x, ir, wet_ratio=0.5, dry=1.0):
    """Stereo reverb: wet energy = wet_ratio x dry energy."""
    x = np.asarray(x, float)
    m = mono(x)
    wet = np.stack([signal.fftconvolve(m, ir[:, c]) for c in range(2)], 1)
    e_dry = np.sum(m ** 2) + 1e-12
    wet *= np.sqrt(wet_ratio * e_dry / (np.sum(wet ** 2) / 2 + 1e-12))
    out = np.zeros((wet.shape[0], 2))
    out[:x.shape[0]] += stereo(x) * dry
    return out + wet


def cave_verb(x):
    y = reverb(x, cave_ir(), 0.75, 1.0)
    n = min(y.shape[0], x.shape[0] + n_of(CAVE_TAIL) - 1)
    y = y[:n]
    y[-n_of(0.3):] *= np.linspace(1, 0, n_of(0.3))[:, None]
    return y


def creverb(r, x, t60=1.5, wet=0.4, **kw):
    """Circular reverb for loops."""
    ir = make_ir(r, t60=t60, **kw)
    w = cconv(mono(x) if x.ndim == 2 else x, ir)
    e_dry = np.mean(mono(x) ** 2) + 1e-12
    w *= np.sqrt(wet * e_dry / (np.mean(w ** 2) + 1e-12))
    return stereo(x) + w


# ====================================================================== footsteps
def _thump(r, n, t, amp, fc=180.0, f0=80.0, dur=0.045):
    """Body weight landing through the boot: low noise burst + a short low resonance."""
    x = np.zeros(n)
    m = n_of(dur * 3)
    b = lp(white(r, m), fc, 2) * env_exp(m, 0.002, dur * 0.5)
    b += 0.6 * damped(f0 * r.uniform(0.85, 1.15), dur * 0.6, dur * 3)
    add(x, b * amp, n_of(t))
    return x


def _crunch(r, n, t0, t1, rate, lo, hi, glen=0.0008, shape=(1.2, 2.5), sigma=0.6):
    imp = grains(r, n, t0, t1, rate, shape, sigma)
    k = hann_burst(r, glen)
    return bp(conv(imp, k), lo, hi, 2)


def footstep(r, v, surface):
    n = n_of(0.5)
    th = 0.004 + r.uniform(0, 0.006)              # heel strike
    to = th + r.uniform(0.065, 0.11)              # toe / roll-off
    heel, toe = r.uniform(0.85, 1.0), r.uniform(0.4, 0.62)
    x = np.zeros(n)
    if surface == "sand":
        x += _thump(r, n, th, 0.9 * heel, 160, 70)
        x += _crunch(r, n, th, th + 0.07, 4200 * heel, 1000, 6000, 0.0006) * 0.12
        x += _crunch(r, n, to, to + 0.09, 3000 * toe, 900, 5500, 0.0007) * 0.1
        squish = bp(white(r, n), 300, 1100) * 0.12
        x += squish * (np.exp(-np.abs(tt(n) - th - 0.02) / 0.02) + toe * np.exp(-np.abs(tt(n) - to - 0.03) / 0.03))
        x += _crunch(r, n, to + 0.05, to + 0.2, 500, 2500, 8000, 0.0004, (1, 3)) * 0.04   # grains trickling
    elif surface == "rock":
        x += _thump(r, n, th, 0.8 * heel, 260, 140, 0.03)
        click = np.zeros(n)
        add(click, hann_burst(r, 0.0025, 900, 9000) * heel, n_of(th))
        add(click, hann_burst(r, 0.002, 1200, 9000) * toe * 0.8, n_of(to))
        x += click * 0.9
        for t0, a in ((th, heel), (to, toe)):      # small stones ticking
            m = modal(r, r.uniform(1800, 5200, 4), r.uniform(0.006, 0.02, 4), r.uniform(0.2, 0.6, 4), 0.08)
            add(x, m * a * 0.35, n_of(t0 + r.uniform(0.0, 0.01)))
        x += _crunch(r, n, th, th + 0.05, 900 * heel, 2500, 9000, 0.0005, (1, 3)) * 0.12
        scrape = bp(white(r, n), 1500, 6000) * np.exp(-np.abs(tt(n) - to - 0.03) / 0.022) * 0.12 * toe
        x += scrape
    elif surface == "snow":
        x += _thump(r, n, th, 0.5 * heel, 140, 65, 0.05)
        x += _crunch(r, n, th, th + 0.12, 6500 * heel, 900, 4500, 0.0011, (1.5, 2.2)) * 0.3
        x += _crunch(r, n, to, to + 0.13, 4500 * toe, 1000, 5000, 0.0011, (1.5, 2.2)) * 0.24
        for _ in range(r.integers(5, 10)):        # cold-snow squeaks: short narrow resonances
            f = r.uniform(1100, 2900)
            sq = damped(f, r.uniform(0.004, 0.012), 0.04, glide=r.uniform(-2, 3))
            add(x, sq * r.uniform(0.08, 0.2), n_of(r.uniform(th, to + 0.12)))
        ice = modal(r, r.uniform(3200, 7000, 3), r.uniform(0.003, 0.01, 3), [0.1, 0.07, 0.05], 0.05)
        add(x, ice, n_of(th + 0.005))
    elif surface == "grass":
        x += _thump(r, n, th, 0.9 * heel, 130, 60, 0.05)
        t = tt(n)
        swish_env = np.exp(-np.maximum(t - th, 0) / 0.08) * (t > th) * (1 - np.exp(-np.maximum(t - th, 0) / 0.02))
        swish_env += toe * np.exp(-np.maximum(t - to, 0) / 0.1) * (t > to) * (1 - np.exp(-np.maximum(t - to, 0) / 0.03))
        flutter = 1 + 0.6 * lp(white(r, n), 60) * 6
        x += bp(white(r, n), 1200, 6000) * swish_env * np.clip(flutter, 0, 3) * 0.06
        x += bp(white(r, n), 250, 900) * swish_env * 0.1            # moss squelch
        for _ in range(r.integers(1, 4)):                           # a twig
            add(x, hann_burst(r, 0.0012, 2000, 7000) * r.uniform(0.1, 0.3), n_of(r.uniform(th, to + 0.05)))
    elif surface == "metal":
        base = r.uniform(170, 240)
        ratios = np.array([1.0, 2.32, 3.86, 5.1, 6.95, 8.7, 11.3, 14.1])
        taus = np.array([0.22, 0.16, 0.12, 0.09, 0.07, 0.05, 0.035, 0.025]) * r.uniform(0.8, 1.2)
        amps = 1 / np.sqrt(np.arange(1, 9)) * r.uniform(0.6, 1.0, 8)
        for t0, a in ((th, heel), (to, toe * 0.8)):
            plate = modal(r, base * ratios, taus, amps, 0.4, detune=0.025)
            add(x, plate * a * 0.35, n_of(t0))
            add(x, hann_burst(r, 0.0015, 2000, 10000) * a * 0.7, n_of(t0))   # heel click
            add(x, damped(r.uniform(85, 110), 0.035, 0.15) * a * 0.5, n_of(t0))  # hollow deck
        rattle = _crunch(r, n, th + 0.01, th + 0.06, 300, 3000, 8000, 0.0006) * 0.08
        x += rattle
    elif surface == "water":
        t = tt(n)
        for t0, a, d in ((th, heel, 0.06), (to, toe, 0.045)):
            sp = bp(white(r, n), 500, 5000) * np.exp(-np.maximum(t - t0, 0) / d) * (t > t0)
            x += sp * a * 0.25
            x += lp(white(r, n), 350) * np.exp(-np.maximum(t - t0, 0) / 0.05) * (t > t0) * a * 0.4
            for _ in range(r.integers(5, 12)):
                rad = r.uniform(0.0012, 0.006)             # bubble radius (m) -> pitch
                f0 = 3.26 / rad
                add(x, bubble(f0, (rad / 0.004) ** 1.5 * 0.25 * a), n_of(t0 + r.uniform(0.0, 0.12)))
        for _ in range(r.integers(2, 6)):                  # drips falling back
            add(x, bubble(r.uniform(1500, 4200), r.uniform(0.04, 0.12)), n_of(to + r.uniform(0.12, 0.35)))
    return x


for _s in SURFACES:
    sound("step_" + _s, (0.15, 0.6), variants=4, cave=_s in ("rock", "sand", "snow", "water"), surface=_s)(footstep)


@sound("jump", (0.3, 0.6), variants=3, cave=True)
def jump(r, v):
    n = n_of(0.5)
    t = tt(n)
    x = np.zeros(n)
    add(x, bp(white(r, n_of(0.04)), 300, 3000) * env_exp(n_of(0.04), 0.002, 0.012) * 0.5, 0)   # push-off scuff
    rustle = bp(white(r, n), 1000, 6000) * env_exp(n, 0.04, 0.12) * np.clip(1 + lp(white(r, n), 50) * 8, 0, 3)
    x += rustle * 0.18
    f = 260 * r.uniform(0.9, 1.1) * (1 + 0.8 * np.clip(t / 0.2, 0, 1))      # knee servo
    servo = lp(saw(np.cumsum(f) / SR), 1800) * env_ar(n, 0.02, 0.15) * (t < 0.22) * 0.08
    x += servo
    for _ in range(3):                                                      # gear on the suit
        add(x, modal(r, r.uniform(2400, 5200, 2), [0.012, 0.008], [0.12, 0.08], 0.05), n_of(r.uniform(0.02, 0.1)))
    breath = formants(white(r, n), [520, 1300, 2500], [200, 300, 400]) * env_exp(n, 0.03, 0.09) * 0.25
    x += breath
    return x


def _land(r, strength):
    n = n_of(0.55 + 0.4 * strength)
    t = tt(n)
    x = np.zeros(n)
    f = (55 + 30 * (1 - strength)) * (1 - 0.35 * np.clip(t / 0.12, 0, 1))
    sub = np.sin(TAU * np.cumsum(f) / SR) * env_exp(n, 0.002, 0.06 + 0.08 * strength)
    x += sub * (0.6 + 0.5 * strength)
    x += lp(white(r, n), 160 + 120 * strength) * env_exp(n, 0.002, 0.04 + 0.05 * strength) * 0.8
    x += _crunch(r, n, 0.0, 0.05 + 0.15 * strength, 2500 + 5000 * strength, 900, 6500, 0.0008) * (0.12 + 0.12 * strength)
    x += bp(white(r, n), 1200, 6000) * env_exp(n, 0.01, 0.08) * 0.1                         # suit fabric
    if strength > 0.5:
        hiss = hp(white(r, n), 2500) * env_exp(n, 0.02, 0.25) * 0.12                       # shock absorbers venting
        x += hiss
        clank = modal(r, r.uniform(380, 3200, 6), r.uniform(0.04, 0.2, 6), r.uniform(0.2, 0.5, 6), 0.6)
        add(x, clank * 0.3, n_of(0.004))
        grunt_f = np.full(n_of(0.12), 115.0) * np.linspace(1.1, 0.9, n_of(0.12))
        g = formants(glottal(grunt_f, r, 0.02), [480, 1100, 2400], [120, 180, 260]) * env_ar(n_of(0.12), 0.01, 0.08)
        add(x, g * 0.15, n_of(0.03))
    for _ in range(2 + int(strength * 3)):
        add(x, modal(r, r.uniform(2200, 5600, 2), [0.01, 0.007], [0.1, 0.07], 0.05), n_of(r.uniform(0.0, 0.06)))
    return x


@sound("land_soft", (0.3, 0.8), variants=3, cave=True)
def land_soft(r, v):
    return _land(r, 0.2)


@sound("land_hard", (0.6, 1.2), variants=3, cave=True)
def land_hard(r, v):
    return _land(r, 1.0)


@sound("splash", (0.8, 1.6))
def splash(r, v):
    n = n_of(1.4)
    t = tt(n)
    x = hp(white(r, n), 300) * env_exp(n, 0.003, 0.12) * 0.5
    x += lp(white(r, n), 220) * env_exp(n, 0.004, 0.09) * 0.8
    for _ in range(45):
        rad = r.uniform(0.0015, 0.01)
        add(x, bubble(3.26 / rad, (rad / 0.004) ** 1.5 * 0.12), n_of(r.beta(1.2, 4) * 0.7))
    for _ in range(14):
        add(x, bubble(r.uniform(1200, 4500), r.uniform(0.03, 0.09)), n_of(r.uniform(0.3, 1.1)))
    return x


# ====================================================================== suit
def _breath(r, inhale, exhale, laboured):
    """One breath inside a helmet: turbulent airflow shaped by the vocal tract (formants)."""
    ni, ne = n_of(inhale), n_of(exhale)
    ins = white(r, ni)
    ins = formants(ins, [620, 1450, 2700, 3900], [260, 350, 450, 600], [1.0, 0.7, 0.45, 0.25])
    ins += hp(white(r, ni), 3500) * 0.15
    ins *= np.sin(np.linspace(0, np.pi, ni)) ** 1.6
    exh = white(r, ne)
    exh = formants(exh, [480, 1150, 2350, 3500], [220, 300, 420, 550], [1.0, 0.65, 0.35, 0.18])
    exh *= np.sin(np.linspace(0, np.pi, ne) ** 0.8) ** 1.4
    if laboured:   # rasp and a little voicing on the gasp
        exh *= 1 + 0.35 * np.sin(TAU * r.uniform(38, 55) * tt(ne))
        f0 = np.full(ne, r.uniform(105, 125))
        exh += formants(glottal(f0, r, 0.03, 0.2), [480, 1150, 2350], [100, 150, 220]) * 0.35 \
            * np.sin(np.linspace(0, np.pi, ne)) ** 3
        ins *= 1 + 0.25 * np.sin(TAU * r.uniform(30, 45) * tt(ni))
    valve = modal(r, [3100, 5300], [0.004, 0.003], [0.1, 0.06], 0.02)   # demand-valve tick
    return ins * (1.2 if laboured else 0.8), exh * (1.5 if laboured else 0.9), valve


def _helmet(x):
    """Very short reflections off the visor, and the faceplate damping the top end."""
    y = x.copy()
    for d, g in ((0.0007, 0.2), (0.0013, -0.12), (0.0021, 0.08)):
        k = n_of(d)
        y[k:] += g * x[:-k]
    return lp(y, 7000)


def _breath_loop(r, cycles, inhale, hold, exhale, pause, laboured):
    lens = []
    for _ in range(cycles):
        j = r.uniform(0.88, 1.12)
        lens.append((inhale * j, hold * j, exhale * j * r.uniform(0.95, 1.05), pause * j))
    n = n_of(sum(sum(c) for c in lens))
    x = np.zeros(n)
    pos = 0
    for li, lh, le, lpau in lens:
        ins, exh, valve = _breath(r, li, le, laboured)
        add(x, valve, pos)
        add(x, ins, pos)
        add(x, exh, pos + n_of(li + lh))
        pos += n_of(li + lh + le + lpau)
    x = _helmet(x)
    fade = n_of(0.05)
    x[:fade] *= np.linspace(0, 1, fade)
    x[-fade:] *= np.linspace(1, 0, fade)
    return x


@sound("breath_loop", (9.0, 16.0), loop=True)
def breath_loop(r, v):
    return _breath_loop(r, 3, 1.35, 0.25, 1.8, 0.9, False)


@sound("breath_hard_loop", (9.0, 16.0), loop=True)
def breath_hard_loop(r, v):
    return _breath_loop(r, 9, 0.5, 0.04, 0.68, 0.18, True)


@sound("rocket_loop", (2.5, 4.5), loop=True, stereo=True)
def rocket_loop(r, v):
    L = 3.0
    n = n_of(L)
    roar = cfilt(pink(r, n, 2), "lowpass", 1600) * 0.6 + cfilt(brown(r, n, 2), "lowpass", 220) * 0.8
    flutter = 1 + 0.12 * np.sin(TAU * 30 * np.arange(n) / n)   # 10 Hz combustion flutter, 30 cycles per loop
    roar *= flutter[:, None]
    crackle = np.zeros((n, 2))
    for c in range(2):
        imp = np.zeros(n)
        idx = r.integers(0, n, int(45 * L))
        imp[idx] = r.lognormal(0, 0.7, idx.size)          # positive shocks: jet crackle
        k = np.exp(-np.arange(60) / 8.0)
        crackle[:, c] = cfilt(cconv(imp, k), "highpass", 900)
    throb = np.sin(TAU * 40 * np.arange(n) / SR)[:, None] * 0.12
    return roar + crackle * 0.35 + throb


# ====================================================================== tools
@sound("laser_start", (0.2, 0.5), cave=True)
def laser_start(r, v):
    n = n_of(0.32)
    t = tt(n)
    f = 600 * (5.0 ** np.clip(t / 0.2, 0, 1))
    whine = (np.sin(TAU * np.cumsum(f) / SR) + 0.3 * np.sin(2 * TAU * np.cumsum(f) / SR)) * env_ar(n, 0.01, 0.12) * 0.35
    relay = np.zeros(n)
    add(relay, modal(r, [2900, 4700, 7100], [0.004, 0.003, 0.002], [0.6, 0.4, 0.3], 0.02), 0)
    ign = np.zeros(n)
    add(ign, bp(white(r, n_of(0.06)), 600, 9000) * env_exp(n_of(0.06), 0.001, 0.015), n_of(0.17))
    add(ign, damped(95, 0.04, 0.15) * 0.5, n_of(0.17))
    return whine + relay * 0.5 + ign * 0.8


@sound("laser_loop", (1.5, 2.5), loop=True)
def laser_loop(r, v):
    L = 2.0                                   # every tone is a multiple of 1/L: the loop is periodic
    n = n_of(L)
    t = np.arange(n) / SR
    hum = sum(np.sin(TAU * 100 * k * t + r.uniform(0, TAU)) / k ** 0.9 for k in range(1, 30))
    hum = cformants(hum, [400, 1300, 2600], [200, 400, 700]) * 0.5 + hum * 0.08
    vib = 0.012 * np.sin(TAU * 6 * t)
    whine = np.sin(TAU * 3100 * t + TAU * 3100 * np.cumsum(vib) / SR) * 0.12
    imp = np.zeros(n)
    idx = r.integers(0, n, int(70 * L))
    imp[idx] = r.lognormal(0, 0.8, idx.size) * r.choice([-1, 1], idx.size)
    crackle = cfilt(cconv(imp, np.hanning(24)), "highpass", 2000) * 0.25
    hiss = cfilt(pink(r, n), "highpass", 3000) * 0.05
    return hum + whine + crackle + hiss


@sound("laser_stop", (0.3, 0.7), cave=True)
def laser_stop(r, v):
    n = n_of(0.5)
    t = tt(n)
    f = 3000 * np.exp(-t / 0.09) + 280
    whine = np.sin(TAU * np.cumsum(f) / SR) * np.exp(-t / 0.18) * 0.3
    pop = np.zeros(n)
    add(pop, bp(white(r, n_of(0.02)), 500, 6000) * env_exp(n_of(0.02), 0.0005, 0.004), 0)
    hiss = hp(white(r, n), 2500) * np.exp(-t / 0.15) * 0.06
    return whine + pop * 0.7 + hiss


@sound("laser_sizzle_loop", (1.0, 2.0), loop=True)
def laser_sizzle_loop(r, v):
    L = 1.5
    n = n_of(L)
    imp = np.zeros(n)
    idx = r.integers(0, n, int(380 * L))
    imp[idx] = r.lognormal(0, 0.9, idx.size) * r.choice([-1, 1], idx.size)
    fry = cfilt(cconv(imp, np.hanning(10)), "highpass", 2500)
    pops = np.zeros(n)
    idx = r.integers(0, n, int(14 * L))
    pops[idx] = r.lognormal(0, 0.5, idx.size)
    popk = np.hanning(60) * np.sin(TAU * 1400 * np.arange(60) / SR)
    pops = cconv(pops, popk)
    steam = cfilt(pink(r, n), "bandpass", (3000, 10000)) * cenv(r, n, 6, 0.6, 1.0)
    return fry * 0.4 + pops * 0.5 + steam * 0.12


@sound("scan_loop", (1.2, 2.0), loop=True)
def scan_loop(r, v):
    L = 1.6
    n = n_of(L)
    t = np.arange(n) / SR
    fm = 120 * np.sin(TAU * 2.5 * t)                       # 4 sweeps per loop
    ph = TAU * 1100 * t + TAU * np.cumsum(fm) / SR
    tone = (np.sin(ph) + 0.25 * np.sin(2 * ph)) * (0.6 + 0.4 * np.sin(TAU * 2.5 * t - 1.0) ** 2) * 0.3
    ticks = np.zeros(n)
    for k in range(12):
        add(ticks, damped(r.uniform(3800, 4600), 0.0025, 0.012) * r.uniform(0.2, 0.6), int(k * n / 12), wrap=True)
    hum = np.sin(TAU * 220 * t) * 0.05
    return tone + ticks * 0.6 + hum + cfilt(pink(r, n), "highpass", 4000) * 0.015


def _glass(r, f, amp, sec=1.0):
    """Struck glass/crystal: few strong, slightly inharmonic modes."""
    return modal(r, f * np.array([1.0, 2.32, 4.25, 6.63]), [0.45, 0.22, 0.1, 0.05], np.array([1, 0.5, 0.25, 0.12]) * amp, sec, 0.004)


@sound("scan_done", (0.6, 1.4), cave=True)
def scan_done(r, v):
    n = n_of(1.0)
    x = np.zeros(n)
    add(x, _glass(r, 1760, 0.6), 0)
    add(x, _glass(r, 2637, 0.55), n_of(0.11))
    add(x, hann_burst(r, 0.002, 2000, 9000) * 0.2, 0)
    return x


@sound("capture_start", (0.3, 0.8), cave=True)
def capture_start(r, v):
    n = n_of(0.55)
    t = tt(n)
    f = 120 * 3 ** np.clip(t / 0.45, 0, 1)
    tone = np.sin(TAU * np.cumsum(f) / SR) * env_ar(n, 0.15, 0.15) * 0.4
    sw = np.zeros(n)
    for k, (a, b) in enumerate(((200, 600), (500, 1400), (1100, 3200))):
        sw += bp(white(r, n), a, b) * np.clip(1 - np.abs(t / 0.5 - (k + 1) / 4) * 3, 0, 1)
    return tone + sw * 0.3


@sound("capture_loop", (1.5, 2.5), loop=True)
def capture_loop(r, v):
    L = 2.0
    n = n_of(L)
    t = np.arange(n) / SR
    pulse = 0.65 + 0.35 * np.sin(TAU * 2 * t) ** 2
    hum = (np.sin(TAU * 90 * t) + 0.4 * np.sin(TAU * 180 * t)) * pulse * 0.4
    shim = sum(np.sin(TAU * f * t) for f in (600, 601, 900, 1350.5, 1351.5)) * 0.07
    shim *= 0.7 + 0.3 * np.sin(TAU * 1.5 * t)
    spark = np.zeros(n)
    for _ in range(int(16 * L)):
        add(spark, damped(r.uniform(2500, 6000), r.uniform(0.005, 0.02), 0.06) * r.uniform(0.05, 0.15), r.integers(0, n), wrap=True)
    return hum + shim + spark + cfilt(pink(r, n), "bandpass", (800, 3000)) * 0.03 * pulse


@sound("capture_stop", (0.3, 0.7), cave=True)
def capture_stop(r, v):
    n = n_of(0.45)
    t = tt(n)
    f = 360 * (1 / 3) ** np.clip(t / 0.35, 0, 1)
    tone = np.sin(TAU * np.cumsum(f) / SR) * env_exp(n, 0.005, 0.15) * 0.4
    return tone + bp(white(r, n), 300, 1200) * env_exp(n, 0.005, 0.1) * 0.2


@sound("capture", (1.0, 2.0), cave=True)
def capture(r, v):
    """Success: the stasis field collapses onto the specimen and locks."""
    n = n_of(1.5)
    t = tt(n)
    x = np.zeros(n)
    sweep_len = n_of(0.45)
    ts = tt(sweep_len)
    whoosh = np.zeros(sweep_len)
    for k, (a, b) in enumerate(((3000, 7000), (1500, 3500), (700, 1700), (250, 800))):
        whoosh += bp(white(r, sweep_len), a, b) * np.clip(1 - np.abs(ts / 0.45 - (k + 0.5) / 4) * 4, 0, 1)
    add(x, whoosh * np.linspace(0.3, 1, sweep_len) * 0.35, 0)
    lock = modal(r, [1220, 2930, 4410, 6020], [0.35, 0.2, 0.12, 0.07], [0.6, 0.35, 0.25, 0.12], 1.0, 0.003)
    add(x, lock, n_of(0.44))
    add(x, damped(70, 0.12, 0.6) * 0.7, n_of(0.44))
    add(x, hann_burst(r, 0.004, 800, 8000) * 0.4, n_of(0.44))
    return x


# ====================================================================== UI
@sound("ui_click", (0.04, 0.15), variants=2)
def ui_click(r, v):
    n = n_of(0.08)
    x = np.zeros(n)
    add(x, bp(white(r, n_of(0.003)), 2000, 9000) * np.hanning(n_of(0.003)), 0)
    add(x, modal(r, [1900 * r.uniform(0.95, 1.05), 3700, 5600], [0.006, 0.004, 0.003], [0.5, 0.3, 0.15], 0.05), 0)
    add(x, damped(420, 0.008, 0.04) * 0.4, 0)
    return x


@sound("ui_hover", (0.03, 0.1))
def ui_hover(r, v):
    n = n_of(0.06)
    x = damped(2400, 0.006, 0.06) * 0.5 + damped(3600, 0.004, 0.06) * 0.15
    return x + bp(white(r, n), 3000, 8000) * env_exp(n, 0.001, 0.004) * 0.1


def _swish(r, n, lo, hi, up=True):
    t = np.linspace(0, 1, n)
    out = np.zeros(n)
    bands = np.geomspace(lo, hi, 6)
    for k in range(5):
        pos = (k + 0.5) / 5 if up else 1 - (k + 0.5) / 5
        out += bp(white(r, n), bands[k], bands[k + 1]) * np.clip(1 - np.abs(t - pos) * 3.5, 0, 1)
    return out


@sound("ui_open", (0.2, 0.6))
def ui_open(r, v):
    n = n_of(0.4)
    x = _swish(r, n, 700, 6000, True) * 0.2
    add(x, _glass(r, 1318.5, 0.25, 0.3), n_of(0.05))
    add(x, _glass(r, 1760, 0.3, 0.3), n_of(0.13))
    return x


@sound("ui_close", (0.2, 0.6))
def ui_close(r, v):
    n = n_of(0.36)
    x = _swish(r, n, 600, 5000, False) * 0.2
    add(x, _glass(r, 1760, 0.25, 0.25), n_of(0.02))
    add(x, _glass(r, 1318.5, 0.25, 0.25), n_of(0.1))
    return x


@sound("ui_error", (0.2, 0.6))
def ui_error(r, v):
    n = n_of(0.36)
    x = np.zeros(n)
    for k in range(2):
        m = n_of(0.09)
        t = tt(m)
        b = np.tanh(3 * (np.sin(TAU * 180 * t) + 0.6 * np.sin(TAU * 191 * t))) * env_ar(m, 0.005, 0.02)
        add(x, lp(b, 2200) * 0.5, n_of(k * 0.14))
    return x


# ====================================================================== warp
@sound("warp_charge", (1.0, 1.7), stereo=True)
def warp_charge(r, v):
    n = n_of(1.3)
    t = tt(n)
    f = 55 * 2 ** np.clip(t / 1.2, 0, 1)
    hum = lp(saw(np.cumsum(f) / SR) + 0.5 * saw(np.cumsum(f * 1.5) / SR), 900) * 0.35
    out = np.zeros((n, 2))
    for c, det in enumerate((0.997, 1.004)):
        fw = 500 * 5.2 ** (np.clip(t / 1.25, 0, 1) ** 1.5) * det
        whine = np.sin(TAU * np.cumsum(fw) / SR) * 0.12 + np.sin(TAU * np.cumsum(fw * 2.01) / SR) * 0.04
        wash = bp(white(r, n), 400, 5000) * 0.18
        out[:, c] = hum + whine + wash * np.clip(t / 1.3, 0, 1) ** 2
    return out * (np.clip(t / 1.2, 0, 1) ** 1.3 * 0.8 + 0.2)[:, None]


@sound("warp_jump", (1.4, 2.4), stereo=True)
def warp_jump(r, v):
    n = n_of(1.9)
    t = tt(n)
    out = np.zeros((n, 2))
    boom = np.sin(TAU * np.cumsum(48 * (1 - 0.4 * np.clip(t / 0.8, 0, 1))) / SR) * env_exp(n, 0.004, 0.5)
    for c in range(2):
        noise = pink(r, n)
        whoosh = np.zeros(n)
        cuts = [(9000, 0.0, 0.35), (4000, 0.2, 0.6), (1800, 0.45, 0.9), (800, 0.8, 1.5)]
        for fc, a, b in cuts:
            w = np.clip((t - a) / 0.15, 0, 1) * np.clip((b - t) / 0.35, 0, 1)
            whoosh += lp(noise, fc) * w
        d = n_of(0.006 * c)          # Haas widening
        whoosh = np.roll(whoosh, d)
        out[:, c] = boom * 0.9 + whoosh * 0.45
        spark = np.zeros(n)
        for _ in range(40):
            add(spark, damped(r.uniform(3000, 9000), r.uniform(0.01, 0.05), 0.15) * r.uniform(0.03, 0.1), n_of(r.uniform(0.05, 1.2)))
        out[:, c] += spark
    return out


@sound("warp_arrive", (1.2, 2.2), stereo=True)
def warp_arrive(r, v):
    n = n_of(1.6)
    t = tt(n)
    out = np.zeros((n, 2))
    fw = 2400 * np.exp(-t / 0.5) + 380
    swell = np.clip(t / 0.35, 0, 1) * np.exp(-np.maximum(t - 0.35, 0) / 0.5)
    for c, det in enumerate((1.0, 1.006)):
        whine = np.sin(TAU * np.cumsum(fw * det) / SR) * swell * 0.18
        rush = np.zeros(n)
        bands = [(5000, 9000), (2500, 5000), (1200, 2500), (500, 1200)]
        for k, (a, b) in enumerate(bands):
            rush += bp(white(r, n), a, b) * np.clip(1 - np.abs(t / 1.2 - (k + 0.5) / 4) * 3, 0, 1)
        out[:, c] = whine + rush * 0.25
    settle = damped(62, 0.25, 0.8) * 0.5
    tail = np.zeros(n)
    add(tail, settle, n_of(0.85))
    return out + tail[:, None]


@sound("warp", (3.6, 5.0), stereo=True)
def warp(r, v):
    """The whole jump for the classic warp screen: charge (0 s) -> jump (1.0 s) -> arrival (2.5 s)."""
    parts = [(warp_charge(np.random.default_rng(1), 0), 0.0), (warp_jump(np.random.default_rng(2), 0), 1.0),
             (warp_arrive(np.random.default_rng(3), 0), 2.5)]
    n = n_of(4.2)
    out = np.zeros((n, 2))
    for p, at in parts:
        add(out, p / (np.max(np.abs(p)) + 1e-9), n_of(at))
    return out


# ====================================================================== weather
def thunder(r, near):
    """Thunder: each segment of a tortuous lightning channel sends an N-wave; the farther the
    segment the later, weaker and duller it arrives (air absorbs high frequencies)."""
    sec = 6.5 if near else 9.0
    n = n_of(sec)
    out = np.zeros((n, 2))
    d0 = r.uniform(150, 400) if near else r.uniform(2500, 5500)
    length = r.uniform(2500, 5000)
    m = 420
    u = r.uniform(0, 1, m) ** (1.6 if near else 1.0)
    dist = d0 + length * u * r.uniform(0.3, 1.0, m)
    arrive = (dist - d0) / 343.0 + 0.02
    amp = (d0 / dist) * r.lognormal(0, 0.55, m)
    edges = np.geomspace(dist.min(), dist.max() + 1, 9)
    for b in range(8):
        sel = (dist >= edges[b]) & (dist < edges[b + 1])
        if not np.any(sel):
            continue
        dm = float(np.mean(dist[sel]))
        T = 0.0015 + 0.0045 * min(1.0, dm / 3000)                  # N-waves lengthen with distance
        k = np.linspace(1, -1, max(4, n_of(T)))
        fc = 9000 * np.exp(-dm / 800) + 85
        for c in range(2):
            imp = np.zeros(n)
            idx = (arrive[sel] * SR + r.normal(0, 0.004 * SR, sel.sum())).astype(int)
            ok = (idx >= 0) & (idx < n)
            np.add.at(imp, idx[ok], amp[sel][ok] * r.lognormal(0, 0.3, ok.sum()))
            out[:, c] += lp(conv(imp, k), fc, 4 if dm > 800 else 2)
    t = tt(n)
    rumble = lp(brown(r, n, 2), 110 if near else 70, 2)
    renv = np.clip(t / (0.15 if near else 0.6), 0, 1) * np.exp(-t / (sec * 0.35))
    out += rumble * renv[:, None] * (0.35 if near else 0.6) * np.max(np.abs(out))
    echo = n_of(r.uniform(0.25, 0.6))
    out[echo:] += out[:-echo] * 0.25                                # a reflection off hills
    out = hp(out, 25)
    out *= np.clip((sec - t) / 1.2, 0, 1)[:, None]
    return out


@sound("thunder_near", (5.0, 8.0), variants=3, stereo=True)
def thunder_near(r, v):
    return thunder(r, True)


@sound("thunder_far", (7.0, 10.0), variants=3, stereo=True)
def thunder_far(r, v):
    return thunder(r, False)


@sound("rain_loop", (18.0, 30.0), loop=True, stereo=True)
def rain_loop(r, v):
    L = 24.0
    n = n_of(L)
    common = pink(r, n)
    bed = np.stack([common * 0.6 + pink(r, n) * 0.8 for _ in range(2)], 1)
    bed = cfilt(bed, "bandpass", (600, 9000)) * cenv(r, n, 6, 0.8, 1.0)[:, None] * 0.55
    # thousands of drops hitting the ground: clicks panned across the field
    drops = np.zeros((n, 2))
    for _ in range(3):
        cnt = int(1400 * L)
        idx = r.integers(0, n, cnt)
        p = r.uniform(0, np.pi / 2, cnt)
        a = r.lognormal(0, 0.6, cnt) * r.choice([-1, 1], cnt)
        for c, g in enumerate((np.cos(p), np.sin(p))):
            imp = np.zeros(n)
            np.add.at(imp, idx, a * g)
            k = white(r, max(16, n_of(0.001))) * np.hanning(max(16, n_of(0.001)))
            drops[:, c] += cconv(imp, k)
    drops = cfilt(drops, "bandpass", (800, 12000)) * 0.16
    # some drops on puddles: Minnaert bubbles
    pl = np.zeros((n, 2))
    for _ in range(int(140 * L)):
        b = bubble(r.lognormal(np.log(2600), 0.35), r.lognormal(0, 0.5) * 0.05)
        add(pl, pan(b, r.uniform(-1, 1)), r.integers(0, n), wrap=True)
    # close drops tapping the helmet visor and the suit
    near = np.zeros((n, 2))
    for _ in range(int(3.5 * L)):
        tap = modal(r, [r.uniform(1700, 2900), r.uniform(4200, 5600)], [0.004, 0.002], [0.4, 0.15], 0.03)
        add(tap, hann_burst(r, 0.0008, 1500, 9000) * 0.3, 0)
        add(near, pan(tap, r.uniform(-0.35, 0.35)) * r.uniform(0.3, 1.0), r.integers(0, n), wrap=True)
    for _ in range(int(6 * L)):
        pat = lp(hann_burst(r, 0.004), 1500) * 0.6
        add(near, pan(pat, r.uniform(-0.7, 0.7)) * r.uniform(0.2, 0.6), r.integers(0, n), wrap=True)
    return bed + drops + pl + near * 0.5


def _wind(r, n, strength=1.0, lo=250, hi=1200, gust_k=10, whistle=0.15, sand=0.0, power=1.6):
    """Wind against the helmet and terrain: three bands whose balance follows a gust envelope,
    plus aeolian whistles that climb with wind speed; the channels move a little apart."""
    g = cenv(r, n, gust_k, 0.0, 1.0, power)
    gl = g
    gr = np.roll(g, n_of(0.35))
    out = np.zeros((n, 2))
    low = cfilt(brown(r, n, 2), "lowpass", 160)
    mid = cfilt(pink(r, n, 2), "bandpass", (lo, hi))
    high = cfilt(pink(r, n, 2), "bandpass", (hi * 1.3, hi * 5))
    for c, gg in enumerate((gl, gr)):
        out[:, c] = low[:, c] * (0.35 + 0.7 * gg) + mid[:, c] * (0.25 + 0.9 * gg) + high[:, c] * gg ** 2 * 0.45
    if whistle:
        w = np.zeros(n)
        for k, (f, th) in enumerate(((480, 0.2), (720, 0.45), (1060, 0.7))):
            band = cband(white(r, n), f * r.uniform(0.95, 1.05), 0.012)
            w += band / (np.std(band) + 1e-9) * np.clip((g - th) / 0.3, 0, 1) * (0.6 - 0.12 * k)
        out += pan(w, r.uniform(-0.3, 0.3)) * whistle
    if sand:
        s = np.zeros((n, 2))
        for c in range(2):
            imp = np.zeros(n)
            idx = r.integers(0, n, int(9000 * n / SR))
            imp[idx] = r.lognormal(0, 0.5, idx.size) * r.choice([-1, 1], idx.size)
            s[:, c] = cfilt(cconv(imp, np.hanning(14)), "highpass", 2500)
        out += s * (np.stack([gl, gr], 1) ** 1.5) * sand
    return out * strength


@sound("wind_loop", (18.0, 30.0), loop=True, stereo=True)
def wind_loop(r, v):
    return _wind(r, n_of(24.0), 1.0, 220, 1100, 10, 0.12)


@sound("geyser", (4.5, 7.0), variants=2)
def geyser(r, v):
    n = n_of(5.8)
    t = tt(n)
    x = np.zeros(n)
    build = np.clip(t / 1.3, 0, 1) * (t < 1.4)
    x += lp(brown(r, n), 120) * (build + np.clip((t - 1.3) / 0.2, 0, 1) * np.exp(-np.maximum(t - 1.5, 0) / 2.5)) * 0.6
    for _ in range(60):     # gurgling under ground before the burst
        at = r.uniform(0, 1.3) ** 0.7
        add(x, bubble(r.uniform(120, 420), r.uniform(0.1, 0.3) * at / 1.3, 0.3), n_of(at))
    jet_env = np.clip((t - 1.3) / 0.12, 0, 1) * np.clip((4.6 - t) / 1.2, 0, 1)
    turb = 0.75 + 0.25 * lp(white(r, n), 12) * 10
    jet = (hp(pink(r, n), 250) * 0.7 + bp(white(r, n), 600, 8000) * 0.5) * jet_env * np.clip(turb, 0.3, 1.4)
    x += jet * 0.6
    for _ in range(80):     # water falling back
        add(x, bubble(r.uniform(900, 4000), r.uniform(0.02, 0.08)), n_of(r.uniform(3.0, 5.6)))
        add(x, hann_burst(r, 0.002, 800, 6000) * r.uniform(0.02, 0.1), n_of(r.uniform(2.6, 5.5)))
    return x


@sound("lava_loop", (15.0, 25.0), loop=True)
def lava_loop(r, v):
    return _lava(r, n_of(20.0))


def _lava(r, n):
    L = n / SR
    x = cfilt(brown(r, n), "lowpass", 90) * cenv(r, n, 8, 0.5, 1.0) * 0.6        # deep roar
    for _ in range(int(0.8 * L)):    # big viscous bubbles: slow blorp + pop + splat
        f0 = r.uniform(45, 130)
        b = bubble(f0, 1.0, rise=0.6, sec=r.uniform(0.25, 0.45))
        b = np.concatenate([b, np.zeros(n_of(0.1))])
        pop = hann_burst(r, 0.012, 300, 2500) * 0.4
        add(b, pop, len(b) - n_of(0.1) - n_of(0.005))
        add(b, lp(hann_burst(r, 0.06), 600) * 0.3, len(b) - n_of(0.1))
        add(x, b * r.uniform(0.3, 0.8), r.integers(0, n), wrap=True)
    for _ in range(int(4 * L)):
        add(x, bubble(r.uniform(140, 420), r.uniform(0.08, 0.25), rise=0.4), r.integers(0, n), wrap=True)
    for _ in range(int(6 * L)):      # cooling crust cracking
        add(x, hann_burst(r, r.uniform(0.0006, 0.002), 1000, 7000) * r.uniform(0.05, 0.25), r.integers(0, n), wrap=True)
    x += cfilt(pink(r, n), "highpass", 2200) * cenv(r, n, 10, 0.2, 1.0, 2) * 0.05   # degassing hiss
    return x


@sound("lava_burst", (0.8, 2.0), variants=2)
def lava_burst(r, v):
    """A volcanic bomb landing: thud, molten splatter, sizzle and popping crust."""
    n = n_of(1.6)
    t = tt(n)
    x = np.sin(TAU * np.cumsum(60 * (1 - 0.3 * np.clip(t / 0.15, 0, 1))) / SR) * env_exp(n, 0.003, 0.12)
    x += lp(white(r, n), 400) * env_exp(n, 0.003, 0.06) * 0.8
    x += bp(white(r, n), 300, 3000) * env_exp(n, 0.005, 0.12) * 0.4            # splatter
    x += hp(white(r, n), 2500) * env_exp(n, 0.05, 0.5) * 0.12 * (1 + 0.5 * lp(white(r, n), 30) * 8)   # sizzle
    for _ in range(12):
        add(x, bubble(r.uniform(90, 300), r.uniform(0.1, 0.3), rise=0.6), n_of(r.uniform(0.1, 1.2)))
    x += _crunch(r, n, 0.05, 1.3, 40, 1000, 6000, 0.001, (1, 3)) * 0.3
    return x


@sound("river_loop", (15.0, 25.0), loop=True)
def river_loop(r, v):
    L = 20.0
    n = n_of(L)
    flow = cfilt(pink(r, n), "bandpass", (200, 5000)) * cenv(r, n, 10, 0.7, 1.0) * 0.3
    rush = cfilt(brown(r, n), "lowpass", 260) * 0.35
    x = flow + rush
    for _ in range(int(230 * L)):     # babbling: bubbles of every size
        rad = r.lognormal(np.log(0.004), 0.5)
        f0 = np.clip(3.26 / rad, 180, 3500)
        add(x, bubble(f0, (rad / 0.004) ** 1.2 * r.uniform(0.02, 0.08)), r.integers(0, n), wrap=True)
    for _ in range(int(14 * L)):      # gurgles
        add(x, bubble(r.uniform(110, 300), r.uniform(0.05, 0.15), rise=0.3), r.integers(0, n), wrap=True)
    return x


@sound("plasma_loop", (8.0, 15.0), loop=True)
def plasma_loop(r, v):
    L = 12.0
    n = n_of(L)
    t = np.arange(n) / SR
    hum = sum(np.sin(TAU * 60 * k * t + r.uniform(0, TAU)) / k for k in range(1, 18)) * 0.25
    hum *= 0.8 + 0.2 * np.sin(TAU * 0.25 * t)
    x = hum + cfilt(pink(r, n), "highpass", 3000) * 0.06 * cenv(r, n, 12, 0.3, 1.0)
    for _ in range(int(3 * L)):       # arcs: short bursts of dense crackle
        m = n_of(r.uniform(0.05, 0.25))
        imp = (r.uniform(0, 1, m) > 0.93) * r.lognormal(0, 0.6, m) * r.choice([-1, 1], m)
        arc = hp(conv(imp, np.hanning(12)), 1500) * np.hanning(m)
        add(x, arc * r.uniform(0.2, 0.5), r.integers(0, n), wrap=True)
    return x


# ====================================================================== creatures
def creature(r, voice):
    if voice == "chirp":            # insect stridulation: pulse trains on a high carrier
        x = np.zeros(n_of(1.2))
        fc = r.uniform(3500, 6800)
        pos = 0.02
        for _ in range(r.integers(2, 5)):
            pulses = r.integers(8, 20)
            rate = r.uniform(45, 80)
            for k in range(pulses):
                m = n_of(r.uniform(0.003, 0.007))
                p = np.sin(TAU * fc * (1 + 0.02 * k / pulses) * tt(m)) * np.hanning(m)
                add(x, p * (0.6 + 0.4 * np.sin(np.pi * k / pulses)), n_of(pos + k / rate))
            pos += pulses / rate + r.uniform(0.06, 0.15)
        return x + 0.3 * hp(x, 7000)
    if voice == "trill":            # glider song: breathy whistle gliding between notes
        sec = r.uniform(1.0, 1.7)
        n = n_of(sec)
        notes = r.uniform(900, 2400, r.integers(3, 6))
        idx = np.minimum((np.linspace(0, 1, n) * len(notes)).astype(int), len(notes) - 1)
        f = lp(notes[idx], 18, 1)
        f *= 1 + r.uniform(0.02, 0.04) * np.sin(TAU * r.uniform(6, 9) * tt(n))
        ph = TAU * np.cumsum(f) / SR
        e = env_ar(n, 0.05, 0.2) * (0.6 + 0.4 * np.abs(np.sin(np.pi * np.linspace(0, len(notes), n))))
        x = (np.sin(ph) + 0.2 * np.sin(2 * ph)) * e
        x += bp(white(r, n), 1200, 4000) * e * 0.06
        return x
    if voice == "growl":            # predator: rough low voice through a big vocal tract
        sec = r.uniform(1.1, 1.8)
        n = n_of(sec)
        f0 = contour(r, n, r.uniform(55, 70), r.uniform(75, 95), r.uniform(50, 62))
        src = glottal(f0, r, 0.04, 0.3)
        src *= 1 + 0.5 * np.sin(TAU * r.uniform(24, 34) * tt(n))      # rolling rattle
        x = formants(src, [r.uniform(320, 420), r.uniform(850, 1100), 2400], [120, 200, 320], [1.0, 0.7, 0.3])
        x += formants(white(r, n), [400, 1000], [200, 300]) * 0.12
        return x * env_ar(n, 0.1, 0.35)
    if voice == "screech":          # drake: harsh descending raptor cry
        sec = r.uniform(0.7, 1.2)
        n = n_of(sec)
        f0 = contour(r, n, r.uniform(2000, 2600), r.uniform(2300, 2900), r.uniform(1300, 1700))
        ph = TAU * np.cumsum(f0) / SR
        x = np.tanh(2.5 * (np.sin(ph) + 0.5 * np.sin(2 * ph + 0.3) + 0.25 * np.sin(0.5 * ph)))
        x = bp(x, 900, 9000) + bp(white(r, n), 2000, 7000) * 0.25
        return x * env_ar(n, 0.03, 0.35) * (1 + 0.3 * np.sin(TAU * 18 * tt(n)))
    if voice == "rumble":           # giant: infrasonic moan, like a whale heard through the ground
        sec = r.uniform(3.0, 4.0)
        n = n_of(sec)
        f0 = contour(r, n, r.uniform(26, 32), r.uniform(38, 46), r.uniform(24, 30))
        src = glottal(f0, r, 0.02, 0.1)
        x = formants(src, [180, 420, 900], [60, 120, 200], [1.0, 0.6, 0.25])
        x += np.sin(TAU * np.cumsum(f0 * 0.5) / SR) * 0.5
        x = lp(x, 1200) * env_ar(n, 0.6, 1.2)
        return x + lp(white(r, n), 300) * env_ar(n, 0.8, 1.0) * 0.05
    if voice == "shimmer":          # jelly / plant: glassy partials blooming and fading
        sec = r.uniform(1.4, 2.1)
        n = n_of(sec)
        x = np.zeros(n)
        for _ in range(r.integers(6, 11)):
            f = r.uniform(1800, 7000)
            m = n - n_of(0.05)
            tone = np.sin(TAU * f * tt(m) + r.uniform(0, TAU)) * env_ar(m, r.uniform(0.05, 0.4), r.uniform(0.4, 1.0))
            tone *= 1 + 0.3 * np.sin(TAU * r.uniform(5, 9) * tt(m))
            add(x, tone * r.uniform(0.05, 0.15), n_of(r.uniform(0, 0.05)))
        return x + bp(white(r, n), 3000, 9000) * env_ar(n, 0.4, 0.8) * 0.03
    if voice == "gurgle":           # ooze: viscous bubbles and a wet slurp
        sec = r.uniform(0.8, 1.3)
        n = n_of(sec)
        x = np.zeros(n)
        for _ in range(r.integers(6, 14)):
            add(x, bubble(r.uniform(90, 350), r.uniform(0.3, 0.8), rise=0.8), n_of(r.uniform(0, sec - 0.3)))
        slurp = formants(white(r, n), [350, 900], [150, 250]) * env_ar(n, 0.1, 0.3) * 0.15
        return x + slurp
    raise ValueError(voice)


for _v in VOICES:
    sound("creature_" + _v, (0.4, 4.5), variants=3, cave=True, voice=_v)(lambda r, v, voice: creature(r, voice))


# ====================================================================== misc
@sound("hit", (0.4, 0.9), variants=3, cave=True)
def hit(r, v):
    n = n_of(0.65)
    t = tt(n)
    x = np.sin(TAU * np.cumsum(70 * (1 - 0.3 * np.clip(t / 0.1, 0, 1))) / SR) * env_exp(n, 0.002, 0.09)
    x += lp(white(r, n), 300) * env_exp(n, 0.002, 0.04) * 0.7
    x += bp(white(r, n), 1500, 6500) * env_exp(n, 0.001, 0.02) * 0.5
    x += modal(r, r.uniform(700, 4200, 5), r.uniform(0.06, 0.25, 5), r.uniform(0.15, 0.35, 5), 0.65, 0.01)
    x += _crunch(r, n, 0.0, 0.08, 2500, 1500, 7000) * 0.15
    return x


def _speaker(x):
    """The suit's small alarm speaker: band-limited, slightly driven."""
    return lp(hp(np.tanh(1.6 * x), 450), 4500)


@sound("warn_siren", (0.9, 1.6))
def warn_siren(r, v):
    n = n_of(1.2)
    t = tt(n)
    f = np.where((t * 3.0) % 1 < 0.5, 960.0, 770.0)
    ph = TAU * np.cumsum(lp(f, 60, 1)) / SR
    x = np.sin(ph) + 0.35 * np.sin(3 * ph)
    return _speaker(x * env_ar(n, 0.01, 0.08)) * 0.8


@sound("alarm_low_o2", (0.4, 0.9))
def alarm_low_o2(r, v):
    n = n_of(0.62)
    x = np.zeros(n)
    for k in range(3):
        m = n_of(0.085)
        b = (np.sin(TAU * 1040 * tt(m)) + 0.3 * np.sin(TAU * 2080 * tt(m))) * env_ar(m, 0.004, 0.02)
        add(x, b, n_of(k * 0.17))
    return _speaker(x)


def _bell(r, f, sec, amp=1.0):
    ratios = [0.5, 1.0, 1.183, 1.506, 2.0, 2.514, 2.662, 3.011]
    taus = [3.0, 2.0, 1.4, 1.1, 0.8, 0.5, 0.45, 0.35]
    amps = [0.5, 1.0, 0.6, 0.4, 0.45, 0.25, 0.2, 0.15]
    return modal(r, [f * k for k in ratios], taus, [a * amp for a in amps], sec, 0.002)


@sound("core_get", (2.5, 5.0), stereo=True)
def core_get(r, v):
    n = n_of(3.4)
    t = tt(n)
    x = np.zeros((n, 2))
    for k, (f, at, p) in enumerate(((784.0, 0.0, -0.4), (987.8, 0.08, 0.4), (1174.7, 0.16, 0.0))):
        b = _bell(r, f, 3.2, 0.5)
        add(x, pan(b, p), n_of(at))
    spark = np.zeros((n, 2))
    for _ in range(70):
        s = damped(r.uniform(3000, 9000), r.uniform(0.02, 0.08), 0.25) * r.uniform(0.02, 0.06)
        add(spark, pan(s, r.uniform(-1, 1)), n_of(0.2 + 1.6 * r.beta(1.5, 2.5)))
    swell = np.sin(TAU * 98 * t) * np.clip(t / 0.8, 0, 1) * np.exp(-np.maximum(t - 0.8, 0) / 0.8) * 0.3
    ir = make_ir(r, t60=2.4, predelay=0.02)
    return reverb(x + spark + swell[:, None], ir, 0.5)[:n_of(4.6)]


# ====================================================================== crowd
VOWELS = [(730, 1090, 2440), (530, 1840, 2480), (270, 2290, 3010), (570, 840, 2410), (440, 1020, 2240),
          (660, 1720, 2410), (490, 1350, 1690), (300, 870, 2240)]


def _voice_phrase(r, sec, f_base):
    """Language-free speech: syllables with pitch contours through changing vowel formants."""
    n = n_of(sec)
    x = np.zeros(n)
    pos = 0.0
    while pos < sec - 0.2:
        syl = r.uniform(0.09, 0.24)
        m = n_of(syl)
        f0 = f_base * r.uniform(0.9, 1.15) * np.linspace(1.0, r.uniform(0.85, 1.12), m)
        vow = VOWELS[r.integers(len(VOWELS))]
        s = formants(glottal(f0, r, 0.02, 0.1), list(vow), [90, 110, 160], [1.0, 0.6, 0.3])
        s += formants(white(r, m), [3500, 5500], [800, 1200]) * 0.05 * (r.uniform() < 0.4)  # fricatives
        add(x, s * env_ar(m, 0.02, 0.05) * r.uniform(0.6, 1.0), n_of(pos))
        pos += syl + (r.uniform(0.01, 0.06) if r.uniform() < 0.8 else r.uniform(0.2, 0.5))
    return x


@sound("market_murmur", (20.0, 40.0), loop=True, stereo=True)
def market_murmur(r, v):
    L = 30.0
    n = n_of(L)
    out = np.zeros((n, 2))
    for k in range(18):
        f_base = r.uniform(95, 140) if k % 2 else r.uniform(170, 250)
        dist = r.uniform(4, 30)
        p = r.uniform(-0.9, 0.9)
        pos = r.uniform(0, L)
        for _ in range(4):
            sec = r.uniform(1.5, 4.0)
            ph = _voice_phrase(r, sec, f_base)
            ph = lp(ph, 6000 * 8 / dist + 900) * (6 / dist)
            add(out, pan(ph, p), n_of(pos), wrap=True)
            pos += sec + r.uniform(0.8, 4.0)
    out += cfilt(pink(r, n, 2), "bandpass", (250, 2500)) * 0.03 * cenv(r, n, 12, 0.6, 1.0)[:, None]
    for _ in range(int(0.5 * L)):    # cups, coins and crates
        clink = _glass(r, r.uniform(2200, 4200), 0.15, 0.4) if r.uniform() < 0.6 else \
            modal(r, r.uniform(500, 2500, 4), r.uniform(0.02, 0.08, 4), r.uniform(0.05, 0.15, 4), 0.3)
        add(out, pan(clink, r.uniform(-1, 1)), r.integers(0, n), wrap=True)
    for _ in range(int(1.5 * L)):    # boots on the metal deck
        st = footstep(r, 0, "metal") * r.uniform(0.04, 0.1)
        add(out, pan(lp(st, 3000), r.uniform(-1, 1)), r.integers(0, n), wrap=True)
    t = np.arange(n) / SR
    out += (np.sin(TAU * 60 * t) * 0.006 + np.sin(TAU * 120 * t) * 0.004)[:, None]   # stall generators
    return creverb(r, out, t60=1.1, wet=0.25)


# ====================================================================== ambience beds
def _surf(r, n, period=9.0, strength=1.0):
    """Waves on a shore: each breaker builds, crashes and recedes as a fizz of bubbles."""
    out = np.zeros((n, 2))
    pos = r.uniform(0, period)
    L = n / SR
    while pos < L + period:
        sec = r.uniform(5.0, 7.5)
        m = n_of(sec)
        t = tt(m)
        e = np.clip(t / 2.2, 0, 1) ** 2 * np.exp(-np.maximum(t - 2.2, 0) / 1.3)
        crash = lp(pink(r, m), r.uniform(1500, 2600)) * e
        fizz = bp(white(r, m), 2500, 9000) * np.clip((t - 2.0) / 0.4, 0, 1) * np.exp(-np.maximum(t - 2.4, 0) / 1.8) * 0.25
        w = crash + fizz
        add(out, pan(w, r.uniform(-0.6, 0.6)) * r.uniform(0.6, 1.0), n_of(pos), wrap=True)
        pos += period * r.uniform(0.75, 1.25)
    return out * strength


def _insects(r, n, density=1.0):
    out = np.zeros((n, 2))
    t = np.arange(n) / SR
    for _ in range(int(5 * density)):    # cicada-like buzzing choruses
        fc = r.uniform(3800, 6500)
        car = cband(white(r, n), fc, 0.15)
        car /= np.std(car) + 1e-9
        am = 0.5 + 0.5 * np.sign(np.sin(TAU * r.integers(90, 180) * t))
        sw = cenv(r, n, 6, 0.0, 1.0, 3.0)
        out += pan(car * am * sw * 0.08, r.uniform(-1, 1))
    for _ in range(int(3 * density)):    # crickets: three-pulse chirps
        fc = r.uniform(4200, 5200)
        x = np.zeros(n)
        per = r.uniform(0.6, 1.1)
        k = 0
        while k * per < n / SR:
            for j in range(3):
                m = n_of(0.012)
                add(x, np.sin(TAU * fc * tt(m)) * np.hanning(m), n_of(k * per + j * 0.022), wrap=True)
            k += 1
        out += pan(x * 0.07 * cenv(r, n, 4, 0.2, 1.0), r.uniform(-1, 1))
    return out


def _chimes(r, n, rate, fmin, fmax, amp=0.15):
    out = np.zeros((n, 2))
    for _ in range(int(rate * n / SR)):
        c = _glass(r, r.uniform(fmin, fmax), amp * r.uniform(0.4, 1.0), 1.5)
        add(out, pan(c, r.uniform(-1, 1)), r.integers(0, n), wrap=True)
    return out


def _drips(r, n, rate, amp=0.12):
    out = np.zeros((n, 2))
    for _ in range(int(rate * n / SR)):
        d = bubble(r.uniform(900, 3200), amp * r.uniform(0.4, 1.0), rise=0.15)
        add(out, pan(d, r.uniform(-1, 1)), r.integers(0, n), wrap=True)
    return out


def _crackle(r, n, rate, lo, hi, amp):
    out = np.zeros((n, 2))
    for _ in range(int(rate * n / SR)):
        c = hann_burst(r, r.uniform(0.0005, 0.003), lo, hi) * amp * r.lognormal(0, 0.5)
        add(out, pan(c, r.uniform(-1, 1)), r.integers(0, n), wrap=True)
    return out


def _booms(r, n, rate, amp, fc=90):
    out = np.zeros((n, 2))
    for _ in range(max(1, int(rate * n / SR))):
        m = n_of(r.uniform(2.0, 4.0))
        b = lp(brown(r, m), fc) * env_exp(m, 0.08, 0.7)
        add(out, pan(b, r.uniform(-0.8, 0.8)) * amp * r.uniform(0.5, 1.0), r.integers(0, n), wrap=True)
    return out


def _pew(r, n, rate, amp):
    """Ice sheets cracking: dispersive 'pew' chirps (high frequencies arrive first)."""
    out = np.zeros((n, 2))
    for _ in range(int(rate * n / SR)):
        sec = r.uniform(0.2, 0.5)
        m = n_of(sec)
        t = tt(m)
        f = r.uniform(4000, 7000) * np.exp(-t / (sec * 0.35)) + r.uniform(250, 500)
        c = np.sin(TAU * np.cumsum(f) / SR) * np.exp(-t / (sec * 0.5)) * (1 - np.exp(-t / 0.002))
        boom = lp(white(r, m), 120) * env_exp(m, 0.005, 0.12) * 0.5
        add(out, pan(c + boom, r.uniform(-1, 1)) * amp * r.uniform(0.3, 1.0), r.integers(0, n), wrap=True)
    return out


def _drone(n, freqs, amp, r, wob=0.0):
    """Tones that are whole multiples of the loop length (periodic): machine hum, black-hole song."""
    L = n / SR
    t = np.arange(n) / SR
    out = np.zeros((n, 2))
    for k, f in enumerate(freqs):
        fq = round(f * L) / L
        for c in range(2):
            fd = fq + (c * 2 - 1) * (1 / L) * (k % 3)
            mod = 1 + wob * np.sin(TAU * round(r.uniform(1, 4)) / L * t + r.uniform(0, TAU))
            out[:, c] += np.sin(TAU * fd * t + r.uniform(0, TAU)) * amp / (1 + k * 0.4) * mod
    return out


def _calls(r, n, voice, rate, amp, far=True):
    out = np.zeros((n, 2))
    for _ in range(max(1, int(rate * n / SR))):
        c = creature(r, voice)
        if far:
            c = lp(c, 2500)
        add(out, pan(c, r.uniform(-1, 1)) * amp * r.uniform(0.4, 1.0), r.integers(0, n), wrap=True)
    return out


def _birds(r, n, rate, amp):
    out = np.zeros((n, 2))
    for _ in range(int(rate * n / SR)):
        m = n_of(r.uniform(0.15, 0.5))
        t = tt(m)
        f = r.uniform(2200, 4500) * (1 + r.uniform(-0.3, 0.3) * np.sin(TAU * r.uniform(8, 20) * t))
        b = np.sin(TAU * np.cumsum(f) / SR) * env_ar(m, 0.02, 0.08)
        add(out, pan(lp(b, 6000), r.uniform(-1, 1)) * amp * r.uniform(0.3, 1.0), r.integers(0, n), wrap=True)
    return out


AMB_SEC = 32.0


def _bed(r, layers, verb=1.6, wet=0.3):
    x = sum(layers)
    return creverb(r, x, t60=verb, wet=wet)


def ambience(r, pid):
    n = n_of(AMB_SEC)
    if pid == "novaterra":   # colony by the coast: breeze, distant surf, city hum, birds
        return _bed(r, [_wind(r, n, 0.35, 250, 1000, 8, 0.0), _surf(r, n, 10, 0.25),
                        _drone(n, [60, 120, 180, 240], 0.01, r), cfilt(pink(r, n, 2), "bandpass", (150, 900)) * 0.05,
                        _birds(r, n, 0.6, 0.08)], 1.2, 0.2)
    if pid == "aether":      # glowing sea, crystal canyons, piezo discharges
        return _bed(r, [_surf(r, n, 8.5, 0.6), _wind(r, n, 0.35, 300, 1200, 8, 0.05),
                        _chimes(r, n, 0.5, 1500, 4200, 0.06), _crackle(r, n, 1.5, 2000, 9000, 0.08),
                        _calls(r, n, "trill", 0.05, 0.08)], 1.8, 0.3)
    if pid == "verdant":     # oxygen-rich giant jungle: insects, drips, rustling canopy
        return _bed(r, [_insects(r, n, 1.4), _drips(r, n, 3.0, 0.05), _wind(r, n, 0.25, 600, 3000, 6, 0.0),
                        _calls(r, n, "chirp", 0.15, 0.1), _calls(r, n, "growl", 0.03, 0.05)], 1.4, 0.35)
    if pid == "solaris":     # thin, hot desert wind; sand hiss; rocks ticking in the heat
        return _bed(r, [_wind(r, n, 0.9, 200, 900, 10, 0.18, sand=0.25), _crackle(r, n, 0.8, 1500, 6000, 0.1)], 1.2, 0.15)
    if pid == "pyro":        # volcanic: infrasonic rumble, lava, vents, distant eruptions
        lav = _lava(r, n)
        return _bed(r, [cfilt(brown(r, n, 2), "lowpass", 60) * cenv(r, n, 6, 0.5, 1.0)[:, None] * 0.6,
                        pan(cfilt(lav, "lowpass", 2000), 0.3) * 0.25, _booms(r, n, 0.12, 0.6),
                        cfilt(pink(r, n, 2), "highpass", 2500) * cenv(r, n, 8, 0.0, 1.0, 3)[:, None] * 0.05,
                        _crackle(r, n, 2.0, 800, 5000, 0.06)], 2.0, 0.3)
    if pid == "glacies":     # -170 C: cold wind with snow hiss, cracking ice, sloshing methane
        return _bed(r, [_wind(r, n, 0.7, 300, 1400, 10, 0.12, sand=0.12), _pew(r, n, 0.2, 0.15),
                        _surf(r, n, 14, 0.12), _booms(r, n, 0.06, 0.25, 60)], 2.6, 0.35)
    if pid == "architect":   # the designers' machines still run: harmonic hum, plasma, choir-like drone
        return _bed(r, [_drone(n, [55, 82.5, 110, 165, 220, 330], 0.05, r, 0.3),
                        formants_st(r, n), _crackle(r, n, 1.0, 1500, 8000, 0.08),
                        _wind(r, n, 0.3, 250, 1000, 6, 0.06), _chimes(r, n, 0.2, 800, 2000, 0.06)], 3.0, 0.4)
    if pid == "mnemosyne":   # ruins in desert canyons: whistling wind, distant tidal surge, falling sand
        return _bed(r, [_wind(r, n, 0.7, 250, 1100, 8, 0.25, sand=0.08), _surf(r, n, 16, 0.25),
                        _crackle(r, n, 0.4, 600, 3000, 0.06), _chimes(r, n, 0.08, 500, 900, 0.05)], 2.8, 0.45)
    if pid == "abyssia":     # black-hole twilight: deep throb, giants' distant steps, eerie flowers
        t = np.arange(n) / SR
        throb = (0.55 + 0.45 * np.sin(TAU * (round(0.8 * AMB_SEC) / AMB_SEC) * t) ** 8)
        steps = np.zeros((n, 2))
        for k in range(int(AMB_SEC / 6)):
            add(steps, pan(_thump(r, n_of(1.0), 0.0, 1.0, 70, 30, 0.2)[:n_of(1.0)], r.uniform(-0.6, 0.6)) * 0.5,
                n_of(k * 6 + r.uniform(0, 1)), wrap=True)
        return _bed(r, [_drone(n, [32.7, 49, 65.4], 0.12, r) * throb[:, None], _drone(n, [466.2, 493.9, 698.5], 0.012, r, 0.5),
                        steps, _calls(r, n, "rumble", 0.04, 0.3, False), _calls(r, n, "shimmer", 0.06, 0.05),
                        cfilt(pink(r, n, 2), "lowpass", 400) * 0.05], 3.2, 0.45)
    if pid == "terminus":    # tidally locked: relentless terminator wind, grit and ice crystals
        return _bed(r, [_wind(r, n, 1.0, 180, 800, 12, 0.22, sand=0.2, power=1.2),
                        cfilt(brown(r, n, 2), "lowpass", 80) * 0.25, _crackle(r, n, 1.0, 3000, 9000, 0.05)], 1.6, 0.2)
    if pid == "lumen":       # floating crystal isles, pulsar sweeps, airy low gravity
        t = np.arange(n) / SR
        sweep = np.zeros((n, 2))
        per = AMB_SEC / 4
        for k in range(4):
            m = n_of(1.6)
            s = cband(white(r, m), 1500, 0.4) * np.hanning(m) * 0.15 + np.sin(TAU * 880 * tt(m)) * np.hanning(m) * 0.03
            add(sweep, pan(s, np.sin(k)), n_of(k * per), wrap=True)
        return _bed(r, [_chimes(r, n, 1.2, 2000, 6000, 0.07), _drone(n, [880, 1108.7, 1318.5, 1760], 0.008, r, 0.5),
                        _wind(r, n, 0.3, 400, 1800, 6, 0.08), sweep], 3.4, 0.45)
    raise ValueError(pid)


def formants_st(r, n):
    """Wordless choir: a held vowel on a low drone (Architect)."""
    L = n / SR
    out = np.stack([cvowel(n, (round(110 * L) + c) / L, [650, 1080, 2650], [80, 90, 120], r) for c in range(2)], 1)
    return out * cenv(r, n, 4, 0.3, 1.0)[:, None] * 0.05


for _p in PLANETS:
    sound("amb_" + _p, (25.0, 40.0), loop=True, stereo=True, pid=_p)(lambda r, v, pid: ambience(r, pid))


def cave_ambience(r, pid):
    n = n_of(24.0)
    ir = make_ir(r, t60=2.6, predelay=0.02, early=14, early_span=0.1)
    base = cfilt(brown(r, n, 2), "lowpass", 120) * 0.25 + _drips(r, n, 0.8, 0.12)
    extra = {
        "aether": [_surf(r, n, 11, 0.25), _chimes(r, n, 0.4, 1500, 4000, 0.07)],
        "verdant": [_drips(r, n, 2.5, 0.12), cfilt(pink(r, n, 2), "bandpass", (300, 3000)) * 0.05],
        "solaris": [_wind(r, n, 0.3, 150, 600, 6, 0.2), _crackle(r, n, 0.6, 1500, 6000, 0.05)],
        "pyro": [stereo(_lava(r, n)) * 0.3, _crackle(r, n, 2.0, 800, 5000, 0.06)],
        "glacies": [_pew(r, n, 0.25, 0.1), _booms(r, n, 0.08, 0.3, 70), _drips(r, n, 1.5, 0.1)],
        "architect": [_drone(n, [55, 110, 165, 220], 0.05, r, 0.3), _crackle(r, n, 0.8, 2000, 8000, 0.06)],
        "mnemosyne": [_wind(r, n, 0.35, 150, 700, 6, 0.25), _crackle(r, n, 0.5, 600, 3000, 0.06)],
        "abyssia": [_drone(n, [32.7, 49], 0.12, r, 0.2), _calls(r, n, "rumble", 0.05, 0.2, False)],
        "terminus": [_wind(r, n, 0.45, 150, 700, 8, 0.3), _pew(r, n, 0.1, 0.08)],
        "lumen": [_chimes(r, n, 0.9, 2000, 6000, 0.06), _drone(n, [880, 1318.5], 0.006, r, 0.5)],
    }[pid]
    x = base + sum(extra)
    wet = cconv(mono(x), ir)
    wet *= np.sqrt(0.6 * np.mean(mono(x) ** 2) / (np.mean(wet ** 2) + 1e-12))
    return x * 0.8 + wet


for _p in PLANETS[1:]:
    sound("amb_%s_cave" % _p, (18.0, 30.0), loop=True, stereo=True, pid=_p)(lambda r, v, pid: cave_ambience(r, pid))


# ====================================================================== music
@sound("music_intro", (40.0, 60.0), stereo=True)
def music_intro(r, v):
    """Slow pad progression (Am9 - Fmaj7 - Cmaj7 - Em7) with a glassy arpeggio and a long hall."""
    chords = [[110.0, 164.8, 220.0, 261.6, 329.6, 493.9], [87.3, 130.8, 174.6, 220.0, 261.6, 329.6],
              [65.4, 130.8, 196.0, 246.9, 329.6, 392.0], [82.4, 123.5, 164.8, 196.0, 246.9, 293.7]]
    seg = 12.0
    n = n_of(seg * len(chords) + 4.0)
    out = np.zeros((n, 2))
    for i, ch in enumerate(chords):
        m = n_of(seg + 3.0)
        t = tt(m)
        e = env_ar(m, 3.0, 4.0, 1.5)
        for k, f in enumerate(ch):
            note = np.zeros((m, 2))
            for c, det in enumerate((0.996, 1.004)):
                voice = sum(saw(f * det * (1 + 0.002 * j) * t + r.uniform(0, 1)) for j in (-1, 0, 1)) / 3
                note[:, c] = (lp(voice, 1100) * 0.6 + lp(voice, 500) * 0.4) * e * 0.12 / (1 + 0.25 * k)
            add(out, note, n_of(i * seg))
        sub = np.sin(TAU * ch[0] / 2 * t) * e * 0.12
        add(out, stereo(sub), n_of(i * seg))
    scale = [440.0, 523.3, 587.3, 659.3, 784.0, 880.0, 1046.5]
    pos = 4.0
    while pos < seg * len(chords) - 2:
        f = scale[r.integers(len(scale))]
        pl = _glass(r, f, 0.08, 1.5)
        add(out, pan(pl, r.uniform(-0.7, 0.7)), n_of(pos))
        pos += r.choice([0.75, 1.5, 1.5, 3.0])
    ir = make_ir(r, t60=4.0, predelay=0.03, early=8, early_span=0.08, sec=4.0)
    y = reverb(out, ir, 0.6)
    return y[:n]


# ====================================================================== output
def render(name):
    sp = SOUNDS[name]
    r = np.random.default_rng(zlib.crc32(("%s:%d" % (sp.base, sp.var)).encode()))
    x = np.asarray(sp.fn(r, sp.var, **sp.kw), dtype=np.float64)
    if sp.cave:
        x = cave_verb(x)
    x = stereo(x) if sp.stereo else mono(x)
    return finish_loop(x) if sp.loop else finish_oneshot(x)


def finish_oneshot(x):
    x = signal.sosfilt(sos("highpass", 18, 2), x, axis=0)
    m = np.max(np.abs(x), axis=1) if x.ndim == 2 else np.abs(x)
    above = np.where(m > np.max(m) * 10 ** (-70 / 20))[0]
    end = min(x.shape[0], (above[-1] if above.size else x.shape[0]) + n_of(0.01))
    x = x[:end].copy()
    fade = min(n_of(0.01), x.shape[0] // 4)
    ramp = np.linspace(1, 0, fade)
    x[-fade:] *= ramp[:, None] if x.ndim == 2 else ramp
    fi = n_of(0.0008)
    ramp = np.linspace(0, 1, fi)
    x[:fi] *= ramp[:, None] if x.ndim == 2 else ramp
    return x * (PEAK / (np.max(np.abs(x)) + 1e-12))


def finish_loop(x):
    """Removes DC (circularly), sets loudness, then rotates the loop so it starts at a quiet
    sample close to zero (rotation keeps a circular loop seamless)."""
    x = cfilt(x, "highpass", 18)
    rms = np.sqrt(np.mean(x ** 2))
    x = x * (LOOP_RMS / (rms + 1e-12))
    pk = np.max(np.abs(x))
    if pk > PEAK:
        x *= PEAK / pk
    m = np.sum(np.abs(x), axis=1) if x.ndim == 2 else np.abs(x)
    m = m + np.roll(m, 1)          # the new first sample and the new last one are both small
    smooth = np.convolve(m, np.ones(n_of(0.02)) / n_of(0.02), mode="same")
    quiet = np.argsort(smooth)[: max(1, len(smooth) // 50)]
    best = quiet[np.argmin(m[quiet])]
    return np.roll(x, -int(best), axis=0)


def encode(name, x):
    x = np.ascontiguousarray(x, dtype="<f4")
    ch = 1 if x.ndim == 1 else x.shape[1]
    OUT.mkdir(parents=True, exist_ok=True)
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "f32le", "-ar", str(SR), "-ac", str(ch), "-i", "-",
                    "-c:a", "libvorbis", "-q:a", "6", str(OUT / ("%s.ogg" % name))], input=x.tobytes(), check=True)


def build(name):
    try:
        encode(name, render(name))
    except Exception as e:   # report every failing sound, not only the first
        return "FAILED %s: %r" % (name, e)
    return name


def selected(only):
    if not only:
        return sorted(SOUNDS)
    return sorted(n for n, sp in SOUNDS.items() if n in only or sp.base in only)


def prune():
    """Removes generated files that are no longer in the list (renamed or dropped sounds)."""
    for f in OUT.glob("*.ogg"):
        if f.stem not in SOUNDS:
            f.unlink()
            imp = f.with_name(f.name + ".import")
            if imp.exists():
                imp.unlink()
            print("removed", f.name)


# ====================================================================== v4 Lyra (spec v4 §6)
LYRA = ["thalassia", "meteora", "nyx"]


def v4_lyra():
    """Registers the ambiences of the three Lyra worlds and of their caves (amb_<id>, amb_<id>_cave),
    built from the same layers as the v3.2 beds."""
    def breath(r, n, period, depth):
        """Slow periodic swell (a whole number of cycles per loop): tides, a breathing ground."""
        L = n / SR
        t = np.arange(n) / SR
        return 1.0 - depth + depth * (0.5 + 0.5 * np.sin(TAU * round(L / period) / L * t + r.uniform(0, TAU)))

    def amb(r, pid):
        n = n_of(AMB_SEC)
        if pid == "thalassia":   # open ocean between islands: long swells, the strait's roar, sea birds
            tide = cfilt(brown(r, n, 2), "lowpass", 140) * breath(r, n, 16.0, 0.6)[:, None] * 0.35
            hiss = cfilt(pink(r, n, 2), "bandpass", (600, 3000)) * breath(r, n, 8.0, 0.7)[:, None] * 0.05
            return _bed(r, [_surf(r, n, 7.5, 0.75), _surf(r, n, 13.0, 0.35), tide, hiss, _wind(r, n, 0.45, 300, 1300, 8, 0.06),
                            _birds(r, n, 0.9, 0.09), _calls(r, n, "trill", 0.05, 0.07)], 1.6, 0.25)
        if pid == "meteora":     # thin CO2: muffled wind, far impacts, ticking impact glass, a hiss of ring dust
            far = _booms(r, n, 0.14, 0.7, 70)
            return _bed(r, [cfilt(_wind(r, n, 0.55, 120, 600, 10, 0.08), "lowpass", 900), far,
                            _crackle(r, n, 1.4, 2500, 9000, 0.05), _chimes(r, n, 0.25, 2500, 5500, 0.04),
                            cfilt(pink(r, n, 2), "highpass", 6000) * 0.012, cfilt(brown(r, n, 2), "lowpass", 45) * 0.3], 2.2, 0.3)
        if pid == "nyx":         # eternal dusk: the ground breathes, methane bubbles, a deep throb, something calls
            t = np.arange(n) / SR
            throb = 0.5 + 0.5 * np.sin(TAU * (round(0.6 * AMB_SEC) / AMB_SEC) * t) ** 6
            ground = cfilt(brown(r, n, 2), "lowpass", 90) * breath(r, n, 6.4, 0.85)[:, None] * 0.55
            return _bed(r, [ground, _drone(n, [29.1, 43.7, 58.3], 0.11, r) * throb[:, None], _drips(r, n, 1.6, 0.06),
                            _drone(n, [415.3, 554.4, 622.3], 0.008, r, 0.6), _calls(r, n, "shimmer", 0.07, 0.06),
                            _calls(r, n, "rumble", 0.03, 0.18, False), _wind(r, n, 0.25, 200, 800, 6, 0.1)], 3.4, 0.5)
        raise ValueError(pid)

    def cave(r, pid):
        n = n_of(24.0)
        ir = make_ir(r, t60=2.8, predelay=0.02, early=14, early_span=0.1)
        base = cfilt(brown(r, n, 2), "lowpass", 120) * 0.25 + _drips(r, n, 0.9, 0.12)
        extra = {
            "thalassia": [_surf(r, n, 9.0, 0.45), cfilt(brown(r, n, 2), "lowpass", 160) * breath(r, n, 12.0, 0.7)[:, None] * 0.3],
            "meteora": [_chimes(r, n, 0.5, 2200, 6000, 0.06), _crackle(r, n, 1.0, 2000, 8000, 0.05), _wind(r, n, 0.25, 120, 500, 6, 0.15)],
            "nyx": [_drone(n, [36.7, 55.0, 73.4, 110.0], 0.06, r, 0.3), formants_st(r, n) * 0.8,
                    cfilt(brown(r, n, 2), "lowpass", 70) * breath(r, n, 6.0, 0.8)[:, None] * 0.4],
        }[pid]
        x = base + sum(extra)
        wet = cconv(mono(x), ir)
        wet *= np.sqrt(0.6 * np.mean(mono(x) ** 2) / (np.mean(wet ** 2) + 1e-12))
        return x * 0.8 + wet

    for pid in LYRA:
        sound("amb_" + pid, (25.0, 40.0), loop=True, stereo=True, pid=pid)(lambda r, v, pid: amb(r, pid))
        sound("amb_%s_cave" % pid, (18.0, 30.0), loop=True, stereo=True, pid=pid)(lambda r, v, pid: cave(r, pid))


# ====================================================================== v4 colossi (spec v4 §5)
def v4_colossi():
    """The colossi: deep calls carried for kilometres, footfall thuds that shake the ground, an
    infrasound drone near the strider and the eye cluster, and the tide chorister's whale-like song."""

    @sound("colossus_call", (4.0, 12.0), variants=3)
    def colossus_call(r, v):
        sec = r.uniform(4.5, 6.0)
        n = n_of(sec)
        f0 = contour(r, n, r.uniform(16, 20), r.uniform(26, 34), r.uniform(14, 18))
        src = glottal(f0, r, 0.03, 0.15)
        x = formants(src, [110, 260, 620], [40, 80, 160], [1.0, 0.7, 0.3])
        ph = TAU * np.cumsum(f0) / SR
        x = x / (np.max(np.abs(x)) + 1e-9) + np.sin(2 * ph) * 0.45 + np.sin(3 * ph + 0.4) * 0.2   # the audible octaves
        x = lp(x, 900) * env_ar(n, 1.0, 1.8)
        x += lp(white(r, n), 160) * env_ar(n, 1.2, 1.5) * 0.08
        ir = make_ir(r, t60=3.5, predelay=0.06, early=6, early_span=0.25, hf_damp=0.7, sec=3.5)
        return mono(reverb(x, ir, 0.6))

    @sound("colossus_step", (1.5, 7.0), variants=3)
    def colossus_step(r, v):
        n = n_of(4.0)
        t = tt(n)
        f = 34 * np.exp(-t / 0.5) + r.uniform(20, 26)    # the impact sinks in pitch as the ground rings
        thud = np.sin(TAU * np.cumsum(f) / SR) * env_exp(n, 0.004, 0.9)
        crack = lp(white(r, n), 1800) * env_exp(n, 0.002, 0.07) * 0.45
        rumble = lp(brown(r, n), 110) * env_exp(n, 0.25, 1.3) * 0.7
        x = thud + crack + rumble
        for _ in range(r.integers(6, 12)):                # debris settling
            m = n_of(r.uniform(0.04, 0.12))
            add(x, lp(white(r, m), r.uniform(300, 900)) * env_exp(m, 0.002, 0.03) * r.uniform(0.05, 0.2), n_of(r.uniform(0.2, 2.2)))
        return x

    @sound("colossus_drone_loop", (8.0, 12.5), loop=True, stereo=True)
    def colossus_drone_loop(r, v):
        n = n_of(10.0)
        L = n / SR
        x = _drone(n, [17.0, 23.0, 31.0, 46.0, 62.0], 0.6, r, wob=0.35)
        x += cfilt(brown(r, n, 2), "lowpass", 90) * 0.25
        t = tt(n)
        throb = 0.7 + 0.3 * np.sin(TAU * round(0.4 * L) / L * t)   # a slow periodic swell
        return x * throb[:, None]

    @sound("chorister_song", (6.0, 16.0), variants=3, stereo=True)
    def chorister_song(r, v):
        sec = r.uniform(7.0, 9.0)
        n = n_of(sec)
        k = r.integers(3, 6)
        bounds = np.sort(r.uniform(0.05, 0.95, k * 2))
        f = np.full(n, 120.0)
        amp = np.zeros(n)
        for i in range(k):                                  # gliding notes with gaps between them
            a, b = n_of(bounds[2 * i] * sec), n_of(bounds[2 * i + 1] * sec)
            if b - a < n_of(0.3):
                continue
            seg = np.linspace(0, 1, b - a)
            lo, hi = r.uniform(70, 160), r.uniform(180, 420)
            f[a:b] = lo + (hi - lo) * (np.sin(np.pi * seg * r.uniform(0.6, 1.4) + r.uniform(0, 1.5)) * 0.5 + 0.5)
            amp[a:b] = np.sin(np.pi * seg) ** 0.6
        f = lp(f, 6, 1) * (1 + 0.012 * np.sin(TAU * 5.5 * tt(n)))
        ph = TAU * np.cumsum(f) / SR
        x = sum(np.sin(h * ph + r.uniform(0, TAU)) / h ** 1.2 for h in range(1, 7))
        x = 0.5 * x + 0.5 * formants(x, [320, 950, 2300], [90, 160, 300], [1.0, 0.6, 0.25])
        x = x * lp(amp, 20, 1) + bp(white(r, n), 300, 1800) * lp(amp, 8, 1) * 0.04
        ir = make_ir(r, t60=5.0, predelay=0.08, early=10, early_span=0.3, hf_damp=0.6, sec=4.5, width=1.0)
        return reverb(x, ir, 0.9)


# ====================================================================== v4: surfaces and disasters
V4_SURFACES = ["gravel", "mud", "ash", "ice"]


def _v4_step(r, v, surface):
    """Footsteps on the v4 surfaces (spec v4 §1): gravel crunch, sucking mud, powdery volcanic
    ash, hard ringing ice."""
    n = n_of(0.5)
    th = 0.004 + r.uniform(0, 0.006)
    to = th + r.uniform(0.065, 0.11)
    heel, toe = r.uniform(0.85, 1.0), r.uniform(0.4, 0.62)
    t = tt(n)
    x = np.zeros(n)
    if surface == "gravel":     # many small stones knocking and grinding
        x += _thump(r, n, th, 0.75 * heel, 220, 110, 0.035)
        x += _crunch(r, n, th, th + 0.09, 5200 * heel, 1200, 7500, 0.0009, (1.1, 2.0)) * 0.3
        x += _crunch(r, n, to, to + 0.1, 3800 * toe, 1100, 7000, 0.0009, (1.1, 2.0)) * 0.24
        for _ in range(r.integers(6, 12)):
            m = modal(r, r.uniform(1400, 4800, 3), r.uniform(0.004, 0.015, 3), r.uniform(0.2, 0.5, 3), 0.05)
            add(x, m * r.uniform(0.1, 0.3), n_of(r.uniform(th, to + 0.1)))
    elif surface == "mud":      # a wet slap, then suction letting go of the boot
        x += _thump(r, n, th, 0.95 * heel, 120, 55, 0.06)
        slap = bp(white(r, n), 250, 1400) * np.exp(-np.maximum(t - th, 0) / 0.035) * (t > th)
        x += slap * 0.35 * heel
        suck = bp(white(r, n), 180, 700) * np.exp(-np.abs(t - to - 0.12) / 0.04)
        x += suck * 0.3 * toe
        for _ in range(r.integers(2, 5)):   # air pockets popping as the boot lifts
            add(x, bubble(r.uniform(90, 240), r.uniform(0.15, 0.35), rise=0.5, sec=0.12), n_of(to + r.uniform(0.08, 0.2)))
    elif surface == "ash":      # soft powder: a muffled thump, fine hiss of grains, a puff
        x += _thump(r, n, th, 0.6 * heel, 130, 60, 0.06)
        x += _crunch(r, n, th, th + 0.14, 9000 * heel, 2500, 9000, 0.0004, (1.3, 2.0)) * 0.08
        x += _crunch(r, n, to, to + 0.12, 6000 * toe, 2500, 9000, 0.0004, (1.3, 2.0)) * 0.06
        puff = lp(white(r, n), 900) * np.exp(-np.abs(t - th - 0.04) / 0.05)
        x += puff * 0.12
    elif surface == "ice":      # hard click, short high ring of the ice, a little skid
        for t0, a in ((th, heel), (to, toe)):
            add(x, hann_burst(r, 0.0015, 1500, 12000) * a * 0.9, n_of(t0))
            ice = modal(r, r.uniform(2200, 8000, 5), r.uniform(0.01, 0.05, 5), r.uniform(0.15, 0.4, 5), 0.2)
            add(x, ice * a * 0.4, n_of(t0))
        x += _thump(r, n, th, 0.6 * heel, 300, 160, 0.025)
        skid = bp(white(r, n), 2500, 9000) * np.exp(-np.abs(t - to - 0.04) / 0.03) * 0.06
        x += skid
    return x


def _v4_eruption_roar(r, v):
    """A volcano erupting: the blast, a long jet-like roar, rocks raining back."""
    n = n_of(7.0)
    t = tt(n)
    out = np.zeros((n, 2))
    blast = np.sin(TAU * np.cumsum(38 * (1 - 0.4 * np.clip(t / 0.4, 0, 1))) / SR) * env_exp(n, 0.004, 0.5)
    for c in range(2):
        roar = lp(brown(r, n), 160) * np.clip(t / 0.25, 0, 1) * np.exp(-t / 3.5)
        jet = bp(pink(r, n), 120, 1800) * np.clip(t / 0.4, 0, 1) * np.exp(-t / 2.2) * 0.35
        x = blast * 0.8 + roar * 0.9 + jet
        x *= 1 + 0.35 * lp(white(r, n), 6) * 12
        x += _crunch(r, n, 1.2, 6.5, 70, 300, 4000, 0.004, (1, 2)) * 0.5      # rocks falling back
        out[:, c] = x
    out *= np.clip((7.0 - t) / 1.5, 0, 1)[:, None]
    return hp(out, 22)


def _v4_quake_rumble(r, v):
    """Earthquake: a deep, swelling rumble of the ground with things rattling."""
    n = n_of(6.0)
    t = tt(n)
    env = np.clip(t / 0.6, 0, 1) * np.clip((6.0 - t) / 2.0, 0, 1)
    swell = 0.7 + 0.3 * np.sin(TAU * 0.9 * t + r.uniform(0, TAU)) * np.sin(TAU * 0.37 * t)
    x = lp(brown(r, n), 75) * env * swell * 1.2
    x += np.sin(TAU * np.cumsum(28 + 6 * np.sin(TAU * 0.5 * t)) / SR) * env * 0.35
    x += _crunch(r, n, 0.4, 5.0, 120, 600, 5000, 0.003, (1, 1.5)) * 0.25 * env    # rattling debris
    for _ in range(14):
        add(x, modal(r, r.uniform(200, 1200, 3), r.uniform(0.03, 0.1, 3), [0.2, 0.15, 0.1], 0.3) * r.uniform(0.1, 0.3), n_of(r.uniform(0.5, 5.0)))
    return hp(x, 18)


def _v4_ground_crack(r, v):
    """The ground cracking open: a sharp split, then crumbling soil and stones."""
    n = n_of(1.6)
    t = tt(n)
    x = hann_burst(r, 0.004, 400, 9000)
    x = np.concatenate([x, np.zeros(n - len(x))]) * 1.0
    for k in range(5):     # the split running along: several cracks in quick succession
        add(x, hann_burst(r, r.uniform(0.002, 0.006), 300, 8000) * r.uniform(0.4, 0.9), n_of(0.02 + k * r.uniform(0.02, 0.06)))
    x += lp(white(r, n), 260) * env_exp(n, 0.002, 0.08) * 0.8
    x += _crunch(r, n, 0.05, 1.3, 220, 500, 6000, 0.002, (1, 2.5)) * 0.4
    return x


def _v4_wave_crash(r, v):
    """A tsunami wave breaking ashore: a low boom, a roaring wall of white water, the hiss."""
    n = n_of(5.5)
    t = tt(n)
    out = np.zeros((n, 2))
    boom = np.sin(TAU * np.cumsum(45 * (1 - 0.3 * np.clip(t / 0.3, 0, 1))) / SR) * env_exp(n, 0.02, 0.6)
    for c in range(2):
        surge = lp(brown(r, n), 220) * np.clip(t / 0.35, 0, 1) * np.exp(-t / 2.2)
        white_water = bp(pink(r, n), 300, 7000) * np.clip(t / 0.2, 0, 1) * np.exp(-t / 1.6) * 0.6
        hiss = hp(white(r, n), 3000) * np.clip((t - 0.6) / 0.6, 0, 1) * np.exp(-np.maximum(t - 1.2, 0) / 1.6) * 0.15
        out[:, c] = boom * 0.7 + surge + white_water + hiss
    for _ in range(80):
        add(out[:, r.integers(0, 2)], bubble(r.uniform(400, 3000), r.uniform(0.02, 0.08)), n_of(r.uniform(0.5, 4.5)))
    out *= np.clip((5.5 - t) / 1.0, 0, 1)[:, None]
    return hp(out, 22)


def _v4_meteor_boom(r, v):
    """A sonic boom: the double crack of an N-wave (bow and tail shock), dulled by distance,
    with a rolling echo."""
    n = n_of(3.0)
    t = tt(n)
    x = np.zeros(n)
    T = r.uniform(0.12, 0.2)                     # length of the N-wave
    nw = np.linspace(1, -1, n_of(T))
    add(x, nw, n_of(0.02))
    add(x, np.array([1.0, -1.0] * 4) * 0.6, n_of(0.02))            # the steep bow front
    add(x, np.array([1.0, -1.0] * 4) * 0.6, n_of(0.02 + T))        # the tail shock
    x = lp(x, r.uniform(1800, 3500), 2)
    rumble = lp(brown(r, n), 90) * env_exp(n, 0.05, 0.9) * 0.4
    x += rumble
    echo = n_of(r.uniform(0.35, 0.7))
    x[echo:] += x[:-echo] * 0.3
    return hp(x, 20)


def _v4_boulder_roll(r, v):
    """A boulder rolling: low rumble with irregular knocks as it bounds over stones (loop)."""
    L = 4.0
    n = n_of(L)
    x = cfilt(brown(r, n), "lowpass", 110) * cenv(r, n, 6, 0.5, 1.0) * 0.7
    for _ in range(int(9 * L)):
        k = lp(hann_burst(r, r.uniform(0.004, 0.012)), r.uniform(300, 900)) * r.uniform(0.3, 1.0)
        k = np.concatenate([k, damped(r.uniform(60, 120), 0.04, 0.12) * r.uniform(0.2, 0.5)])
        add(x, k, r.integers(0, n), wrap=True)
    x += cfilt(pink(r, n), "bandpass", (500, 3000)) * cenv(r, n, 10, 0.1, 0.6) * 0.06    # grit grinding
    return x


def v4_disasters():
    """Registers the v4 sounds (spec v4 §1, §4): footsteps on gravel, mud, ash and ice, the
    eruption roar, the quake rumble, a ground crack, the tsunami wave crash, the meteor's
    sonic boom and the boulder roll. Returns their names (variants included)."""
    for s in V4_SURFACES:
        sound("step_" + s, (0.15, 0.6), variants=4, surface=s)(_v4_step)
    sound("eruption_roar", (5.0, 8.0), stereo=True)(_v4_eruption_roar)
    sound("quake_rumble", (4.5, 7.0))(_v4_quake_rumble)
    sound("ground_crack", (0.8, 2.0), variants=2)(_v4_ground_crack)
    sound("wave_crash", (4.0, 6.5), stereo=True)(_v4_wave_crash)
    sound("meteor_boom", (1.5, 3.5), variants=2)(_v4_meteor_boom)
    sound("boulder_roll", (3.0, 5.0), loop=True)(_v4_boulder_roll)
    bases = ["step_" + s for s in V4_SURFACES] + ["eruption_roar", "quake_rumble", "ground_crack", "wave_crash",
                                                  "meteor_boom", "boulder_roll"]
    return sorted(n for n, sp in SOUNDS.items() if sp.base in bases)


# ====================================================================== v4.4 animal-form horrors (spec v4.4 §2)
def _v44_click(r, v):
    """Joints clicking: a short, irregular run of dry knuckle cracks (a sharp broadband snap with a
    small woody knock under it) — the stalker's knees as it creeps, its chatter as it gathers itself."""
    n = n_of(0.9)
    x = np.zeros(n)
    pos = 0.01
    for k in range(r.integers(3, 7)):
        snap = hann_burst(r, r.uniform(0.0015, 0.004), 1500, 9000) * r.uniform(0.6, 1.0)
        knock = modal(r, [r.uniform(650, 900), r.uniform(1300, 1900), r.uniform(2600, 3400)], [0.012, 0.008, 0.005],
                      [0.5, 0.3, 0.15], 0.06, detune=0.03)
        add(x, snap, n_of(pos))
        add(x, knock * r.uniform(0.5, 0.9), n_of(pos))
        pos += r.uniform(0.04, 0.13)
        if pos > 0.8:
            break
    return x


def _v44_split(r, v):
    """A face parting down the middle: a dry, fast crackle like a seed pod splitting (no wet sounds),
    a hollow breathy swell as it opens, and a faint glassy ring from the light inside."""
    sec = r.uniform(0.9, 1.2)
    n = n_of(sec)
    t = tt(n)
    crackle = grains(r, n, 0.0, 0.35, r.uniform(260, 340), (1.0, 2.2), 0.7)
    crackle = bp(conv(crackle, hann_burst(r, 0.0012)), 1200, 8000) * 0.8
    breath = formants(white(r, n), [r.uniform(230, 290), r.uniform(650, 760), 1500], [90, 160, 260], [1.0, 0.6, 0.25])
    breath *= np.clip((t - 0.05) / 0.4, 0, 1) ** 1.5 * np.exp(-np.maximum(t - 0.55, 0) / 0.25) * 0.35
    ring = np.zeros(n)
    for f in r.uniform(2200, 5200, 3):
        add(ring, damped(f, 0.35, sec - 0.2, r.uniform(0, TAU)) * 0.05, n_of(0.25))
    return crackle + breath + ring


def v44_horrors():
    """Registers the v4.4 sounds: creature_click (3 variants) and creature_split (2 variants), each with
    a cave version. Returns their names (variants included)."""
    sound("creature_click", (0.15, 1.0), variants=3, cave=True)(_v44_click)
    sound("creature_split", (0.7, 1.4), variants=2, cave=True)(_v44_split)
    return sorted(n for n, sp in SOUNDS.items() if sp.base in ("creature_click", "creature_split"))


# ====================================================================== v4.7 plant-form horrors (spec v4.7 §H1)
def _v47_shut(r, v):
    """Eyelids shutting tight (the eye bloom up close): a quick run of soft, moist little clicks, one lid
    after another, a leathery rustle as the stalks draw in, and a dull pat under it. Wet, but clean."""
    n = n_of(0.8)
    t = tt(n)
    x = np.zeros(n)
    pos = 0.0
    for _ in range(r.integers(5, 8)):
        click = hann_burst(r, r.uniform(0.003, 0.007), 300, 3500) * r.uniform(0.5, 1.0)
        drop = bubble(r.uniform(700, 1300), amp=r.uniform(0.25, 0.45), rise=0.05, sec=0.06)
        add(x, click, n_of(0.01 + pos))
        add(x, drop, n_of(0.012 + pos))
        pos += r.uniform(0.018, 0.05)
    rustle = bp(white(r, n), 900, 4200) * np.clip(t / 0.03, 0, 1) * np.exp(-np.maximum(t - 0.05, 0) / 0.12) * 0.18
    add(x, damped(r.uniform(95, 130), 0.05, 0.3) * 0.5, n_of(0.02))
    return x + rustle


def _v47_breath(r, v):
    """A pitcher pod breathing out: a slow, hollow exhale through its throat (noise through low resonances
    that sink as the pod empties) and the faint dry hiss of the spores it puffs."""
    sec = r.uniform(1.8, 2.4)
    n = n_of(sec)
    t = tt(n)
    env = np.sin(np.pi * np.clip(t / sec, 0, 1)) ** 1.6
    air = formants(pink(r, n), [r.uniform(170, 220), r.uniform(420, 520), r.uniform(900, 1100)], [60, 120, 220],
                   [1.0, 0.5, 0.2])
    air = air * env * (1.0 - 0.25 * t / sec)
    hiss = bp(white(r, n), 3000, 9000) * np.clip((t - 0.3) / 0.5, 0, 1) * np.exp(-np.maximum(t - 0.9, 0) / 0.5) * 0.08
    spores = bp(conv(grains(r, n, 0.35, sec * 0.8, 90, (1.4, 2.4), 0.5), hann_burst(r, 0.0008)), 2500, 9000) * 0.12
    return air + hiss + spores


def _v47_gape(r, v):
    """The pods gaping as a warning: a slow leathery creak (a stick-slip rasp through the pod's body
    resonances) opening into a hollow breathy swell from the throat."""
    sec = r.uniform(0.9, 1.2)
    n = n_of(sec)
    t = tt(n)
    rate = r.uniform(28, 45) * (1.0 + 0.6 * t / sec)   # stick-slip pulses, faster as it stretches
    ph = np.cumsum(rate) / SR
    pulses = np.zeros(n)
    idx = np.searchsorted(ph, np.arange(1, int(ph[-1]) + 1))
    idx = idx[idx < n]
    pulses[idx] = r.uniform(0.6, 1.0, idx.size)
    creak = formants(conv(pulses, hann_burst(r, 0.002)), [r.uniform(240, 320), r.uniform(700, 900), r.uniform(1600, 2000)],
                     [40, 80, 160], [1.0, 0.6, 0.3])
    creak *= np.clip(t / 0.08, 0, 1) * np.exp(-np.maximum(t - 0.45, 0) / 0.18)
    swell = formants(white(r, n), [r.uniform(200, 260), r.uniform(560, 680), 1300], [70, 140, 240], [1.0, 0.5, 0.2])
    swell *= np.clip((t - 0.2) / 0.45, 0, 1) ** 1.5 * np.exp(-np.maximum(t - sec * 0.7, 0) / 0.15) * 0.4
    return creak + swell


def _v47_snap(r, v):
    """The bite: a pod lunging and snapping shut in a tenth of a second — a sharp fibrous pop (the lip
    slapping shut), a woody knock and a dull thump of the hollow pod body. No wet sounds."""
    n = n_of(0.6)
    x = np.zeros(n)
    whoosh = bp(white(r, n_of(0.09)), 400, 2500) * np.linspace(0, 1, n_of(0.09)) ** 2 * 0.25
    add(x, whoosh, 0)
    pop = hann_burst(r, r.uniform(0.002, 0.004), 900, 9000) * 1.0
    add(x, pop, n_of(0.09))
    knock = modal(r, [r.uniform(260, 340), r.uniform(620, 760), r.uniform(1300, 1600)], [0.05, 0.03, 0.02],
                  [0.6, 0.35, 0.2], 0.3, detune=0.04)
    add(x, knock, n_of(0.09))
    add(x, damped(r.uniform(70, 95), 0.08, 0.4) * 0.7, n_of(0.092))
    return x


def v47_horror_plants():
    """Registers the v4.7 sounds: creature_shut (2 variants), creature_breath (2), creature_gape (2) and
    creature_snap (3), each with a cave version. Returns their names (variants included)."""
    sound("creature_shut", (0.25, 0.9), variants=2, cave=True)(_v47_shut)
    sound("creature_breath", (1.4, 2.5), variants=2, cave=True)(_v47_breath)
    sound("creature_gape", (0.7, 1.3), variants=2, cave=True)(_v47_gape)
    sound("creature_snap", (0.25, 0.65), variants=3, cave=True)(_v47_snap)
    bases = ("creature_shut", "creature_breath", "creature_gape", "creature_snap")
    return sorted(n for n, sp in SOUNDS.items() if sp.base in bases)


if __name__ == "__main__":
    v4_lyra()
    v4_colossi()
    v4_disasters()
    v44_horrors()
    v47_horror_plants()
    only = set(sys.argv[1:])
    names = selected(only)
    failed = []
    with Pool() as pool:
        for nm in pool.imap_unordered(build, names):
            print(nm)
            if nm.startswith("FAILED"):
                failed.append(nm)
    if failed:
        sys.exit("\n".join(failed))
    if not only:
        prune()
