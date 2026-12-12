const canonicalKey = 'CROSSAMP_SITE_CANONICAL_URL';
const aliasesKey = 'CROSSAMP_SITE_REDIRECT_HOSTS';
const allowedKeys = new Set([canonicalKey, aliasesKey]);
const controlCharacters = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/;
export const languageOrigins = {
  en: 'https://crossamp.vargajoe.eu',
  hu: 'https://crossamp.vargajoe.hu',
};

export const pageNames = ['index.html', 'privacy.html', 'legal.html', 'brand.html'];
export const pagePath = page => page === 'index.html' ? '/' : '/' + page.replace(/\.html$/, '');
export const pageUrl = (language, page) => languageOrigins[language] + pagePath(page);

const pageRoutes = pageNames.flatMap(page => [[pagePath(page), page], ['/' + page, page]]);

export function languageRedirects() {
  // Old shared links move to their language's domain, never a visible locale path.
  const legacy = Object.entries(languageOrigins).flatMap(([language, origin]) => [
    `/${language}/index.html ${origin}/ 301!\n`,
    `/${language} ${origin}/ 301!\n`,
    `/${language}/* ${origin}/:splat 301!\n`,
  ]);
  // Preserve sole ?lang= links only when they request the other domain's
  // language. The forwarded query cannot cause a loop on its destination host.
  const explicit = pageRoutes.flatMap(([route, page]) => ['en', 'hu'].flatMap(language => {
    const opposite = languageOrigins[language === 'en' ? 'hu' : 'en'];
    return ['http', 'https'].map(scheme =>
      `${opposite.replace('https:', `${scheme}:`)}${route} lang=${language} ${pageUrl(language, page)} 302!\n`);
  }));
  // A server-side rewrite selects fully translated HTML while leaving the
  // requested .hu URL intact, including the root, without needing JavaScript.
  const localized = [...pageRoutes, ['/sitemap.xml', 'sitemap.xml'], ['/robots.txt', 'robots.txt']];
  const hungarian = localized.flatMap(([route, file]) => ['http', 'https'].map(scheme =>
    `${scheme}://crossamp.vargajoe.hu${route} /hu/${file} 200!\n`));
  // Keep old inbound image links usable after switching to language-specific files.
  const oldCards = Object.entries(languageOrigins).flatMap(([language, origin]) =>
    ['png', 'svg'].map(ext => `${origin}/brand/crossamp-social.${ext} /brand/crossamp-social-${language}.${ext} 301!\n`));
  return [...legacy, ...explicit, ...hungarian, ...oldCards].join('');
}

function invalid(key) {
  // Configuration values must never appear in build diagnostics.
  throw new Error(`Invalid site environment variable: ${key.replace(/[^A-Z0-9_]/g, '?')}`);
}

function publicHostname(value, key) {
  const host = value.toLowerCase();
  const labels = host.split('.');
  if (host.length > 253 || labels.length < 2 ||
      labels.some(label => !/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label)) ||
      !/[a-z]/.test(labels.at(-1)) ||
      /\.(?:localhost|local|internal|lan|home|test|invalid|onion)$/.test(host) ||
      host.endsWith('.home.arpa')) invalid(key);
  // URL parsing also rejects nonstandard numeric forms that normalize to an IP.
  try { if (new URL(`https://${host}`).hostname !== host) invalid(key); }
  catch { invalid(key); }
  return host;
}

export function siteRedirects(environment) {
  for (const key of Object.keys(environment)) {
    if (key.startsWith('CROSSAMP_SITE_') && !allowedKeys.has(key)) invalid(key);
  }
  const hasCanonical = Object.hasOwn(environment, canonicalKey);
  const hasAliases = Object.hasOwn(environment, aliasesKey);
  if (!hasCanonical && !hasAliases) return languageRedirects();
  if (!hasCanonical) invalid(canonicalKey);
  const canonical = environment[canonicalKey];
  if (typeof canonical !== 'string' || controlCharacters.test(canonical)) invalid(canonicalKey);
  const origin = /^https:\/\/([a-z0-9.-]+)\/?$/i.exec(canonical);
  if (!origin) invalid(canonicalKey);
  const host = publicHostname(origin[1], canonicalKey);
  if (!hasAliases) return languageRedirects();
  const value = environment[aliasesKey];
  if (typeof value !== 'string' || !value || controlCharacters.test(value)) invalid(aliasesKey);
  const aliases = new Set(value.split(',').map(alias => publicHostname(alias.trim(), aliasesKey)));
  if (aliases.has(host)) invalid(aliasesKey);
  // No query is added: Netlify forwards the request query to the destination.
  return languageRedirects() + [...aliases].filter(alias => !['crossamp.vargajoe.hu', 'crossamp.vargajoe.eu'].includes(alias)).flatMap(alias => ['http', 'https'].map(scheme =>
    `${scheme}://${alias}/* https://${host}/:splat 301!\n`)).join('');
}
