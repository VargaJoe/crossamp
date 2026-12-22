import { languageOrigins, pageNames, pageUrl } from './site-routing.mjs';

const pages = {
  'index.html': {
    en: ['CrossAmp — Classic Winamp feel, new platforms.',
      'Play your music library and internet radio with CrossAmp. Try classic Winamp skins, music visualizations and karaoke in the free beta for Windows and Android.'],
    hu: ['CrossAmp — Klasszikus Winamp-élmény, új platformokon.',
      'Saját zenék, internetes rádió, klasszikus Winamp-skinek, vizualizációk és karaoke egy lejátszóban. A CrossAmp ingyenes bétája Windowsra és Androidra tölthető le.'],
  },
  'privacy.html': {
    en: ['CrossAmp — Privacy',
      'Learn what CrossAmp stores on your device, when the player connects to other services and how to manage optional website analytics.'],
    hu: ['CrossAmp — Adatkezelés',
      'Mit tárol a CrossAmp a készülékeden? Mikor kapcsolódik külső szolgáltatásokhoz? Hogyan dönthetsz a weboldal analitikai sütijeiről?'],
  },
  'legal.html': {
    en: ['CrossAmp — Licenses & legal information',
      'Review the licenses and attributions for CrossAmp, its libraries, the Signal gate logo and the Stereo Aurora visualization.'],
    hu: ['CrossAmp — Licencek és jogi tudnivalók',
      'A CrossAmp, a felhasznált könyvtárak, a Signal gate logó és a Stereo Aurora vizualizáció licencei és szerzői jogi tudnivalói.'],
  },
  'brand.html': {
    en: ['CrossAmp — Brand',
      'Discover the story behind the CrossAmp name and download the Signal gate logo in SVG and PNG formats.'],
    hu: ['CrossAmp — Arculat',
      'Ismerd meg a CrossAmp név történetét és a Signal gate jelképet. Töltsd le a logót SVG vagy PNG formátumban.'],
  },
};
const locale = {en: 'en_US', hu: 'hu_HU'};
const imageAlt = {
  en: 'CrossAmp cross-platform music player with playback controls and a ten-band equalizer.',
  hu: 'A CrossAmp többplatformos zenelejátszó kezelőgombjai és tízsávos hangszínszabályzója.',
};
const escape = text => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;')
  .replaceAll('>', '&gt;').replaceAll('"', '&quot;');

export function pageMetadata(page, language, {linux = false} = {}) {
  const [title, originalDescription] = pages[page][language];
  const description = page === 'index.html' && linux ? (
    language === 'hu'
      ? 'Zene, rádió, klasszikus Winamp-skinek és vizualizációk. Ingyenes CrossAmp béta Windowsra és Androidra, kísérleti Linux-csomag Debian 12-re.'
      : 'Music, radio, classic Winamp skins and visualizations. Free CrossAmp beta for Windows and Android, plus an experimental Linux package for Debian 12.'
  ) : originalDescription;
  const url = pageUrl(language, page);
  const image = `${languageOrigins[language]}/brand/crossamp-social-${language}.png`;
  const tags = [
    `<title>${escape(title)}</title>`,
    `<meta name="description" content="${escape(description)}">`,
    `<link rel="canonical" href="${url}">`,
    ...Object.keys(languageOrigins).map(lang =>
      `<link rel="alternate" hreflang="${lang}" href="${pageUrl(lang, page)}">`),
    `<link rel="alternate" hreflang="x-default" href="${pageUrl('en', page)}">`,
    '<meta property="og:type" content="website">',
    '<meta property="og:site_name" content="CrossAmp">',
    `<meta property="og:url" content="${url}">`,
    `<meta property="og:locale" content="${locale[language]}">`,
    `<meta property="og:locale:alternate" content="${locale[language === 'en' ? 'hu' : 'en']}">`,
    `<meta property="og:title" content="${escape(title)}">`,
    `<meta property="og:description" content="${escape(description)}">`,
    `<meta property="og:image" content="${image}">`,
    '<meta property="og:image:type" content="image/png">',
    '<meta property="og:image:width" content="1200">',
    '<meta property="og:image:height" content="630">',
    `<meta property="og:image:alt" content="${escape(imageAlt[language])}">`,
    '<meta name="twitter:card" content="summary_large_image">',
    `<meta name="twitter:title" content="${escape(title)}">`,
    `<meta name="twitter:description" content="${escape(description)}">`,
    `<meta name="twitter:image" content="${image}">`,
    `<meta name="twitter:image:alt" content="${escape(imageAlt[language])}">`,
  ];
  if (page === 'index.html') {
    const app = {
      '@context': 'https://schema.org', '@type': 'SoftwareApplication',
      name: 'CrossAmp', url, description, image,
      applicationCategory: 'MultimediaApplication',
      operatingSystem: ['Windows x64', 'Android ARM64', ...(linux ? ['Debian 12 amd64'] : [])],
      isAccessibleForFree: true,
      offers: {'@type': 'Offer', price: 0, priceCurrency: 'EUR', url: url + '#downloads'},
    };
    tags.push(`<script type="application/ld+json">${JSON.stringify(app).replaceAll('<', '\\u003c')}</script>`);
  }
  return tags.join('\n  ');
}

export function crawlerFiles(language) {
  const urls = pageNames.map(page => `  <url><loc>${pageUrl(language, page)}</loc></url>`).join('\n');
  return {
    'sitemap.xml': `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${urls}
</urlset>
`,
    'robots.txt': `User-agent: *\nAllow: /\n\nSitemap: ${languageOrigins[language]}/sitemap.xml\n`,
  };
}
