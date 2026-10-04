// node preview.mjs — serve src/ and print the preview URL (play/scrub controls; ?t=12.5 jumps).
import path from 'node:path'; import { serve } from './serve.mjs';
const { url } = await serve(path.resolve('src'), +(process.env.PORT || 5173));
console.log(`Preview: ${url}index.html?preview\nJump:    ${url}index.html?preview&t=12.9\nRender view (no controls): ${url}index.html?t=12.9\nCtrl-C to stop.`);
