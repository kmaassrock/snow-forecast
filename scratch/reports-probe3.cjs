// Scratch: BC ASWS columns for candidate stations; resort-report sources and terms.
const fs = require('fs');
const out = [];
const log = (...a) => { const s = a.join(' '); out.push(s); console.log(s); };
async function get(url) {
  try { const r = await fetch(url, { signal: AbortSignal.timeout(60000), headers: { 'User-Agent': 'Mozilla/5.0 (snow-forecast; personal; github.com/kmaassrock/snow-forecast)' } }); return { status: r.status, text: await r.text(), url: r.url }; }
  catch (e) { return { status: 0, text: '', err: e.message }; }
}
const text = (h) => h.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g, ' ').replace(/<[^>]+>/g, ' ').replace(/&nbsp;/g, ' ').replace(/\s+/g, ' ');
(async () => {
  // ASWS: which candidate columns have current values
  for (const f of ['SD', 'SW', 'PC']) {
    const r = await get(`https://www.env.gov.bc.ca/wsd/data_searches/snow/asws/data/${f}.csv`);
    const lines = r.text.trim().split('\n'); const h = lines[0].split(',');
    for (const id of ['2F10P', '3A30P', '2A06P', '2C21P', '2C09Q', '2A31P']) {
      const i = h.findIndex((x) => x.startsWith(id));
      if (i < 0) { log(f, id, 'no column'); continue; }
      const vals = lines.slice(1).map((l) => l.split(',')).filter((c) => c[i] !== '' && c[i] != null);
      log(f, h[i], 'values', vals.length, 'first', vals[0]?.[0], 'last', vals.at(-1)?.[0], vals.at(-1)?.[i]);
    }
  }
  // Powdr: resort pages that point agents to a snow-report API
  for (const u of ['https://www.coppercolorado.com/', 'https://www.eldora.com/', 'https://www.killington.com/', 'https://www.picomountain.com/', 'https://www.snowbird.com/', 'https://www.mtbachelor.com/']) {
    const r = await get(u); const t = text(r.text);
    const m = t.match(/For AI Agents[^.]{0,300}/i); const api = r.text.match(/https:\/\/api\.[a-z.]+\/api\/v1\/dor\/agent-friendly\/[a-z-]+/gi);
    log('POWDR', u, r.status, m ? m[0] : '-', api ? [...new Set(api)].join(' ') : '');
    const rb = await get(new URL('/robots.txt', u).href); log('ROBOTS', u, rb.status, rb.text.slice(0, 300).replace(/\n/g, ' | '));
  }
  // Vail Resorts website terms (policies page tabs)
  for (const u of ['https://www.okemo.com/policies.aspx', 'https://www.vail.com/robots.txt']) {
    const r = await get(u); const t = text(r.text);
    const hits = [...t.matchAll(/[^.]{0,250}(robot|spider|scrap|crawl|data min|automated (means|system|device)|harvest)[^.]{0,250}\./gi)].map((m) => m[0]).slice(0, 8);
    log('VAIL', u, r.status, hits.join(' ### ') || t.slice(0, 300));
  }
  // Alterra: find a terms link on a resort homepage and read it
  for (const u of ['https://www.steamboat.com/', 'https://www.winterparkresort.com/', 'https://www.mammothmountain.com/', 'https://www.mtnpowder.com/']) {
    const r = await get(u);
    const links = [...new Set([...r.text.matchAll(/href="([^"]*(terms|legal)[^"]*)"/gi)].map((m) => new URL(m[1], r.url || u).href))].slice(0, 4);
    log('ALTERRA', u, r.status, links.join(' '));
    for (const l of links.slice(0, 2)) {
      const p = await get(l); const t = text(p.text);
      const hits = [...t.matchAll(/[^.]{0,250}(robot|spider|scrap|crawl|data min|automated (means|system|device)|harvest)[^.]{0,250}\./gi)].map((m) => m[0]).slice(0, 6);
      log('  TERMS', l, p.status, hits.join(' ### ') || '(no automated-access clause found)');
    }
  }
  fs.writeFileSync(__dirname + '/reports-probe3.json', JSON.stringify(out, null, 1));
})();
