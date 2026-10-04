// Parallel deterministic render of src/index.html → H.264 MP4.
//
//   node render.mjs [--workers 8] [--out out/video.mp4] [--fps 60] [--scale 2] [--device android|iphone]
//                   [--from 0] [--to <frames>]
//
// The main process splits the frame range into contiguous chunks and spawns one Node
// process per chunk. Each worker drives its own Chrome: seek → drop layers → two rAFs →
// PNG at 2× device scale, piped straight into its own ffmpeg, which lanczos-downscales to
// 1080×1920 and encodes a segment. Segments are joined with the concat demuxer (-c copy).
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import puppeteer from 'puppeteer-core';
import ffmpegPath from 'ffmpeg-static';
import { serve } from './serve.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const W = 1080, H = 1920;

const argv = process.argv.slice(2);
const opt = (k, d) => { const i = argv.indexOf('--' + k); return i >= 0 ? argv[i + 1] : d; };

const ENCODE = (fps) => [
  '-vf', `scale=${W}:${H}:flags=lanczos+accurate_rnd+full_chroma_int:out_color_matrix=bt709:out_range=tv,format=yuv420p`,
  '-c:v', 'libx264', '-preset', 'slow', '-crf', '16', '-profile:v', 'high', '-level', '4.2', '-pix_fmt', 'yuv420p',
  '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-color_range', 'tv',
  '-r', String(fps), '-video_track_timescale', String(fps * 1000),
];

if (argv[0] === '--worker') {
  // ── Worker ────────────────────────────────────────────────
  const [, id, start, end, seg, fps, scale, device] = argv;
  const { srv, url } = await serve(path.join(HERE, 'src'));
  const browser = await puppeteer.launch({ executablePath: CHROME, headless: 'new',
    args: ['--hide-scrollbars', '--force-color-profile=srgb', '--font-render-hinting=none', '--disable-background-timer-throttling'] });
  const page = await browser.newPage();
  page.on('pageerror', e => console.error(`[w${id}] pageerror`, e.message));
  await page.setViewport({ width: W, height: H, deviceScaleFactor: +scale });
  await page.goto(url + 'index.html' + (device === 'iphone' ? '?device=iphone' : ''), { waitUntil: 'networkidle0' });
  await page.waitForFunction('window.__ready === true', { timeout: 30000 });

  const ff = spawn(ffmpegPath, ['-loglevel', 'error', '-y', '-f', 'image2pipe', '-framerate', fps, '-c:v', 'png', '-i', '-',
    ...ENCODE(+fps), seg], { stdio: ['pipe', 'inherit', 'inherit'] });
  const done = new Promise((res, rej) => ff.on('exit', c => c === 0 ? res() : rej(new Error(`ffmpeg ${c}`))));

  const t0 = Date.now();
  for (let f = +start; f < +end; f++) {
    await page.evaluate(t => window.__seek(t), f / +fps);
    await page.evaluate(() => { window.__freshen(); return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))); });
    const png = await page.screenshot({ type: 'png', optimizeForSpeed: true });
    if (!ff.stdin.write(png)) await new Promise(r => ff.stdin.once('drain', r));
    if ((f - +start) % 60 === 59) process.stdout.write(`[w${id}] ${f - +start + 1}/${+end - +start} ${((Date.now() - t0) / (f - +start + 1)).toFixed(0)}ms/f\n`);
  }
  ff.stdin.end();
  await done;
  await browser.close(); srv.close();
  process.exit(0);
}

// ── Main ────────────────────────────────────────────────────
const fps = +opt('fps', 60), scale = +opt('scale', 2), workers = +opt('workers', 8), device = opt('device', 'android');
const out = path.resolve(opt('out', 'out/video.mp4'));
const probe = await (async () => {
  // Read the timeline length from the page itself.
  const { srv, url } = await serve(path.join(HERE, 'src'));
  const b = await puppeteer.launch({ executablePath: CHROME, headless: 'new' });
  const p = await b.newPage(); await p.goto(url + 'index.html', { waitUntil: 'networkidle0' });
  await p.waitForFunction('window.__ready === true'); const d = await p.evaluate(() => window.__duration);
  await b.close(); srv.close(); return d;
})();
const from = +opt('from', 0), to = +opt('to', Math.round(probe * fps));
const segDir = path.join(path.dirname(out), '.segments-' + path.basename(out, '.mp4'));
fs.mkdirSync(segDir, { recursive: true });
const n = to - from, per = Math.ceil(n / workers);
console.log(`render ${n} frames (${from}–${to - 1}) @${fps}fps, ${workers} workers, ${scale}× capture, device=${device}`);
const T0 = Date.now();
const segs = [];
await Promise.all(Array.from({ length: workers }, (_, i) => {
  const s = from + i * per, e = Math.min(to, s + per);
  if (s >= e) return null;
  const seg = path.join(segDir, `seg${String(i).padStart(2, '0')}.mp4`); segs[i] = seg;
  return new Promise((res, rej) => {
    const w = spawn(process.execPath, [fileURLToPath(import.meta.url), '--worker', i, s, e, seg, fps, scale, device], { stdio: 'inherit', cwd: HERE });
    w.on('exit', c => c === 0 ? res() : rej(new Error(`worker ${i} exited ${c}`)));
  });
}));
const list = path.join(segDir, 'list.txt');
fs.writeFileSync(list, segs.filter(Boolean).map(s => `file '${s}'`).join('\n') + '\n');
await new Promise((res, rej) => spawn(ffmpegPath, ['-loglevel', 'error', '-y', '-f', 'concat', '-safe', '0', '-i', list,
  '-c', 'copy', '-movflags', '+faststart', out], { stdio: 'inherit' }).on('exit', c => c === 0 ? res() : rej(new Error('concat ' + c))));
console.log(`wrote ${out} in ${((Date.now() - T0) / 1000).toFixed(1)}s`);
