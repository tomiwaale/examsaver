"""Original soundtrack + sound effects for the ExamSaver promo, synthesised from scratch.

    python3 audio.py src/events.json out/audio

Everything here is generated with numpy/scipy — no samples, no loops, nothing licensed.
120 BPM (a bar is 2 s), so every scene cut (4, 10, 16, 20, 24, 26 s) lands on a bar line.

Arrangement
  0–4    hook     clock ticks on the beat, dark filtered pad (Am → E), riser into the drop
  4–10   upload   DROP: four-on-the-floor, offbeat bass, 16th pluck arp          (Am F C G)
  10–16  quiz     + claps, open filter; swell into the zoom at 13.5
  16–20  flash    DIP: half-time, pad forward, arp low-passed                       (C G)
  20–24  social   LIFT: full groove + open hats + lead motif                        (Am F)
  24–26  montage  build: snare roll, riser, filter up                               (G)
  26–30  end      FINAL HIT at 26.0: impact + crash + C major; tail and fade

Effects are placed at the exact times the page exports (window.__events).
Outputs (48 kHz / 24-bit WAV): music stem, sfx stem, full mix, effects-only — plus a balance report.
"""
import json, sys, os
import numpy as np
from scipy import signal
import soundfile as sf
import pyloudnorm as pyln

SR = 48000
DUR = 30.0
N = int(SR * DUR)
BPM = 120
BEAT = 60 / BPM
BAR = 4 * BEAT
rng = np.random.default_rng(20260926)

events_path, out_dir = sys.argv[1], sys.argv[2]
os.makedirs(out_dir, exist_ok=True)
EVENTS = json.load(open(events_path))


# ── helpers ────────────────────────────────────────────────────────────────
def mf(m):  # midi → Hz
    return 440.0 * 2 ** ((m - 69) / 12)

def t_axis(n):
    return np.arange(n) / SR

def buf():
    return np.zeros((N, 2))

def add(dst, x, t0, gain=1.0, pan=0.0):
    """Mix mono or stereo x into dst at time t0 with constant-power pan."""
    i0 = int(round(t0 * SR))
    if i0 >= N:
        return
    if x.ndim == 1:
        l, r = np.cos((pan + 1) * np.pi / 4), np.sin((pan + 1) * np.pi / 4)
        x = np.stack([x * l * np.sqrt(2), x * r * np.sqrt(2)], 1)
    if i0 < 0:
        x = x[-i0:]; i0 = 0
    n = min(len(x), N - i0)
    dst[i0:i0 + n] += x[:n] * gain

def exp_env(n, tau, attack=0.002):
    t = t_axis(n)
    a = np.clip(t / attack, 0, 1) if attack > 0 else 1
    return a * np.exp(-t / tau)

def sos(kind, f, order=2):
    wn = [float(v) / (SR / 2) for v in f] if np.ndim(f) else float(f) / (SR / 2)
    return signal.butter(order, wn, btype=kind, output='sos')

def filt(x, kind, f, order=2):
    return signal.sosfilt(sos(kind, f, order), x, axis=0)

def sweep_filter(x, kind, f_of_t, block=256, order=2):
    """Time-varying Butterworth: re-designed per block, state carried across blocks."""
    y = np.zeros_like(x)
    zi = None
    for i in range(0, len(x), block):
        fc = float(np.clip(f_of_t(i / SR), 30, SR / 2 * 0.95))
        s = sos(kind, fc, order)
        if zi is None or zi.shape[0] != s.shape[0]:
            zi = np.zeros((s.shape[0], 2) + x.shape[1:])
        y[i:i + block], zi = signal.sosfilt(s, x[i:i + block], axis=0, zi=zi)
    return y

def noise(n):
    return rng.standard_normal(n)

def saw(f, n, phase=0.0):
    t = t_axis(n)
    return 2 * ((f * t + phase) % 1.0) - 1

def db(x):
    return 20 * np.log10(max(x, 1e-12))

