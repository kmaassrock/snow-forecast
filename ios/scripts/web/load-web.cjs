// Loads the web app's sources in one vm context with a stub DOM and a fixed clock, and returns named functions.
const vm = require('vm'), fs = require('fs'), path = require('path');
module.exports = function loadWeb(dir, nowISO, { storage = {} } = {}) {
  const fixed = Date.parse(nowISO);
  class FakeDate extends Date { constructor(...a) { if (a.length) super(...a); else super(fixed); } static now() { return fixed; } }
  const stub = () => new Proxy(function () {}, {
    get: (t, k) => k === Symbol.toPrimitive ? () => '' : k === Symbol.iterator ? function* () {} : k === 'dataset' ? (t.ds ||= {}) : k === 'length' ? 0
      : k === 'then' ? undefined : k === 'forEach' ? () => {} : k === 'content' ? '' : (t[k] ??= stub()),
    set: (t, k, v) => { t[k] = v; return true; }, apply: () => stub(), construct: () => stub(),
  });
  const els = {}, el = (id) => (els[id] ||= stub());
  const mem = new Map(Object.entries(storage));
  const localStorage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) };
  const doc = { getElementById: el, querySelector: () => null, querySelectorAll: () => [], addEventListener() {}, createElement: stub, documentElement: stub(), body: stub(), head: stub(), hidden: false, visibilityState: 'visible' };
  const ctx = { console: { log() {}, warn() {}, error: console.error }, Date: FakeDate, Intl, URL, URLSearchParams, AbortSignal, AbortController, document: doc, localStorage, navigator: { onLine: true },
    location: { hash: '', origin: 'https://example.org', pathname: '/', href: 'https://example.org/' }, history: { replaceState() {}, pushState() {}, state: null },
    fetch: () => new Promise(() => {}), setTimeout: () => 0, setInterval: () => 0, clearTimeout() {}, clearInterval() {}, requestAnimationFrame() {}, cancelAnimationFrame() {},
    matchMedia: () => ({ matches: false, addEventListener() {} }), getComputedStyle: () => stub(), addEventListener() {}, scrollTo() {}, innerWidth: 390, Node: {}, DOMParser: stub(), alert() {}, confirm: () => true, prompt() {} };
  ctx.window = ctx; ctx.self = ctx; vm.createContext(ctx);
  const files = ['resorts.js', 'cams.js', 'passes.js', 'report-links.js', 'alert-topics.js', 'core.js', 'history.js', 'nws.js', 'app.js'];
  const src = files.map((f) => fs.readFileSync(path.join(dir, f), 'utf8')).join('\n;\n');
  vm.runInContext(src, ctx, { filename: 'web.js' });
  return { get: (expr) => vm.runInContext(`(${expr})`, ctx), els, mem };
};
