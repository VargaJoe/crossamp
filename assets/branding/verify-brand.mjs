import fs from 'node:fs/promises';
import path from 'node:path';
import assert from 'node:assert/strict';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
const root=path.dirname(fileURLToPath(import.meta.url)), repo=path.resolve(root,'..','..');
const digest=bytes=>createHash('sha256').update(bytes).digest('hex');
const manifest=JSON.parse(await fs.readFile(path.join(root,'export-manifest.json'),'utf8'));
const master=await fs.readFile(path.join(root,'crossamp-mark.svg'),'utf8');
assert.equal(digest(master),manifest.masterSha256);
assert.equal(manifest.brand,'CrossAmp');
const paths=[...master.matchAll(/<path d="([^"]+)"/g)].map(match=>match[1]);
assert.equal(paths.length,2);
assert.match(master,/stroke-width="8"/);
assert.match(master,/stroke="#a7ef74"/);
const seen=new Set();
for(const entry of manifest.files){
 assert.ok(!seen.has(entry.file)); seen.add(entry.file);
 const target=path.resolve(repo,entry.file);
 assert.ok(target.startsWith(repo+path.sep));
 const bytes=await fs.readFile(target);
 assert.equal(bytes.length,entry.bytes,`Export size changed: ${entry.file}`);
 assert.equal(digest(bytes),entry.sha256,`Export hash changed: ${entry.file}`);
}
async function png(relative,width,height){
 const bytes=await fs.readFile(path.join(repo,relative));
 assert.equal(bytes.subarray(0,8).toString('hex'),'89504e470d0a1a0a');
 assert.equal(bytes.readUInt32BE(16),width,relative); assert.equal(bytes.readUInt32BE(20),height,relative);
 return bytes;
}
const mark=await png('assets/branding/crossamp-mark.png',512,512);
assert.equal(mark[25],6,'Transparent UI mark requires RGBA PNG');
await png('assets/branding/crossamp-app-icon.png',512,512);
await png('assets/branding/apple-touch-icon.png',180,180);
const cards = new Set();
for (const language of ['en', 'hu']) {
  const base = `assets/branding/crossamp-social-${language}`;
  assert.ok(seen.has(base + '.svg') && seen.has(base + '.png'));
  const svg = await fs.readFile(path.join(repo,base + '.svg'),'utf8');
  assert.ok(svg.includes(master.match(/<g id="crossamp-mark"[\s\S]*?<\/g>/)[0]));
  assert.match(svg, /xlink:href="data:image\/png;base64,/);
  assert.doesNotMatch(svg, /release preparation|<script|href="(?:https?:|file:)/i);
  assert.match(svg, language === 'en' ? /Cross-platform[\s\S]*music player/ : /Többplatformos[\s\S]*zenelejátszó/);
  assert.match(svg, /Windows x64\s+\/\s+Android ARM64/);
  cards.add(digest(await png(base + '.png',1200,630)));
}
assert.equal(cards.size,2,'Each language needs a distinct card');
assert.ok(seen.has('assets/branding/crossamp-github.png'));
const github = await png('assets/branding/crossamp-github.png',1280,640);
assert.ok(github.length < 1_000_000,'GitHub preview must be smaller than 1 MB');
for(const size of [16,24,32,48,64,128,256])await png(`assets/branding/exports/crossamp-icon-${size}.png`,size,size);
for(const [density,size]of Object.entries({mdpi:48,hdpi:72,xhdpi:96,xxhdpi:144,xxxhdpi:192}))await png(`android/app/src/main/res/mipmap-${density}/ic_launcher.png`,size,size);
async function ico(relative,sizes){
 const bytes=await fs.readFile(path.join(repo,relative));
 assert.equal(bytes.readUInt16LE(0),0); assert.equal(bytes.readUInt16LE(2),1); assert.equal(bytes.readUInt16LE(4),sizes.length);
 for(const[index,size]of sizes.entries()){
  const at=6+index*16, width=bytes[at]||256,height=bytes[at+1]||256,len=bytes.readUInt32LE(at+8),offset=bytes.readUInt32LE(at+12);
  assert.equal(width,size); assert.equal(height,size); assert.equal(bytes.readUInt16LE(at+6),32);
  assert.ok(offset>=6+sizes.length*16&&offset+len<=bytes.length);
  if(size===256)assert.equal(bytes.subarray(offset,offset+8).toString('hex'),'89504e470d0a1a0a');
  else{assert.equal(bytes.readUInt32LE(offset),40);assert.equal(bytes.readInt32LE(offset+4),size);assert.equal(bytes.readInt32LE(offset+8),size*2);assert.equal(bytes.readUInt16LE(offset+14),32);}
 }
}
await ico('windows/runner/resources/app_icon.ico',[16,24,32,48,64,128,256]);
await ico('assets/branding/favicon.ico',[16,32,48]);
const resource=path.join(repo,'android','app','src','main','res');
for(const name of ['crossamp_mark','ic_launcher_foreground','ic_launcher_monochrome','crossamp_splash']){
 const xml=await fs.readFile(path.join(resource,'drawable',`${name}.xml`),'utf8');
 for(const d of paths)assert.ok(xml.includes(`android:pathData="${d}"`),`Android geometry differs: ${name}`);
 assert.ok(xml.includes(name==='ic_launcher_monochrome'?'#FFFFFFFF':'#FFA7EF74'));
 if(name!=='crossamp_mark'){assert.match(xml,/android:viewportWidth="108"/);assert.match(xml,/android:translateX="22" android:translateY="22"/);}
}
for(const variant of ['values-v31','values-night-v31']){
 const xml=await fs.readFile(path.join(resource,variant,'styles.xml'),'utf8');
 assert.match(xml,/windowSplashScreenAnimatedIcon">@drawable\/crossamp_splash/);
 assert.match(xml,/windowSplashScreenBackground">@color\/crossamp_background/);
}
for(const variant of ['drawable','drawable-v21'])assert.match(await fs.readFile(path.join(resource,variant,'launch_background.xml'),'utf8'),/@drawable\/crossamp_mark/);
assert.match(await fs.readFile(path.join(resource,'mipmap-anydpi-v33','ic_launcher.xml'),'utf8'),/<monochrome android:drawable="@drawable\/ic_launcher_monochrome"/);
console.log(JSON.stringify({brand:'CrossAmp',recordedExportHashes:manifest.files.length,canonicalPaths:paths.length,pngDimensions:'passed',windowsIcoSizes:[16,24,32,48,64,128,256],androidGeometryAndSplash:'passed',nativeBuildAndPhysicalDeviceQA:'parent verification'},null,2));
