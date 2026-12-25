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

const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

// A report's time from a pattern with named groups: month (a name or number), day, and optionally
// year, hour, minute and ap (am/pm). With no year on the page, the latest one not in the future.
function reportTime(text, re, tz) {
  const g = text.match(re)?.groups;
  if (!g) return null;
  const month = /^\d+$/.test(g.month) ? +g.month : MONTHS.indexOf(g.month.slice(0, 3).toLowerCase()) + 1;
  if (!month) return null;
  const hour = g.hour ? (+g.hour % 12) + (/p/i.test(g.ap) ? 12 : 0) : 0;
  const two = (n) => String(n).padStart(2, '0');
  const at = (year) => localToMs(`${year}-${two(month)}-${two(g.day)} ${two(hour)}:${two(g.minute || 0)}`, tz);
  if (g.year) return at(g.year.length === 2 ? `20${g.year}` : g.year);
  const year = new Date().getUTCFullYear();
  return at(year) > Date.now() + 24 * 3600e3 ? at(year - 1) : at(year);
}

// The report with its time. More than 30 hours old (or undated), it says nothing about the last
// 24 hours, so only the season total and depths are kept.
function dated(reportedAt, { new24 = null, new48 = null, new72 = null, ...rest }) {
  const fresh = reportedAt != null && Date.now() - reportedAt < 30 * 3600e3;
  return {
    ...(fresh ? { new24, new48, new72 } : { new24: null, new48: null, new72: null }),
    ...rest,
    reportedAt: reportedAt != null ? new Date(reportedAt).toISOString() : null,
  };
}

const cmToIn = (cm) => cm == null ? null : Math.round(cm / 2.54);
const newCmToIn = (cm) => cm == null ? null : Math.round(cm / 2.54 * 10) / 10; // new snow, to a tenth

// For a page that gives only the report's day: the day decides whether the report is current, but
// the site isn't told a time the resort never gave.
const dayOnly = (report) => ({ ...report, reportedAt: null });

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

