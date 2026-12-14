#!/usr/bin/env node
// Reads official snow reports from resort websites that allow automated access
// and writes data/reports.json. Runs on each deploy (every 3 hours). Resorts not
// listed here fall back to the nearest snow station on the site.
//
//   node scripts/reports.cjs
//
// Only add sites whose robots.txt allows it, and never work around bot blocking
// (Purgatory's site, for example, blocks automated requests). Sites whose terms
// forbid bots or scraping (Alterra's resorts, for example) stay off this list.

const fs = require('fs');
const path = require('path');

const pageText = (html) => html
  .replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g, ' ')
  .replace(/<[^>]+>/g, ' ')
  .replace(/&nbsp;|&amp;nbsp;/g, ' ')
  .replace(/\s+/g, ' ');

const num = (text, re) => { const m = text.match(re); return m ? +m[1] : null; };

// Local "YYYY-MM-DD HH:MM:SS" in a time zone -> epoch ms.
function localToMs(str, tz) {
  const m = str?.match(/(\d{4})-(\d\d)-(\d\d)[ T](\d\d):(\d\d)/);
  if (!m) return null;
  const asUtc = Date.UTC(+m[1], m[2] - 1, +m[3], +m[4], +m[5]);
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-US', {
    timeZone: tz, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit',
  }).formatToParts(asUtc).map((p) => [p.type, +p.value]));
  const shown = Date.UTC(parts.year, parts.month - 1, parts.day, parts.hour, parts.minute);
  return asUtc - (shown - asUtc);
}

// Powdr resorts publish a plain-text copy of their daily snow report for automated
// readers ("For AI Agents crawling this page ..." on each resort's home page), and
// their robots.txt allows it. Killington and Pico are Powdr too, but their robots.txt
// disallows these pages, so they stay off.
const powdr = (host, site, tz) => ({
  url: `https://${host}/api/v1/dor/agent-friendly/snow-reports`,
  source: site,
  plain: true,
  parse(text) {
    const reportedAt = localToMs(text.match(/Published Date:\s*([\d-]+ [\d:]+)/i)?.[1], tz);
    // A report more than 30 hours old says nothing about the last 24 hours.
    const fresh = reportedAt != null && Date.now() - reportedAt < 30 * 3600e3;
    return {
      new24: fresh ? num(text, /24 Hour Total:\s*([\d.]+)/i) : null,
      new48: fresh ? num(text, /48 Hour Total:\s*([\d.]+)/i) : null,
      new72: fresh ? num(text, /72 Hour Total:\s*([\d.]+)/i) : null,
      overnight: fresh ? num(text, /Overnight snow amount:\s*([\d.]+)/i) : null,
      season: num(text, /Season Total:\s*([\d.]+)/i),
      baseDepth: num(text, /Base Depth:\s*([\d.]+)/i),
      reportedAt: reportedAt != null ? new Date(reportedAt).toISOString() : null,
    };
  },
});

const PARSERS = {
  'wolf-creek': {
    url: 'https://wolfcreekski.com/',
    parse(text) {
      return {
        new24: num(text, /([\d.]+) " 24 HOURS/i),
        new48: num(text, /([\d.]+) " 48 HOURS/i),
        new72: num(text, /([\d.]+) " 72 HOURS/i),
        stormTotal: num(text, /([\d.]+) " STORM TOTAL/i),
        season: num(text, /([\d.]+) " SEASON/i),
        baseDepth: num(text, /([\d.]+) " midway depth/i),
        summitDepth: num(text, /([\d.]+) " summit depth/i),
        pctOpen: num(text, /([\d.]+) % Open/i),
        liftsOpen: num(text, /(\d+) lifts open/i),
      };
    },
  },
  snowbird: powdr('api.snowbird.com', 'https://www.snowbird.com/', 'America/Denver'),
  'copper-mountain': powdr('api.coppercolorado.com', 'https://www.coppercolorado.com/', 'America/Denver'),
  eldora: powdr('api.eldora.com', 'https://www.eldora.com/', 'America/Denver'),
  'mt-bachelor': powdr('api.mtbachelor.com', 'https://www.mtbachelor.com/', 'America/Los_Angeles'),
};

(async () => {
  const out = { generated: new Date().toISOString(), resorts: {} };
  for (const [id, p] of Object.entries(PARSERS)) {
    try {
      const r = await fetch(p.url, { headers: { 'User-Agent': 'snow-forecast (personal; github.com/kmaassrock/snow-forecast)' } });
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      const body = await r.text();
      const report = p.parse(p.plain ? body : pageText(body));
      if (report.new24 == null && report.season == null) throw new Error('report not found on page');
      out.resorts[id] = { ...report, source: p.source || p.url, fetchedAt: out.generated };
      console.log(id, JSON.stringify(report));
    } catch (e) {
      console.error(`${id}: ${e.message}`);
    }
  }
  const file = path.join(__dirname, '..', 'data', 'reports.json');
  fs.writeFileSync(file, JSON.stringify(out, null, 2) + '\n');
  console.log(`Wrote ${file}`);
})();
