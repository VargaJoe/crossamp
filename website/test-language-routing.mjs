// Static HTML and emitted redirect rules are checked without a browser or JS translation.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { english, localizePage, pageNames } from './localization.mjs';
import { languageRedirects, siteRedirects } from './site-routing.mjs';

const decodeHtml = value => value.replace(/&(?:amp|lt|gt|quot|apos|#39);/g,entity => ({'&amp;':'&','&lt;':'<','&gt;':'>','&quot;':'"','&apos;':"'",'&#39;':"'"})[entity]);
const textValues = html => new Map([...html.matchAll(/<([a-z][a-z0-9]*)\b[^>]*\bdata-i18n="([^"]+)"[^>]*>([\s\S]*?)<\/\1>/gi)]
  .map(([, , key, text]) => [key, text]));
const attribute = (tag, name) => new RegExp(`\\b${name}="([^"]*)"`).exec(tag)?.[1];
const languageHosts = {en:'crossamp.vargajoe.eu',hu:'crossamp.vargajoe.hu'};
const languageUrl = (language,page) => `https://${languageHosts[language]}/${page === 'index.html' ? '' : page.slice(0,-5)}`;
const titles = {
  en: ['CrossAmp — Classic Winamp feel, new platforms.', 'CrossAmp — Privacy', 'CrossAmp — Licenses & legal information', 'CrossAmp — Brand'],
  hu: ['CrossAmp — Klasszikus Winamp-élmény, új platformokon.', 'CrossAmp — Adatkezelés', 'CrossAmp — Licencek és jogi tudnivalók', 'CrossAmp — Arculat'],
};
assert.deepEqual(pageNames,['index.html','privacy.html','legal.html','brand.html']);
let localizedElements = 0;
const documents = new Map();
for (const [index, page] of pageNames.entries()) {
  const template = await fs.readFile(new URL(page,import.meta.url),'utf8');
  const originalText = textValues(template);
  for (const language of ['en','hu']) {
    const html = await localizePage(template,page,language,{linux:true});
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
      assert.equal(attribute(link,'href'),languageUrl(target,page));
      assert.equal(attribute(link,'aria-current'),target === language ? 'page' : undefined);
    }
    assert.doesNotMatch(html,/<button\b[^>]*data-language=|\baria-pressed=/);
    for (const [,tag] of html.matchAll(/(<a\b[^>]*data-preserve-language[^>]*>)/g)) {
      const href = attribute(tag,'href');
      assert.match(href,/^\/(?!\/)/,`${language}/${page} same-host page link`);
      assert.doesNotMatch(href,/^\/(?:en|hu)(?:\/|$)/,`${language}/${page} unprefixed page link`);
    }
    for (const [,value] of html.matchAll(/\b(?:src|href)="([^"]+)"/g)) {
      assert.match(value,/^(?:\/|#|https?:)/,`${language}/${page} root-absolute URL`);
      if (value.startsWith('/')) assert.doesNotMatch(value,/^\/(?:en|hu)\/(?:styles\.css|site\.js|brand\/|media\/|downloads\/|compliance\/)/);
    }
    const url = languageUrl(language,page);
    const image = `https://${languageHosts[language]}/brand/crossamp-social-${language}.png`;
    const head = html.split('</head>')[0];
    const tags = [...head.matchAll(/<meta (?:name|property)="([^"]+)" content="([^"]+)">/g)];
    const meta = Object.fromEntries(tags.map(([,key,value]) => [key,decodeHtml(value)]));
    assert.equal(Object.keys(meta).length,tags.length,'Duplicate metadata');
    assert.deepEqual([...head.matchAll(/<link rel="canonical" href="([^"]+)"/g)].map(m=>m[1]),[url]);
    assert.deepEqual([...head.matchAll(/<link rel="alternate" hreflang="([^"]+)" href="([^"]+)"/g)].map(m=>m.slice(1)),
      ['en','hu','x-default'].map(lang=>[lang,languageUrl(lang === 'hu' ? 'hu' : 'en',page)]));
    assert.equal(meta['og:url'],url);
    assert.equal(meta['og:type'],'website');
    assert.equal(meta['og:locale'],language === 'en' ? 'en_US' : 'hu_HU');
    assert.equal(meta['og:locale:alternate'],language === 'hu' ? 'en_US' : 'hu_HU');
    assert.equal(meta['og:image:type'],'image/png');
    assert.equal(meta['og:image:width'],'1200');
    assert.equal(meta['og:image:height'],'630');
    assert.equal(meta['twitter:card'],'summary_large_image');
    assert.ok(meta.description?.length > 40);
    for (const prefix of ['og','twitter']) {
      assert.equal(meta[prefix + ':title'],titles[language][index]);
      assert.equal(meta[prefix + ':description'],meta.description);
      assert.equal(meta[prefix + ':image'],image);
      assert.match(meta[prefix + ':image:alt'],language === 'hu' ? /hangszínszabályzó/ : /equalizer/);
    }
    const schemas = [...head.matchAll(/<script type="application\/ld\+json">([^<]+)<\/script>/g)];
    assert.equal(schemas.length,page === 'index.html' ? 1 : 0);
    if (page === 'index.html') {
      assert.ok(meta.description.includes(language === 'hu' ? 'klasszikus Winamp-skinek' : 'classic Winamp skins'));
      assert.equal(values.get('heroEyebrow'),language === 'hu'
        ? 'Klasszikus lejátszóélmény, új platformokon.' : 'Classic player feel, new platforms.');
      const app = JSON.parse(schemas[0][1]);
      assert.equal(app['@context'],'https://schema.org');
      assert.equal(app['@type'],'SoftwareApplication');
      assert.equal(app.name,'CrossAmp');
      assert.equal(app.url,url);
      assert.equal(app.image,image);
      assert.equal(app.description,meta.description);
      assert.deepEqual(app.operatingSystem,['Windows x64','Android ARM64','Debian 12 amd64']);
      assert.equal(app.offers.price,0);
      assert.equal(app.offers.url,url + '#downloads');
      assert.doesNotMatch(schemas[0][1],/"(?:aggregateRating|ratingValue|review|reviewRating)"\s*:/i);
      // Check the three-line slogan independently of the page title.
      const headings = [...html.matchAll(/<h1>(.*?)<\/h1>/g)];
      assert.equal(headings.length,1);
      const lines = [...textValues(headings[0][1]).values()];
      assert.deepEqual(lines,language === 'hu' ? ['Klasszikus.', 'Újra.', 'Veled.'] : ['Classic.', 'Back.', 'With you.']);
    }
  }
  const en = documents.get(`en/${page}`), hu = documents.get(`hu/${page}`);
  for (const selector of ['name="description"','property="og:title"','property="og:description"']) {
    const match = new RegExp(`<meta ${selector} content="([^"]+)"`);
    assert.notEqual(match.exec(en)?.[1],match.exec(hu)?.[1],`${page}: localized ${selector}`);
  }
}
const enHome = documents.get('en/index.html'), huHome = documents.get('hu/index.html');
assert.match(textValues(enHome).get('heroIntro'),/CrossAmp is a cross-platform music player.*Winamp/);
assert.equal(textValues(enHome).get('heroOrigin'),'CrossAmp was written from scratch. No original Winamp source code was used.');
assert.match(textValues(huHome).get('heroIntro'),/A CrossAmp többplatformos zenelejátszó.*Winamp/);
assert.equal(textValues(huHome).get('heroOrigin'),'A CrossAmp az alapoktól készült. Az eredeti Winamp alkalmazás forráskódját nem használtuk fel.');
for (const html of [enHome,huHome]) {
  assert.match(textValues(html).get('heroNote'),/Windows x64.*Android ARM64/);
  assert.deepEqual([...html.matchAll(/data-platform="([^"]+)"/g)].map(match=>match[1]),['windows-x64','android-arm64','linux-amd64']);
  assert.deepEqual([...html.matchAll(/data-supplement="([^"]+)"/g)].map(match=>match[1]),['windows-installer']);
  assert.match(html,/src="\/media\/stereo-aurora.png"/);
  assert.match(html,/href="\/media\/crossamp\.mp4"/);
  assert.match(html,/<video controls playsinline preload="none"[^>]*><\/video>/);
  assert.doesNotMatch(html,/<video[^>]*(?:autoplay|src=)/);
  const monitor = html.match(/<div class="desktop-screen">([\s\S]*?)<\/div>/)?.[1];
  assert.equal(monitor?.match(/<img /g)?.length, 1);
  assert.match(monitor, /windows-player\.png" width="1100" height="464"/);
  for (const asset of ['android-player.png','windows-player.png','night-shift.wsz','halo-drift.milk','silkwave.milk']) {
    assert.ok(html.includes(`href="/media/${asset}"`));
  }
  assert.match(textValues(html).get('deviceCaption'),html === huHome ? /Android-mintanézet/ : /sample Android view/);
}
const script = await fs.readFile(new URL('./site.js',import.meta.url),'utf8');
assert.doesNotMatch(script,/\b(?:setLanguage|defaultText|defaultAria|defaultAlt)\b|const english\s*=/);
assert.match(script,/document\.documentElement\.lang/);

// Model only the source/query/target syntax emitted here. A 200 rewrite serves
// its physical file without changing the public URL or running redirect rules
// against that file. Provider deployment behavior remains a separate check.
function parseRules(text) {
  return text.trim().split('\n').filter(Boolean).map(line => {
    const parts = line.trim().split(/\s+/);
    const status = parts.pop(), destination = parts.pop(), source = parts.shift();
    assert.match(status,/^(?:200|301|302)!$/);
    assert.ok(parts.every(part => /^[a-z]+=[a-z]+$/.test(part)),`Unsupported rule condition: ${line}`);
    return {source,destination,status,query:new URLSearchParams(parts.join('&'))};
  });
}
function route(url,rules) {
  for (const rule of rules) {
    const source = new URL(rule.source,url);
    if (source.origin !== url.origin) continue;
    const wildcard = source.pathname.endsWith('*');
    const prefix = wildcard ? source.pathname.slice(0,-1) : source.pathname;
    if (wildcard ? !url.pathname.startsWith(prefix) : url.pathname !== prefix) continue;
    const query = [...source.searchParams,...rule.query];
    // Query conditions match an exact query set. Native language links carry
    // additional query parameters without depending on these legacy rules.
    if (query.length && (query.length !== [...url.searchParams].length || query.some(([key,value]) => url.searchParams.get(key) !== value))) continue;
    const destination = new URL(rule.destination.replace(':splat',wildcard ? url.pathname.slice(prefix.length) : ''),url);
    if (!destination.search) destination.search = url.search;
    return {destination,status:rule.status,kind:rule.status === '200!' ? 'rewrite' : 'redirect'};
  }
  return null;
}
function resolve(url,rules) {
  const visited = new Set();
  let current = new URL(url), redirects = 0;
  while (true) {
    assert.ok(!visited.has(current.href),`Routing loop: ${current}`);
    visited.add(current.href);
    const matched = route(current,rules);
    if (!matched || matched.kind === 'rewrite') return {url:current,matched,redirects};
    assert.ok(++redirects <= 4,`Excessive redirects: ${url}`);
    current = matched.destination;
  }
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
      const defaultRoute = route(url,rules);
      if (host.endsWith('.hu')) {
        assert.ok(defaultRoute,`${url} Hungarian default`);
        assert.equal(defaultRoute.status,'200!');
        assert.equal(defaultRoute.kind,'rewrite');
        assert.equal(defaultRoute.destination.pathname,`/hu/${page}`);
      } else assert.equal(defaultRoute,null,`${url} English root stays static`);
      const defaultResult = resolve(url,rules);
      assert.equal(defaultResult.url.href,url.href,`${url} public root URL retained`);
      assert.equal(defaultResult.redirects,0,`${url} no language redirect`);
      routingCases++;
      for (const language of ['en','hu']) {
        const legacy = new URL(url); legacy.search = `?lang=${language}`;
        const routed = route(legacy,rules);
        const oppositeHost = host !== languageHosts[language];
        if (oppositeHost) {
          assert.equal(routed?.status,'302!',`${legacy} opposite-host query migration`);
          assert.equal(routed.kind,'redirect');
          assert.equal(routed.destination.origin,`https://${languageHosts[language]}`);
          assert.doesNotMatch(routed.destination.pathname,/^\/(?:en|hu)(?:\/|$)/);
          assert.equal(routed.destination.search,legacy.search,`${legacy} query retained`);
        } else assert.equal(routed?.kind === 'redirect',false,`${legacy} same-host query stays`);
        const result = resolve(legacy,rules);
        assert.equal(result.url.hostname,languageHosts[language]);
        assert.equal(new Map(paths).get(result.url.pathname),page,`${legacy} page retained`);
        assert.equal(result.url.search,legacy.search);
        assert.equal(result.redirects,oppositeHost ? 1 : 0,`${legacy} no query redirect loop`);
        assert.equal(result.matched?.kind,language === 'hu' ? 'rewrite' : undefined);
        routingCases++;
      }
      for (const language of ['en','hu']) {
        const chosen = new URL(`/${language}${pathname}`,url);
        chosen.search = '?source=legacy';
        const migrated = route(chosen,rules);
        assert.equal(migrated?.status,'301!',`${chosen} permanent legacy-path migration`);
        assert.equal(migrated.kind,'redirect');
        const targetPath = pathname === '/index.html' ? '/' : pathname;
        assert.equal(migrated.destination.href,`https://${languageHosts[language]}${targetPath}${chosen.search}`);
        const result = resolve(chosen,rules);
        assert.equal(result.url.href,migrated.destination.href);
        assert.equal(result.redirects,1,`${chosen} no legacy-path redirect loop`);
        assert.equal(result.matched?.kind,language === 'hu' ? 'rewrite' : undefined);
        routingCases++;
      }
    }
    for (const language of ['en','hu']) {
      for (const pathname of [`/${language}`,`/${language}/`]) {
        const legacy = new URL(pathname,`${scheme}://${host}`);
        const migrated = route(legacy,rules);
        assert.equal(migrated?.status,'301!',`${legacy} legacy directory migration`);
        assert.equal(migrated.destination.href,languageUrl(language,'index.html'));
        assert.equal(resolve(legacy,rules).redirects,1);
        routingCases++;
      }
    }
    for (const file of ['sitemap.xml','robots.txt']) {
      const result = resolve(`${scheme}://${host}/${file}`,rules);
      assert.equal(result.redirects,0);
      if (host.endsWith('.hu')) {
        assert.equal(result.matched.kind,'rewrite');
        assert.equal(result.matched.destination.pathname,'/hu/' + file);
      } else assert.equal(result.matched,null);
      routingCases++;
    }
    if (scheme === 'https') for (const ext of ['png','svg']) {
      const result = resolve(`https://${host}/brand/crossamp-social.${ext}`,rules);
      assert.equal(result.redirects,1);
      assert.equal(result.url.href,`https://${host}/brand/crossamp-social-${host.endsWith('.hu') ? 'hu' : 'en'}.${ext}`);
      routingCases++;
    }
    for (const asset of ['/styles.css','/site.js','/release-manifest.json','/brand/crossamp-mark.svg','/brand/crossamp-social-en.png','/brand/crossamp-social-hu.png','/media/stereo-aurora.png','/downloads/public.zip','/compliance/materials.zip']) {
      for (const query of ['', '?lang=en', '?lang=hu']) {
        const url = new URL(`${asset}${query}`,`${scheme}://${host}`);
        assert.equal(route(url,rules),null,`${url} shared resource`);
        routingCases++;
      }
    }
    for (const [pathname] of paths) {
      const url = new URL(`${pathname}?lang=hu&source=shared`,`${scheme}://${host}`);
      const result = resolve(url,rules);
      assert.equal(result.url.href,url.href,`${url} additional query parameters keep host`);
      assert.equal(result.redirects,0);
      routingCases++;
    }
  }
}
console.log(JSON.stringify({staticLocalePages:documents.size,localizedElements,staticMetadataAndNativeLinks:'passed',
  winampStatements:'passed',applicationCardTemplates:4,routingCases,explicitQueryPrecedence:true,
  domainRootsKeepPublicUrl:true,hungarianInternalRewrites:true,legacyLocalePathsLoopFree:true,
  legacyQueriesLoopFree:true,sharedAssetsStayAtRoot:true,providerDeploymentCheck:'not performed'}));
