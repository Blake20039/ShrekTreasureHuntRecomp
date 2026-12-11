"""Build the Clean Audio pack for the shrek.enhancement.audio mod from YOUR disc.

Finds every XA-ADPCM stream on the disc (the music in MUSIC1.XA / MUSIC2.XA,
the movie and win/lose sound in the .STR files), decodes it, reduces the
ADPCM hiss with a spectral noise reducer whose attenuation is capped (so
music never turns hollow or watery), and writes it back out sector by sector,
still at 37.8 kHz, so the mod can swap in exactly the sector the drive is
playing. The mod then converts it to 44.1 kHz with a band-limited filter.

  python tools\\audio\\clean_xa.py "<game>.bin" <out dir>
  python tools\\audio\\clean_xa.py "<game>.bin" <out dir> --list
  python tools\\audio\\clean_xa.py "<game>.bin" <out dir> --sample 0,9

<game>.bin is the raw (2352-byte sector) data track of your own dump. Put the
pack in a folder named shrek-audio beside ShrekTreasureHunt.exe, or pick its
folder on the Mods page. Output (derived from the disc: never commit it):
  xa_clean.idx  "SHXA" u32 version 1, u32 count, then count sorted u32 LBAs
  xa_clean.pcm  count x 2016 interleaved int16 L/R frames (37.8 kHz stereo),
                in the same LBA order
--list prints the streams found; --sample writes before/after 44.1 kHz WAVs of
those streams (indexes from --list) instead of the pack, to listen to.

Needs Python 3.10+, numpy and numba (pip install numpy numba).
"""
import os, struct, sys, wave
import numpy as np
from numba import njit

RATE = 37800
FRAMES = 2016                 # stereo frames per 37.8 kHz 4-bit sector
SECTOR = 2352

# Noise reducer (see denoise()).
N_FFT, HOP = 1024, 256
FLOOR_PCT = 0.10       # per-bin noise floor = this quantile of the stream's power
OVERSUB = 1.6          # subtract a little more than the estimated floor
MAX_ATTEN_DB = 12.0    # never cut a bin by more than this
SMOOTH = 0.7           # smoothing of the gain over time (no "musical noise")

K0 = np.array([0, 60, 115, 98, 122], np.int32)
K1 = np.array([0, 0, -52, -55, -60], np.int32)


@njit(cache=True)
def decode_sector(data, stereo, hist, out, o):
    """One 4-bit XA sector (2304 data bytes, 18 sound groups) into out[o:],
    L/R interleaved for stereo. hist = [l1, l2, r1, r2]. Returns the new o."""
    for g in range(18):
        base = g * 128
        for u in range(8):
            p = data[base + 4 + u]
            shift = p & 0xF
            flt = (p >> 4) & 3
            if shift > 12:
                shift = 9
            ch = (u & 1) if stereo else 0
            h1 = hist[ch * 2]
            h2 = hist[ch * 2 + 1]
            for i in range(28):
                b = data[base + 16 + i * 4 + (u >> 1)]
                nib = (b >> 4) if (u & 1) else (b & 0xF)
                s = np.int32(nib)
                if s >= 8:
                    s -= 16
                s = ((s << 12) >> shift) + ((h1 * K0[flt] + h2 * K1[flt] + 32) >> 6)
                if s > 32767:
                    s = 32767
                if s < -32768:
                    s = -32768
                h2 = h1
                h1 = s
                if stereo:
                    out[o + i * 2 + ch] = s
                else:
                    out[o + i] = s
            hist[ch * 2] = h1
            hist[ch * 2 + 1] = h2
            if stereo:
                if ch == 1:
                    o += 56
            else:
                o += 28
    return o


