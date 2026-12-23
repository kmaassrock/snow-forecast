// National Weather Service forecaster notes (the Area Forecast Discussion) for US mountains,
// on the Daily tab, with the first key message on Summary. Loaded before app.js; the functions here only run once app.js has set up
// state, $, resort(), store and ago(). The parser and renderer at the top need none of those,
// so scripts and tests can use them in node.

const NWS_API = 'https://api.weather.gov';
const NWS_FRESH_MS = 30 * 60e3; // reuse an office's discussion this long before asking again
const NWS_TIMEOUT_MS = 12e3;
const NWS_KEEP_OFFICES = 3; // discussions kept on the device (for offline), newest first
const NWS_NON_US = new Set(['BC', 'AB', 'QC']);

// Sections that aren't about the mountain weather.
const NWS_SKIP = /^(AVIATION|MARINE|FIRE WEATHER|HYDROLOGY|CLIMATE|TIDES|COASTAL|BEACH|RIP CURRENT|AIR QUALITY|PRELIMINARY POINT|EQUIPMENT|SPACE WEATHER)/;
// The one shown open: the first of these the office wrote.
const NWS_LEAD = ['KEY MESSAGES', 'SYNOPSIS', 'DISCUSSION', 'SHORT TERM'];

const nwsAfdUrl = (cwa) => `https://forecast.weather.gov/product.php?site=${cwa}&issuedby=${cwa}&product=AFD&format=txt&version=1&glossary=0`;

// "SHORT TERM" -> "Short term"
const nwsSentence = (s) => s.charAt(0) + s.slice(1).toLowerCase();

// A section's lines -> blocks: { p }, { ul: [items] }, { pre }, { head } (a "...Headline..." line).
function nwsBlocks(lines) {
  const out = [];
  const chunks = [];
  let cur = [];
  for (const l of lines) {
    if (l.trim()) cur.push(l);
    else if (cur.length) { chunks.push(cur); cur = []; }
  }
  if (cur.length) chunks.push(cur);
  for (const ch of chunks) {
    // Tables (columns lined up with runs of spaces) keep their line breaks.
    if (ch.length >= 2 && ch.filter((l) => /\S {3,}\S/.test(l.trim())).length >= 2) { out.push({ pre: ch.join('\n') }); continue; }
    let para = null, list = null, item = null;
    const flushPara = () => {
      if (!para) return;
      const t = para.join(' ');
      out.push(/^\.\.\..+\.\.\.$/.test(t) ? { head: t.replace(/^\.\.\.|\.\.\.$/g, '').trim() } : { p: t });
      para = null;
    };
    const flushList = () => { if (list) { out.push({ ul: list.map((i) => i.join(' ')) }); list = null; item = null; } };
    for (const raw of ch) {
      const l = raw.trim();
      const bullet = /^[-*]\s+(.*)$/.exec(l);
      if (bullet) { flushPara(); list ||= []; item = [bullet[1]]; list.push(item); }
      else if (item) item.push(l); // wrapped line of a list item
      else { flushList(); (para ||= []).push(l); }
    }
    flushPara();
    flushList();
  }
  // Key messages are list items with blank lines between them: one list, not several.
  return out.reduce((acc, b) => {
    const last = acc[acc.length - 1];
    if (b.ul && last?.ul) last.ul.push(...b.ul); else acc.push(b);
    return acc;
  }, []);
}

