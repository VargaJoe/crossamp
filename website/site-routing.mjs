const canonicalKey = 'CROSSAMP_SITE_CANONICAL_URL';
const aliasesKey = 'CROSSAMP_SITE_REDIRECT_HOSTS';
const allowedKeys = new Set([canonicalKey, aliasesKey]);
const controlCharacters = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/;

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
  if (!hasCanonical && !hasAliases) return '';
  if (!hasCanonical) invalid(canonicalKey);
  const canonical = environment[canonicalKey];
  if (typeof canonical !== 'string' || controlCharacters.test(canonical)) invalid(canonicalKey);
  const origin = /^https:\/\/([a-z0-9.-]+)\/?$/i.exec(canonical);
  if (!origin) invalid(canonicalKey);
  const host = publicHostname(origin[1], canonicalKey);
  if (!hasAliases) return '';
  const value = environment[aliasesKey];
  if (typeof value !== 'string' || !value || controlCharacters.test(value)) invalid(aliasesKey);
  const aliases = new Set(value.split(',').map(alias => publicHostname(alias.trim(), aliasesKey)));
  if (aliases.has(host)) invalid(aliasesKey);
  // No query is added: Netlify forwards the request query to the destination.
  return [...aliases].flatMap(alias => ['http', 'https'].map(scheme =>
    `${scheme}://${alias}/* https://${host}/:splat 301!\n`)).join('');
}