def reverb_ir(seconds=1.8, predelay=0.012, bright=6000):
    n = int(seconds * SR)
    ir = np.zeros((n, 2))
    for c in range(2):
        e = noise(n) * np.exp(-t_axis(n) / (seconds / 6.5))
        ir[:, c] = filt(e, 'lowpass', bright)
    ir[:int(predelay * SR)] = 0
    return ir / np.sqrt((ir ** 2).sum(0)).max()

IR = reverb_ir()

def reverb(x, wet=0.25):
    y = np.stack([signal.fftconvolve(x[:, c], IR[:, c])[:N] for c in range(2)], 1)
    return x + y * wet


# ── instruments ────────────────────────────────────────────────────────────
def kick(vel=1.0):
    n = int(0.45 * SR); t = t_axis(n)
    f = 45 + 110 * np.exp(-t / 0.035)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.28)
    click = filt(noise(n), 'highpass', 3000) * np.exp(-t / 0.004) * 0.35
    return np.tanh((body + click) * 1.6) * vel

def clap():
    n = int(0.35 * SR); t = t_axis(n)
    x = np.zeros(n)
    for d in (0, 0.011, 0.022):
        i = int(d * SR); m = n - i
        x[i:] += noise(m) * np.exp(-t_axis(m) / (0.008 if d < 0.02 else 0.12))
    return filt(x, 'bandpass', [900, 4200]) * 0.9

def hat(open_=False):
    n = int((0.32 if open_ else 0.06) * SR)
    x = filt(noise(n), 'highpass', 7500, 4) * exp_env(n, 0.09 if open_ else 0.014, 0.0005)
    return x * (0.5 if open_ else 0.4)

def bass_note(m, dur):
    n = int(dur * SR); t = t_axis(n)
    f = mf(m)
    x = 0.6 * saw(f, n) + 0.4 * np.sin(2 * np.pi * f / 2 * t)
    x = filt(x, 'lowpass', 420)
    env = np.clip(t / 0.004, 0, 1) * np.exp(-t / (dur * 1.4))
    env[-int(0.01 * SR):] *= np.linspace(1, 0, int(0.01 * SR))
    return x * env

def pluck(m, dur=0.4, bright=4200):
    n = int(dur * SR); t = t_axis(n); f = mf(m)
    x = saw(f, n) * 0.6 + saw(f * 1.005, n, 0.3) * 0.4
    y = sweep_filter(x[:, None], 'lowpass', lambda tt: bright * np.exp(-tt / 0.08) + 500, block=128)[:, 0]
    return y * exp_env(n, dur / 3.2, 0.002)

def pad_chord(ms, dur, cutoff=1800, attack=0.4):
    n = int(dur * SR); t = t_axis(n)
    x = np.zeros((n, 2))
    for m in ms:
        for k, det in enumerate((-0.12, 0.0, 0.11)):
            f = mf(m) * 2 ** (det / 12)
            v = saw(f, n, rng.random())
            x[:, k % 2] += v
            x[:, (k + 1) % 2] += v * 0.5
    x = filt(x, 'lowpass', cutoff)
    env = np.clip(t / attack, 0, 1) * np.clip((dur - t) / 0.25, 0, 1)
    return x * env[:, None] / (len(ms) * 3)

def bell(m, dur=1.2, gain=1.0):
    n = int(dur * SR); t = t_axis(n); f = mf(m)
    x = (np.sin(2 * np.pi * f * t) + 0.35 * np.sin(2 * np.pi * f * 2.76 * t) * np.exp(-t / 0.15)
         + 0.2 * np.sin(2 * np.pi * f * 5.4 * t) * np.exp(-t / 0.06))
    return x * exp_env(n, dur / 4, 0.001) * gain

def crash(dur=2.2):
    n = int(dur * SR); t = t_axis(n)
    x = filt(noise(n), 'highpass', 4500, 2) * np.exp(-t / 0.7)
    x += filt(noise(n), 'bandpass', [2500, 6000]) * np.exp(-t / 0.15) * 0.6
    return x * 0.5

