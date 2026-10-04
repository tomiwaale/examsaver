"""Verify the encoded video: frames pulled from the MP4 → contact sheet; brand colours in the
MP4 (decoded as BT.709 limited range) vs Chrome's own render of the same frame."""
import subprocess, sys, os, json
import numpy as np
from PIL import Image
FF = 'node_modules/ffmpeg-static/ffmpeg'
video, outdir = sys.argv[1], sys.argv[2]
os.makedirs(outdir, exist_ok=True)

def frame(n, path):
    subprocess.run([FF, '-loglevel', 'error', '-y', '-i', video, '-vf',
        f"select=eq(n\\,{n}),scale=in_color_matrix=bt709:in_range=tv:out_range=pc:flags=accurate_rnd+full_chroma_int,format=rgb24",
        '-frames:v', '1', path], check=True)
    return np.asarray(Image.open(path).convert('RGB')).astype(int)

mode = sys.argv[3]
if mode == 'sheet':
    times = [float(x) for x in sys.argv[4:]]
    paths = []
    for t in times:
        p = os.path.join(outdir, f'v{t:05.2f}.png'); frame(round(t * 60), p); paths.append(p)
    subprocess.run(['python3', 'sheet.py', os.path.join(outdir, 'sheet_video.png'), '6', '270'] + paths, check=True)
elif mode == 'colors':
    # name, time, target hex, chrome still
    checks = json.loads(sys.argv[4])
    for name, t, hexc, still in checks:
        tgt = np.array([int(hexc[i:i + 2], 16) for i in (1, 3, 5)])
        ch = np.asarray(Image.open(still).convert('RGB')).astype(int)
        if ch.shape[0] != 1920:
            ch = np.asarray(Image.open(still).convert('RGB').resize((1080, 1920), Image.LANCZOS)).astype(int)
        vid = frame(round(t * 60), os.path.join(outdir, f'c{t:05.2f}.png'))
        # flat pixels of the target colour in Chrome's render, eroded to avoid edges
        m = (np.abs(ch - tgt).sum(2) <= 3)
        from scipy.ndimage import binary_erosion
        m = binary_erosion(m, iterations=6)
        if m.sum() == 0:
            print(f'{name:28s} no flat {hexc} region found'); continue
        c_mean = ch[m].mean(0); v_mean = vid[m].mean(0)
        d = np.abs(v_mean - c_mean).max()
        print(f'{name:28s} target {hexc}  chrome {"#%02x%02x%02x" % tuple(np.round(c_mean).astype(int))}  video {"#%02x%02x%02x" % tuple(np.round(v_mean).astype(int))}  max Δ {d:.1f}/255  ({m.sum()} px)')
