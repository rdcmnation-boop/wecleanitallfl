'use strict';
// Competitor fixes 001: the static service pages (/sunrise/, /warehouses/, /schools/, /government/ and their
// Spanish versions under /es/) must show everything without JavaScript, be in the sitemap, keep the brand
// rules, make no claims the business cannot back up, and link only to pages that exist.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.join(__dirname, '..');
const SITE = 'https://www.wecleanitallfl.com';
const SLUGS = ['sunrise', 'warehouses', 'schools', 'government'];
const PAGES = SLUGS.flatMap((s) => [{ slug: s, lang: 'en', url: `/${s}/` }, { slug: s, lang: 'es', url: `/${s}/es/` }]);
const read = (url) => fs.readFileSync(path.join(ROOT, url, 'index.html'), 'utf8');
const visibleText = (html) => html
  .replace(/<head[\s\S]*?<\/head>/i, ' ')
  .replace(/<script[\s\S]*?<\/script>/gi, ' ')
  .replace(/<[^>]+>/g, ' ')
  .replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&middot;/g, '·')
  .replace(/\s+/g, ' ').trim();
// Everything people or search engines read: visible text plus title, description and structured data.
const allText = (html) => visibleText(html) + ' ' + (html.match(/<title>[\s\S]*?<\/title>|content="[^"]*"|<script type="application\/ld\+json">[\s\S]*?<\/script>/g) || []).join(' ');

test('every page exists with its language, title, description and canonical address', () => {
  for (const p of PAGES) {
    const h = read(p.url);
    assert.match(h, new RegExp(`<html lang="${p.lang}">`), p.url);
    assert.match(h, /<title>[^<]{20,}<\/title>/, p.url + ' title');
    assert.match(h, /<meta name="description" content="[^"]{60,}">/, p.url + ' description');
    assert.ok(h.includes(`<link rel="canonical" href="${SITE}${p.url}">`), p.url + ' canonical');
    assert.ok(h.includes(`hreflang="en" href="${SITE}/${p.slug}/"`) && h.includes(`hreflang="es" href="${SITE}/${p.slug}/es/"`), p.url + ' hreflang pair');
    assert.equal((h.match(/<h1>/g) || []).length, 1, p.url + ' has one h1');
  }
});

test('no JavaScript: content is in the HTML and the page runs no script', () => {
  for (const p of PAGES) {
    const h = read(p.url);
    const scripts = h.match(/<script\b[^>]*>/g) || [];
    for (const s of scripts) assert.equal(s, '<script type="application/ld+json">', p.url + ' only structured data, no code: ' + s);
    assert.doesNotMatch(h, /\son[a-z]+\s*=/i, p.url + ' no inline event handlers');
    assert.doesNotMatch(h, /javascript:/i, p.url + ' no javascript: links');
    assert.doesNotMatch(h, /<noscript/i, p.url + ' nothing hidden behind noscript');
    assert.match(h, /script-src 'none'/, p.url + ' CSP blocks scripts');
    assert.doesNotMatch(h, /\shidden[\s>]/, p.url + ' nothing hidden for a script to reveal');
    assert.doesNotMatch(h, /\sstyle="/, p.url + ' no inline styles (CSP style-src self)');
    const words = visibleText(h).split(' ').length;
    assert.ok(words > 450, p.url + ' has real text without JavaScript (' + words + ' words)');
    assert.match(h, /<details>/, p.url + ' FAQ works with plain details/summary');
  }
});

test('no outside requests: no external scripts, fonts, styles, images or trackers', () => {
  for (const p of PAGES) {
    const h = read(p.url);
    for (const m of h.matchAll(/\s(?:src|href)="([^"]+)"/g)) {
      const u = m[1];
      if (/^(\/|#|tel:|mailto:)/.test(u)) continue;
      assert.ok(u.startsWith(SITE + '/'), p.url + ' only links to its own site: ' + u);
    }
    assert.doesNotMatch(h, /googleapis|gstatic|googletagmanager|google-analytics|facebook\.net|hotjar|clarity\.ms|doubleclick/i, p.url);
    assert.doesNotMatch(h, /<(iframe|form|input|textarea|object|embed)\b/i, p.url + ' no forms or embeds');
    const imgs = [...h.matchAll(/<img\b[^>]*src="([^"]+)"/g)].map((m) => m[1]);
    for (const i of imgs) assert.equal(i, '/media/mark.svg', p.url + ' only the logo, no stock photos');
  }
  const css = fs.readFileSync(path.join(ROOT, 'comercial/pages.css'), 'utf8');
  assert.doesNotMatch(css, /@import|url\(\s*["']?https?:/i, 'stylesheet loads nothing from outside');
});

test('every page is in the sitemap once', () => {
  const sm = fs.readFileSync(path.join(ROOT, 'sitemap.xml'), 'utf8');
  const locs = [...sm.matchAll(/<loc>([^<]+)<\/loc>/g)].map((m) => m[1]);
  assert.equal(new Set(locs).size, locs.length, 'no duplicate sitemap entries');
  for (const p of PAGES) assert.ok(locs.includes(SITE + p.url), 'sitemap has ' + p.url);
  for (const l of locs) {
    const local = l.replace(SITE, '');
    assert.ok(fs.existsSync(path.join(ROOT, local, 'index.html')), 'sitemap entry exists on disk: ' + l);
  }
  assert.match(sm, /^<\?xml version="1.0" encoding="UTF-8"\?>\n<urlset xmlns="http:\/\/www.sitemaps.org\/schemas\/sitemap\/0.9">[\s\S]*<\/urlset>\n?$/);
});

test('brand rules: identity, positioning, tagline and the fictitious-name footer line', () => {
  const brand = {
    en: ['WE CLEAN IT ALL — Commercial Robotic Cleaning & Facility Automation',
      'One accountable provider. Advanced robotics, human oversight, and managed facility solutions.',
      'Intelligent cleaning. Elevated service.', 'equipment providers', 'We do not make robots'],
    es: ['WE CLEAN IT ALL — Limpieza Comercial Robótica y Automatización de Instalaciones',
      'Un solo proveedor responsable.', 'proveedores de equipos', 'No fabricamos robots'],
  };
  for (const p of PAGES) {
    const t = visibleText(read(p.url));
    for (const s of brand[p.lang]) assert.ok(t.includes(s), p.url + ' says: ' + s);
    assert.ok(t.includes('WE CLEAN IT ALL is a registered fictitious name of RDCM NATION, INC. · Sunrise, Florida'), p.url + ' footer ownership line');
  }
});

test('schools and government pages say requirements are confirmed per contract, not met', () => {
  for (const p of PAGES.filter((x) => x.slug === 'schools' || x.slug === 'government')) {
    const t = visibleText(read(p.url));
    assert.ok(p.lang === 'en' ? t.includes('Requirements are confirmed per contract') : t.includes('Los requisitos se confirman en cada contrato'), p.url);
    assert.ok(p.lang === 'en' ? t.includes('does not say that any particular requirement is already met') : t.includes('no afirma que ya se cumpla ningún requisito'), p.url);
  }
});

test('no claims the business cannot back up (FTC): no superlatives, credentials, prices, clients or ratings', () => {
  const banned = [
    /guarantee/i, /\bcertifi/i, /\blicen[sc]/i, /\binsured\b/i, /\bbonded\b/i, /#\s?1\b/, /\bnumber one\b/i, /\bbest\b/i,
    /\btop[- ]rated\b/i, /\baward/i, /\bleading\b/i, /\bworld[- ]class\b/i, /\bcheapest\b/i, /\b100\s?%/, /\bsave \d/i,
    /testimonial/i, /\breviews\b/i, /\b\d(\.\d)?[- ]?stars?\b/i, /\breseñas\b/i, /\brated\b/i, /\bclients include\b/i, /\btrusted by\b/i,
    /\byears? (of experience|in business)\b/i, /\bsince (19|20)\d\d\b/i, /\$\s?\d/, /\bprice/i, /\bquote/i, /\bfree\b/i,
    /\bpartner/i, /\bour (robots|fleet|machines)\b/i, /\bwe (own|build|manufacture)\b/i, /\bcartoon\b/i,
    /garantiz/i, /\bcertificad/i, /\blicencia/i, /\basegurad/i, /\bel mejor\b/i, /\blos mejores\b/i, /\bnúmero 1\b/i,
    /\bsocio/i, /\baños de experiencia\b/i, /\bprecio/i, /\bcotizaci/i, /\bgratis\b/i, /\bnuestros robots\b/i, /\bclientes como\b/i,
  ];
  for (const p of PAGES) {
    const t = allText(read(p.url));
    for (const re of banned) assert.doesNotMatch(t, re, p.url + ' must not say ' + re);
  }
});

test('no 12-hour clock anywhere on the pages (24-hour rule)', () => {
  for (const p of PAGES) assert.doesNotMatch(allText(read(p.url)), /\b\d{1,2}(:\d\d)?\s?(am|pm|a\.\s?m\.|p\.\s?m\.)(?![a-z])/i, p.url);
});

test('contact uses only the existing phone and email; no new form or database', () => {
  for (const p of PAGES) {
    const h = read(p.url);
    for (const m of h.matchAll(/href="(tel:[^"]+)"/g)) assert.equal(m[1], 'tel:+19543209303', p.url);
    const mails = [...h.matchAll(/href="mailto:([^"?]+)/g)].map((m) => m[1]);
    assert.ok(mails.length >= 2, p.url + ' has the site assessment email link');
    for (const m of mails) assert.equal(m, 'wecleanitallfl@gmail.com', p.url);
    assert.doesNotMatch(h, /supabase|fetch\(|XMLHttpRequest/i, p.url);
  }
});

test('internal links and in-page anchors all resolve', () => {
  const ids = (h) => new Set([...h.matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]));
  const files = [...PAGES.map((p) => p.url), '/comercial/', '/'];
  for (const u of files) {
    const h = u === '/' ? fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8') : read(u);
    const own = ids(h);
    for (const m of h.matchAll(/\shref="([^"]+)"/g)) {
      let href = m[1].replace(/&amp;/g, '&');
      if (href.startsWith(SITE)) href = href.slice(SITE.length);
      if (/^(tel:|mailto:|sms:|https?:)/.test(href)) continue;
      if (href.startsWith('#')) { if (href.length > 1) assert.ok(own.has(href.slice(1)), u + ' anchor ' + href); continue; }
      const clean = href.split(/[?#]/)[0];
      const target = path.join(ROOT, clean);
      const ok = clean.endsWith('/') ? fs.existsSync(path.join(target, 'index.html')) : fs.existsSync(target);
      assert.ok(ok, u + ' links to a file that exists: ' + href);
    }
  }
});

test('the commercial page and the home page fallback link to the new pages', () => {
  const com = fs.readFileSync(path.join(ROOT, 'comercial/index.html'), 'utf8');
  const home = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const noscript = (home.match(/<noscript>[\s\S]*?<\/noscript>/) || [''])[0];
  for (const s of SLUGS) {
    assert.ok(com.includes(`href="/${s}/"`), 'commercial page links /' + s + '/');
    assert.ok(noscript.includes(`href="/${s}/"`), 'home page noscript links /' + s + '/');
  }
  for (const p of PAGES) {
    const other = p.lang === 'en' ? `/${p.slug}/es/` : `/${p.slug}/`;
    assert.ok(read(p.url).includes(`href="${other}"`), p.url + ' links to its other language');
  }
});