class Disc:
    def __init__(self, path):
        self.f = open(path, 'rb')
        self.n = os.path.getsize(path) // SECTOR

    def raw(self, lba):
        self.f.seek(lba * SECTOR)
        return self.f.read(SECTOR)

    def files(self):
        """(name, lba, sectors) of every file, from the ISO9660 directory."""
        out = []

        def walk(lba, size, path):
            data = b''.join(self.raw(lba + i)[24:24 + 2048] for i in range((size + 2047) // 2048))
            o = 0
            while o < len(data):
                n = data[o]
                if n == 0:
                    o = (o // 2048 + 1) * 2048
                    continue
                rec = data[o:o + n]
                o += n
                el, sz = struct.unpack('<I', rec[2:6])[0], struct.unpack('<I', rec[10:14])[0]
                name = rec[33:33 + rec[32]]
                if name in (b'\0', b'\1'):
                    continue
                name = name.decode('latin1').split(';')[0]
                if rec[25] & 2:
                    walk(el, sz, path + name + '/')
                else:
                    out.append((path + name, el, (sz + 2047) // 2048))

        root = self.raw(16)[24:24 + 2048][156:190]
        walk(struct.unpack('<I', root[2:6])[0], struct.unpack('<I', root[10:14])[0], '')
        return sorted(out, key=lambda x: x[1])


def find_streams(disc):
    """XA audio streams: per .XA/.STR file, one per (file no., channel), cut at
    the end-of-file submode bit or a gap of more than 64 sectors."""
    streams = []
    for name, lba0, n in disc.files():
        if not name.upper().endswith(('.XA', '.STR')):
            continue
        open_ = {}
        for lba in range(lba0, min(lba0 + n, disc.n)):
            s = disc.raw(lba)
            sub, coding = s[18], s[19]
            if s[15] != 2 or not (sub & 0x04):
                continue
            key = (s[16], s[17])
            cur = open_.get(key)
            if cur is None or lba - cur['sectors'][-1] > 64 or cur['coding'] != coding:
                cur = {'name': name, 'file': key[0], 'chan': key[1], 'coding': coding, 'sectors': []}
                streams.append(cur)
                open_[key] = cur
            cur['sectors'].append(lba)
            if sub & 0x80:
                open_.pop(key, None)
    return streams


def decode_stream(disc, st):
    co = st['coding']
    if (co >> 2) & 3 or (co >> 4) & 3 or not (co & 1):
        return None             # only 37.8 kHz 4-bit stereo (all this disc uses)
    stereo = True
    out = np.zeros(len(st['sectors']) * FRAMES * 2 + 64, np.int32)
    hist = np.zeros(4, np.int32)
    o = 0
    for lba in st['sectors']:
        o = decode_sector(np.frombuffer(disc.raw(lba)[24:24 + 2304], np.uint8), stereo, hist, out, o)
    return out[:o].astype(np.float32).reshape(-1, 2)


def _stft(x, win):
    n = 1 + (len(x) - N_FFT) // HOP
    idx = np.arange(N_FFT)[None, :] + HOP * np.arange(n)[:, None]
    return np.fft.rfft(x[idx] * win, axis=1)            # [frames, bins]


def denoise_channel(x):
    """Capped spectral subtraction. The ADPCM floor is estimated per stream and
    per frequency bin from its quietest frames, so it follows each stream's
    own noise instead of a fixed profile."""
    if len(x) < N_FFT * 4:
        return x.copy()
    pad = N_FFT
    xp = np.concatenate([np.zeros(pad, np.float32), x, np.zeros(pad + HOP, np.float32)])
    win = np.hanning(N_FFT + 1)[:-1].astype(np.float32)
    S = _stft(xp, win)
    P = np.abs(S) ** 2
    noise = np.quantile(P, FLOOR_PCT, axis=0, keepdims=True) + 1e-3
    g_raw = np.sqrt(np.clip(1 - OVERSUB * noise / (P + 1e-9), 0.0, None))
    g = np.empty_like(g_raw)
    prev = np.ones(g_raw.shape[1])
    for i in range(g_raw.shape[0]):
        prev = SMOOTH * prev + (1 - SMOOTH) * g_raw[i]
        g[i] = prev
    np.maximum(g, 10 ** (-MAX_ATTEN_DB / 20), out=g)
    frames = np.fft.irfft(S * g, n=N_FFT, axis=1) * win
    y = np.zeros(len(xp), np.float64)
    norm = np.zeros(len(xp), np.float64)
    for i in range(frames.shape[0]):                     # overlap-add
        y[i * HOP:i * HOP + N_FFT] += frames[i]
        norm[i * HOP:i * HOP + N_FFT] += win * win
    y = y / np.maximum(norm, 1e-6)
    return y[pad:pad + len(x)].astype(np.float32)


def denoise(x):
    return np.stack([denoise_channel(x[:, 0]), denoise_channel(x[:, 1])], axis=1)


def resample_44k(x):
    """37.8 -> 44.1 kHz (x7/6), Kaiser-windowed sinc at 17.5 kHz (as the mod)."""
    out = []
    for c in range(x.shape[1]):
        up = np.zeros(len(x) * 7)
        up[::7] = x[:, c]
        n = np.arange(-7 * 16, 7 * 16 + 1)
        fc = 17500 / (RATE * 7)
        h = 2 * fc * np.sinc(2 * fc * n) * np.kaiser(len(n), 8.0)
        out.append(np.convolve(up, h * 7 / h.sum(), mode='same')[::6])
    return np.stack(out, axis=1)


def linear_44k(x):
    t = np.arange(len(x) * 7 // 6) * (6 / 7)
    return np.stack([np.interp(t, np.arange(len(x)), x[:, c]) for c in range(2)], axis=1)


def write_wav(path, x):
    pcm = np.clip(np.round(x), -32768, 32767).astype('<i2')
    with wave.open(path, 'wb') as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(44100)
        w.writeframes(pcm.tobytes())


def main(argv):
    if len(argv) < 2:
        raise SystemExit(__doc__)
    disc, outdir = Disc(argv[0]), argv[1]
    streams = find_streams(disc)
    if not streams:
        raise SystemExit('no XA audio found: is this the raw .bin of Shrek Treasure Hunt?')
    if '--list' in argv:
        for i, st in enumerate(streams):
            print(f"{i:3d} {st['name']:<18} file {st['file']} chan {st['chan']} "
                  f"coding {st['coding']:#04x} {len(st['sectors'])} sectors "
                  f"({len(st['sectors']) * FRAMES / RATE:.1f} s)")
        return
    os.makedirs(outdir, exist_ok=True)
    if '--sample' in argv:
        for i in (int(v) for v in argv[argv.index('--sample') + 1].split(',')):
            x = decode_stream(disc, streams[i])
            write_wav(os.path.join(outdir, f'{i:03d}_before.wav'), linear_44k(x))
            write_wav(os.path.join(outdir, f'{i:03d}_after.wav'), resample_44k(denoise(x)))
            print(i, streams[i]['name'], 'chan', streams[i]['chan'], flush=True)
        return
    lbas, chunks = [], {}
    for i, st in enumerate(streams):
        x = decode_stream(disc, st)
        if x is None:
            continue
        y = np.clip(np.round(denoise(x)), -32768, 32767).astype('<i2')
        for k, lba in enumerate(st['sectors']):
            s = y[k * FRAMES:(k + 1) * FRAMES]
            if len(s) < FRAMES:
                s = np.concatenate([s, np.zeros((FRAMES - len(s), 2), '<i2')])
            chunks[lba] = s
        print(f"{i + 1}/{len(streams)} {st['name']} chan {st['chan']} "
              f"{len(st['sectors']) * FRAMES / RATE:.1f} s", flush=True)
    lbas = sorted(chunks)
    with open(os.path.join(outdir, 'xa_clean.pcm'), 'wb') as p:
        for lba in lbas:
            p.write(chunks[lba].tobytes())
    with open(os.path.join(outdir, 'xa_clean.idx'), 'wb') as f:
        f.write(b'SHXA' + struct.pack('<II', 1, len(lbas)) + struct.pack(f'<{len(lbas)}I', *lbas))
    print('sectors', len(lbas), '->', outdir)


if __name__ == '__main__':
    main(sys.argv[1:])
