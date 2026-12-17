import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';

// Reviewed Flutter render from the README. Keep the two complete panels,
// without the mobile navigation, playlist or any device chrome.
const source = new URL('../../docs/screenshots/android-player.png', import.meta.url);
const expectedHash = 'afbee519cf8a6e6c8b099cbdb90467a112af967383691daf48feb81554c32c35';

const cards = [
  {name:'crossamp-social-en', lines:['Cross-platform', 'music player'], footer:'Beta   ·   Windows x64   /   Android ARM64'},
  {name:'crossamp-social-hu', lines:['Többplatformos', 'zenelejátszó'], footer:'Béta   ·   Windows x64   /   Android ARM64'},
  {name:'crossamp-github', lines:['Cross-platform', 'music player'], footer:'Local music   /   Internet radio   /   Karaoke', github:true},
];

// A family of curves behind the player echoes the website's sound wave.
function waves() {
  return Array.from({length:34}, (_, i) =>
    `<path d="M-20 ${560+i*5} C430 ${880-i*7} 545 ${504+i*6} 760 ${198+i*7} S1120 ${165-i*6} 1310 ${-45+i*11}"/>`
  ).join('\n');
}

function artwork({lines, footer, github}, mark, player) {
  const width = github ? 1280 : 1200;
  const height = github ? 640 : 630;
  const x = github ? 660 : 608;
  const y = github ? 92 : 94;
  const panelWidth = width - x - 68;
  const panelHeight = Math.round(panelWidth * 630 / 748);
  const title = github
    ? `<g transform="translate(67 110) scale(1.05)">${mark}</g>
       <text x="153" y="169" font-size="78" font-weight="700" letter-spacing="-4">CrossAmp<tspan fill="#a7ef74">.</tspan></text>`
    : `<g transform="translate(65 77) scale(1.44)">${mark}</g>
       <text x="62" y="270" font-size="104" font-weight="700" letter-spacing="-5">CrossAmp<tspan fill="#a7ef74">.</tspan></text>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}">
  <defs>
    <radialGradient id="light" cx="78%" cy="47%" r="58%">
      <stop stop-color="#335940"/><stop offset="1" stop-color="#10151a"/>
    </radialGradient>
    <linearGradient id="trace">
      <stop stop-color="#a7ef74" stop-opacity=".07"/><stop offset=".7" stop-color="#a7ef74" stop-opacity=".48"/><stop offset="1" stop-color="#a7ef74" stop-opacity=".2"/>
    </linearGradient>
  </defs>
  <rect width="100%" height="100%" fill="url(#light)"/>
  <g stroke="url(#trace)" fill="none" stroke-width="1.25">${waves()}</g>
  <g font-family="Segoe UI, Arial, sans-serif" fill="#e7efe4">
    ${title}
    <g font-size="${github ? 70 : 57}" font-weight="500" letter-spacing="-2">
      <text x="68" y="${github ? 301 : 358}">${lines[0]}</text>
      <text x="68" y="${github ? 375 : 419}" fill="#a7ef74">${lines[1]}</text>
    </g>
    <text x="70" y="${github ? 486 : 506}" font-size="${github ? 24 : 22}" fill="#c6d5ce" xml:space="preserve">${footer}</text>
  </g>
  <rect x="${x-10}" y="${y-10}" width="${panelWidth+20}" height="${panelHeight+20}" rx="14" fill="#0b1014" stroke="#688774"/>
  <image x="${x}" y="${y}" width="${panelWidth}" height="${panelHeight}" xlink:href="data:image/png;base64,${player}"/>
</svg>\n`;
}

export async function exportSocialCards(sharp, mark, write) {
  const bytes = await readFile(source);
  if (createHash('sha256').update(bytes).digest('hex') !== expectedHash) {
    throw new Error('Review the player screenshot and panel bounds before exporting social cards');
  }
  const player = await sharp(bytes).extract({left:16, top:145, width:748, height:630})
    .png({compressionLevel:9}).toBuffer();
  for (const card of cards) {
    const svg = artwork(card, mark, player.toString('base64'));
    const base = 'assets/branding/' + card.name;
    if (!card.github) await write(base + '.svg', svg);
    const png = await sharp(Buffer.from(svg)).removeAlpha().png({compressionLevel:9}).toBuffer();
    await write(base + '.png', png);
  }
}
