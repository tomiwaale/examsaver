// Same frame three ways: direct seek, sequential play-through, backward seek. Must be pixel-identical.
import puppeteer from 'puppeteer-core'; import path from 'node:path'; import { serve } from './serve.mjs';
const { srv, url } = await serve(path.resolve('src'));
const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: 'new',
  args: ['--hide-scrollbars', '--force-color-profile=srgb', '--font-render-hinting=none'] });
async function shot(seq) {
  const page = await browser.newPage(); await page.setViewport({ width: 1080, height: 1920, deviceScaleFactor: 1 });
  await page.goto(url + 'index.html', { waitUntil: 'networkidle0' }); await page.waitForFunction('window.__ready === true');
  for (const t of seq) await page.evaluate(t => window.__seek(t), t);
  await page.evaluate(() => { window.__freshen(); return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))); });
  const b = await page.screenshot({ encoding: 'binary' }); await page.close(); return b;
}
const results = [];
for (const T0 of [3.72, 5.9, 9.9, 12.9, 15.9, 17.1, 20.1, 21.9, 24.3, 27.8]) {
  const T = Math.round(T0 * 60) / 60; const f = Math.round(T * 60);
  const direct = await shot([T]);
  const sequential = await shot(Array.from({ length: f + 1 }, (_, i) => i / 60));
  const backward = await shot([29.9, 20, T]);
  results.push({ T, seqEqual: Buffer.compare(direct, sequential) === 0, backEqual: Buffer.compare(direct, backward) === 0 });
}
console.log(results); await browser.close(); srv.close();