def riser(dur, f0=300, f1=5000):
    n = int(dur * SR)
    x = noise(n)[:, None]
    # band-pass sweep: a rising low-pass followed by a rising high-pass
    lp = sweep_filter(x, 'lowpass', lambda tt: f0 * (f1 / f0) ** (tt / dur) * 1.6)
    hp = sweep_filter(lp, 'highpass', lambda tt: f0 * (f1 / f0) ** (tt / dur) * 0.6)
    env = (np.linspace(0, 1, n) ** 2)
    return hp[:, 0] * env

def impact(dur=2.5):
    n = int(dur * SR); t = t_axis(n)
    f = 38 + 60 * np.exp(-t / 0.08)
    boom = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.9)
    return np.tanh(boom * 1.8) * 0.9


# ── chords & grid ──────────────────────────────────────────────────────────
CH = {
    'Am': ([57, 60, 64], 45), 'F': ([53, 57, 60], 41), 'C': ([55, 60, 64], 48),
    'G': ([55, 59, 62], 43), 'E': ([52, 56, 59], 40),
}
# bar index (2 s each) → chord
BARS = ['Am', 'E', 'Am', 'F', 'C', 'G', 'Am', 'F', 'C', 'G', 'Am', 'F', 'G', 'C', 'C']
def chord_at(t):
    return BARS[min(int(t // BAR), len(BARS) - 1)]

music = buf()
drums = buf()
bassb = buf()
synth = buf()
padb = buf()

# Hook (0–4): clock ticks on the beat, dark pad, riser
for b in range(1, 8):
    tt = b * BEAT
    n = int(0.03 * SR)
    tk = filt(noise(n), 'bandpass', [2500 if b % 2 else 1800, 6000]) * exp_env(n, 0.006, 0.0003)
    add(drums, tk, tt, 0.55, pan=0.25 if b % 2 else -0.25)
add(padb, pad_chord(CH['Am'][0], 2.0, cutoff=700, attack=0.8), 0.0, 1.6)
add(padb, pad_chord(CH['E'][0], 2.05, cutoff=900, attack=0.3), 2.0, 1.6)
add(bassb, bass_note(CH['Am'][1] - 12, 2.0) * np.exp(-t_axis(int(2.0 * SR)) / 3), 0.0, 0.95)
add(bassb, bass_note(CH['E'][1] - 12, 2.0), 2.0, 0.95)
add(synth, riser(1.45, 250, 7000), 2.55, 0.5)
# reverse swell into the drop
n = int(1.0 * SR)
add(drums, crash(1.0)[::-1] * np.linspace(0, 1, n) ** 3, 3.0, 0.8)

# Groove (4–26)
kick_times = []
def section(t0, t1, *, half=False, claps=False, hats=True, open_hats=False, arp_cut=4200, arp_gain=0.32, pad_gain=0.55, lead=False):
    b = t0
    step = BEAT / 4
    i = 0
    while b < t1 - 1e-6:
        beat_i = int(round((b - t0) / step))
        on_beat = beat_i % 4 == 0
        beat_no = int(round((b - 4.0) / BEAT))
        ch = chord_at(b + 1e-4)
        tones, root = CH[ch]
        if on_beat and (not half or beat_no % 2 == 0):
            add(drums, kick(), b, 0.95); kick_times.append(b)
        if claps and on_beat and beat_no % 2 == 1:
            add(drums, clap(), b, 0.55)
        if hats and beat_i % 2 == 1:
            add(drums, hat(open_hats and beat_i % 4 == 2), b, 0.55, pan=0.3)
        if hats and beat_i % 2 == 0 and not on_beat:
            add(drums, hat(), b, 0.25, pan=-0.3)
        if open_hats and beat_i % 4 == 2:
            add(drums, hat(True), b, 0.35, pan=0.2)
        # offbeat bass on the "and", ghost on the "a"; on the beat in half-time
        if half and on_beat:
            add(bassb, bass_note(root, BEAT * 1.6), b, 0.9)
        elif not half and beat_i % 4 == 2:
            add(bassb, bass_note(root, step * 1.9), b, 0.95)
        elif not half and beat_i % 4 == 3:
            add(bassb, bass_note(root, step * 0.9), b, 0.5)
        # 16th arp
        pat = [0, 1, 2, 1, 2, 0, 1, 2]
        m = tones[pat[beat_i % 8]] + 12 + (12 if beat_i % 8 == 7 else 0)
        add(synth, pluck(m, 0.32, arp_cut), b, arp_gain, pan=-0.35 if beat_i % 2 else 0.35)
        b += step
    # pads per bar
    tb = t0
    while tb < t1 - 1e-6:
        add(padb, pad_chord(CH[chord_at(tb + 1e-4)][0], BAR + 0.05, cutoff=2200 if not half else 1400, attack=0.15), tb, pad_gain)
        tb += BAR
    if lead:
        motif = [(0.0, 76, 0.5), (0.5, 79, 0.25), (0.75, 81, 0.75), (1.5, 79, 0.5), (2.0, 77, 0.5), (2.5, 76, 0.5), (3.0, 72, 0.5), (3.5, 74, 0.5)]
        for off, m, d in motif:
            add(synth, bell(m, d * 2.2, 0.5), t0 + off, 0.55, pan=0.1)

section(4.0, 10.0)
section(10.0, 16.0, claps=True, arp_cut=6000)
section(16.0, 20.0, half=True, hats=False, arp_cut=1400, arp_gain=0.22, pad_gain=0.85)
section(20.0, 24.0, claps=True, open_hats=True, arp_cut=6500, lead=True)
section(24.0, 26.0, claps=True, arp_cut=7000, arp_gain=0.36)
add(drums, crash(), 4.0, 0.9)
add(drums, crash(1.6), 10.0, 0.45)
add(drums, crash(1.6), 20.0, 0.55)

# Build (24–26): snare roll accelerating + riser; last beat drops out
for k in range(24):
    tt = 24.0 + 2.0 * (1 - (1 - k / 24) ** 1.6)
    if tt > 25.85:
        break
    n = int(0.12 * SR)
    sn = filt(noise(n), 'bandpass', [1200, 6500]) * exp_env(n, 0.05) + np.sin(2 * np.pi * 190 * t_axis(n)) * exp_env(n, 0.03) * 0.4
    add(drums, sn, tt, 0.18 + 0.4 * k / 24)
add(synth, riser(1.9, 400, 9000), 24.05, 0.6)
# duck the groove's final beat so the hit lands in space
gap = (np.arange(N) / SR > 25.62) & (np.arange(N) / SR < 26.0)

# Final (26–30): impact + crash + big chord, tail with bell arp, fade
add(drums, kick(1.2), 26.0, 1.0)
add(drums, impact(), 26.0, 0.9)
add(drums, crash(3.0), 26.0, 1.0)
add(padb, pad_chord([48, 55, 60, 64, 67, 72], 4.0, cutoff=3500, attack=0.02), 26.0, 1.2)
add(bassb, bass_note(36, 3.2), 26.0, 1.0)
for k, m in enumerate([72, 76, 79, 84, 79, 76, 72, 79]):
    add(synth, bell(m, 1.4, 0.4), 26.5 + k * 0.375, 0.5, pan=-0.4 if k % 2 else 0.4)

# Sidechain: duck bass/pad/synth after each kick
t = np.arange(N) / SR
duck = np.ones(N)
for kt in kick_times:
    i0 = int(kt * SR); n = int(0.3 * SR)
    seg = 1 - 0.55 * np.exp(-t_axis(n) / 0.09)
    duck[i0:i0 + n] = np.minimum(duck[i0:i0 + n], seg[:max(0, min(n, N - i0))])
for b_ in (bassb, synth, padb):
    b_ *= duck[:, None]
    b_[gap] *= 0.15

music = drums * 0.8 + bassb * 0.75 + reverb(synth, 0.3) * 0.9 + reverb(padb, 0.35) * 0.6
# dip (16–20) sits ~4 dB lower; final tail fades over the last 0.8 s
lvl = np.ones(N)
lvl[(t >= 16.0) & (t < 20.0)] = 10 ** (-3.5 / 20)
lvl = np.convolve(lvl, np.ones(int(0.05 * SR)) / int(0.05 * SR), mode='same')
lvl *= np.clip((DUR - t) / 0.8, 0, 1)
music *= lvl[:, None]
music = filt(music, 'highpass', 28)


# ── sound effects ──────────────────────────────────────────────────────────
def whoosh(dur=0.45, f0=500, f1=4500, gain=1.0):
    n = int(dur * SR)
    x = noise(n)[:, None]
    mid = dur * 0.62
    fc = lambda tt: f0 * (f1 / f0) ** min(tt / mid, 1) if tt < mid else f1 * (f0 * 1.5 / f1) ** ((tt - mid) / (dur - mid))
    y = sweep_filter(x, 'lowpass', lambda tt: fc(tt) * 1.5)
    y = sweep_filter(y, 'highpass', lambda tt: fc(tt) * 0.45)[:, 0]
    env = np.sin(np.pi * np.clip(t_axis(n) / dur, 0, 1)) ** 1.5
    return y * env * gain * 2.2

def tap_sfx():
    n = int(0.05 * SR); tt = t_axis(n)
    return (np.sin(2 * np.pi * 1700 * tt) * exp_env(n, 0.006, 0.0003) * 0.6
            + filt(noise(n), 'highpass', 4000) * exp_env(n, 0.002, 0.0002) * 0.5)

def pop_sfx(f0=900, f1=380, dur=0.09):
    n = int(dur * SR); tt = t_axis(n)
    f = f1 + (f0 - f1) * np.exp(-tt / 0.018)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * exp_env(n, dur / 3, 0.001)

def chime(notes, spacing=0.07, dur=1.0, gain=1.0):
    out = np.zeros(int((spacing * len(notes) + dur) * SR))
    for k, m in enumerate(notes):
        b_ = bell(m, dur, 1.0); i0 = int(k * spacing * SR)
        out[i0:i0 + len(b_)] += b_
    return out * gain

def flip_sfx():
    n = int(0.16 * SR); tt = t_axis(n)
    x = filt(noise(n), 'bandpass', [2200, 7000])
    env = np.exp(-tt / 0.02) + 0.7 * np.exp(-np.clip(tt - 0.06, 0, None) / 0.03) * (tt > 0.06)
    return x * env * 0.8

def key_sfx(k):
    n = int(0.04 * SR); tt = t_axis(n)
    f = 2400 + 400 * ((k * 7) % 5)
    return (filt(noise(n), 'bandpass', [f * 0.6, f * 1.6]) * exp_env(n, 0.007, 0.0008)
            + np.sin(2 * np.pi * 180 * tt) * exp_env(n, 0.01) * 0.3) * 0.8

def tick_clock():
    x = np.zeros(int(0.5 * SR))
    for k, d in enumerate((0.0, 0.25)):
        n = int(0.03 * SR)
        s = filt(noise(n), 'bandpass', [2800 if k == 0 else 2000, 7000]) * exp_env(n, 0.012, 0.001)
        i0 = int(d * SR); x[i0:i0 + n] += s
    return x

def coins_sfx(dur):
    out = np.zeros(int((dur + 0.4) * SR))
    steps = 12
    for k in range(steps):
        m = 84 + [0, 2, 4, 7, 9, 12][k % 6] + 12 * (k // 6)
        b_ = bell(m, 0.25, 0.5); i0 = int(k * dur / steps * SR)
        out[i0:i0 + len(b_)] += b_ * (0.5 + 0.5 * k / steps)
    return out

def hit_sfx(v):
    n = int(0.9 * SR); tt = t_axis(n)
    f = (46 + 6 * v) + 70 * np.exp(-tt / 0.05)
    boom = np.tanh(np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt / 0.35) * 1.5)
    tr = filt(noise(n), 'bandpass', [300, 2500]) * exp_env(n, 0.015, 0.0005) * 0.5
    return (boom + tr) * 0.9

def shine_sfx():
    out = np.zeros(int(1.2 * SR))
    for k, m in enumerate([91, 95, 98, 103]):
        b_ = bell(m, 0.8, 0.35); i0 = int(k * 0.045 * SR); out[i0:i0 + len(b_)] += b_
    return out

def swell_sfx(dur=0.8):
    n = int(dur * SR)
    x = filt(noise(n), 'bandpass', [1500, 9000]) * (np.linspace(0, 1, n) ** 2.5)
    x[-int(0.03 * SR):] *= np.linspace(1, 0, int(0.03 * SR))
    return x * 0.6

def notify_sfx():
    return chime([83, 88], spacing=0.13, dur=0.9, gain=0.9)

def cut_sfx():
    w_ = whoosh(0.18, 1500, 7000, 0.6); tp = tap_sfx() * 0.5
    w_[:len(tp)] += tp
    return w_

SFX = {
    'whoosh': lambda e: whoosh(0.5, 400, 5000, 1.0),
    'whoosh-big': lambda e: whoosh(0.55, 250, 6000, 1.25),
    'whoosh-small': lambda e: whoosh(0.3, 900, 6000, 0.6),
    'swoosh-soft': lambda e: whoosh(0.45, 700, 3500, 0.45),
    'tap': lambda e: tap_sfx(),
    'pop': lambda e: pop_sfx(),
    'pop-small': lambda e: pop_sfx(1300, 600, 0.06) * 0.7,
    'success': lambda e: chime([79, 84], spacing=0.08, dur=0.9, gain=0.7),
    'correct': lambda e: chime([72, 76, 79, 84], spacing=0.06, dur=1.0, gain=0.75),
    'flip': lambda e: flip_sfx(),
    'notify': lambda e: notify_sfx(),
    'tick-clock': lambda e: tick_clock(),
    'type': lambda e: key_sfx(int(round(e['t'] * 100))),
    'coins': lambda e: coins_sfx(e.get('dur', 1.0)),
    'hit': lambda e: hit_sfx(e.get('v', 0)),
    'shine': lambda e: shine_sfx(),
    'swell': lambda e: swell_sfx(),
    'cut': lambda e: cut_sfx(),
    'drop': None, 'final': None,   # carried by the score (kick + crash + impact at the bar line)
}
# whooshes peak ~60% through; start them early so the peak meets the visual
LEAD = {'whoosh': 0.12, 'whoosh-big': 0.14, 'whoosh-small': 0.06, 'swoosh-soft': 0.08}
PAN = {'tap': 0.0, 'type': 0.0}
# Per-type levels, set from the balance report below (short UI transients need more gain to read over the score).
GAIN = {'tap': 3.0, 'pop': 1.9, 'pop-small': 2.4, 'type': 2.8, 'coins': 3.4, 'tick-clock': 2.6, 'flip': 2.0,
        'swell': 2.2, 'swoosh-soft': 1.1, 'shine': 1.8, 'cut': 1.6, 'whoosh': 0.62, 'whoosh-big': 0.75, 'hit': 0.62}

sfx = buf()
placed = []
for e in EVENTS:
    fn = SFX.get(e['type'])
    if fn is None:
        continue
    x = fn(e)
    t0 = e['t'] - LEAD.get(e['type'], 0.0)
    add(sfx, x, t0, GAIN.get(e['type'], 1.0), pan=PAN.get(e['type'], 0.0))
    placed.append((e['t'], e['type'], len(x) / SR))
sfx = reverb(sfx, 0.12)


# ── balance, loudness, true peak ───────────────────────────────────────────
MUSIC_GAIN, SFX_GAIN = 1.0, 1.0

def rms_db(x, t0, win=0.25):
    i0, i1 = int(t0 * SR), int((t0 + win) * SR)
    seg = x[i0:i1]
    return db(np.sqrt((seg ** 2).mean() + 1e-20))

def true_peak_db(x):
    up = signal.resample_poly(x, 4, 1, axis=0)
    return db(np.abs(up).max())

def limiter(x, ceiling_db=-1.2, look=0.004, release=0.08):
    """Look-ahead limiter on a 4×-oversampled peak estimate."""
    ceil = 10 ** (ceiling_db / 20)
    up = np.abs(signal.resample_poly(x, 4, 1, axis=0)).max(1)
    pk = up[:len(up) // 4 * 4].reshape(-1, 4).max(1)
    pk = np.concatenate([pk, np.zeros(len(x) - len(pk))])
    g = np.minimum(1.0, ceil / np.maximum(pk, 1e-9))
    g = _movmin(g, int(look * SR))          # look-ahead: reduction starts before the peak
    a = np.exp(-1 / (release * SR))
    out = np.empty_like(g); cur = 1.0
    for i, v in enumerate(g):
        cur = v if v < cur else a * cur + (1 - a) * v
        out[i] = cur
    return x * out[:, None]

def _movmin(g, la):
    from scipy.ndimage import minimum_filter1d
    return minimum_filter1d(g, size=2 * la + 1, mode='nearest')

meter = pyln.Meter(SR)

def master(x, target=-14.0, tp_ceiling=-1.6):  # 0.6 dB margin: AAC encoding adds overshoot
    for _ in range(4):
        L = meter.integrated_loudness(x)
        x = x * 10 ** ((target - L) / 20)
        if true_peak_db(x) > tp_ceiling:
            x = limiter(x, tp_ceiling - 0.3)
    L = meter.integrated_loudness(x)
    x = x * 10 ** ((target - L) / 20)
    return x, meter.integrated_loudness(x), true_peak_db(x)

# Balance: effects must read clearly over the score at each event.
# Window = the effect's own length (30–300 ms), so a 40 ms click isn't averaged against silence.
report = []
for t_, ty, d_ in placed:
    t0_, win = max(0, t_ - LEAD.get(ty, 0)), float(np.clip(d_, 0.03, 0.3))
    if ty == 'swell':
        t0_, win = t_ + 0.5, 0.3          # a swell is loudest at its end
    s_ = rms_db(sfx * SFX_GAIN, t0_, win)
    m_ = rms_db(music * MUSIC_GAIN, t0_, win)
    report.append((t_, ty, s_ - m_))

mix = music * MUSIC_GAIN + sfx * SFX_GAIN
mix_m, L_mix, TP_mix = master(mix)
gain_applied = np.sqrt((mix_m ** 2).sum() / max((mix ** 2).sum(), 1e-20))
music_m = music * MUSIC_GAIN * gain_applied
sfx_m = sfx * SFX_GAIN * gain_applied
# effects-only keeps the mix's effect level (headroom for a platform's own music), peak-safe
fx_only = sfx_m.copy()
if true_peak_db(fx_only) > -1.6:
    fx_only = limiter(fx_only, -1.9)

def w(name, x, float_=False):
    # Masters are limited → 24-bit. Stems are pre-limiter (they can exceed 0 dBFS) → 32-bit float, never clipped.
    sf.write(os.path.join(out_dir, name), (x if float_ else np.clip(x, -1, 1)).astype(np.float32), SR,
             subtype='FLOAT' if float_ else 'PCM_24')

w('mix.wav', mix_m)
w('effects-only.wav', fx_only)
w('stem-music.wav', music_m, float_=True)
w('stem-sfx.wav', sfx_m, float_=True)

lines = [f'mix: integrated {L_mix:.2f} LUFS, true peak {TP_mix:.2f} dBTP',
         f'effects-only: integrated {meter.integrated_loudness(fx_only):.2f} LUFS, true peak {true_peak_db(fx_only):.2f} dBTP',
         f'music stem: {meter.integrated_loudness(music_m):.2f} LUFS; sfx stem: {meter.integrated_loudness(sfx_m):.2f} LUFS',
         '', 'event balance (sfx RMS − music RMS over each effect\'s own length, 30–300 ms):']
lines += [f'  {t_:6.2f}s  {ty:13s} {d:+6.1f} dB' for t_, ty, d in report]
open(os.path.join(out_dir, 'audio-report.txt'), 'w').write('\n'.join(lines) + '\n')
print('\n'.join(lines))
