// node stills.mjs out_dir [scale] t1 t2 …  — capture stills by seeking the timeline.
import puppeteer from 'puppeteer-core'; import fs from 'node:fs'; import path from 'node:path';
import { serve } from './serve.mjs';
const [out, scaleArg, ...times] = process.argv.slice(2);
const scale = +scaleArg || 1;
fs.mkdirSync(out, { recursive: true });
const { srv, url } = await serve(path.resolve('src'));
const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless: 'new', args: ['--hide-scrollbars', '--force-color-profile=srgb', '--font-render-hinting=none'] });
const page = await browser.newPage();
page.on('console', m => console.log('[page]', m.type(), m.text()));
page.on('pageerror', e => console.log('[pageerror]', e.message));
page.on('requestfailed', r => console.log('[reqfail]', r.url()));
await page.setViewport({ width: 1080, height: 1920, deviceScaleFactor: scale });
await page.goto(url + 'index.html' + (process.env.DEVICE ? `?device=${process.env.DEVICE}` : ''), { waitUntil: 'networkidle0' });
await page.waitForFunction('window.__ready === true', { timeout: 20000 });
for (const t of times) {
  await page.evaluate(t => window.__seek(t), +t);
  await page.evaluate(() => { window.__freshen(); return new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))); });
  await page.screenshot({ path: path.join(out, `t${(+t).toFixed(2).padStart(5, '0')}.png`) });
}
if (process.env.EVENTS) fs.writeFileSync(process.env.EVENTS, JSON.stringify(await page.evaluate(() => window.__events), null, 1));
await browser.close(); srv.close();
console.log('done', times.length);