// Discovery and Lost Trail publish the same table.
const skiReport = (url, time) => ({
  url,
  parse(text) {
    return dated(reportTime(text, time, 'America/Denver'), {
      new24: num(text, /New Snow, 24 hours ([\d.]+)/i),
      new48: num(text, /New Snow, 48 hours ([\d.]+)/i),
      new72: num(text, /New Snow, 72 hours ([\d.]+)/i),
      season: num(text, /(?:Snowfall, YTD|Season Snowfall) ([\d.]+)/i),
      baseDepth: num(text, /Snow Depth - Bottom ([\d.]+)/i),
      summitDepth: num(text, /Snow Depth - Top ([\d.]+)/i),
      depthSrc: 'resort · base area',
    });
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
  // The resorts below had nothing against automated reading in their robots.txt or on their
  // policy pages when checked on 2026-12-23. depthSrc says where baseDepth is measured when it
  // isn't mid-mountain.
  'loveland-basin': {
    url: 'https://skiloveland.com/snow-report/',
    parse(text) {
      const at = reportTime(text, /(?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M) REPORT \S+ (?<month>[A-Z]+) (?<day>\d+),? (?<year>\d{4})/i, 'America/Denver');
      return dated(at, {
        new24: num(text, /([\d.]+)" 24 HOUR/i),
        new48: num(text, /([\d.]+)" 48 HOUR/i),
        new72: num(text, /([\d.]+)" 72 HOUR/i),
        season: num(text, /([\d.]+)" TOTAL/i),
      });
    },
  },
  'bogus-basin': {
    url: 'https://bogusbasin.org/your-mountain/conditions-webcams/',
    parse(text) {
      const t = text.match(/Snow Totals Season Total.*?Last update: .*?(?:AM|PM)/i)?.[0] || '';
      const at = reportTime(t, /Last update: (?<month>[A-Z]+) (?<day>\d+)\w*, (?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M)/i, 'America/Boise');
      return dated(at, {
        new24: num(t, /24H ([\d.]+)/i),
        new48: num(t, /48H ([\d.]+)/i),
        season: num(t, /Season Total ([\d.]+)/i),
        baseDepth: num(t, /Total Depth ([\d.]+)/i),
        depthSrc: 'resort report',
      });
    },
  },
  'brundage-mountain': {
    url: 'https://brundage.com/',
    // Also reports Lakeview (7,400 ft); these are the base area's (6,050 ft).
    parse(text) {
      const at = reportTime(text, /Last Updated (?<month>\d+)\/(?<day>\d+)\/(?<year>\d+) (?<hour>\d+):(?<minute>\d\d) ?(?<ap>[AP]M)/i, 'America/Boise');
      const base = text.match(/Base \(6,050.*?Lakeview \(/)?.[0] || '';
      return dated(at, {
        new24: num(base, /24 Hours: ([\d.]+)/i),
        new48: num(base, /48 Hours: ([\d.]+)/i),
        new72: num(base, /72 Hours: ([\d.]+)/i),
        season: num(text, /Total Season Snowfall \(Base\): ([\d.]+)/i),
        baseDepth: num(text, /Snow Depths Base: ([\d.]+)/i),
        summitDepth: num(text, /Snow Depths .{0,60}?Summit: ([\d.]+)/i),
        depthSrc: 'resort · base area',
      });
    },
  },
  discovery: skiReport('https://www.skidiscovery.com/snow-report/', /Updated: (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) at (?<hour>\d+):(?<minute>\d\d) (?<ap>[ap]m)/i),
  'lost-trail': skiReport('https://losttrail.com/snow-report/', /Snow Report for (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) (?<hour>\d+):(?<minute>\d\d) (?<ap>[ap]m)/i),
  bluewood: {
    url: 'https://bluewood.com/conditions',
    parse(text) {
      const at = reportTime(text, /Last updated (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) \((?<hour>\d+):(?<minute>\d\d) (?<ap>[ap])\.?m/i, 'America/Los_Angeles');
      const base = text.match(/Base report 24-hour.*?Summit report/i)?.[0] || '';
      return dated(at, {
        new24: num(base, /24-hour snow ([\d.]+) in/i),
        new48: num(base, /48-hour snow ([\d.]+) in/i),
        baseDepth: num(base, /Snow depth ([\d.]+) in/i),
        summitDepth: num(text, /Summit report 24-hour.*?Snow depth ([\d.]+) in/i),
        depthSrc: 'resort · base area',
      });
    },
  },
  'dodge-ridge': {
    url: 'https://dodgeridge.com/snow-report/',
    parse(text) {
      // The page gives the report's date but no time, so the date only decides whether it's current.
      const t = text.match(/Snowfall Totals 24 hrs.{0,200}/i)?.[0] || '';
      const at = reportTime(t, /(?<month>[A-Z]{3,}) (?<day>\d+): Today/i, 'America/Los_Angeles');
      return {
        ...dated(at, { new24: num(t, /24 hrs ([\d.]+)/i), new72: num(t, /72 hrs ([\d.]+)/i), season: num(t, /Season Total ([\d.]+)/i) }),
        reportedAt: null,
      };
    },
  },
  'monarch-mountain': {
    url: 'https://skimonarch.com/conditions/',
    parse(text) {
      const at = reportTime(text, /Last Updated: (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) - (?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M)/i, 'America/Denver');
      // Six numbers, then their six labels.
      const v = text.match(/Snow Report ([\d.]+)" ([\d.]+)" ([\d.]+)" ([\d.]+)" ([\d.]+)" ([\d.]+)" Overnight 24 hours 48 hours 7 days Base Season total/i)?.slice(1).map(Number) || [];
      return dated(at, { new24: v[1], new48: v[2], baseDepth: v[4], season: v[5], depthSrc: 'resort report' });
    },
  },
  telluride: {
    url: 'https://tellurideskiresort.com/snow-report/',
    // "Last Updated" is the moment the page was opened, not when the resort reported, so no time is kept.
    parse(text) {
      const at = reportTime(text, /Last Updated: (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) at (?<hour>\d+):(?<minute>\d\d) ?(?<ap>[ap]m)/i, 'America/Denver');
      return dayOnly(dated(at, {
        new24: num(text, /Last 24 hours ([\d.]+)/i),
        new48: num(text, /Last 48 hours ([\d.]+)/i),
        season: num(text, /Season total ([\d.]+)/i),
        baseDepth: num(text, /Snow depth ([\d.]+)/i),
        depthSrc: 'resort report',
      }));
    },
  },
  'mt-spokane': {
    url: 'https://www.mtspokane.com/conditions',
    parse(text) {
      const at = reportTime(text, /day, (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4})\. (?<hour>\d+)(?::(?<minute>\d\d))? ?(?<ap>[ap]m)/i, 'America/Los_Angeles');
      return dated(at, {
        new24: num(text, /New Snow in Last 24 Hours ([\d.]+)/i),
        new48: num(text, /New Snow in Last 48 Hours ([\d.]+)/i),
        baseDepth: num(text, /Base Depth ([\d.]+)/i),
        summitDepth: num(text, /Summit Depth ([\d.]+)/i),
        depthSrc: 'resort · base area',
      });
    },
  },
  tamarack: {
    url: 'https://tamarackidaho.com/the-mountain/snow-report',
    // New snow and depth at mid-mountain; the season total is at 7,700 ft.
    parse(text) {
      const at = reportTime(text, /Last update: (?<day>\d+) (?<month>[A-Z]+) (?<year>\d{4}) at (?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M)/i, 'America/Boise');
      return dated(at, {
        new24: num(text, /([\d.]+)" 24 HRS Mid/i),
        new48: num(text, /([\d.]+)" 48 HRS Mid/i),
        season: num(text, /([\d.]+)" Total Season Snowfall/i),
        baseDepth: num(text, /([\d.]+)" Mid Base Depth/i),
        summitDepth: num(text, /([\d.]+)" Summit Base Depth/i),
      });
    },
  },
  'red-river': {
    url: 'https://www.redriverskiarea.com/winter/winter-mountain/snow-report/',
    // The depth is a range, such as 14 - 20"; this keeps the low end.
    parse(text) {
      const at = reportTime(text, /Updated (?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M), (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4})/i, 'America/Denver');
      return dated(at, {
        new24: num(text, /Last 24 Hours ([\d.]+)/i),
        new72: num(text, /Last 72 Hours ([\d.]+)/i),
        season: num(text, /Season Total ([\d.]+)/i),
        baseDepth: num(text, /Base Depth ([\d.]+)/i),
        depthSrc: 'resort · low end of range',
      });
    },
  },
  whitefish: {
    url: 'https://skiwhitefish.com/snowreport/',
    // Summit numbers: the base area's has no season total or depth.
    parse(text) {
      const at = reportTime(text, /day, (?<month>[A-Z]{3,})\.? (?<day>\d+), (?<year>\d{4})/i, 'America/Denver');
      const top = text.match(/Summit 6,817 feet.*?Base Area/i)?.[0] || '';
      return dayOnly(dated(at, {
        new24: num(top, /Past 24 Hours ([\d.]+)/i),
        season: num(top, /Season to Date ([\d.]+)/i),
        baseDepth: num(top, /Settled Base ([\d.]+)/i),
        depthSrc: 'resort · summit',
      }));
    },
  },
  'mt-baker': {
    url: 'https://www.mtbaker.us/snow-report/',
    parse(text) {
      const at = reportTime(text, /Snow Report (?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) Last Updated (?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M)/i, 'America/Los_Angeles');
      return dated(at, {
        new24: num(text, /NEW SNOW ([\d.]+) &Prime; [\d.]+ cm 24 HR/i),
        new48: num(text, /24 HR ([\d.]+) &Prime; [\d.]+ cm 48 HR/i),
        baseDepth: num(text, /SNOWBASE HEATHER MEADOWS ([\d.]+)/i),
        summitDepth: num(text, /([\d.]+) &Prime; [\d.]+ cm PAN DOME/i),
        depthSrc: 'resort · Heather Meadows',
      });
    },
  },
  'mt-hood-skibowl': {
    url: 'https://skibowl.com/winter-condition-and-lift-status/',
    // Measured at Midway, by the resort's own note.
    parse(text) {
      const at = reportTime(text, /report updated (?<month>[A-Z]+) (?<day>\d+) at (?<hour>\d+):(?<minute>\d\d) (?<ap>[ap]m)/i, 'America/Los_Angeles');
      return dated(at, {
        new24: num(text, /New Snow \(Last 24 Hours\) ([\d.]+)/i),
        new48: num(text, /New Snow \(Last 48 Hours\) ([\d.]+)/i),
        season: num(text, /Year to Date Snow ([\d.]+)/i),
        baseDepth: num(text, /Snow Depth ([\d.]+)/i),
      });
    },
  },
  timberline: {
    url: 'https://timberlinelodge.com/',
    // Undated, so the 24-hour total is left out: it could be from any day.
    parse(text) {
      const t = text.match(/CONDITIONS [\d.]+ &rdquo; 24HR.{0,60}/i)?.[0] || '';
      return dated(null, { season: num(t, /([\d.]+) &rdquo; Total/i), baseDepth: num(t, /([\d.]+) &rdquo; Depth/i), depthSrc: 'resort report' });
    },
  },
  alyeska: {
    url: 'https://www.alyeskaresort.com/mountain-report-winter/',
    // The 24-hour and season totals are from the top (Glacier Bowl Express).
    parse(text) {
      const at = reportTime(text, /(?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) Mountain Report Snow Totals/i, 'America/Anchorage');
      const t = text.match(/Past 24 Hours Season Total ([\d.]+)" Top of GBX ([\d.]+)" Top of GBX/i);
      const depth = text.match(/\*Snow Depth ([\d.]+)" ([\d.]+)" ([\d.]+)" Base Middle Top/i);
      return dayOnly(dated(at, {
        new24: t ? +t[1] : null,
        season: t ? +t[2] : null,
        baseDepth: depth ? +depth[2] : null,
        summitDepth: depth ? +depth[3] : null,
      }));
    },
  },
  panorama: {
    url: 'https://www.panoramaresort.com/panorama-today/daily-snow-report',
    parse(text) {
      const at = reportTime(text, /Last published (?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M) (?<day>\d+) (?<month>[A-Z]+),? (?<year>\d{4})/i, 'America/Edmonton');
      return dated(at, {
        new24: newCmToIn(num(text, /([\d.]+) cm 24 Hours/i)),
        new48: newCmToIn(num(text, /([\d.]+) cm 48 Hours/i)),
        season: cmToIn(num(text, /([\d.]+) cm Season/i)),
        baseDepth: cmToIn(num(text, /Snow Depth ([\d.]+) cm Village/i)),
        summitDepth: cmToIn(num(text, /([\d.]+) cm Summit/i)),
        depthSrc: 'resort · village',
      });
    },
  },
  'lake-louise': {
    url: 'https://www.skilouise.com/snow-conditions/',
    parse(text) {
      const mid = text.match(/Mid Mountain Snowfall.*?This Season/i)?.[0] || '';
      const at = reportTime(mid, /(?<month>[A-Z]+) (?<day>\d+), (?<year>\d{4}) \| (?<hour>\d+):(?<minute>\d\d) (?<ap>[ap]m)/i, 'America/Edmonton');
      return dated(at, {
        new24: newCmToIn(num(mid, /([\d.]+) cm [\d.]+ in Last 24 Hours/i)),
        new48: newCmToIn(num(mid, /([\d.]+) cm [\d.]+ in Last 48 Hours/i)),
        season: cmToIn(num(mid, /([\d.]+) cm [\d.]+ in This Season/i)),
        baseDepth: cmToIn(num(mid, /([\d.]+) cm [\d.]+ in Base/i)),
      });
    },
  },
  'sun-peaks': {
    url: 'https://www.sunpeaksresort.com/ski-ride/weather-conditions-cams/weather-snow-report',
    parse(text) {
      const t = text.match(/Snow Conditions Updated.*?Alpine/i)?.[0] || '';
      const at = reportTime(t, /Updated (?<month>[A-Z]+) (?<day>\d+)\w* at (?<hour>\d+):(?<minute>\d\d)(?<ap>[ap]m)/i, 'America/Vancouver');
      return dated(at, {
        new24: newCmToIn(num(t, /New Snow \* .*?24 Hr ([\d.]+) cm/i)),
        new48: newCmToIn(num(t, /New Snow \* .*?48 Hr ([\d.]+) cm/i)),
        baseDepth: cmToIn(num(t, /Mid Mountain ([\d.]+) cm/i)),
      });
    },
  },
  'sunshine-village': {
    url: 'https://www.skibanff.com/the-mountain/mountain-report/current-conditions',
    // Reported in cm. The page has no 24-hour total, so that stays with the snow station.
    parse(text) {
      const at = reportTime(text, /Current Conditions Updated: \w+, (?<month>[A-Z]+) (?<day>\d+)\w*, (?<year>\d{4}) (?<hour>\d+):(?<minute>\d\d) (?<ap>[AP]M)/i, 'America/Edmonton');
      const mid = text.match(/Mid Mountain Snow Report.{0,200}/i)?.[0] || '';
      return dated(at, {
        season: cmToIn(num(mid, /Cumulative ([\d.]+) cm/i)),
        baseDepth: cmToIn(num(mid, /Settled Base ([\d.]+) cm/i)),
      });
    },
  },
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
