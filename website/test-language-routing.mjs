// Static HTML and emitted redirect rules are checked without a browser or JS translation.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { english, localizePage, pageNames } from './localization.mjs';
import { languageRedirects, siteRedirects } from './site-routing.mjs';

const decodeHtml = value => value.replace(/&(?:amp|lt|gt|quot|apos|#39);/g,entity => ({'&amp;':'&','&lt;':'<','&gt;':'>','&quot;':'"','&apos;':"'",'&#39;':"'"})[entity]);
const textValues = html => new Map([...html.matchAll(/<([a-z][a-z0-9]*)\b[^>]*\bdata-i18n="([^"]+)"[^>]*>([\s\S]*?)<\/\1>/gi)]
  .map(([, , key, text]) => [key, text]));
const attribute = (tag, name) => new RegExp(`\\b${name}="([^"]*)"`).exec(tag)?.[1];
const localePath = (language,page) => `/${language}/${page === 'index.html' ? '' : page}`;
const titles = {
  en: ['CrossAmp — Classic player feel, new platforms.', 'CrossAmp — Privacy', 'CrossAmp — Licenses & legal information', 'CrossAmp — Brand'],
  hu: ['CrossAmp — Klasszikus lejátszóélmény, új platformokon.', 'CrossAmp — Adatkezelés', 'CrossAmp — Licencek és jogi tudnivalók', 'CrossAmp — Arculat'],
};
assert.deepEqual(pageNames,['index.html','privacy.html','legal.html','brand.html']);
let localizedElements = 0;
const documents = new Map();
for (const [index, page] of pageNames.entries()) {
  const template = await fs.readFile(new URL(page,import.meta.url),'utf8');
  const originalText = textValues(template);
  for (const language of ['en','hu']) {
    const html = await localizePage(template,page,language);
    documents.set(`${language}/${page}`,html);
    assert.ok(html.includes(`<html lang="${language}">`),`${language}/${page} lang`);
    assert.equal(decodeHtml(/<title>(.*?)<\/title>/.exec(html)?.[1] ?? ''),titles[language][index],`${language}/${page} title`);
    assert.ok(html.includes(`aria-label="${language === 'en' ? 'Main navigation' : 'Fő navigáció'}"`));
    const values = textValues(html);
    assert.equal(values.size,originalText.size,`${language}/${page} retained translation elements`);
    for (const [key,text] of values) {
      assert.equal(typeof english[key],'string',`Missing EN text for ${key}`);
      assert.equal(decodeHtml(text),language === 'en' ? english[key] : decodeHtml(originalText.get(key)),`${language}/${page}: ${key}`);
      localizedElements++;
    }
    for (const [,tag,key] of html.matchAll(/(<[^>]*data-i18n-(?:aria|alt)="([^"]+)"[^>]*>)/g)) {
      if (language === 'en') {
        const name = tag.includes('data-i18n-aria=') ? 'aria-label' : 'alt';
        assert.equal(decodeHtml(attribute(tag,name)),english[key],`${language}/${page}: ${name} ${key}`);
      }
    }
    const links = [...html.matchAll(/<a\b[^>]*data-language="(?:en|hu)"[^>]*>/g)].map(match => match[0]);
    assert.equal(links.length,2);
    for (const link of links) {
      const target = attribute(link,'data-language');
      assert.equal(attribute(link,'href'),localePath(target,page));
      assert.equal(attribute(link,'aria-current'),target === language ? 'page' : undefined);
    }
    assert.doesNotMatch(html,/<button\b[^>]*data-language=|\baria-pressed=/);
    for (const [,tag] of html.matchAll(/(<a\b[^>]*data-preserve-language[^>]*>)/g)) {
      assert.ok(attribute(tag,'href').startsWith(`/${language}/`),`${language}/${page} locale page link`);
    }
    for (const [,value] of html.matchAll(/\b(?:src|href)="([^"]+)"/g)) {
      assert.match(value,/^(?:\/|#|https?:)/,`${language}/${page} root-absolute URL`);
      if (value.startsWith('/')) assert.doesNotMatch(value,/^\/(?:en|hu)\/(?:styles\.css|site\.js|brand\/|media\/|downloads\/|compliance\/)/);
    }
    assert.match(html,/<meta name="description" content="[^\"]+"/);
    assert.match(html,/<meta property="og:title" content="[^\"]+"/);
    assert.match(html,/<meta property="og:description" content="[^\"]+"/);
    assert.match(html,/<meta property="og:image" content="\/brand\/crossamp-social.png"/);
  }
  const en = documents.get(`en/${page}`), hu = documents.get(`hu/${page}`);
  for (const selector of ['name="description"','property="og:title"','property="og:description"']) {
    const match = new RegExp(`<meta ${selector} content="([^"]+)"`);
    assert.notEqual(match.exec(en)?.[1],match.exec(hu)?.[1],`${page}: localized ${selector}`);
  }
}
const enHome = documents.get('en/index.html'), huHome = documents.get('hu/index.html');
assert.ok(textValues(enHome).get('heroIntro').includes('The old Winamp feel on today’s devices.'));
assert.equal(textValues(enHome).get('heroOrigin'),'CrossAmp was written from scratch. No original Winamp source code was used.');
assert.ok(textValues(huHome).get('heroIntro').includes('A régi Winamp-élmény mai eszközökön.'));
assert.equal(textValues(huHome).get('heroOrigin'),'A CrossAmp az alapoktól készült. Az eredeti Winamp alkalmazás forráskódját nem használtuk fel.');
for (const html of [enHome,huHome]) {
  assert.deepEqual([...html.matchAll(/data-platform="([^"]+)"/g)].map(match=>match[1]),['windows-x64','android-arm64']);
  assert.deepEqual([...html.matchAll(/data-supplement="([^"]+)"/g)].map(match=>match[1]),['windows-installer']);
  assert.match(html,/src="\/media\/texture.png"/);
}
const script = await fs.readFile(new URL('./site.js',import.meta.url),'utf8');
assert.doesNotMatch(script,/\b(?:setLanguage|defaultText|defaultAria|defaultAlt)\b|const english\s*=/);
assert.match(script,/document\.documentElement\.lang/);

// Model only the source/query/target syntax emitted here. This verifies rule
// precedence and positive routes; Netlify deployment behavior remains separate.
function parseRules(text) {
  return text.trim().split('\n').filter(Boolean).map(line => {
    const parts = line.trim().split(/\s+/);
    const status = parts.pop(), destination = parts.pop(), source = parts.shift();
    assert.match(status,/^(?:301|302)!$/);
    assert.ok(parts.every(part => /^[a-z]+=[a-z]+$/.test(part)),`Unsupported rule condition: ${line}`);
    return {source,destination,status,query:new URLSearchParams(parts.join('&'))};
  });
}
function redirect(url,rules) {
  for (const rule of rules) {
    const source = new URL(rule.source,url);
    if (source.origin !== url.origin) continue;
    const wildcard = source.pathname.endsWith('*');
    const prefix = wildcard ? source.pathname.slice(0,-1) : source.pathname;
    if (wildcard ? !url.pathname.startsWith(prefix) : url.pathname !== prefix) continue;
    const query = [...source.searchParams,...rule.query];
    // Netlify query rules match an exact query set. Legacy migration therefore
    // promises the existing sole-lang links, while native anchors carry extras.
    if (query.length && (query.length !== [...url.searchParams].length || query.some(([key,value]) => url.searchParams.get(key) !== value))) continue;
    const destination = new URL(rule.destination.replace(':splat',wildcard ? url.pathname.slice(prefix.length) : ''),url);
    if (!destination.search) destination.search = url.search;
    return {destination,status:rule.status};
  }
  return null;
}
const production = {
  CROSSAMP_SITE_CANONICAL_URL:'https://crossamp.vargajoe.eu',
  CROSSAMP_SITE_REDIRECT_HOSTS:'crossamp.vargajoe.hu',
};
const defaultRules = languageRedirects();
assert.equal(siteRedirects({}),defaultRules);
const productionText = siteRedirects(production);
assert.ok(productionText.startsWith(defaultRules));
assert.doesNotMatch(productionText,/https?:\/\/crossamp\.vargajoe\.hu\/\*/);
const rules = parseRules(productionText);
const paths = [['/','index.html'],['/index.html','index.html'],
  ...['privacy','legal','brand'].flatMap(name=>[[`/${name}`,`${name}.html`],[`/${name}.html`,`${name}.html`]])];
let routingCases = 0;
for (const host of ['crossamp.vargajoe.eu','crossamp.vargajoe.hu']) {
  for (const scheme of ['http','https']) {
    for (const [pathname,page] of paths) {
      const url = new URL(`${scheme}://${host}${pathname}`);
      const defaultRoute = redirect(url,rules);
      if (host.endsWith('.hu')) {
        assert.ok(defaultRoute,`${url} Hungarian default`);
        assert.equal(defaultRoute.status,'302!');
        assert.equal(defaultRoute.destination.pathname,`/hu/${pathname === '/' ? '' : page}`);
        assert.equal(redirect(defaultRoute.destination,rules),null,`${url} default loop`);
      } else assert.equal(defaultRoute,null,`${url} English root stays static`);
      for (const language of ['en','hu']) {
        const legacy = new URL(url); legacy.search = `?lang=${language}`;
        const routed = redirect(legacy,rules);
        assert.ok(routed,`${legacy} explicit query route`);
        assert.equal(routed.status,'302!');
        assert.equal(routed.destination.pathname,`/${language}/${pathname === '/' ? '' : page}`,`${legacy} explicit query precedence`);
        assert.equal(redirect(routed.destination,rules),null,`${legacy} chosen language loop`);
        routingCases++;
      }
      for (const language of ['en','hu']) {
        const chosen = new URL(`/${language}/${page}`,url);
        assert.equal(redirect(chosen,rules),null,`${chosen} chosen language stays available`);
        routingCases++;
      }
    }
    for (const language of ['en','hu']) {
      assert.equal(redirect(new URL(`/${language}/`,`${scheme}://${host}`),rules),null,`${host}/${language}/ directory index stays available`);
      routingCases++;
    }
    for (const asset of ['/styles.css','/site.js','/release-manifest.json','/brand/crossamp-mark.svg','/media/texture.png','/downloads/public.zip','/compliance/materials.zip']) {
      assert.equal(redirect(new URL(asset,`${scheme}://${host}`),rules),null,`${host}${asset} shared resource`);
      routingCases++;
    }
  }
}
console.log(JSON.stringify({staticLocalePages:documents.size,localizedElements,staticMetadataAndNativeLinks:'passed',
  winampStatements:'passed',threeApplicationDownloads:true,routingCases,explicitQueryPrecedence:true,
  chosenLocalePathsLoopFree:true,sharedAssetsStayAtRoot:true,netlifyDeploymentCheck:'not performed'}));