// productText -> { office: 'Grand Junction', officeLine: 'Grand Junction CO', issuedLine, sections: [...], watches: [lines] | null }
// Each section: { key: 'SHORT TERM', title: 'Short term', sub: 'Tonight through Thursday', issued, blocks }.
// Headings look like .KEY MESSAGES..., .SHORT TERM /Tonight through Thursday/...,
// .KEY MESSAGES, Issued 1222 PM MST Tue Dec 22 2026... (Salt Lake City) or (older) .LONG TERM (After 12Z Wed)...text
function parseAfd(text) {
  const lines = String(text || '').replace(/\r/g, '').split('\n').map((l) => l.replace(/\s+$/, ''));
  const res = { office: '', officeLine: '', issuedLine: '', sections: [], watches: null };
  let sec = null;
  const close = () => { if (sec) { res.sections.push(sec); sec = null; } };
  for (const l of lines) {
    if (l.trim() === '$$') { close(); break; } // the rest is the forecasters' initials
    const h = /^\.([A-Z][A-Z0-9 /&,'-]*?)\s*(\/[^/]*\/|\([^)]*\))?(?:,?\s*Issued\s+(?:at\s+)?([^.]*?))?\s*\.\.\.\s*(.*)$/.exec(l);
    if (h) {
      close();
      const key = h[1].trim().replace(/\s+/g, ' ');
      sec = { key, title: nwsSentence(key), sub: h[2] ? h[2].slice(1, -1).trim() : '', issued: h[3] || '', lines: [] };
      if (h[4]) sec.lines.push(h[4]); // older products start the text on the heading line
      continue;
    }
    if (l.trim() === '&&') { close(); continue; }
    if (!sec) {
      if (!res.sections.length) {
        const nws = /^National Weather Service\s+(.+)$/i.exec(l.trim());
        if (nws && !res.officeLine) {
          res.officeLine = nws[1].trim();
          res.office = res.officeLine.replace(/\s+[A-Z]{2}$/, '');
        } else if (res.officeLine && !res.issuedLine && /^\d{3,4} (AM|PM) /i.test(l.trim())) res.issuedLine = l.trim();
      }
      continue;
    }
    if (!sec.lines.some((x) => x.trim()) && /^Issued at /i.test(l.trim())) { sec.issued = l.trim().replace(/^Issued at\s+/i, ''); continue; }
    sec.lines.push(l);
  }
  close();
  const shown = [];
  for (const s of res.sections) {
    if (/WATCHES\/WARNINGS/.test(s.key)) {
      const w = s.lines.map((l) => l.trim()).filter(Boolean);
      // "CO...None." / "None." on every line means nothing is in effect.
      if (w.length && !w.every((l) => /(^|\.\.\.)\s*None\.?$/i.test(l))) {
        // A state's list wraps onto indented lines; join them back to one line per state.
        const w2 = [];
        for (const raw of s.lines) {
          if (!raw.trim()) continue;
          const prev = w2.length - 1;
          if (/^\s/.test(raw) && w2.length) w2[prev] += (/-$/.test(w2[prev]) ? '' : ' ') + raw.trim();
          else w2.push(raw.trim());
        }
        res.watches = w2.filter((l) => !/(^|\.\.\.)\s*None\.?$/i.test(l)); // keep only the states with something in effect
      }
      continue;
    }
    if (NWS_SKIP.test(s.key)) continue;
    s.blocks = nwsBlocks(s.lines);
    delete s.lines;
    if (s.blocks.length) shown.push(s);
  }
  res.sections = shown;
  return res;
}

const nwsEsc = (t) => String(t ?? '').replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

function nwsBlocksHtml(blocks) {
  return blocks.map((b) => (b.p != null ? `<p>${nwsEsc(b.p)}</p>`
    : b.head != null ? `<p class="nws-head">${nwsEsc(b.head)}</p>`
    : b.pre != null ? `<pre>${nwsEsc(b.pre)}</pre>`
    : `<ul>${b.ul.map((i) => `<li>${nwsEsc(i)}</li>`).join('')}</ul>`)).join('');
}

const nwsLeadOf = (afd) => NWS_LEAD.map((k) => afd.sections.find((s) => s.key === k)).find(Boolean) || afd.sections[0];
// The first key message (or first paragraph), for the one-line version on the Summary tab.
function nwsHeadline(afd) {
  for (const b of nwsLeadOf(afd)?.blocks || []) { const t = b.p ?? b.ul?.[0]; if (t && !/^[^.]{0,60}:$/.test(t)) return t; } // skip a bare "KEY MESSAGES:" line
  return '';
}

// The card body for a parsed discussion. issuedHtml is the line with the issue time.
function nwsHtml(afd, cwa, issuedHtml = '') {
  const lead = nwsLeadOf(afd);
  const sub = (s) => (s.sub ? ` <span class="muted">· ${nwsEsc(s.sub)}</span>` : '');
  const watches = afd.watches
    ? `<div class="nws-watch"><b>Watches &amp; warnings</b>${afd.watches.map((w) => `<div>${nwsEsc(w)}</div>`).join('')}</div>` : '';
  const body = lead
    ? `<h3 class="nws-lead">${nwsEsc(lead.title)}${sub(lead)}</h3><div class="nws-text">${nwsBlocksHtml(lead.blocks)}</div>`
      + afd.sections.filter((s) => s !== lead).map((s) => `<details class="nws-fold"><summary>${nwsEsc(s.title)}${sub(s)}</summary>
        <div class="nws-text">${s.issued ? `<p class="hint">Issued ${nwsEsc(s.issued)}</p>` : ''}${nwsBlocksHtml(s.blocks)}</div></details>`).join('')
    : '';
  return `${issuedHtml ? `<p class="hint nws-issued">${issuedHtml}</p>` : ''}${watches}${body}
    <p class="hint nws-foot"><a href="${nwsEsc(nwsAfdUrl(cwa))}" target="_blank" rel="noopener">Full discussion at weather.gov</a><br>
    Written by the ${nwsEsc(afd.office || cwa)} office's forecasters for their whole region, not just this mountain.</p>`;
}

// ---------- weather alerts (a banner at the top of a US mountain's page) ----------
// From GET /alerts/active?point=lat,lon: the warnings, watches and advisories in effect where the mountain is.

const NWS_ALERT_FRESH_MS = 10 * 60e3; // ask again after this long (alerts change fast, so only in memory)
const NWS_ALERT_DESC_CHARS = 700; // the description is cut to about this; the full text is a tap away at weather.gov
// Alerts that don't bear on a ski day or the drive: sea and shore, heat, fire weather, air quality,
// frost on crops, outlooks, tests and non-weather notices. ("Storm Warning" alone is a marine one.)
const NWS_ALERT_SKIP = /Small Craft|Gale|Hazardous Seas|Freezing Spray|Hurricane Force Wind|Marine|Brisk Wind|Low Water|Lake Wind|Rip Current|Beach Hazard|High Surf|Coastal|Lakeshore|Tsunami|Heat|Air Quality|Air Stagnation|Red Flag|Fire Weather|Frost|Freeze (Warning|Watch)|Outlook|Short Term Forecast|\bTest\b|Child Abduction|Blue Alert|Law Enforcement|Telephone Outage|Administrative/i;
const NWS_ALERT_KINDS = { warning: 3, watch: 2, advisory: 1, statement: 0 };
const NWS_ALERT_SEVERITY = { Extreme: 4, Severe: 3, Moderate: 2, Minor: 1 };

const nwsAlertKind = (event) => (/Warning$|Emergency$/i.test(event) ? 'warning' : /Watch$/i.test(event) ? 'watch' : /Advisory$/i.test(event) ? 'advisory' : 'statement');

// An alert's own page at weather.gov, if it gave one; otherwise the forecast page for the spot, which lists its alerts.
function nwsAlertLink(web, lat, lon) {
  const m = /^https?:\/\/((?:[a-z0-9-]+\.)*weather\.gov)(\/[^\s"'<>]+)$/i.exec(String(web || '').trim());
  if (m && m[2] !== '/') return `https://${m[1]}${m[2]}`;
  return lat != null ? `https://forecast.weather.gov/MapClick.php?lat=${(+lat).toFixed(4)}&lon=${(+lon).toFixed(4)}` : '';
}

// The GeoJSON answer -> the alerts worth showing, most serious first:
// [{ id, event, kind, severity, onset, ends, headline, description, instruction, sender, web }]
function pickAlerts(json, now = Date.now()) {
  const all = (json?.features || []).map((f) => f?.properties).filter(Boolean);
  // An update lists the alerts it replaces; show only the newest.
  const replaced = new Set(all.flatMap((p) => (Array.isArray(p.references) ? p.references : []).map((x) => x?.identifier)).filter(Boolean));
  const seen = new Set();
  const out = [];
  for (const p of all) {
    const event = String(p.event || '').trim();
    if (!event || p.status !== 'Actual' || p.messageType === 'Cancel' || replaced.has(p.id)) continue;
    if (NWS_ALERT_SKIP.test(event) || /^Storm (Warning|Watch)$/i.test(event)) continue;
    const ends = p.ends || null;
    const over = Date.parse(ends || p.expires);
    if (over && over <= now) continue;
    const onset = p.onset || p.effective || null;
    // The same alert can come once for the forecast zone and once for the county.
    const key = `${event}|${onset}|${ends}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({
      id: String(p.id || key), event, kind: nwsAlertKind(event), severity: p.severity || '', onset, ends,
      headline: String(p.headline || ''), description: String(p.description || ''), instruction: String(p.instruction || ''),
      sender: String(p.senderName || ''), web: typeof p.web === 'string' ? p.web : '',
    });
  }
  return out.sort((a, b) => NWS_ALERT_KINDS[b.kind] - NWS_ALERT_KINDS[a.kind]
    || (NWS_ALERT_SEVERITY[b.severity] || 0) - (NWS_ALERT_SEVERITY[a.severity] || 0)
    || (Date.parse(a.onset) || 0) - (Date.parse(b.onset) || 0));
}

// Alert text -> paragraphs, with the hard line breaks undone. "* WHAT...Heavy snow." becomes { k: 'What', t: 'Heavy snow.' }.
// Cut to about max characters (at a word), ending in "…".
function nwsAlertParas(text, max = Infinity) {
  const paras = String(text || '').replace(/\r/g, '').split(/\n\s*\n/)
    .map((p) => p.replace(/\s*\n\s*/g, ' ').trim())
    .filter((p) => p && !/^\.\.\..*\.\.\.$/.test(p)); // an all-caps "...WARNING IN EFFECT..." line repeats the headline
  const out = [];
  let used = 0;
  for (const p of paras) {
    const m = /^\*\s*([A-Z][A-Z /]*?)\.\.\.\s*(.*)$/.exec(p);
    const item = m ? { k: nwsSentence(m[1].trim()), t: m[2] } : { t: p.replace(/^\*\s*/, '') };
    if (used + item.t.length > max) {
      const room = max - used;
      if (room >= 80 || !out.length) out.push({ ...item, t: item.t.slice(0, Math.max(room, 80)).replace(/\s+\S*$/, '') + '…' });
      else out[out.length - 1].t = out[out.length - 1].t.replace(/[\s.…]*$/, '') + '…';
      break;
    }
    out.push(item);
    used += item.t.length;
  }
  return out;
}

// "5 PM today", "Sat 5 AM", "Dec 28 5 AM" in the mountain's time zone.
function nwsAlertTime(ms, tz, now = Date.now()) {
  const day = (t) => new Date(t).toLocaleDateString('en-CA', { timeZone: tz });
  const time = new Date(ms).toLocaleTimeString('en-US', { timeZone: tz, hour: 'numeric', minute: '2-digit' }).replace(':00', '');
  if (day(ms) === day(now)) return `${time} today`;
  const opts = ms - now > 6 * 864e5 ? { month: 'short', day: 'numeric' } : { weekday: 'short' };
  return `${new Date(ms).toLocaleDateString('en-US', { timeZone: tz, ...opts })} ${time}`;
}
// When it's in effect, in plain words: "until Sat 5 AM", "Sat 5 AM to Sun 11 AM", "from 9 PM today".
function nwsAlertWhen(a, tz, now = Date.now()) {
  const start = Date.parse(a.onset), end = Date.parse(a.ends);
  if (start > now) return end ? `${nwsAlertTime(start, tz, now)} to ${nwsAlertTime(end, tz, now)}` : `from ${nwsAlertTime(start, tz, now)}`;
  return end ? `until ${nwsAlertTime(end, tz, now)}` : 'in effect now';
}

function nwsAlertParasHtml(items) {
  return items.map((i) => `<p>${i.k ? `<b>${nwsEsc(i.k)}:</b> ` : ''}${nwsEsc(i.t)}</p>`).join('');
}

// One alert: the event and when on the bar, the rest folded underneath.
function nwsAlertHtml(a, r, now = Date.now()) {
  const desc = nwsAlertParas(a.description, NWS_ALERT_DESC_CHARS);
  const todo = nwsAlertParas(a.instruction, 500);
  const link = nwsAlertLink(a.web, r.lat, r.lon);
  return `<details class="nws-alert lvl-${a.kind}" data-alert="${nwsEsc(a.id)}">
    <summary><span class="nws-alert-ico" aria-hidden="true">⚠︎</span><span class="nws-alert-main"><b class="nws-alert-event">${nwsEsc(a.event)}</b>
      <span class="nws-alert-when">${nwsEsc(nwsAlertWhen(a, r.tz, now))}</span></span></summary>
    <div class="nws-alert-body">
      ${a.headline ? `<p class="nws-alert-head">${nwsEsc(a.headline)}</p>` : ''}
      ${nwsAlertParasHtml(desc)}
      ${todo.length ? `<div class="nws-alert-todo"><b>What to do</b>${nwsAlertParasHtml(todo)}</div>` : ''}
      <p class="hint">${link ? `<a href="${nwsEsc(link)}" target="_blank" rel="noopener">Full alert at weather.gov</a> · ` : ''}From the National Weather Service${a.sender ? ` (${nwsEsc(a.sender.replace(/^NWS\s+/, ''))} office)` : ''}.</p>
    </div>
  </details>`;
}

// The banner: the most serious alert, then the rest folded under "2 more alerts".
function nwsAlertsHtml(alerts, r, now = Date.now()) {
  if (!alerts.length) return '';
  const [top, ...rest] = alerts;
  return nwsAlertHtml(top, r, now) + (rest.length ? `<details class="nws-alert-more">
    <summary>${rest.length} more alert${rest.length === 1 ? '' : 's'}: ${rest.map((a) => nwsEsc(a.event)).join(', ')}</summary>
    ${rest.map((a) => nwsAlertHtml(a, r, now)).join('')}
  </details>` : '');
}

if (typeof module !== 'undefined') module.exports = { parseAfd, nwsHeadline, nwsHtml, nwsAfdUrl, pickAlerts, nwsAlertParas, nwsAlertWhen, nwsAlertsHtml, nwsAlertLink };

// ---------- loading (browser only) ----------

const nwsNoOffice = new Set(); // resorts the NWS has no office for (asked this visit)
const nwsMem = new Map(); // office -> { at, id, text, issued } in memory
const nwsInflight = new Map(); // office -> promise, so two quick views share one request
let nwsToken = 0;

async function nwsJson(url, headers) {
  const r = await fetch(url, { signal: timeoutSignal(NWS_TIMEOUT_MS), headers });
  if (!r.ok) { const e = new Error(`${r.status}`); e.status = r.status; throw e; }
  return r.json();
}

const nwsOfficeKey = (id) => `nws-office:${id}`;
function nwsSavedOffice(id) {
  try { const o = JSON.parse(store.get(nwsOfficeKey(id))); return /^[A-Z]{3}$/.test(o?.cwa) ? o : null; } catch { return null; }
}

// The office (cwa) whose area holds the mountain; asked once per mountain and kept forever.
async function nwsOffice(r) {
  const saved = nwsSavedOffice(r.id);
  if (saved) return saved;
  const p = await nwsJson(`${NWS_API}/points/${r.lat.toFixed(4)},${r.lon.toFixed(4)}`);
  const cwa = String(p?.properties?.cwa || '').toUpperCase();
  if (!/^[A-Z]{3}$/.test(cwa)) { const e = new Error('no office'); e.status = 404; throw e; }
  const o = { cwa, city: '' };
  store.set(nwsOfficeKey(r.id), JSON.stringify(o));
  return o;
}

function nwsSaved() { try { return JSON.parse(store.get('nws-afd')) || {}; } catch { return {}; } }

// The office's newest discussion: { id, text, issued, at }. Fresh copies are reused for 30 minutes.
function nwsProduct(cwa) {
  const mem = nwsMem.get(cwa) || nwsSaved()[cwa];
  if (mem && Date.now() - mem.at < NWS_FRESH_MS) return Promise.resolve(mem);
  if (nwsInflight.has(cwa)) return nwsInflight.get(cwa);
  const job = (async () => {
    try {
      const list = await nwsJson(`${NWS_API}/products/types/AFD/locations/${cwa}`);
      const top = list?.['@graph']?.[0];
      if (!top?.id) throw new Error('no discussion listed');
      // Same discussion as the saved one: no need to download it again.
      if (mem && mem.id === top.id) { mem.at = Date.now(); nwsKeep(cwa, mem); return mem; }
      const prod = await nwsJson(`${NWS_API}/products/${encodeURIComponent(top.id)}`);
      if (!prod?.productText) throw new Error('empty discussion');
      const got = { id: top.id, text: prod.productText, issued: prod.issuanceTime || top.issuanceTime, at: Date.now() };
      nwsKeep(cwa, got);
      return got;
    } catch (e) {
      if (mem) return { ...mem, stale: true }; // offline or the API is down: show the last copy
      throw e;
    } finally { nwsInflight.delete(cwa); }
  })();
  nwsInflight.set(cwa, job);
  return job;
}
function nwsKeep(cwa, p) {
  nwsMem.set(cwa, p);
  const all = { ...nwsSaved(), [cwa]: p };
  const keep = Object.entries(all).sort((a, b) => b[1].at - a[1].at).slice(0, NWS_KEEP_OFFICES);
  store.set('nws-afd', JSON.stringify(Object.fromEntries(keep)));
}

function nwsIssued(iso, tz) {
  const ms = Date.parse(iso);
  if (!ms) return '';
  const local = new Date(ms).toLocaleString([], { timeZone: tz, weekday: 'short', hour: 'numeric', minute: '2-digit', timeZoneName: 'short' });
  return `Issued ${ago(ms)} · ${nwsEsc(local)}`;
}

let nwsLine = null; // { resortId, text }: the first key message, shown on the Summary tab

// Called whenever Summary or Daily is shown or the mountain changes; loads once per mountain.
async function loadNwsNotes() {
  const card = $('nwsCard'), el = $('nwsNotes'), hint = $('nwsHint');
  if (!card || state.view !== 'resort' || !['summary', 'daily'].includes(state.tab)) return;
  const r = resort();
  if (el.dataset.resort === r.id) return; // already showing (or loading) this mountain
  el.dataset.resort = r.id;
  const token = ++nwsToken;
  const current = () => token === nwsToken && r.id === state.resortId;
  if (NWS_NON_US.has(r.state) || nwsNoOffice.has(r.id)) { card.hidden = true; el.innerHTML = ''; return; }
  const saved = nwsSavedOffice(r.id);
  hint.textContent = saved?.city ? `National Weather Service, ${saved.city} office` : 'National Weather Service';
  el.innerHTML = '<p class="hint">Loading…</p>';
  card.hidden = false;
  let office = null;
  try {
    office = await nwsOffice(r);
    const prod = await nwsProduct(office.cwa);
    if (!current()) return;
    const afd = parseAfd(prod.text);
    if (afd.office && afd.office !== office.city) {
      office.city = afd.office;
      store.set(nwsOfficeKey(r.id), JSON.stringify(office));
    }
    hint.textContent = `National Weather Service, ${office.city || office.cwa} office`;
    el.innerHTML = nwsHtml(afd, office.cwa, nwsIssued(prod.issued, r.tz));
    nwsLine = { resortId: r.id, text: nwsHeadline(afd) };
    renderHighlights(); // app.js
  } catch (e) {
    if (!current()) return;
    el.dataset.resort = ''; // try again the next time Summary or Daily is shown
    if (!office) {
      // No office for this spot (outside the US, or the lookup failed): leave the card out.
      if (e.status === 404 || e.status === 400) nwsNoOffice.add(r.id);
      card.hidden = true;
      el.innerHTML = '';
      return;
    }
    console.warn('NWS forecaster notes unavailable', e);
    el.innerHTML = `<p class="hint">Couldn't load the forecaster notes. <a href="${nwsEsc(nwsAfdUrl(office.cwa))}" target="_blank" rel="noopener">Read them at weather.gov</a>.</p>`;
  }
}

// ---------- weather alerts: loading (browser only) ----------

const nwsAlertMem = new Map(); // resort id -> { at, alerts }, this visit only
const nwsAlertInflight = new Map(); // resort id -> promise
let nwsAlertToken = 0;

// The alerts at a mountain's spot, asked at most every 10 minutes. (The service worker never caches api.weather.gov.)
function nwsAlertsFor(r) {
  const mem = nwsAlertMem.get(r.id);
  if (mem && Date.now() - mem.at < NWS_ALERT_FRESH_MS) return Promise.resolve(mem);
  if (nwsAlertInflight.has(r.id)) return nwsAlertInflight.get(r.id);
  const job = nwsJson(`${NWS_API}/alerts/active?point=${r.lat.toFixed(4)},${r.lon.toFixed(4)}`, { Accept: 'application/geo+json' })
    .then((json) => { const got = { at: Date.now(), alerts: pickAlerts(json) }; nwsAlertMem.set(r.id, got); return got; })
    .finally(() => nwsAlertInflight.delete(r.id));
  nwsAlertInflight.set(r.id, job);
  return job;
}

// Called when a mountain opens and when the page is shown again; draws the banner, or nothing when there are no alerts.
async function loadNwsAlerts() {
  const box = $('nwsAlerts');
  if (!box || state.view !== 'resort') return;
  const r = resort();
  const token = ++nwsAlertToken;
  // Never leave another mountain's alerts up while this one's load.
  if (box.dataset.resort !== r.id) { box.hidden = true; box.innerHTML = ''; box.dataset.resort = r.id; box.dataset.key = ''; }
  if (NWS_NON_US.has(r.state)) return;
  try {
    const { alerts } = await nwsAlertsFor(r);
    if (token !== nwsAlertToken || r.id !== state.resortId || state.view !== 'resort') return;
    const now = Date.now();
    const live = alerts.filter((a) => !(Date.parse(a.ends) <= now));
    // Same alerts as already shown: leave the banner (and whatever is open in it) alone.
    const key = live.map((a) => a.id).join(' ');
    if (key === box.dataset.key) return;
    box.dataset.key = key;
    box.innerHTML = nwsAlertsHtml(live, r, now);
    box.hidden = !live.length;
  } catch (e) {
    // Offline or the service is down: no banner rather than an error at the top of the page.
    if (token === nwsAlertToken) console.warn('NWS alerts unavailable', e);
  }
}

// A small mark for a favorites card, only from alerts already fetched this visit (no extra requests).
function nwsAlertBadge(id) {
  const mem = nwsAlertMem.get(id);
  if (!mem || Date.now() - mem.at > 60 * 60e3) return '';
  const now = Date.now();
  const top = mem.alerts.find((a) => a.kind === 'warning' && !(Date.parse(a.ends) <= now));
  return top ? `<span class="fc-wx" title="National Weather Service: ${nwsEsc(top.event)}">⚠︎ ${nwsEsc(top.event)}</span>` : '';
}
