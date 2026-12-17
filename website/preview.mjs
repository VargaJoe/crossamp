import http from 'node:http';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createReadStream } from 'node:fs';
import { pageNames } from './localization.mjs';

const siteOnly = process.argv[3] === '--site-only';
const externalDownloads = process.argv[3] === '--external-downloads';
if (process.argv.length > 4 || (process.argv[3] && !siteOnly && !externalDownloads)) throw new Error('Usage: node website/preview.mjs [port] [--site-only | --external-downloads]');
const root = path.join(path.dirname(fileURLToPath(import.meta.url)), siteOnly ? 'dist-site' : externalDownloads ? 'dist-external' : 'dist');
const port = Number(process.argv[2] ?? 4173);
if (!Number.isSafeInteger(port) || port < 1024 || port > 65535) throw new Error('Use an unprivileged port from 1024 to 65535');
await fs.access(path.join(root, 'index.html'));
const types = {'.xml':'application/xml; charset=utf-8','.html':'text/html; charset=utf-8','.css':'text/css; charset=utf-8','.js':'text/javascript; charset=utf-8','.mjs':'text/javascript; charset=utf-8','.json':'application/json; charset=utf-8','.svg':'image/svg+xml','.png':'image/png','.ico':'image/x-icon','.md':'text/plain; charset=utf-8','.txt':'text/plain; charset=utf-8','.zip':'application/zip','.apk':'application/vnd.android.package-archive','.exe':'application/vnd.microsoft.portable-executable','.gz':'application/gzip'};
Object.assign(types, {'.mp4':'video/mp4', '.webp':'image/webp'});
const server = http.createServer(async (request, response) => {
  response.setHeader('X-Content-Type-Options', 'nosniff');
  response.setHeader('Cache-Control', 'no-store');
  response.setHeader('Referrer-Policy', 'no-referrer');
  response.setHeader('Content-Security-Policy', "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'");
  if (!['GET','HEAD'].includes(request.method)) { response.writeHead(405, {'Allow':'GET, HEAD'}); response.end(); return; }
  try {
    const url = new URL(request.url, 'http://127.0.0.1');
    const decoded = decodeURIComponent(url.pathname);
    if (decoded.includes('\0') || decoded.includes('\\') || decoded.split('/').some(part => part.startsWith('.') && part !== '')) throw new Error('Invalid path');
    const pagePath = decoded.endsWith('/') ? decoded + 'index.html'
      : pageNames.includes(decoded.slice(1) + '.html') ? decoded + '.html' : decoded;
    const target = path.resolve(root, `.${pagePath}`);
    if (!target.startsWith(`${root}${path.sep}`)) throw new Error('Outside preview root');
    const stat = await fs.lstat(target);
    if (!stat.isFile() || stat.isSymbolicLink()) throw new Error('Not a regular file');
    // lstat each directory as well as the file: Windows sandbox hosts may deny
    // realpath, and a junction in a parent must not escape the served root.
    const rootStat = await fs.lstat(root);
    if (!rootStat.isDirectory() || rootStat.isSymbolicLink()) throw new Error('Invalid preview root');
    let directory = root;
    for (const part of path.relative(root, path.dirname(target)).split(path.sep).filter(Boolean)) {
      directory = path.join(directory, part);
      const parentStat = await fs.lstat(directory);
      if (!parentStat.isDirectory() || parentStat.isSymbolicLink()) throw new Error('Symlink parent is not served');
    }
    response.writeHead(200, {'Content-Type':types[path.extname(target).toLowerCase()] ?? 'application/octet-stream','Content-Length':stat.size});
    if (request.method === 'HEAD') response.end(); else {
      const stream = createReadStream(target);
      stream.once('error', () => response.destroy());
      response.once('close', () => stream.destroy());
      stream.pipe(response);
    }
  } catch { response.writeHead(404, {'Content-Type':'text/plain; charset=utf-8'}); response.end('Not found'); }
});
server.listen(port, '127.0.0.1', () => console.log(`Local: http://127.0.0.1:${port}/`));
for (const signal of ['SIGINT','SIGTERM']) process.on(signal, () => server.close(() => process.exit(0)));
