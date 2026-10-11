import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { createHash } from 'node:crypto';

const require = createRequire(import.meta.url);
let sharp;
try { sharp = require('sharp'); }
catch {
  if (!process.env.CROSSAMP_SHARP_DIR) throw new Error('Install sharp or set CROSSAMP_SHARP_DIR to its node_modules directory');
  sharp = require(path.join(process.env.CROSSAMP_SHARP_DIR, 'sharp'));
}
const branding = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(branding, '..', '..');
const res = path.join(repo, 'android', 'app', 'src', 'main', 'res');
const master = await fs.readFile(path.join(branding, 'crossamp-mark.svg'), 'utf8');
const body = master.match(/<g id="crossamp-mark"[\s\S]*?<\/g>/)?.[0];
if (!body || !body.includes('stroke="#a7ef74"')) throw new Error('Approved brand master is missing');
const mono = body.replace('stroke="#a7ef74"', 'stroke="currentColor"');
const svg = (content, viewBox = '0 0 64 64') => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${viewBox}" fill="none">${content}</svg>`;
const icon = svg(`<rect width="64" height="64" rx="14" fill="#10151a"/>${body}`);
const vectorPaths = [...body.matchAll(/<path d="([^"]+)"/g)].map(match => match[1]);
if (vectorPaths.length !== 2) throw new Error('Unexpected master path count');
const vector = (adaptive = false, monochrome = false) => `<?xml version="1.0" encoding="utf-8"?>\n<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="${adaptive ? 108 : 96}dp" android:height="${adaptive ? 108 : 96}dp" android:viewportWidth="${adaptive ? 108 : 64}" android:viewportHeight="${adaptive ? 108 : 64}">\n${adaptive ? '  <group android:translateX="22" android:translateY="22">\n' : ''}${vectorPaths.map(d => `    <path android:pathData="${d}" android:fillColor="@android:color/transparent" android:strokeColor="${monochrome ? '#FFFFFFFF' : '#FFA7EF74'}" android:strokeWidth="8" android:strokeLineCap="round" android:strokeLineJoin="round"/>`).join('\n')}\n${adaptive ? '  </group>\n' : ''}</vector>\n`;
const files = [];
async function write(relative, bytes) {
  const target = path.resolve(repo, relative);
  if (!target.startsWith(repo + path.sep)) throw new Error('Brand export leaves repository');
  await fs.mkdir(path.dirname(target), {recursive:true});
  await fs.writeFile(target, bytes);
  files.push({file:relative.replaceAll('\\','/'),bytes:Buffer.byteLength(bytes),sha256:createHash('sha256').update(bytes).digest('hex')});
}
async function png(source, size) { return sharp(Buffer.from(source)).resize(size,size).png({compressionLevel:9}).toBuffer(); }
async function dib(source, size) {
  const rgba = await sharp(source).toColourspace('srgb').ensureAlpha().raw().toBuffer();
  const header = Buffer.alloc(40), pixels = Buffer.alloc(size * size * 4);
  const maskStride = Math.ceil(size / 32) * 4, mask = Buffer.alloc(maskStride * size);
  header.writeUInt32LE(40,0); header.writeInt32LE(size,4); header.writeInt32LE(size * 2,8);
  header.writeUInt16LE(1,12); header.writeUInt16LE(32,14); header.writeUInt32LE(pixels.length,20);
  for (let y=0;y<size;y++) for (let x=0;x<size;x++) {
    const sourceAt = (y*size+x)*4, destinationAt = ((size-1-y)*size+x)*4;
    pixels[destinationAt] = rgba[sourceAt+2]; pixels[destinationAt+1] = rgba[sourceAt+1];
    pixels[destinationAt+2] = rgba[sourceAt]; pixels[destinationAt+3] = rgba[sourceAt+3];
    if (rgba[sourceAt+3] < 128) mask[(size-1-y)*maskStride+Math.floor(x/8)] |= 0x80 >> (x%8);
  }
  return Buffer.concat([header,pixels,mask]);
}
function ico(images) {
  const header = Buffer.alloc(6 + images.length * 16);
  header.writeUInt16LE(1,2); header.writeUInt16LE(images.length,4);
  let offset = header.length;
  for (const [index,entry] of images.entries()) {
    const at = 6 + index * 16;
    header[at] = entry.size === 256 ? 0 : entry.size;
    header[at+1] = entry.size === 256 ? 0 : entry.size;
    header.writeUInt16LE(1,at+4); header.writeUInt16LE(32,at+6);
    header.writeUInt32LE(entry.data.length,at+8); header.writeUInt32LE(offset,at+12);
    offset += entry.data.length;
  }
  return Buffer.concat([header,...images.map(entry => entry.data)]);
}
await write('assets/branding/crossamp-mark-mono.svg',svg(mono));
await write('assets/branding/crossamp-app-icon.svg',icon);
await write('assets/branding/crossamp-mark.png',await png(master,512));
await write('assets/branding/crossamp-app-icon.png',await png(icon,512));
const nativeIcons = [];
for (const size of [16,24,32,48,64,128,256]) {
  const data = await png(icon,size);
  nativeIcons.push({size,data:size === 256 ? data : await dib(data,size)});
  await write(`assets/branding/exports/crossamp-icon-${size}.png`,data);
}
await write('windows/runner/resources/app_icon.ico',ico(nativeIcons));
await write('assets/branding/favicon.ico',ico(nativeIcons.filter(entry => [16,32,48].includes(entry.size))));
await write('assets/branding/apple-touch-icon.png',await png(icon,180));
for (const [density,size] of Object.entries({mdpi:48,hdpi:72,xhdpi:96,xxhdpi:144,xxxhdpi:192})) {
  await write(`android/app/src/main/res/mipmap-${density}/ic_launcher.png`,await png(icon,size));
}
await write('android/app/src/main/res/drawable/crossamp_mark.xml',vector());
await write('android/app/src/main/res/drawable/ic_launcher_foreground.xml',vector(true));
await write('android/app/src/main/res/drawable/ic_launcher_monochrome.xml',vector(true,true));
await write('android/app/src/main/res/drawable/crossamp_splash.xml',vector(true).replaceAll('108dp','288dp'));
const adaptive = monochrome => `<?xml version="1.0" encoding="utf-8"?>\n<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n  <background android:drawable="@color/crossamp_background"/>\n  <foreground android:drawable="@drawable/ic_launcher_foreground"/>\n${monochrome ? '  <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>\n' : ''}</adaptive-icon>\n`;
await write('android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml',adaptive(false));
await write('android/app/src/main/res/mipmap-anydpi-v33/ic_launcher.xml',adaptive(true));
await write('android/app/src/main/res/values/brand_colors.xml','<?xml version="1.0" encoding="utf-8"?>\n<resources>\n  <color name="crossamp_background">#10151A</color>\n  <color name="crossamp_signal">#A7EF74</color>\n</resources>\n');
const social = `<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630"><rect width="1200" height="630" fill="#10151a"/><path d="M64 560h1072" stroke="#34424b"/><g transform="translate(64 78) scale(2.4)">${body}</g><text x="64" y="355" fill="#e7efe4" font-family="Arial,sans-serif" font-size="94" font-weight="600" letter-spacing="-4">CrossAmp</text><text x="68" y="423" fill="#a7ef74" font-family="Arial,sans-serif" font-size="32">Klasszikus lejátszóélmény, új platformokon.</text><text x="68" y="473" fill="#adbdba" font-family="Arial,sans-serif" font-size="25">Classic player feel, new platforms.</text><text x="68" y="594" fill="#adbdba" font-family="Arial,sans-serif" font-size="18" letter-spacing="2">WINDOWS · ANDROID / LOCAL RELEASE PREPARATION</text><g transform="translate(847 143) scale(4.2)">${body}</g></svg>`;
await write('assets/branding/crossamp-social.svg',social);
await write('assets/branding/crossamp-social.png',await sharp(Buffer.from(social)).png({compressionLevel:9}).toBuffer());
const preview = `<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="680" viewBox="0 0 1200 680"><rect width="1200" height="680" fill="#10151a"/><text x="46" y="58" fill="#e7efe4" font-family="Arial,sans-serif" font-size="29">CrossAmp · Approved Signal gate</text><text x="46" y="94" fill="#a7ef74" font-family="Arial,sans-serif" font-size="20">Klasszikus lejátszóélmény, új platformokon.</text><g transform="translate(66 160) scale(4.5)">${body}</g><rect x="440" y="150" width="320" height="320" rx="30" fill="#eef3ed"/><g transform="translate(456 166) scale(4.5)">${body.replace('stroke="#a7ef74"','stroke="#10151a"')}</g><rect x="820" y="150" width="320" height="320" rx="30" fill="#fff"/><g transform="translate(836 166) scale(4.5)">${body.replace('stroke="#a7ef74"','stroke="#000"')}</g><text x="66" y="514" fill="#adbdba" font-family="Arial,sans-serif" font-size="17">PRIMARY / #A7EF74 · #10151A</text><text x="456" y="514" fill="#adbdba" font-family="Arial,sans-serif" font-size="17">LIGHT / MONOCHROME</text><text x="836" y="514" fill="#adbdba" font-family="Arial,sans-serif" font-size="17">BLACK / MONOCHROME</text>${[16,24,32,48,64].map((size,i)=>`<g transform="translate(${66+i*110} 566) scale(${size/64})">${icon.replace(/^<svg[^>]*>/,'').replace(/<\/svg>$/,'')}</g><text x="${66+i*110}" y="657" fill="#adbdba" font-family="Arial,sans-serif" font-size="14">${size}px</text>`).join('')}</svg>`;
await write('assets/branding/brand-preview.png',await sharp(Buffer.from(preview)).png({compressionLevel:9}).toBuffer());
await write('assets/branding/export-manifest.json',JSON.stringify({schemaVersion:1,brand:'CrossAmp',mark:'Approved Signal gate',masterSha256:createHash('sha256').update(master).digest('hex'),colors:{signal:'#a7ef74',background:'#10151a'},files:files.sort((a,b)=>a.file.localeCompare(b.file))},null,2)+'\n');
console.log(JSON.stringify({brand:'CrossAmp',master:'assets/branding/crossamp-mark.svg',exports:files.length,windowsIcoSizes:nativeIcons.map(entry=>entry.size),android:'legacy/adaptive/monochrome/splash',publication:'local-only'},null,2));
