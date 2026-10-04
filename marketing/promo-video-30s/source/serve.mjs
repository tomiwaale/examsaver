// Tiny static server for src/ — file:// would block the web fonts.
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
const TYPES = { '.html':'text/html', '.js':'text/javascript', '.css':'text/css', '.png':'image/png', '.svg':'image/svg+xml',
  '.ttf':'font/ttf', '.woff2':'font/woff2', '.woff':'font/woff', '.json':'application/json' };
export function serve(root, port = 0) {
  return new Promise(res => {
    const srv = http.createServer((req, rsp) => {
      const p = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname));
      fs.readFile(p.endsWith('/') ? p + 'index.html' : p, (err, buf) => {
        if (err) { rsp.writeHead(404); rsp.end(); return; }
        rsp.writeHead(200, { 'Content-Type': TYPES[path.extname(p)] || 'application/octet-stream' }); rsp.end(buf);
      });
    });
    srv.listen(port, '127.0.0.1', () => res({ srv, url: `http://127.0.0.1:${srv.address().port}/` }));
  });
}
