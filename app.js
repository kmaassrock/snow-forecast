// Page rendering. Forecast math lives in core.js; station history in history.js.

const POWDER_DAY_IN = 6; // a ski day with at least this much is flagged
const STALE_MS = 30 * 60e3; // refresh on reopen when the forecast is older than this
const SAVED_FORECASTS = 6; // how many forecasts to keep for instant open
const OLD_NOTE_MS = 3 * 3600e3; // a forecast older than this gets a note saying how old it is

const fmtIn = (x) => (x == null ? '–' : x < 0.05 ? '0"' : x < 1 ? `${x.toFixed(1)}"` : `${Math.round(x)}"`);
const fmtRange = (lo, hi) => `${fmtIn(lo).replace('"', '')}–${fmtIn(hi)}`;
const ftLabel = (m) => `${(Math.round(mToFt(m) / 10) * 10).toLocaleString()}′`;

function ago(ms) {
  const m = Math.round((Date.now() - ms) / 60e3);
  if (m < 1) return 'just now';
  if (m < 60) return `${m} min ago`;
  if (m < 48 * 60) return `${Math.round(m / 60)} hr ago`;
  return `${Math.round(m / 1440)} days ago`;
}
// "Sun 4:10 PM" within the last week, "Dec 3, 4:10 PM" before that.
function savedWhen(ms) {
  const recent = Date.now() - ms < 6 * 86400e3;
  return new Date(ms).toLocaleString([], { ...(recent ? { weekday: 'short' } : { month: 'short', day: 'numeric' }), hour: 'numeric', minute: '2-digit' });
}

function dayLabel(dateStr, todayStr) {
  const d = new Date(dateStr + 'T12:00:00');
  const diff = Math.round((d - new Date(todayStr + 'T12:00:00')) / 86400000);
  const wk = d.toLocaleDateString('en-US', { weekday: 'short' });
  const md = d.toLocaleDateString('en-US', { month: 'numeric', day: 'numeric' });
  const weekend = d.getDay() === 0 || d.getDay() === 6;
  if (diff === 0) return { short: 'Today', long: `Today ${md}`, wk, md, weekend };
  if (diff === 1) return { short: 'Tmw', long: `Tomorrow ${md}`, wk, md, weekend };
  return { short: wk, long: `${wk} ${md}`, wk, md, weekend };
}

function compass(deg) {
  if (deg == null) return '';
  return ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'][Math.round(deg / 45) % 8];
}

function icon({ snow, rainIn, cloud }) {
  if (snow >= 0.5) return '🌨️';
  if (rainIn >= 0.05) return '🌧️';
  if (snow >= 0.1) return '🌨️';
  if (cloud == null) return '';
  if (cloud < 20) return '☀️';
  if (cloud < 45) return '🌤️';
  if (cloud < 75) return '⛅';
  return '☁️';
}

const $ = (id) => document.getElementById(id);
const store = {
  get: (k) => { try { return localStorage.getItem(k); } catch { return null; } },
  set: (k, v) => { try { localStorage.setItem(k, v); } catch {} },
};

function loadFavorites() {
  try { return JSON.parse(store.get('favorites')) || [DEFAULT_RESORT]; } catch { return [DEFAULT_RESORT]; }
}

const hash = location.hash.slice(1);
const LIST_VIEWS = ['favorites', 'upcoming', 'compare', 'alerts']; // views that aren't one mountain

// Pages whose link carries a value: a pass or state page ('#pass=ikon', '#region=CO', or both
// joined with '&'), and a shared list of mountains ('#favs=purgatory,wolf-creek').
// Unknown passes, states and mountains are left out; a link with nothing known left is ignored.
const MAX_SHARED = 20; // a shared list opens this many mountains at most (each card loads a forecast)
function parseRoute(h) {
  if (!/^(pass|region|favs)=/.test(h)) return null;
  const p = new URLSearchParams(h);
  if (p.has('favs')) {
    const ids = [...new Set(p.get('favs').split(',').map((s) => s.trim().toLowerCase()))]
      .filter((id) => RESORTS.some((r) => r.id === id)).slice(0, MAX_SHARED);
    return { view: 'shared', ids };
  }
  const pass = (p.get('pass') || '').toLowerCase(), region = (p.get('region') || '').toUpperCase();
  const route = { view: 'browse', pass: Object.hasOwn(PASSES, pass) ? pass : null, region: Object.hasOwn(STATE_NAMES, region) ? region : null };
  return route.pass || route.region ? route : null;
}
const routeHash = (rt) => (rt.view === 'shared' ? `favs=${rt.ids.join(',')}`
  : [rt.pass && `pass=${rt.pass}`, rt.region && `region=${rt.region}`].filter(Boolean).join('&'));
const browseHref = (pass, region) => '#' + routeHash({ view: 'browse', pass, region });
const browseTitle = (b) => [b.pass && `${PASSES[b.pass].name} Pass`, b.region && STATE_NAMES[b.region]].filter(Boolean).join(' · ');
const startRoute = parseRoute(hash);
const state = {
  // The app opens on Purgatory unless a link names a mountain (#vail) or the favorites list.
  // Views: 'resort' (one mountain), 'favorites' (starred cards), 'upcoming' (ranking).
  view: LIST_VIEWS.includes(hash) ? hash : 'resort',
  resortId: hash && !LIST_VIEWS.includes(hash) ? hash : DEFAULT_RESORT,
  upcoming: null, // data/upcoming.json: every resort's next 7 days + last 48 hours
  upFilter: 'all',
  upSort: 'next7',
  // Always opens at mid-mountain; Base/Summit apply only to the page being viewed.
  elev: 'mid',
  tab: store.get('tab') || 'summary',
  favorites: loadFavorites(),
  calibration: null,
  days: [], ens: {}, todayStr: '', selected: null,
  fetchedAt: null, refreshing: false, hasEnsemble: true,
  station: null, // measured snapshot from the resort's snow station (stationReport)
  reports: null, // resort snow reports (data/reports.json)
};
if (!RESORTS.some((r) => r.id === state.resortId)) state.resortId = DEFAULT_RESORT;
state.browse = null; // { pass, region } on a pass or state page
state.shared = null; // mountain ids on a shared list
state.sharedNote = ''; // what "Add all" or "Replace" just did, shown on the shared list
function applyRoute(rt) {
  state.view = rt.view;
  if (rt.view === 'shared') { state.shared = rt.ids; state.sharedNote = ''; } else state.browse = { pass: rt.pass, region: rt.region };
}
if (startRoute) { applyRoute(startRoute); history.replaceState(null, '', '#' + routeHash(startRoute)); } // unknown names dropped from the address
const resort = () => RESORTS.find((r) => r.id === state.resortId);
const todayIndex = () => state.days.findIndex((d) => d.date === state.todayStr);
const upcoming = () => state.days.slice(Math.max(0, todayIndex()));
// Snow that already fell in today's ski day (4 pm yesterday to now) vs. still to come.
// Worked out from the clock each time it's drawn, so snow moves from "coming" to "fallen"
// through the day without a new forecast. Hours carry the snow of the hour that ends at their
// label, so the 8:00 hour has fallen once it's 8 am.
const nowKeyFor = (tz) => nowLocalHour(tz || resort()?.tz || 'America/Denver');
const fallenOf = (d, tz) => {
  if (!d?.hours?.length) return d?.fallen ?? 0;
  const now = nowKeyFor(tz);
  return sum(d.hours.filter((h) => h.time <= now).map((h) => h.snow));
};
const aheadOf = (d, tz) => Math.max(0, d.snow - fallenOf(d, tz));
// Today's split where there's enough on the ground to show it, else null: { fell, ahead } in inches.
function todaySplit(d, todayStr = state.todayStr, tz) {
  if (d.date !== todayStr) return null;
  const fell = fallenOf(d, tz);
  return fell >= 0.5 ? { fell, ahead: aheadOf(d, tz) } : null;
}
let drawnHour = null; // the mountain's hour when its page was last drawn (see keepTodayCurrent)

// ---------- saved forecasts (instant open) ----------

// Bump SAVED_VERSION when the forecast's shape changes, so older saves are ignored.
const SAVED_VERSION = 3;
const savedKey = (id, elev) => `fc${SAVED_VERSION}:${id}:${elev}`;

// A save is about half a megabyte and browsers allow only a few megabytes per site (Safari
// the least), so when one doesn't fit, the oldest saves make room for it. Before, a full
// storage silently refused every new mountain's save.
// An offline copy (f.offline) keeps the time it was really fetched, and never replaces a newer save.
function saveForecast(id, elev, f) {
  const key = savedKey(id, elev), at = f.offline ? f.savedAt : Date.now();
  const savedAt = (k) => { try { return JSON.parse(localStorage.getItem(k)).savedAt || 0; } catch { return 0; } };
  if (!at || (f.offline && savedAt(key) >= at)) return;
  // Per-model weather (h.pmx, the Models tab's Temp/Wind/Gusts/Snow level chart) is left out:
  // it would about double the save, and the chart says it's loading until fresh data arrives.
  const json = JSON.stringify({ days: f.days, ens: f.ens, savedAt: at }, (k, v) => (k === 'pmx' ? undefined : v));
  const othersOldestFirst = () => Object.keys(localStorage).filter((k) => k.startsWith(`fc${SAVED_VERSION}:`) && k !== key)
    .map((k) => [k, savedAt(k)]).sort((a, b) => a[1] - b[1]).map(([k]) => k);
  try {
    Object.keys(localStorage).filter((k) => /^fc\d*:/.test(k) && !k.startsWith(`fc${SAVED_VERSION}:`)).forEach((k) => localStorage.removeItem(k));
    for (let old = null; ;) {
      try { localStorage.setItem(key, json); break; } catch {
        old ||= othersOldestFirst();
        if (!old.length) return;
        localStorage.removeItem(old.shift());
      }
    }
    const count = Object.keys(localStorage).filter((k) => k.startsWith(`fc${SAVED_VERSION}:`)).length;
    if (count > SAVED_FORECASTS) othersOldestFirst().slice(0, count - SAVED_FORECASTS).forEach((k) => localStorage.removeItem(k));
  } catch {}
}

// A saved forecast is only useful if it still covers today in the resort's time zone.
function savedForecast(r, elev) {
  try {
    const f = JSON.parse(store.get(savedKey(r.id, elev)));
    const todayStr = nowLocalHour(r.tz).slice(0, 10);
    return f && f.days.some((d) => d.date === todayStr) ? { ...f, todayStr } : null;
  } catch { return null; }
}

// ---------- header ----------

// ---------- mountain picker ----------
// A searchable sheet instead of one long dropdown: favorites and recent mountains first,
// then every state as its own group; filter by state or pass, sort by name, snow or drive.
// It also picks mountains for Compare (openPicker({ onPick })).

const pickNorm = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '')
  .replace(/\bmt\b\.?/g, 'mount').replace(/\bst\b\.?/g, 'saint').replace(/[^a-z0-9]+/g, ' ').trim();
const pickText = Object.fromEntries(RESORTS.map((r) => [r.id,
  pickNorm(`${r.name} ${r.region} ${STATE_NAMES[r.state]} ${r.state} ${passesFor(r.id).map((k) => PASSES[k].name).join(' ')}`)]));
const picker = { onPick: null, region: 'all', pass: 'any', sort: 'name', query: '', active: -1, exclude: [] };

function recentResorts() {
  try { return (JSON.parse(store.get('recent')) || []).filter((id) => RESORTS.some((r) => r.id === id)); } catch { return []; }
}
function noteRecent(id) {
  store.set('recent', JSON.stringify([id, ...recentResorts().filter((x) => x !== id)].slice(0, 5)));
}

// How well a mountain matches the search: every word must appear; name hits rank first.
function pickScore(r, words) {
  const name = pickNorm(r.name), text = pickText[r.id];
  if (!words.every((w) => text.includes(w))) return 0;
  const q = words.join(' ');
  return name.startsWith(q) ? 4 : name.split(' ').some((w) => w.startsWith(words[0])) ? 3 : name.includes(q) ? 2 : 1;
}

function pickRow(r) {
  const e = state.upcoming?.resorts?.[r.id];
  const dt = driveTo(r.id);
  const snow = e?.next7 != null
    ? `<span class="pk-snow ${e.next7 >= POWDER_DAY_IN ? 'big' : ''}"><b>${fmtIn(e.next7)}</b><small>next 7 days</small></span>` : '';
  const starred = state.favorites.includes(r.id);
  const current = !picker.onPick && state.view === 'resort' && r.id === state.resortId;
  return `<div class="pk-item${current ? ' current' : ''}">
    <button class="pk-row" role="option" data-pick="${r.id}" aria-selected="${current}">
      <span class="pk-name"><b>${r.name}</b>${passBadges(r.id)}
        <small>${r.region.replace(/, [A-Z]{2}$/, '') === STATE_NAMES[r.state] ? STATE_NAMES[r.state] : r.region} · ${ftLabel(r.elevations.summit)} summit${dt != null ? ` · 🚗 ${fmtDrive(dt)}` : ''}</small></span>
      ${snow}
    </button>
    <button class="pk-star ${starred ? 'on' : ''}" data-star="${r.id}" aria-pressed="${starred}" aria-label="${starred ? 'Remove' : 'Add'} ${r.name} ${starred ? 'from' : 'to'} favorites">${starred ? '★' : '☆'}</button>
  </div>`;
}

function renderPickerList() {
  const words = pickNorm(picker.query).split(' ').filter(Boolean);
  let rs = RESORTS.filter((r) => !picker.exclude.includes(r.id))
    .filter((r) => picker.region === 'all' || (picker.region === 'fav' ? state.favorites.includes(r.id) : r.state === picker.region))
    .filter((r) => picker.pass === 'any' || PASSES[picker.pass].resorts.includes(r.id));
  const byName = (a, b) => a.name.localeCompare(b.name);
  const sorts = {
    name: byName,
    snow: (a, b) => (state.upcoming?.resorts?.[b.id]?.next7 ?? -1) - (state.upcoming?.resorts?.[a.id]?.next7 ?? -1) || byName(a, b),
    drive: (a, b) => (driveTo(a.id) ?? Infinity) - (driveTo(b.id) ?? Infinity) || byName(a, b),
  };
  const sort = sorts[picker.sort] || byName;
  const group = (label, list, note = '') => (list.length
    ? `<section class="pk-group" aria-label="${label}"><h3>${label}<span>${note || list.length}</span></h3>${list.map(pickRow).join('')}</section>` : '');
  let html;
  if (words.length) {
    const hits = rs.map((r) => [r, pickScore(r, words)]).filter(([, n]) => n)
      .sort((a, b) => b[1] - a[1] || sort(a[0], b[0])).map(([r]) => r);
    html = group(`${hits.length} match${hits.length === 1 ? '' : 'es'}`, hits, ' ')
      || `<p class="pk-empty">No mountain matches “${picker.query.replace(/[<>&"]/g, '')}”.${picker.region !== 'all' || picker.pass !== 'any' ? ' <button class="link-btn" id="pkReset">Search everywhere</button>' : ''}</p>`;
  } else if (picker.sort !== 'name' || picker.region === 'fav') {
    html = group(picker.region === 'fav' ? '★ Favorites' : picker.sort === 'snow' ? 'Most snow, next 7 days' : 'Closest drive', [...rs].sort(sort))
      || '<p class="pk-empty">No favorites yet. Tap ☆ next to a mountain to add it.</p>';
  } else {
    // Favorites and recent mountains on top (unfiltered view only), then a group per state.
    const top = picker.region === 'all' && picker.pass === 'any';
    const favs = top ? state.favorites.map((id) => rs.find((r) => r.id === id)).filter(Boolean) : [];
    const recent = top ? recentResorts().map((id) => rs.find((r) => r.id === id)).filter((r) => r && !state.favorites.includes(r.id)).slice(0, 3) : [];
    html = group('★ Favorites', favs) + group('Recently viewed', recent, ' ')
      + Object.entries(STATE_NAMES).map(([code, label]) => group(label, rs.filter((r) => r.state === code).sort(byName))).join('');
    if (!html) html = '<p class="pk-empty">No mountains match these filters.</p>';
  }
  // Choosing mountains (not for Compare) with a pass or a state picked: a link to that page.
  const pgPass = picker.pass !== 'any' ? picker.pass : null, pgRegion = Object.hasOwn(STATE_NAMES, picker.region) ? picker.region : null;
  if (!picker.onPick && !words.length && (pgPass || pgRegion)) {
    html = `<a class="pk-page" href="${browseHref(pgPass, pgRegion)}">${browseTitle({ pass: pgPass, region: pgRegion })}: ranked by the snow coming →</a>` + html;
  }
  $('pkList').innerHTML = html;
  picker.active = -1;
}

function renderPickerFilters() {
  const chip = (attr, k, label, on, count) => `<button data-${attr}="${k}" class="${on ? 'on' : ''}" aria-pressed="${on}">${label}${count != null ? ` <small>${count}</small>` : ''}</button>`;
  const regions = [['all', 'All', RESORTS.length], ['fav', '★ Favorites', null],
    ...Object.entries(STATE_NAMES).map(([k, l]) => [k, l, RESORTS.filter((r) => r.state === k).length])]
    .map(([k, l, n]) => chip('pk-region', k, l, picker.region === k, n)).join('');
  const passes = [['any', 'Any pass'], ...Object.entries(PASSES).map(([k, p]) => [k, p.name])]
    .map(([k, l]) => chip('pk-pass', k, l, picker.pass === k)).join('');
  const sorts = [['name', 'A–Z'], ...(state.upcoming ? [['snow', '❄ Most snow']] : []), ...(state.drive ? [['drive', '🚗 Closest']] : [])]
    .map(([k, l]) => chip('pk-sort', k, l, picker.sort === k)).join('');
  $('pkFilters').innerHTML = `<div class="chips pk-regions" role="group" aria-label="State">${regions}</div>
    <div class="pk-row2"><div class="chips" role="group" aria-label="Pass">${passes}</div>
    <div class="chips" role="group" aria-label="Sort">${sorts}</div></div>`;
}

function openPicker({ onPick = null, title = 'Mountains', exclude = [] } = {}) {
  Object.assign(picker, { onPick, exclude, query: '' });
  if (picker.sort === 'drive' && !state.drive) picker.sort = 'name';
  $('pkTitle').textContent = title;
  $('pkSearch').value = '';
  $('pkSearch').placeholder = `Search ${RESORTS.length} mountains, towns, states`;
  renderPickerFilters();
  renderPickerList();
  const dlg = $('picker');
  if (!dlg.open) dlg.showModal();
  document.documentElement.classList.add('picker-open');
  $('pkList').scrollTop = 0;
  // Phones: don't pop the keyboard over the list; with a keyboard, type right away.
  if (matchMedia('(hover: hover) and (pointer: fine)').matches) $('pkSearch').focus();
  else $('pkClose').focus();
  // The snow numbers come from the published ranking; fetch it once if it isn't here yet.
  if (!state.upcoming) loadUpcoming().then((d) => { if (d && dlg.open) { renderPickerFilters(); renderPickerList(); } });
}
function closePicker() {
  if ($('picker').open) $('picker').close();
}
$('picker').addEventListener('close', () => {
  document.documentElement.classList.remove('picker-open');
  picker.onPick = null;
});
// Tap on the dimmed backdrop closes it.
$('picker').addEventListener('click', (e) => { if (e.target === $('picker')) closePicker(); });
$('pkClose').addEventListener('click', closePicker);
$('pkSearch').addEventListener('input', (e) => { picker.query = e.target.value; renderPickerList(); $('pkList').scrollTop = 0; });
$('pkFilters').addEventListener('click', (e) => {
  const b = e.target.closest('button');
  if (!b) return;
  if (b.dataset.pkRegion) picker.region = b.dataset.pkRegion;
  else if (b.dataset.pkPass) picker.pass = b.dataset.pkPass;
  else if (b.dataset.pkSort) picker.sort = b.dataset.pkSort;
  else return;
  renderPickerFilters();
  renderPickerList();
  $('pkList').scrollTop = 0;
  b.scrollIntoView?.({ block: 'nearest', inline: 'nearest' });
});
$('pkList').addEventListener('click', (e) => {
  if (e.target.closest('.pk-page')) { closePicker(); return; } // the link itself opens the page
  if (e.target.id === 'pkReset') { picker.region = 'all'; picker.pass = 'any'; renderPickerFilters(); renderPickerList(); return; }
  const star = e.target.closest('[data-star]');
  if (star) {
    const id = star.dataset.star;
    state.favorites = state.favorites.includes(id) ? state.favorites.filter((x) => x !== id) : [...state.favorites, id];
    store.set('favorites', JSON.stringify(state.favorites));
    const on = state.favorites.includes(id);
    star.classList.toggle('on', on);
    star.textContent = on ? '★' : '☆';
    star.setAttribute('aria-pressed', on);
    if (state.view !== 'favorites') renderHeader();
    return;
  }
  const row = e.target.closest('[data-pick]');
  if (!row) return;
  const id = row.dataset.pick, cb = picker.onPick;
  closePicker();
  if (cb) cb(id); else switchResort(id);
});
// Arrow keys move through the list, Enter opens the highlighted (or first) mountain.
$('picker').addEventListener('keydown', (e) => {
  const rows = [...$('pkList').querySelectorAll('.pk-row')];
  if (!rows.length) return;
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault();
    picker.active = Math.max(0, Math.min(rows.length - 1, picker.active + (e.key === 'ArrowDown' ? 1 : -1)));
    rows.forEach((r, i) => r.classList.toggle('active', i === picker.active));
    rows[picker.active].scrollIntoView({ block: 'nearest' });
  } else if (e.key === 'Enter' && e.target.id === 'pkSearch') {
    e.preventDefault();
    rows[Math.max(0, picker.active)].click();
  }
});
// "/" (or Ctrl/⌘-K) opens the picker from anywhere, unless you're typing in a field.
document.addEventListener('keydown', (e) => {
  if ($('picker').open || $('camViewer').open || $('stakes').open || e.target.closest('input, select, textarea')) return;
  if (e.key === '/' || ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k')) { e.preventDefault(); openPicker(); }
});
$('pickBtn').addEventListener('click', () => openPicker());
$('nameBtn').addEventListener('click', () => { if (state.view === 'resort') openPicker(); });

// ---------- season dates (data/seasons.json, kept by hand from resort announcements) ----------

let seasons = {}, seasonName = '';
async function loadSeasons() {
  try {
    const d = await (await fetch('data/seasons.json', { cache: 'no-cache' })).json();
    seasons = d.resorts || {};
    seasonName = (d.season || '').replace('-', '–');
  } catch (e) { console.warn('No season dates', e); }
}
const seasonDate = (d, weekday) => new Date(`${d}T12:00:00`).toLocaleDateString('en-US', { weekday: weekday ? 'short' : undefined, month: 'short', day: 'numeric' });

// Where a resort is in its season: opening day, open now, or closed. `short` is for list rows
// and is empty once a resort is open (unless its closing day has been announced).
function seasonInfo(id, today) {
  const s = seasons[id];
  if (!s) return null;
  if (s.status === 'closed') return { long: `Closed for the ${seasonName} season${s.why ? ` (${s.why})` : ''}`, short: 'Not opening' };
  if (s.close && today > s.close) return { long: `Season ended ${seasonDate(s.close)}`, short: 'Season over' };
  const closes = s.close ? ` · last day ${seasonDate(s.close, true)}` : '';
  const closeShort = s.close ? `Last day ${seasonDate(s.close)}` : '';
  if (s.status === 'open') return { long: `Open${s.opened ? ` since ${seasonDate(s.opened)}` : ' for the season'}${closes}`, short: closeShort };
  if (s.status === 'tba') return { long: 'Opening day not announced yet', short: 'Opening TBA' };
  if (s.open === today) return { long: `Opening day today${s.status === 'estimate' ? ' (estimate)' : ''}`, short: 'Opens today' };
  if (s.open < today) {
    // The planned day has passed but this file hasn't caught up yet.
    return { long: `${s.status === 'estimate' ? 'Expected to open' : 'Planned to open'} ${seasonDate(s.open)}; check the resort to confirm${closes}`, short: closeShort };
  }
  return s.status === 'estimate'
    ? { long: `Expected to open around ${seasonDate(s.open)} (not announced)`, short: `Opens ~${seasonDate(s.open)}` }
    : { long: `Opens ${seasonDate(s.open, true)}`, short: `Opens ${seasonDate(s.open)}` };
}

function renderHeader() {
  const r = resort();
  const fav = state.view === 'favorites', up = state.view === 'upcoming', cmp = state.view === 'compare', alr = state.view === 'alerts';
  const shr = state.view === 'shared', brw = state.view === 'browse';
  const nShared = shr ? state.shared.length : 0, nBrowse = brw ? browseResorts().length : 0;
  const mtns = (n) => `${n} mountain${n === 1 ? '' : 's'}`;
  document.title = fav ? 'Favorites · Snow Forecast' : up ? 'Upcoming Snow' : cmp ? 'Compare Resorts' : alr ? 'Powder Alerts'
    : shr ? `Shared list (${mtns(nShared)}) · Snow Forecast` : brw ? `${browseTitle(state.browse)} · Snow Forecast` : `${r.name} Snow Forecast`;
  $('resortName').textContent = fav ? '★ Favorites' : up ? '❄ Upcoming Snow' : cmp ? '⚖ Compare' : alr ? '🔔 Powder Alerts'
    : shr ? 'Shared list' : brw ? browseTitle(state.browse) : r.name;
  $('favBtn').hidden = state.view !== 'resort';
  // Share: the forecast on a mountain page, the list itself on Favorites and a shared list, the link on a pass or state page.
  $('shareBtn').hidden = up || cmp || alr || (fav && !state.favorites.length) || (shr && !nShared);
  const shareWhat = state.view === 'resort' ? 'this forecast' : brw ? 'this page' : 'this list';
  $('shareBtn').setAttribute('aria-label', `Share ${shareWhat}`);
  $('shareBtn').title = `Share ${shareWhat}`;
  if (state.view !== 'resort') ['aria-haspopup', 'aria-expanded'].forEach((a) => $('shareBtn').removeAttribute(a)); // the menu is for a mountain page only
  else if (typeof toggleShareMenu === 'function' && !$('shareBtn').hasAttribute('aria-haspopup')) {
    $('shareBtn').setAttribute('aria-haspopup', 'menu');
    $('shareBtn').setAttribute('aria-expanded', 'false');
  }
  $('elevSeg').hidden = up || cmp || alr || brw;
  document.querySelectorAll('#topnav [data-view]').forEach((b) => {
    b.classList.toggle('on', b.dataset.view === state.view);
    b.setAttribute('aria-current', b.dataset.view === state.view ? 'page' : 'false'); // screen readers announce the open view
  });
  const starred = state.favorites.includes(r.id);
  $('favBtn').textContent = starred ? '★' : '☆';
  $('favBtn').classList.toggle('on', starred);
  $('favBtn').setAttribute('aria-label', starred ? 'Remove from favorites' : 'Add to favorites');
  if (cmp) $('resortSub').textContent = 'Side by side at mid-mountain · pick 2 or 3 resorts';
  else if (alr) $('resortSub').textContent = 'Free phone notifications when a powder day is coming';
  else if (shr) $('resortSub').textContent = nShared ? `${mtns(nShared)} · tap one to open it` : 'No mountains found';
  else if (brw) $('resortSub').textContent = `${mtns(nBrowse)} at mid-mountain, sorted by ${(UP_SORTS[state.upSort]?.label || 'Next 7 days').toLowerCase()}`;
  else $('resortSub').textContent = fav
    ? `${state.favorites.length} mountain${state.favorites.length === 1 ? '' : 's'} · tap one to open it`
    : up ? `Every resort at mid-mountain, sorted by ${(UP_SORTS[state.upSort]?.label || 'Next 7 days').toLowerCase()}`
    : `${r.region}${driveTo(r.id) != null ? ` · 🚗 ${fmtDrive(driveTo(r.id))} drive` : ''}`;
  // The elevation range leads the line; phones hide it, since the elevation buttons show base and summit.
  if (state.view === 'resort') $('resortSub').insertAdjacentHTML('afterbegin', `<span class="sub-range">${ftLabel(r.elevations.base)}–${ftLabel(r.elevations.summit)} · </span>`);
  const season = state.view === 'resort' ? seasonInfo(r.id, nowLocalHour(r.tz).slice(0, 10)) : null;
  $('seasonLine').hidden = !season;
  $('seasonLine').textContent = season ? `📅 ${season.long}` : '';
  $('elevSeg').innerHTML = `<span class="seg-lbl">Elevation</span>` + ['base', 'mid', 'summit'].map((k) =>
    `<button data-elev="${k}" class="${k === state.elev ? 'on' : ''}" aria-pressed="${k === state.elev}">${k[0].toUpperCase() + k.slice(1)}${fav || shr ? '' : `<small>${ftLabel(r.elevations[k])}</small>`}</button>`).join('');
  $('pickBtn').classList.toggle('on', state.view === 'resort');
  $('nameBtn').disabled = state.view !== 'resort';
  $('nameBtn').title = state.view === 'resort' ? 'Choose another mountain' : '';
}

// Offline or more than a few hours old, the line says how old the forecast is, in a calm box.
function renderStatus() {
  if (state.view !== 'resort' || (!state.fetchedAt && !state.offline)) return;
  const old = state.offline || Date.now() - state.fetchedAt > OLD_NOTE_MS;
  const when = state.offline ? `Saved forecast${state.fetchedAt ? ` from ${savedWhen(state.fetchedAt)}` : ''}, you're offline`
    : old ? `Forecast from ${ago(state.fetchedAt)}` : `Updated ${ago(state.fetchedAt)}`;
  $('status').className = old ? 'status old' : 'status';
  $('status').textContent = `${when}${state.refreshing ? ' · refreshing…' : ''}`
    + ` · ${state.elev} mountain ${ftLabel(resort().elevations[state.elev])}${state.hasEnsemble ? '' : state.rangePending ? ' · likely range loading…' : ' · range unavailable'}`
    + (state.missing?.length ? ` · ${state.partial ? 'still loading' : 'without'} ${state.missing.join(', ')}` : '');
}

// ---------- snow summary (OpenSnow style) ----------

const QUALITY = { 't-wet': 'q-wet', 't-med': 'q-med', 't-light': 'q-light', 't-dry': 'q-dry' };

// Period totals + one bar per day for the next 15 days. Bars are colored by snow
// quality; powder days blend into orange at the top. Shared by the resort view
// and the favorites cards (interactive = tappable day columns).
// firstPeriod: false leaves the 1–5 day slot blank (the mountain page's "Next 5 days" tile shows it).
function summaryHTML(days, ens, todayStr, { interactive = true, selected = null, barPx = 112, firstPeriod = true, tz } = {}) {
  const ti = days.findIndex((d) => d.date === todayStr);
  const up = days.slice(Math.max(0, ti), Math.max(0, ti) + 15);
  const periods = [[0, 4, 'Next 1–5 Days'], [5, 9, 'Next 6–10 Days'], [10, 14, 'Next 11–15 Days']].map(([a, b, label]) => {
    const p = periodTotal(days, ens, ti + a, ti + b);
    // Only snow still to come: today's already-fallen part is shown on its bar instead.
    const fell = a === 0 && up[0]?.date === todayStr ? fallenOf(up[0], tz) : 0;
    const total = p ? Math.max(0, p.snow - fell) : null;
    const flex = Math.max(1, Math.min(b, up.length - 1) - a + 1);
    // Keep the slot so 6–10 and 11–15 still sit over their own bars.
    if (a === 0 && !firstPeriod) return `<div class="period p-skip" style="flex:${flex}" aria-hidden="true"></div>`;
    return `<div class="period" style="flex:${flex}">
      <div class="p-label">${label}</div>
      <div class="p-total"><span>${total != null ? fmtIn(total) : '–'}</span></div>
    </div>`;
  }).join('');
  const max = Math.max(3, ...up.map((d) => d.snow));
  const tag = interactive ? 'button' : 'span';
  const bars = up.map((d) => {
    const lbl = dayLabel(d.date, todayStr);
    // Bar height in px, leaving room in the track for the total that sits on top of it.
    const h = d.snow < 0.05 ? 0 : Math.max(4, (d.snow / max) * barPx);
    const powder = d.snow >= POWDER_DAY_IN;
    const quality = d.slr ? QUALITY[snowType(d.slr).cls] : 'q-med';
    const cls = d.snow < 0.05 ? 'none' : `${quality}${powder ? ' pow' : ''}`;
    const type = d.slr && d.snow >= 0.5 ? `, ${snowType(d.slr).label.toLowerCase()}` : '';
    // Today: the striped bottom of the bar already fell; the number on top is what's still coming.
    const split = todaySplit(d, todayStr, tz);
    if (split && h) {
      const { fell, ahead } = split, pct = Math.min(100, (100 * fell) / d.snow).toFixed(0);
      const say = `${lbl.long}: ${fmtIn(fell)} already fell since 4 pm yesterday${ahead >= 0.5 ? `, ${fmtIn(ahead)} more to come by 4 pm` : ', nothing more expected'}${type}${flagsSay(d)}`.replace(/"/g, '&quot;'); // an inch mark would end the attribute
      return `<${tag} class="col ${d.date === selected ? 'sel' : ''}" data-date="${d.date}" aria-label="${say}" title="${say}">
      <span class="b-track"><span class="b-val ${ahead >= POWDER_DAY_IN ? 'pow' : ''}">${ahead >= 0.5 ? `+${fmtIn(ahead)}` : ''}<small class="b-fell">${fmtIn(fell)}<br>fell</small></span><span class="b split ${cls.replace(' pow', '')}" style="height:${h}px;--fell:${pct}%"></span></span>
      <span class="b-wk ${lbl.weekend ? 'wknd' : ''}">${lbl.weekend ? lbl.wk.slice(0, 2) : lbl.wk[0]}</span>
      <span class="b-dt ${lbl.weekend ? 'wknd' : ''} today">${+d.date.slice(8)}</span>
      ${qualityMark(d)}${flagsMark(d)}
    </${tag}>`;
    }
    return `<${tag} class="col ${d.date === selected ? 'sel' : ''}" data-date="${d.date}" aria-label="${lbl.long}: ${fmtIn(d.snow)}${type}${flagsSay(d)}">
      <span class="b-track"><span class="b-val ${powder ? 'pow' : ''}">${d.snow >= 1 ? fmtIn(d.snow) : ''}</span><span class="b ${cls}" style="height:${h}px"></span></span>
      <span class="b-wk ${lbl.weekend ? 'wknd' : ''}">${lbl.weekend ? lbl.wk.slice(0, 2) : lbl.wk[0]}</span>
      <span class="b-dt ${lbl.weekend ? 'wknd' : ''} ${d.date === todayStr ? 'today' : ''}">${+d.date.slice(8)}</span>
      ${qualityMark(d)}${flagsMark(d)}
    </${tag}>`;
  }).join('');
  return `<div class="periods">${periods}</div><div class="bars">${bars}</div>`;
}

// Powder quality as 1–3 small snowflakes in the text color (no color, so it can't be
// confused with the snow-type bar colors or the orange powder-day top). SVG, not the ❄
// emoji, which iPhones draw blue.
const FLAKE = '<svg viewBox="-12 -12 24 24" aria-hidden="true"><path d="M0 0L10.5 0M8.5 2.5L6 0L8.5 -2.5M0 0L5.3 9.1M2.1 8.7L3 5.2L6.5 6.1M0 0L-5.2 9.1M-6.5 6.1L-3 5.2L-2.1 8.7M0 0L-10.5 0M-8.5 -2.5L-6 0L-8.5 2.5M0 0L-5.3 -9.1M-2.1 -8.7L-3 -5.2L-6.5 -6.1M0 0L5.3 -9.1M6.5 -6.1L3 -5.2L2.1 -8.7"/></svg>';
const flakesHTML = (n) => FLAKE.repeat(n);

// Day flags (dayFlags): tiny line icons in the text color, like the powder flakes.
const ICON_RAIN = '<svg viewBox="-12 -12 24 24" aria-hidden="true"><path d="M0 -10C4 -4 7 -0.5 7 3.5a7 7 0 0 1 -14 0C-7 -0.5 -4 -4 0 -10z"/></svg>';
const ICON_MIX = '<svg viewBox="-12 -12 24 24" aria-hidden="true"><path d="M-5 -10C-2.5 -6 -0.5 -3.5 -0.5 -1a4.5 4.5 0 0 1 -9 0C-9.5 -3.5 -7.5 -6 -5 -10z M6 1V11 M1.7 3.5L10.3 8.5 M1.7 8.5L10.3 3.5"/></svg>';
const ICON_WIND = '<svg viewBox="-12 -12 24 24" aria-hidden="true"><path d="M-11 -4H5a3.5 3.5 0 1 0 -3.5 -3.5 M-11 2H7.5a3 3 0 1 1 -3 3 M-11 8H-2"/></svg>';
const FLAG_ICONS = { rain: ICON_RAIN, mix: ICON_MIX, gust: ICON_WIND };

const QUALITY_LEGEND = `<div class="q-legend">
  <span><i class="q q-wet"></i>Heavy, wet</span><span><i class="q q-med"></i>Medium</span>
  <span><i class="q q-light"></i>Light</span><span><i class="q q-dry"></i>Dry powder</span>
  <span><i class="q q-dry pow"></i>Orange top = ${POWDER_DAY_IN}"+ powder day</span>
</div>
<div class="q-legend">Powder quality:
  <span><i class="pq">${FLAKE.repeat(3)}</i>Excellent</span><span><i class="pq">${FLAKE.repeat(2)}</i>Good</span><span><i class="pq">${FLAKE}</i>Okay</span>
</div>
<div class="q-legend">Under the bars:
  <span><i class="dflags">${ICON_RAIN}</i>Rain</span><span><i class="dflags">${ICON_MIX}</i>Rain/snow mix or changeover</span><span><i class="dflags">${ICON_WIND}</i>Gusts 45+ mph</span>
</div>`;

// Powder quality for a ski day: snow by first chair counts most, drier snow scores
// higher, strong wind (wind-packed snow) scores lower.
function powderQuality(d) {
  if (!d || d.snow < 1) return null;
  const dryness = !d.slr ? 1 : d.slr >= 15 ? 1.25 : d.slr >= 11.5 ? 1.1 : d.slr >= 8 ? 1 : 0.7;
  const wind = d.gust >= 40 ? 0.7 : d.gust >= 30 ? 0.85 : 1;
  const score = (d.overnight + 0.5 * d.lifts) * dryness * wind;
  if (score >= 6) return { key: 'excellent', label: 'Excellent', flakes: 3 };
  if (score >= 3) return { key: 'good', label: 'Good', flakes: 2 };
  if (score >= 1) return { key: 'okay', label: 'Okay', flakes: 1 };
  return null;
}

function qualityMark(d) {
  const q = powderQuality(d);
  return `<span class="pq" ${q ? `title="Powder quality: ${q.label}" aria-label="Powder quality: ${q.label}"` : 'aria-hidden="true"'}>${q ? flakesHTML(q.flakes) : ''}</span>`;
}

// When the resort published its report, or else when we last read it.
const repWhen = (rep) => rep.reportedAt ? `reported ${fmtWhen(Date.parse(rep.reportedAt))}` : `checked ${fmtWhen(Date.parse(rep.fetchedAt))}`;

// The resort's own report, if read within the last 36 hours (data/reports.json).
function currentReport() {
  const rep = state.reports?.resorts?.[state.resortId];
  return rep && Date.now() - Date.parse(rep.fetchedAt) < 36 * 3600e3 ? rep : null;
}
const currentStation = () => (state.station?.id === state.resortId ? state.station : null);
const fmtWhen = (ms) => new Date(ms).toLocaleString('en-US', { timeZone: resort().tz, weekday: 'short', hour: 'numeric', minute: '2-digit' });

// Measured new snow for the past 5 days, same layout as the forecast bars.
// Only days with snow get a number, so dry days don't fill the strip with zeros.
function pastHTML(past) {
  const days = past.slice(-5);
  const period = `<div class="period" style="flex:1"><div class="p-label">Past 5 Days</div>
      <div class="p-total measured-total"><span>${fmtIn(sum(days.map((d) => d.newSnow)))}</span></div></div>`;
  const max = Math.max(3, ...days.map((d) => d.newSnow));
  const bars = days.map((d) => {
    const lbl = dayLabel(d.date, state.todayStr);
    const h = d.newSnow < 0.05 ? 0 : Math.max(4, (d.newSnow / max) * 112);
    return `<span class="col" aria-label="${lbl.long}: ${fmtIn(d.newSnow)} measured">
      <span class="b-track"><span class="b-val">${d.known && d.newSnow >= 0.5 ? fmtIn(d.newSnow) : ''}</span><span class="b ${h ? 'b-measured' : 'none'}" style="height:${h}px"></span></span>
      <span class="b-wk ${lbl.weekend ? 'wknd' : ''}">${lbl.weekend ? lbl.wk.slice(0, 2) : lbl.wk[0]}</span>
      <span class="b-dt ${lbl.weekend ? 'wknd' : ''}">${+d.date.slice(8)}</span>
    </span>`;
  }).join('');
  return `<div class="periods">${period}</div><div class="bars">${bars}</div>`;
}

// The station's hourly snow depth over the last 24 hours, as a filled line: where it
// climbs is when the snow fell. Hourly depth readings wobble by an inch or so, so the
// line is smoothed over 3 hours. Null when the station has too few readings.
function stationDepthChart(st) {
  const pts = st?.hourlyDepth;
  if (!pts || pts.length < 8) return '';
  const W = 600, H = 56, t1 = pts[pts.length - 1].t, t0 = t1 - 24 * 3600e3;
  const smooth = pts.map((p, i) => {
    const w = pts.slice(Math.max(0, i - 1), i + 2);
    return { t: p.t, depth: w.reduce((s, x) => s + x.depth, 0) / w.length };
  });
  const lo = Math.min(...smooth.map((p) => p.depth)), hi = Math.max(lo + 4, ...smooth.map((p) => p.depth));
  const x = (t) => (((t - t0) / (t1 - t0)) * W).toFixed(1);
  const y = (v) => (H - 4 - ((v - lo) / (hi - lo)) * (H - 10)).toFixed(1);
  const line = smooth.map((p) => `${x(p.t)},${y(p.depth)}`).join(' ');
  const area = `${x(smooth[0].t)},${H} ${line} ${x(t1)},${H}`;
  const tz = resort().tz;
  const hr = (t) => new Date(t).toLocaleTimeString('en-US', { timeZone: tz, hour: 'numeric' }).replace(' ', '').toLowerCase();
  const first = pts[0].depth, last = pts[pts.length - 1].depth;
  return `<div class="l24-chart" aria-hidden="true">
      <svg class="l24-depth" viewBox="0 0 ${W} ${H}" preserveAspectRatio="none"><polygon points="${area}"/><polyline points="${line}"/></svg>
      <div class="l24-axis"><span>${hr(t0)}</span><span>${hr(t0 + 12 * 3600e3)}</span><span>${hr(t1)}</span></div>
      <div class="l24-cap">Snow depth at ${st.station} station: ${fmtIn(first)} → ${fmtIn(last)}</div>
    </div>`;
}

// "Last 24 hours": the measured number (resort report, else the nearest snow station),
// with the models' hour-by-hour estimate of when it fell. With no measurement, the
// models' total stands in, marked as an estimate.
// The last-24-hours number: the resort report, else the snow station, else the models' estimate.
// Shared by the glance tiles and the Last 24 hours box so both always show the same number.
function last24Value() {
  const rep = currentReport(), st = currentStation();
  const now = nowKeyFor();
  const hours = state.days.flatMap((d) => d.hours || []).filter((h) => h.time < now).sort((a, b) => (a.time < b.time ? -1 : 1)).slice(-24);
  const model = hours.length >= 12 ? sum(hours.map((h) => h.snow)) : null;
  let v = null, src = '', when = '', kind = '';
  if (rep?.new24 != null) { v = rep.new24; src = 'Resort report'; when = repWhen(rep); kind = 'resort report'; }
  else if (st?.h24 != null) { v = st.h24; src = `${st.station} snow station`; when = `as of ${fmtWhen(st.asOf)}`; kind = 'snow station'; }
  const estimate = v == null && model != null;
  return { rep, st, hours, model, src, when, kind: estimate ? 'model estimate' : kind, estimate, shown: v ?? model };
}

// The first thing on the Summary: three answers a skier wants before anything else.
// Snow still to come in the next 5 days (the same number the 1–5 day total used to show, so a
// storm on day 4 or 5 counts), what fell in the last 24 hours, and the best day.
function glanceHTML() {
  const ti = todayIndex();
  if (ti < 0) return '';
  const next = state.days.slice(ti, ti + 5);
  const ahead = Math.max(0, sum(next.map((d) => d.snow)) - fallenOf(next[0]));
  const thru = next.length ? dayLabel(next.at(-1).date, state.todayStr) : null;
  const swe = sum(next.map((d) => d.swe || 0));
  const SHORT_TYPE = { 't-wet': 'Heavy', 't-med': 'Medium', 't-light': 'Light', 't-dry': 'Dry powder' };
  const type = ahead >= 2 && swe > 0.25 ? SHORT_TYPE[snowType(sum(next.map((d) => d.snow)) / mmToIn(swe)).cls] : '';
  const l = last24Value();
  const best = bestDay();
  const bl = best ? dayLabel(best.d.date, state.todayStr) : null;
  // Within a week the weekday is enough; the date is in the label for screen readers and on the bars.
  const bestName = !bl ? '' : bl.short === 'Today' ? 'Today' : bl.short === 'Tmw' ? 'Tmrw' : bl.wk;
  return `<div class="glance" role="group" aria-label="Snow at a glance">
    <div class="gl gl-next ${next.some((d) => d.snow >= POWDER_DAY_IN || d.overnight >= 4) ? 'pow' : ''}">
      <div class="gl-k">Next 5 days</div>
      <div class="gl-v">${fmtIn(ahead)}</div>
      <div class="gl-s">${type ? `${type} · ` : ''}thru ${thru ? thru.wk : ''}</div>
    </div>
    <div class="gl gl-24 ${l.shown != null && l.shown >= POWDER_DAY_IN ? 'pow' : ''}" title="${l.src ? `${l.src} ${l.when}` : 'Forecast models\' estimate'}">
      <div class="gl-k">Last 24 hrs</div>
      <div class="gl-v">${l.shown == null ? '–' : `${l.estimate ? '~' : ''}${fmtIn(l.shown)}`}</div>
      <div class="gl-s">${l.shown == null ? 'no reading' : l.kind}</div>
    </div>
    ${best ? `<button class="gl gl-best" data-date="${best.d.date}" aria-label="Best day to ski: ${fullDay(best.d.date)}, ${best.why}">
      <div class="gl-k">Best day</div>
      <div class="gl-v">${bestName}</div>
      <div class="gl-s">${best.short}${best.hold ? `<span class="gl-warn">${best.hold.likely ? 'Wind holds' : 'Windy'}</span>` : ''}</div>
    </button>` : ''}
  </div>`;
}

function last24HTML() {
  const { st, hours, model, src, when, estimate, shown } = last24Value();
  const big = shown != null && shown >= POWDER_DAY_IN;
  const max = Math.max(0.4, ...hours.map((h) => h.snow));
  const bars = hours.map((h) => {
    const ht = h.snow < 0.02 ? 0 : Math.max(3, (h.snow / max) * 44);
    const t = new Date(`${h.time}:00`).toLocaleTimeString('en-US', { hour: 'numeric' }).replace(' ', '').toLowerCase();
    return `<span class="l24-b ${h.hour < 9 || h.hour >= 16 ? 'night' : ''}" title="${t}: ${h.snow >= 0.05 ? fmtIn(h.snow) : 'none'}"><i style="height:${ht}px"></i></span>`;
  }).join('');
  const tick = (h) => new Date(`${h.time}:00`).toLocaleTimeString('en-US', { hour: 'numeric' }).replace(':00', '').replace(' ', '').toLowerCase();
  const depthChart = stationDepthChart(st);
  const chart = depthChart || (hours.length >= 12 ? `<div class="l24-chart" aria-hidden="true">
      <div class="l24-bars">${bars}</div>
      <div class="l24-axis"><span>${tick(hours[0])}</span><span>${tick(hours[Math.floor(hours.length / 2)])}</span><span>now</span></div>
      <div class="l24-cap">When it fell${model != null && !estimate ? ` · models had ${fmtIn(model)}` : ' (model estimate)'}</div>
    </div>` : '');
  const extra = [
    st?.depth != null ? `<div><b>${fmtIn(st.depth)}</b><small>snow depth</small></div>` : '',
    st?.tempF != null ? `<div><b>${Math.round(st.tempF)}°F</b><small>at the station now</small></div>` : '',
  ].join('');
  const label = shown == null ? 'No recent measurement'
    : estimate ? 'Estimated from the forecast models; no station reading' : `${src}${when ? ` · ${when}` : ''}`;
  return `<div class="l24 ${big ? 'big' : ''}" role="group" aria-label="Last 24 hours">
    <div class="l24-main">
      <div class="l24-label">Last 24 hours</div>
      <div class="l24-val">${shown == null ? '–' : `${estimate ? '~' : ''}${fmtIn(shown)}`}</div>
      <div class="l24-src">${label}</div>
    </div>
    ${chart}
    ${extra ? `<div class="l24-side">${extra}</div>` : ''}
  </div>`;
}

// One summary line built from the forecast (no AI, no cost): what's coming, with real
// dates so a storm a week out can't read as this week, then the best day to ski.
function summaryLineHTML() {
  const up = upcoming();
  if (!up.length) return '';
  const day = (d) => {
    const l = dayLabel(d.date, state.todayStr);
    return l.short === 'Today' ? 'today' : l.short === 'Tmw' ? `tomorrow (${fullDay(d.date).slice(4)})` : fullDay(d.date);
  };
  const win = up.slice(0, 10);
  const storms = [];
  win.forEach((d, i) => {
    if (d.snow < 1) return;
    const last = storms[storms.length - 1];
    if (last && last.end === i - 1) { last.end = i; last.days.push(d); } else storms.push({ start: i, end: i, days: [d] });
  });
  const parts = [];
  const fell = fallenOf(win[0]);
  if (fell >= 1) parts.push(`${fmtIn(fell)} has fallen since 4 pm yesterday.`);
  if (!storms.length) {
    parts.push(`${fell >= 1 ? 'Then dry' : 'No real snow'} for the next 10 days${sum(up.slice(10, 15).map((d) => d.snow)) >= 1 ? ', with a little possible after that' : ''}.`);
  } else {
    const st = storms[0];
    const total = Math.max(0, sum(st.days.map((d) => d.snow)) - (st.start === 0 ? fell : 0));
    const swe = sum(st.days.map((d) => d.swe));
    const quality = swe > 0.25 && total >= 2 ? `, ${snowType(sum(st.days.map((d) => d.snow)) / mmToIn(swe)).label.toLowerCase()}` : '';
    const span = st.days.length === 1 ? day(st.days[0]) : `${day(st.days[0])} through ${day(st.days.at(-1))}`;
    const lead = st.start >= 2 ? `Next snow: ${span}, about ${fmtIn(total)}`
      : fell >= 1 && st.start === 0 ? `About ${fmtIn(total)} more ${st.days.length > 1 ? `through ${day(st.days.at(-1))}` : 'today'}`
      : `Snow ${span}: about ${fmtIn(total)}`;
    if (total >= 0.5) parts.push(`${lead}${quality}.`);
    if (storms[1]) parts.push(`Another round ${day(storms[1].days[0])}, about ${fmtIn(sum(storms[1].days.map((d) => d.snow)))}.`);
  }
  const best = bestDay();
  return `<p class="summary-line">${parts.join(' ')}${best ? ` <span class="sl-best">⛷️ <b>Best day to ski: ${fullDay(best.d.date)}</b>, ${best.why}.</span>` : ''}</p>`;
}

// Where the past/forecast strip was scrolled, kept across re-renders of the same resort
// (only once its measured days are in place, so the first auto-scroll lands correctly).
let stripScroll = { resort: null, left: 0 };

function renderSnowSummary() {
  const st = currentStation();
  const keep = stripScroll.resort === state.resortId ? stripScroll.left : null;
  const past = st?.past?.some((d) => d.known) ? `<div class="strip-part past">${pastHTML(st.past)}</div>` : '';
  // Glance tiles first, then the bars, the story and the highlights; the measured Last 24 hours box comes after.
  $('snowSummary').innerHTML = glanceHTML()
    + `<div class="strip-wrap" data-resort="${state.resortId}"><div class="strip">${past}${past ? '<div class="strip-now" aria-hidden="true"><span>Now</span></div>' : ''}
        <div class="strip-part future">${summaryHTML(state.days, state.ens, state.todayStr, { selected: state.selected, firstPeriod: false })}</div></div></div>`
    + summaryLineHTML()
    + '<div id="highlights" class="hl" hidden></div>'
    + last24HTML()
    + `<details class="sum-help"${state.helpOpen ? ' open' : ''}><summary aria-label="Bar colors and how these numbers work"><span class="q-btn">?</span> Bar colors &amp; how these numbers work</summary>
        ${QUALITY_LEGEND}
        <p class="hint">${past ? `<span class="phone-only">Swipe the bars right for the past 5 days. </span>Past days measured at ${st.station} station. ` : ''}Each forecast day runs 4 pm the day before to 4 pm${fallenOf(upcoming()[0]) >= 0.5 ? '; today\'s striped part already fell, and its number is what\'s still coming' : ''}. Snowy days are adjusted down for typical over-forecasting, more so 8+ days out (Models → Forecast check).</p>
      </details>`;
  $('snowSummary').querySelector('.sum-help').addEventListener('toggle', (e) => { state.helpOpen = e.target.open; });
  $('snowSummary').querySelectorAll('button.col').forEach((b) => b.addEventListener('click', () => selectDay(b.dataset.date, true)));
  // The Best day tile opens that day's details on the Daily tab.
  $('snowSummary').querySelector('button.gl-best')?.addEventListener('click', (e) => {
    const date = e.currentTarget.dataset.date;
    state.tab = 'daily';
    store.set('tab', 'daily');
    applyTab();
    selectDay(date, true);
  });
  // On narrow screens the strip scrolls sideways; start at the forecast (past days are a swipe left).
  const wrap = $('snowSummary').querySelector('.strip-wrap');
  wrap.addEventListener('scroll', () => {
    if (wrap.querySelector('.past')) stripScroll = { resort: state.resortId, left: wrap.scrollLeft };
  }, { passive: true });
  if (keep != null) wrap.scrollLeft = keep;
  else if (wrap.scrollWidth > wrap.clientWidth) {
    const target = wrap.querySelector('.future');
    wrap.scrollLeft = target.offsetLeft - 2; // .strip-wrap is position: relative
  }
  renderHighlights();
}

// What each station network is called next to its numbers.
const STATION_KIND = { snotel: 'SNOTEL station', cdec: 'state snow sensor', asws: 'BC snow station', acis: 'NOAA weather station', eccc: 'Environment Canada station' };

// Snow Report: last 24 hours, base, season, snowpack vs. normal, terrain open.
function renderSnowReport() {
  const rep = currentReport(), st = currentStation(), r = resort();
  const cell = (v, label, src) => `<div class="rp"><div class="rp-v">${v}</div><div class="rp-k">${label}</div><div class="rp-s">${src}</div></div>`;
  const cells = [];
  if (rep?.new24 != null) cells.push(cell(fmtIn(rep.new24), 'Last 24 hours', 'resort report'));
  else if (st?.h24 != null) cells.push(cell(fmtIn(st.h24), 'Last 24 hours', 'station'));
  if (rep?.baseDepth != null) cells.push(cell(fmtIn(rep.baseDepth), 'Base depth', rep.depthSrc || 'resort · mid-mountain'));
  else if (st?.depth != null) cells.push(cell(fmtIn(st.depth), 'Snow depth', 'station'));
  if (rep?.season != null) cells.push(cell(fmtIn(rep.season), 'Season snowfall', 'resort report'));
  else if (st?.season != null) cells.push(cell(fmtIn(st.season), 'Season snowfall', 'station, since Oct 1'));
  if (st?.pctNormal != null) cells.push(cell(`${st.pctNormal}%`, 'Snowpack vs. normal', 'snow water, 1991–2020'));
  if (rep?.pctOpen != null) cells.push(cell(`${rep.pctOpen}%`, 'Terrain open', rep.liftsOpen != null ? `${rep.liftsOpen} lifts` : 'resort report'));
  const notes = [];
  if (rep) notes.push(`<a href="${rep.source}" target="_blank" rel="noopener">${r.name} snow report</a>, ${repWhen(rep)}`);
  // No numbers read from the resort (some don't allow it): link to its own report page.
  const own = !rep && typeof REPORT_LINKS !== 'undefined' ? REPORT_LINKS[r.id] : null;
  const ownLink = own ? `<p class="hint"><a href="${own}" target="_blank" rel="noopener">${r.name}'s own snow report →</a></p>` : '';
  const ps = pickedStation(r);
  if (st) notes.push(`${st.station} ${STATION_KIND[ps.source] || 'SNOTEL station'} (${Math.round(mToFt(ps.elev)).toLocaleString()} ft)`);
  $('snowReport').innerHTML = (cells.length
    ? `<div class="report-grid">${cells.join('')}</div><p class="hint">Sources: ${notes.join(' · ')}.</p>`
    : `<p class="hint">${ps?.source === 'eccc'
      ? `${ps.name} (Environment Canada) publishes a week or more late, so there's no current report. Its season history is below.`
      : ps ? `No current reading from the ${ps.name} station.` : `No snow report or nearby snow station for ${r.name}.`}</p>`) + ownLink + stationPickerHTML(r);
  const sel = $('stationPick');
  if (sel) sel.onchange = () => {
    setPickedStation(r, sel.value);
    applyStationPicks();
    state.station = null;
    renderSnowReport();
    loadStation();
    showHistory();
  };
}

// Which snow station the measured numbers come from, when a mountain has more than one
// good one nearby. Saved on this device; the forecast stays tuned to the default station.
function kmBetween(a, b, c, d) {
  const p = Math.PI / 180, x = Math.sin(((c - a) * p) / 2) ** 2 + Math.cos(a * p) * Math.cos(c * p) * Math.sin(((d - b) * p) / 2) ** 2;
  return 12742 * Math.asin(Math.sqrt(x));
}
function stationPickerHTML(r) {
  const all = stationChoices(r).filter((s) => s.source in STATION_KIND);
  if (all.length < 2) return '';
  const cur = pickedStation(r), [bl, bo] = r.base || [r.lat, r.lon];
  const opt = (s, i) => {
    const mi = Math.round(kmBetween(bl, bo, s.lat, s.lon) * 0.621);
    return `<option value="${s.id}" ${s.id === cur?.id ? 'selected' : ''}>${s.name} · ${mi} mi · ${Math.round(mToFt(s.elev)).toLocaleString()} ft${i === 0 ? ' (default)' : ''}</option>`;
  };
  return `<div class="st-pick"><label for="stationPick">Measured at</label><select id="stationPick">${all.map(opt).join('')}</select></div>
    <p class="hint st-pick-note">Stations off the hill can read high or low. Your pick changes the measured snow on this device; the forecast stays tuned to the default.</p>`;
}

// ---------- nearby stations, hour by hour (Mountain tab) ----------

// Every snow station the app knows for this mountain, each with its last 3 days of snow depth.
// Folded shut until tapped; nothing is fetched until then (history.js nearbyStations).
const nearbyState = { seq: 0 };
async function loadNearbyStations() {
  if (state.view !== 'resort') return;
  const r = resort(), card = $('nearbyStationsCard');
  const all = stationChoices(r).filter((s) => s.source in STATION_KIND);
  card.hidden = !all.length;
  if (!all.length || !card.open || state.tab !== 'mountain') return;
  const box = $('nearbyStations'), seq = ++nearbyState.seq;
  if (box.dataset.resort !== r.id) {
    box.dataset.resort = r.id;
    box.innerHTML = '<p class="hint">Loading station readings…</p>';
  }
  const rows = await nearbyStations(r, all);
  if (seq !== nearbyState.seq || r.id !== state.resortId) return;
  box.innerHTML = nearbyStationsHTML(r, rows);
}

// Change in depth as +3", −1" or 0"; "~" when it leans on a once-a-day reading.
const fmtChange = (v, approx) => (v == null ? '–' : `${approx ? '~' : ''}${Math.abs(v) < 0.5 ? '0' : `${v > 0 ? '+' : '−'}${Math.round(Math.abs(v))}`}"`);

// Snow depth over the last 3 days as a small filled line, with faint marks 48 and 24 hours ago.
// Every row shares the same time span so they line up; each has its own depth scale.
function nearbySpark(row, t1) {
  const W = 300, H = 44, t0 = t1 - 72 * 3600e3;
  const pts = row.pts.filter((p) => p.t >= t0 && p.t <= t1);
  if (pts.length < 2) return '<div class="ns-chart ns-nochart">Too few readings to draw</div>';
  const lo = Math.min(...pts.map((p) => p.depth)), hi = Math.max(lo + 4, ...pts.map((p) => p.depth));
  const x = (t) => (((t - t0) / (t1 - t0)) * W).toFixed(1);
  const y = (v) => (H - 4 - ((v - lo) / (hi - lo)) * (H - 10)).toFixed(1);
  const line = pts.map((p) => `${x(p.t)},${y(p.depth)}`).join(' ');
  const area = `${x(pts[0].t)},${H} ${line} ${x(pts.at(-1).t)},${H}`;
  const marks = [48, 24].map((h) => { const mx = x(t1 - h * 3600e3); return `<line class="ns-mark" x1="${mx}" x2="${mx}" y1="0" y2="${H}"/>`; }).join('');
  // Once-a-day readings get a dot each: a zero-length line with round ends, which stays round
  // when the chart stretches to fit the row (a circle would turn into an oval).
  const dots = row.kind === 'daily' ? pts.map((p) => `<line class="ns-dot" x1="${x(p.t)}" x2="${x(p.t)}" y1="${y(p.depth)}" y2="${y(p.depth)}"/>`).join('') : '';
  return `<div class="ns-chart"><svg class="ns-spark" viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" aria-hidden="true">${marks}<polygon points="${area}"/><polyline points="${line}"/>${dots}</svg>
    <div class="ns-axis"><span>3 days ago</span><span>now</span></div></div>`;
}

function nearbyStationsHTML(r, rows) {
  const t1 = Date.now();
  const [bl, bo] = r.base || [r.lat, r.lon];
  const picked = pickedStation(r)?.id, def = r.stations[0]?.id;
  const shown = rows.filter((x) => !x.missing), gone = rows.filter((x) => x.missing);
  const fmtDay = (d) => new Date(d + 'T12:00:00').toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' });
  const NOTE = {
    mixed: 'Hour by hour for the last 30 hours, once a day before that. Our copy of this network updates every 3 hours.',
    daily: 'Read once a day by an observer. The 24 and 48 hour numbers are the new snow they measured.',
  };
  const item = (x) => {
    const s = x.st;
    const mi = Math.round(kmBetween(bl, bo, s.lat, s.lon) * 0.621);
    const tags = [s.id === def && '<span class="ns-tag">default</span>', s.id === picked && s.id !== def && '<span class="ns-tag">your pick</span>'].filter(Boolean).join('');
    const label = x.kind === 'daily' ? 'new snow' : 'change';
    const when = x.kind === 'daily' ? `Read the morning of ${fmtDay(x.readDay)}` : `Last reading ${fmtWhen(x.last)}`;
    const foot = [when, x.tempF != null && `${Math.round(x.tempF)}°F`, NOTE[x.kind]].filter(Boolean).join(' · ');
    return `<li class="ns-row">
      <div class="ns-head"><span class="ns-name">${escHtml(s.name)}</span>${tags}
        <span class="ns-meta">${mi} mi · ${Math.round(mToFt(s.elev)).toLocaleString()} ft · ${STATION_KIND[s.source]}</span></div>
      <div class="ns-body">${nearbySpark(x, t1)}
        <div class="ns-nums">
          <div><b class="${x.d24 >= 1 ? 'up' : ''}">${fmtChange(x.d24, x.approx24)}</b><small>24 hr ${label}</small></div>
          <div><b class="${x.d48 >= 1 ? 'up' : ''}">${fmtChange(x.d48, x.approx48)}</b><small>48 hr ${label}</small></div>
          <div><b>${fmtIn(x.depth)}</b><small>on the ground</small></div>
        </div>
      </div>
      <div class="ns-foot">${foot}</div>
    </li>`;
  };
  const dropped = gone.length ? `<p class="hint">No recent readings from ${gone.map((x) => `${escHtml(x.st.name)} (${x.missing})`).join(', ')}.</p>` : '';
  if (!shown.length) return `<p class="hint">None of the stations near ${escHtml(r.name)} has a recent reading right now.</p>${dropped}`;
  return `<ul class="ns-list">${shown.map(item).join('')}</ul>${dropped}
    <p class="hint">Each line is snow depth over the last 3 days, oldest on the left; the faint marks are 48 and 24 hours ago. The 24 and 48 hour changes are in snow depth, so settling snow can show as a small drop, and sensors wobble by an inch or so. A ~ means part of the change comes from a once-a-day reading. Distances are from the base area. Stations off the hill can read high or low.</p>`;
}

// ---------- hourly charts ----------

// Three stacked panels sharing one time axis (snow, temperature, wind), each with
// its own scale and units. Hover or tap shows the exact values for that hour.
const hourlyData = new Map(); // chart id -> { hours, padL, step }
let hourlySeq = 0;

// Snow, mix or rain for one hour, from how much of its water fell as rain (the same cut-offs as
// precipClass: over 70% rain is rain, over 25% is mix). '' when almost nothing falls (< 0.1 mm).
function hourPrecipType(h) {
  const water = (h.swe || 0) + (h.rain || 0);
  if (water < 0.1) return '';
  const share = (h.rain || 0) / water;
  return share > 0.7 ? 'rain' : share > 0.25 ? 'mix' : 'snow';
}
// Rain hours share the snow axis as snow-equivalent: 1 mm of water draws like ~0.4" of snow (10:1).
const RAIN_BAR_PER_MM = 10 / 25.4;
const hourBarIn = (h) => (['rain', 'mix'].includes(hourPrecipType(h)) ? h.snow + (h.rain || 0) * RAIN_BAR_PER_MM : h.snow);
const hourSnowLevel = (h) => (h.freezeFt == null ? null : h.freezeFt - SNOW_BELOW_FREEZE_FT);

function hourlyChart(hours) {
  if (!hours.length) return '';
  const id = `hc${++hourlySeq}`;
  for (const k of hourlyData.keys()) if (!document.querySelector(`[data-chart="${k}"]`)) hourlyData.delete(k);
  const W = 720, padL = 46, padR = 10, n = hours.length, step = (W - padL - padR) / n;
  hourlyData.set(id, { hours, padL, step });
  const x = (i) => padL + step * (i + 0.5);
  const P = { snow: { y: 48, h: 80 }, sl: { y: 158, h: 60 }, temp: { y: 248, h: 76 }, wind: { y: 354, h: 54 } };
  const H = P.wind.y + P.wind.h + 26;
  const nice = (v, steps) => steps.find((s) => s >= v) ?? Math.ceil(v);
  const snowMax = nice(Math.max(...hours.map(hourBarIn)), [0.1, 0.2, 0.3, 0.5, 0.75, 1, 1.5, 2, 3]);
  const anyRain = hours.some((h) => ['rain', 'mix'].includes(hourPrecipType(h)));
  // Snow level panel: the resort's base to summit plus room around it; a far-off snow level pins to the edge.
  const el = resort().elevations, eFt = { base: mToFt(el.base), mid: mToFt(el.mid), summit: mToFt(el.summit) };
  const slv = hours.map(hourSnowLevel), slKnown = slv.filter((v) => v != null);
  let sLo = Math.floor((Math.min(eFt.base, ...slKnown) - 500) / 1000) * 1000, sHi = Math.ceil((Math.max(eFt.summit, ...slKnown) + 500) / 1000) * 1000;
  sLo = Math.max(0, sLo, Math.floor((eFt.base - 4000) / 1000) * 1000);
  sHi = Math.min(sHi, Math.ceil((eFt.summit + 4000) / 1000) * 1000);
  const temps = hours.map((h) => h.tempF);
  let tLo = Math.floor(Math.min(...temps) / 10) * 10, tHi = Math.ceil(Math.max(...temps) / 10) * 10;
  if (tHi - tLo < 20) tHi = tLo + 20;
  const wMax = Math.ceil(Math.max(10, ...hours.map((h) => h.gust)) / 10) * 10;
  const ys = (v) => P.snow.y + P.snow.h * (1 - v / snowMax);
  const yt = (v) => P.temp.y + P.temp.h * (1 - (v - tLo) / (tHi - tLo));
  const yw = (v) => P.wind.y + P.wind.h * (1 - v / wMax);
  const ysl = (v) => P.sl.y + P.sl.h * (1 - (Math.min(sHi, Math.max(sLo, v)) - sLo) / (sHi - sLo));
  const left = x(0) - step / 2, right = x(n - 1) + step / 2;
  const hourLbl = (hr) => (hr === 0 ? '12a' : hr === 12 ? '12p' : hr < 12 ? `${hr}a` : `${hr - 12}p`);

  let s = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Hourly snow and rain, snow level, temperature and wind">`;
  s += `<defs><pattern id="${id}-mix" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect class="mix-a" width="6" height="6"/><rect class="mix-b" width="3" height="6"/></pattern></defs>`;
  // Lift hours, shaded behind all three panels.
  hours.forEach((h, i) => {
    if (h.hour >= LIFTS_OPEN && h.hour < LIFTS_CLOSE) s += `<rect class="lift-hrs" x="${x(i) - step / 2}" y="${P.snow.y}" width="${step}" height="${P.wind.y + P.wind.h - P.snow.y}"/>`;
  });
  // Day columns: separator line and a header with that day's snow total.
  const starts = hours.map((h, i) => (i === 0 || h.hour === 0 ? i : -1)).filter((i) => i >= 0);
  starts.forEach((a, k) => {
    const b = (starts[k + 1] ?? n) - 1;
    const dayHours = hours.slice(a, b + 1);
    const total = sum(dayHours.map((h) => h.snow));
    const x0 = x(a) - step / 2, x1 = x(b) + step / 2;
    if (a > 0) s += `<line class="day-sep" x1="${x0}" x2="${x0}" y1="6" y2="${P.wind.y + P.wind.h}"/>`;
    if (x1 - x0 > 60) {
      s += `<text class="day-lbl" x="${(x0 + x1) / 2}" y="16" text-anchor="middle">${dayLabel(hours[a].date, state.todayStr).long}</text>`;
      s += `<text class="day-tot ${total >= 0.1 ? 'has' : ''}" x="${(x0 + x1) / 2}" y="31" text-anchor="middle">${total >= 0.1 ? `❄ ${fmtIn(total)}` : 'no snow'}</text>`;
    }
  });
  // Panel titles and scales.
  const panel = (p, title, ticks, y, fmt) => {
    s += `<text class="panel-title" x="${padL}" y="${p.y - 6}">${title}</text>`;
    for (const v of ticks) s += `<line class="grid" x1="${left}" x2="${right}" y1="${y(v)}" y2="${y(v)}"/><text class="axis" x="${padL - 6}" y="${y(v) + 4}" text-anchor="end">${fmt(v)}</text>`;
  };
  panel(P.snow, anyRain ? 'Snow and rain per hour' : 'Snow per hour', [0, snowMax / 2, snowMax], ys, (v) => (v ? `${+v.toFixed(2)}"` : '0'));
  if (anyRain) s += `<text class="panel-note" x="${right}" y="${P.snow.y - 6}" text-anchor="end">rain drawn as snow at 10:1 (1 mm ≈ 0.4")</text>`;
  if (slKnown.length) panel(P.sl, 'Snow level', [sLo, (sLo + sHi) / 2, sHi], ysl, fmtFt);
  panel(P.temp, 'Temperature', [tLo, (tLo + tHi) / 2, tHi], yt, (v) => `${Math.round(v)}°`);
  panel(P.wind, 'Wind', [0, wMax / 2, wMax], yw, (v) => `${v}`);
  // Precipitation bars, colored snow, mix or rain.
  hours.forEach((h, i) => {
    const type = hourPrecipType(h), v = hourBarIn(h);
    if (type === 'rain' || type === 'mix') s += `<rect class="hr-${type}" ${type === 'mix' ? `fill="url(#${id}-mix)"` : ''} x="${x(i) - step * 0.42}" y="${ys(v)}" width="${step * 0.84}" height="${ys(0) - ys(v)}"/>`;
    else if (h.snow >= 0.01) s += `<rect class="hr-snow" x="${x(i) - step * 0.42}" y="${ys(h.snow)}" width="${step * 0.84}" height="${ys(0) - ys(h.snow)}"/>`;
  });
  // Snow level: rain below the line, snow above. Base and summit (and mid when it's the pick) as
  // dashed references; the line is bold where something is falling, faint where it's dry.
  if (slKnown.length) {
    for (const k of ['base', 'mid', 'summit']) {
      if (k === 'mid' && state.elev !== 'mid') continue;
      const on = k === state.elev ? 'on' : '';
      s += `<line class="sl-ref ${on}" x1="${left}" x2="${right}" y1="${ysl(eFt[k])}" y2="${ysl(eFt[k])}"/><text class="sl-lbl ${on}" x="${k === 'mid' ? right - 4 : left + 4}" y="${ysl(eFt[k]) - 3}" text-anchor="${k === 'mid' ? 'end' : 'start'}">${k[0].toUpperCase() + k.slice(1)} ${fmtFtFull(eFt[k])}</text>`;
    }
    s += `<path class="hr-sl-dry" d="${slv.map((v, i) => (v == null ? '' : `${i && slv[i - 1] != null ? 'L' : 'M'}${x(i).toFixed(1)},${ysl(v).toFixed(1)}`)).join('')}"/>`;
    const mid = (a, b) => (a == null || b == null ? a ?? b : (a + b) / 2);
    const wet = hours.map((h, i) => (slv[i] != null && (h.swe || 0) + (h.rain || 0) > 0.1
      ? `M${(x(i) - step / 2).toFixed(1)},${ysl(mid(slv[i - 1], slv[i])).toFixed(1)}L${x(i).toFixed(1)},${ysl(slv[i]).toFixed(1)}L${(x(i) + step / 2).toFixed(1)},${ysl(mid(slv[i], slv[i + 1])).toFixed(1)}` : '')).join('');
    if (wet) s += `<path class="hr-sl" d="${wet}"/>`;
    s += `<text class="panel-note" x="${right}" y="${P.sl.y - 6}" text-anchor="end">rain below the line, snow above · bold while it's falling</text>`;
  }
  // Temperature, with the freezing line labeled.
  if (tLo < 32 && tHi > 32) s += `<line class="freeze" x1="${left}" x2="${right}" y1="${yt(32)}" y2="${yt(32)}"/><text class="freeze-lbl" x="${right - 2}" y="${yt(32) - 4}" text-anchor="end">32° freezing</text>`;
  const path = (vals, y) => vals.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join('');
  s += `<path class="hr-temp" d="${path(temps, yt)}"/>`;
  // Wind and gusts.
  s += `<path class="hr-gust" d="${path(hours.map((h) => h.gust), yw)}"/><path class="hr-wind" d="${path(hours.map((h) => h.wind), yw)}"/>`;
  s += `<text class="panel-note" x="${right}" y="${P.wind.y - 6}" text-anchor="end">mph · solid = wind, dashed = gusts</text>`;
  // Time axis.
  hours.forEach((h, i) => { if (h.hour % 6 === 0) s += `<text class="axis" x="${x(i)}" y="${H - 8}" text-anchor="middle">${hourLbl(h.hour)}</text>`; });
  s += `<line class="hc-cursor" x1="0" x2="0" y1="${P.snow.y - 4}" y2="${P.wind.y + P.wind.h}"/>`;
  return `<div class="hourly-chart" data-chart="${id}"><div class="hc-scroll">${s}</svg></div><div class="hc-tip" hidden></div>
    <p class="legend"><span><i class="sw sw-snow"></i>Snow</span><span><i class="sw sw-mix"></i>Mix</span><span><i class="sw sw-rain"></i>Rain</span><span><i class="sw sw-sl"></i>Snow level</span><span><i class="sw sw-temp"></i>Temperature</span><span><i class="sw sw-wind"></i>Wind</span>
      <span><i class="sw sw-gust"></i>Gusts</span><span><i class="sw sw-lift"></i>Lifts open (9a–4p)</span></p></div>`;
}

// Hover (desktop) or tap (phone) a chart to see that hour's numbers.
function onHourlyPointer(e) {
  const wrap = e.target.closest?.('.hourly-chart');
  document.querySelectorAll('.hourly-chart').forEach((c) => {
    if (c === wrap) return;
    c.querySelector('.hc-tip').hidden = true;
    c.querySelector('.hc-cursor')?.classList.remove('on');
  });
  if (!wrap) return;
  const data = hourlyData.get(wrap.dataset.chart);
  const svg = wrap.querySelector('svg');
  if (!data || !svg) return;
  const pt = svg.createSVGPoint();
  pt.x = e.clientX; pt.y = e.clientY;
  const p = pt.matrixTransform(svg.getScreenCTM().inverse());
  const i = Math.floor((p.x - data.padL) / data.step);
  const h = data.hours[i];
  const tip = wrap.querySelector('.hc-tip'), cursor = wrap.querySelector('.hc-cursor');
  if (!h) { tip.hidden = true; cursor.classList.remove('on'); return; }
  const cx = data.padL + data.step * (i + 0.5);
  cursor.setAttribute('x1', cx); cursor.setAttribute('x2', cx); cursor.classList.add('on');
  const when = `${dayLabel(h.date, state.todayStr).short} ${new Date(`${h.time}:00`).toLocaleTimeString('en-US', { hour: 'numeric' })}`;
  const type = hourPrecipType(h), rainIn = mmToIn(h.rain || 0), sl = hourSnowLevel(h);
  const precip = type === 'rain' ? `Rain ${rainIn.toFixed(2)}"${h.snow >= 0.01 ? `, snow ${h.snow.toFixed(2)}"` : ''}`
    : type === 'mix' ? `Mix: snow ${h.snow.toFixed(2)}", rain ${rainIn.toFixed(2)}"`
    : `Snow ${h.snow >= 0.01 ? `${h.snow.toFixed(2)}"` : 'none'}`;
  tip.innerHTML = `<b>${when}</b><br>${precip}${h.pop != null ? ` · ${h.pop}% chance` : ''}<br>${sl != null ? `Snow level ${fmtFtFull(sl)}<br>` : ''}
    ${Math.round(h.tempF)}°F, feels ${Math.round(h.feelsF)}°<br>Wind ${compass(h.dir)} ${Math.round(h.wind)}, gusts ${Math.round(h.gust)} mph`;
  tip.hidden = false;
  const box = wrap.getBoundingClientRect();
  const left = Math.min(Math.max(8, e.clientX - box.left + 14), box.width - tip.offsetWidth - 8);
  tip.style.left = `${left}px`;
  tip.style.top = `${Math.max(0, e.clientY - box.top - tip.offsetHeight - 14)}px`;
}
document.addEventListener('pointermove', onHourlyPointer);
document.addEventListener('pointerdown', onHourlyPointer);

function renderHourly() {
  const now = nowLocalHour(resort().tz);
  const hours = upcoming().flatMap((d) => d.hours).filter((h) => h.time >= now).slice(0, 72);
  $('hourly').innerHTML = hours.length ? hourlyChart(hours) : '';
}

// ---------- last 15 days of weather (History tab, folded shut) ----------

// Model weather for each hour of the last 15 days at the elevation on screen, for spotting
// freeze-thaw crusts and rain. It's one small Open-Meteo request from the visitor's browser,
// made only once the fold is opened and kept for the visit per mountain and elevation.
const PAST_WX_DAYS = 15;
const pastWxCache = new Map(); // `${resortId}:${elevM}` -> promise of { hours, savedCopy }
function fetchPastWeather(r, elevM) {
  const key = `${r.id}:${elevM}`;
  if (!pastWxCache.has(key)) {
    const q = new URLSearchParams({
      latitude: r.lat, longitude: r.lon, elevation: elevM,
      // Not Open-Meteo's best match: in the US that leans on HRRR, whose past hours hold almost no precipitation.
      hourly: 'temperature_2m,precipitation,snowfall,wind_speed_10m', models: 'ecmwf_ifs',
      past_days: PAST_WX_DAYS, forecast_days: 1, timezone: r.tz, wind_speed_unit: 'mph',
    });
    const p = fetchJSON(`https://api.open-meteo.com/v1/forecast?${q}`).then((data) => {
      // An offline copy isn't kept, so the next open tries the network again.
      if (data.savedCopy) pastWxCache.delete(key);
      return { hours: pastWxHours(data, r.tz), savedCopy: data.savedCopy || null };
    });
    p.catch(() => pastWxCache.delete(key)); // a failed load is tried again on the next open
    pastWxCache.set(key, p);
  }
  return pastWxCache.get(key);
}

// The hours that are over, 15 days' worth. Snow uses the forecast's temperature-based ratio
// (without the station calibration); rain is whatever fell that wasn't snow.
function pastWxHours(data, tz) {
  const h = data.hourly, now = nowLocalHour(tz), out = [];
  (h?.time || []).forEach((t, i) => {
    const c = h.temperature_2m?.[i];
    if (t > now || c == null) return;
    const precip = h.precipitation?.[i];
    const sweMm = snowWaterMm(h.snowfall?.[i] ?? 0, precip);
    const rainMm = Math.max(0, (precip ?? 0) - sweMm);
    out.push({
      time: t, date: t.slice(0, 10), hour: +t.slice(11, 13), tempF: cToF(c), sweMm, rainMm,
      snowIn: mmToIn(sweMm) * snowRatio(c, h.wind_speed_10m?.[i] ?? 0), rainIn: mmToIn(rainMm),
    });
  });
  return out.slice(-PAST_WX_DAYS * 24);
}

// Thaws: stretches above freezing. One starts once the air reaches 33°F and ends once it's
// back down to 31°F, so a temperature hovering right at 32° doesn't count as a string of thaws.
// { from, to, peak }: to is the first hour back below freezing (missing while still thawing).
const WET_MM = 0.1; // an hour counts as rainy or snowy from this much water
function pastThaws(hours) {
  const thaws = [];
  let cur = hours[0]?.tempF > 32 ? { from: hours[0], early: true, peak: -Infinity } : null;
  for (const h of hours) {
    if (!cur && h.tempF >= 33) cur = { from: h, peak: -Infinity };
    if (!cur) continue;
    if (h.tempF <= 31) { cur.to = h; thaws.push(cur); cur = null; } else cur.peak = Math.max(cur.peak, h.tempF);
  }
  if (cur) thaws.push(cur);
  return thaws;
}

const pwWhen = (h) => new Date(`${h.time}:00`).toLocaleString('en-US', { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric' });
const pwHour = (h) => new Date(`${h.time}:00`).toLocaleTimeString('en-US', { hour: 'numeric' });
const pwRain = (x) => (x < 0.005 ? 'none' : x < 0.1 ? `${x.toFixed(2)}"` : `${x.toFixed(1)}"`);

let pastWxDrawn = null; // { hours, padL, step } for the chart's tap/hover readout

// Temperature with the freezing line and thaws shaded, and below it each hour's rain and snow
// (bar height = water, so a rainy hour and a snowy hour compare fairly).
function pastWxChart(hours, thaws) {
  const W = 720, padL = 40, padR = 10, n = hours.length, step = (W - padL - padR) / n;
  pastWxDrawn = { hours, padL, step };
  const x = (i) => padL + step * (i + 0.5);
  const T = { y: 22, h: 120 }, P = { y: 168, h: 36 };
  const H = P.y + P.h + 22;
  const left = padL, right = W - padR;
  const temps = hours.map((h) => h.tempF);
  const tLo = Math.min(20, Math.floor(Math.min(...temps) / 10) * 10);
  const tHi = Math.max(40, Math.ceil(Math.max(...temps) / 10) * 10);
  const yt = (v) => T.y + T.h * (1 - (v - tLo) / (tHi - tLo));
  const wMax = Math.max(1, ...hours.map((h) => h.sweMm + h.rainMm));
  const bar = (mm) => (mm < WET_MM ? 0 : Math.max(1.5, (P.h * mm) / wMax));
  const idx = new Map(hours.map((h, i) => [h.time, i]));

  let s = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Temperature, rain and snow for each hour of the last 15 days">`;
  for (const t of thaws) {
    const a = idx.get(t.from.time), b = t.to ? idx.get(t.to.time) : n;
    s += `<rect class="pw-thaw" x="${(x(a) - step / 2).toFixed(1)}" y="${T.y}" width="${((b - a) * step).toFixed(1)}" height="${T.h}"/>`;
  }
  // Day separators, with the date under each full day.
  const starts = hours.map((h, i) => (i === 0 || h.hour === 0 ? i : -1)).filter((i) => i >= 0);
  let lastMonth = null;
  starts.forEach((a, k) => {
    const b = starts[k + 1] ?? n;
    const x0 = x(a) - step / 2, x1 = x(b - 1) + step / 2;
    if (a > 0) s += `<line class="day-sep" x1="${x0.toFixed(1)}" x2="${x0.toFixed(1)}" y1="${T.y}" y2="${P.y + P.h}"/>`;
    if (x1 - x0 < 30) return;
    const d = new Date(`${hours[a].date}T12:00:00`);
    const mon = d.toLocaleDateString('en-US', { month: 'short' });
    s += `<text class="axis" x="${((x0 + x1) / 2).toFixed(1)}" y="${H - 6}" text-anchor="middle">${mon !== lastMonth ? `${mon} ` : ''}${d.getDate()}</text>`;
    lastMonth = mon;
  });
  // Temperature scale, the freezing line and the hourly temperature.
  s += `<text class="panel-title" x="${padL}" y="${T.y - 8}">Temperature</text>`;
  const tStep = tHi - tLo > 50 ? 20 : 10;
  for (let v = tLo; v <= tHi; v += tStep) s += `<line class="grid" x1="${left}" x2="${right}" y1="${yt(v)}" y2="${yt(v)}"/><text class="axis" x="${padL - 6}" y="${yt(v) + 4}" text-anchor="end">${v}°</text>`;
  s += `<line class="freeze" x1="${left}" x2="${right}" y1="${yt(32)}" y2="${yt(32)}"/><text class="freeze-lbl" x="${right - 2}" y="${yt(32) - 4}" text-anchor="end">32° freezing</text>`;
  s += `<path class="hr-temp" d="${temps.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${yt(v).toFixed(1)}`).join('')}"/>`;
  // Rain and snow: snow at the bottom of each bar, rain stacked on top.
  s += `<text class="panel-title" x="${padL}" y="${P.y - 6}">Rain and snow</text>`;
  s += `<line class="grid" x1="${left}" x2="${right}" y1="${P.y + P.h}" y2="${P.y + P.h}"/>`;
  hours.forEach((h, i) => {
    const bs = bar(h.sweMm), br = bar(h.rainMm), bx = (x(i) - step / 2).toFixed(1), bw = step.toFixed(2);
    if (bs) s += `<rect class="pw-snow" x="${bx}" y="${(P.y + P.h - bs).toFixed(1)}" width="${bw}" height="${bs.toFixed(1)}"/>`;
    if (br) s += `<rect class="pw-rain" x="${bx}" y="${(P.y + P.h - bs - br).toFixed(1)}" width="${bw}" height="${br.toFixed(1)}"/>`;
  });
  s += `<line class="hc-cursor" x1="0" x2="0" y1="${T.y}" y2="${P.y + P.h}"/>`;
  return `<div class="hourly-chart pw-chart"><div class="hc-scroll">${s}</svg></div><div class="hc-tip" hidden></div>
    <p class="legend"><span><i class="sw sw-temp"></i>Temperature</span><span><i class="sw sw-thaw"></i>Above freezing</span>
      <span><i class="sw sw-snow"></i>Snow</span><span><i class="sw sw-rain"></i>Rain</span></p></div>`;
}

// Hover (desktop) or tap (phone) the chart to see that hour.
function onPastWxPointer(e) {
  const wrap = document.querySelector('.pw-chart');
  if (!wrap) return;
  const tip = wrap.querySelector('.hc-tip'), cursor = wrap.querySelector('.hc-cursor'), svg = wrap.querySelector('svg');
  const hide = () => { tip.hidden = true; cursor.classList.remove('on'); };
  if (!pastWxDrawn || !svg || !wrap.contains(e.target)) { hide(); return; }
  const pt = svg.createSVGPoint();
  pt.x = e.clientX; pt.y = e.clientY;
  const p = pt.matrixTransform(svg.getScreenCTM().inverse());
  const i = Math.floor((p.x - pastWxDrawn.padL) / pastWxDrawn.step);
  const h = pastWxDrawn.hours[i];
  if (!h) { hide(); return; }
  const cx = pastWxDrawn.padL + pastWxDrawn.step * (i + 0.5);
  cursor.setAttribute('x1', cx); cursor.setAttribute('x2', cx); cursor.classList.add('on');
  const wet = [h.sweMm >= WET_MM && `Snow ${h.snowIn.toFixed(1)}"`, h.rainMm >= WET_MM && `Rain ${h.rainIn.toFixed(2)}"`].filter(Boolean);
  tip.innerHTML = `<b>${pwWhen(h)}</b><br>${Math.round(h.tempF)}°F${h.tempF > 32 ? ', above freezing' : ''}<br>${wet.join(' · ') || 'Dry'}`;
  tip.hidden = false;
  const box = wrap.getBoundingClientRect();
  tip.style.left = `${Math.min(Math.max(8, e.clientX - box.left + 14), box.width - tip.offsetWidth - 8)}px`;
  tip.style.top = `${Math.max(0, e.clientY - box.top - tip.offsetHeight - 14)}px`;
}
document.addEventListener('pointermove', onPastWxPointer);
document.addEventListener('pointerdown', onPastWxPointer);

function pastWxHTML({ hours, savedCopy }, elevM) {
  if (hours.length < 48) return '<p class="hint">The weather service sent too little data for this spot. Close and reopen to try again.</p>';
  const thaws = pastThaws(hours);
  const cycles = thaws.filter((t) => t.to).length;
  const above = hours.filter((h) => h.tempF > 32).length;
  const rain = sum(hours.map((h) => h.rainIn)), snow = sum(hours.map((h) => h.snowIn));
  const rainHrs = hours.filter((h) => h.rainMm >= WET_MM).length, snowHrs = hours.filter((h) => h.sweMm >= WET_MM).length;
  const warmest = Math.max(...hours.map((h) => h.tempF));
  const stat = (k, v, r) => `<div class="stat"><div class="k">${k}</div><div class="v">${v}</div><div class="r">${r}</div></div>`;
  const tiles = stat('Freeze-thaw cycles', cycles, 'thawed, then refroze')
    + stat('Hours above 32°F', above, `warmest ${Math.round(warmest)}°F`)
    + stat('Rain', pwRain(rain), rainHrs ? `in ${rainHrs} hour${rainHrs === 1 ? '' : 's'}` : 'no rainy hours')
    + stat('Snow', fmtIn(snow), snowHrs ? `in ${snowHrs} hour${snowHrs === 1 ? '' : 's'}` : 'no snowy hours');

  // What the surface likely went through most recently.
  const last = thaws.at(-1);
  let line;
  if (!last) {
    line = above
      ? 'The air only just touched 32°F, never a real thaw.'
      : 'The air stayed below freezing the whole time. Sun can still soften and crust south-facing slopes.';
  } else if (!last.to) {
    line = last.early && thaws.length === 1
      ? `Above freezing the whole 15 days (high ${Math.round(last.peak)}°F).`
      : `Above freezing now, since ${pwWhen(last.from)} (high so far ${Math.round(last.peak)}°F).`;
  } else {
    const since = sum(hours.filter((h) => h.time >= last.to.time).map((h) => h.snowIn));
    const end = last.to.date === last.from.date ? pwHour(last.to) : pwWhen(last.to);
    line = `Last thaw: ${last.early ? `from before ${pwWhen(last.from)}` : pwWhen(last.from)} to ${end}, high ${Math.round(last.peak)}°F. `
      + (since >= 0.5 ? `About ${fmtIn(since)} of snow has fallen since it refroze.` : 'Little or no snow since it refroze, so slopes that softened have likely set up firm or crusty.');
  }
  const from = hours[0];
  return `<p class="hint">Model estimates for ${ftLabel(elevM)}, ${pwWhen(from)} to now. Not measured: the station's measured snow is in Snowfall history above.${savedCopy ? ` Offline: this is the copy saved ${savedCopy.at ? ago(savedCopy.at) : 'earlier'}.` : ''}</p>
    <div class="summary small">${tiles}</div>
    <p class="pw-line">${line}</p>
    ${pastWxChart(hours, thaws)}
    <p class="hint">A thaw counts once the air reaches 33°F and ends when it drops back to 31°F, so temperatures hovering at 32° don't count as many cycles. Snow is the model's snow water turned into inches with the same temperature-based ratio as the forecast, without the station tuning. Data: the European model (ECMWF), from Open-Meteo.</p>`;
}

// Fills the fold for the mountain and elevation on screen, only while it's open on the History tab.
let pastWxSeq = 0;
async function showPastWeather() {
  const card = $('pastWxCard');
  if (!card.open || state.view !== 'resort' || state.tab !== 'history') return;
  const r = resort(), elevM = r.elevations[state.elev], key = `${r.id}:${elevM}`;
  if (card.dataset.shown === key) return;
  card.dataset.shown = key;
  const seq = ++pastWxSeq;
  pastWxDrawn = null;
  $('pastWx').innerHTML = '<p class="hint">Loading the last 15 days…</p>';
  try {
    const res = await fetchPastWeather(r, elevM);
    if (seq !== pastWxSeq) return;
    $('pastWx').innerHTML = pastWxHTML(res, elevM);
    // Open on the newest days; older ones are a swipe to the left on a phone.
    const sc = document.querySelector('#pastWx .hc-scroll');
    if (sc) sc.scrollLeft = sc.scrollWidth;
  } catch (e) {
    if (seq !== pastWxSeq) return;
    delete card.dataset.shown; // tried again on the next open
    $('pastWx').innerHTML = `<p class="status err">Couldn't load the last 15 days: ${escHtml(e.message)}. Close and reopen to try again.</p>`;
  }
}
// Another mountain starts with the fold shut, so browsing mountains on History fetches nothing.
function resetPastWeather() {
  const card = $('pastWxCard');
  card.open = false;
  delete card.dataset.shown;
  pastWxSeq++;
  pastWxDrawn = null;
  $('pastWx').innerHTML = '';
}
$('pastWxCard').addEventListener('toggle', showPastWeather);

// ---------- avalanche danger ----------

const AVY_FRESH_MS = 30 * 60e3; // ask for the zone map again once it's this old
let avyLayer = null; // the zone map (a promise, so overlapping loads share it)
let avyAskedAt = 0;
let avyShown = {}; // the card as drawn: which mountain, and its HTML
function insidePolygon(lon, lat, geom) {
  const polys = geom.type === 'Polygon' ? [geom.coordinates] : geom.type === 'MultiPolygon' ? geom.coordinates : [];
  const inRing = (ring) => {
    let inside = false;
    for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      const [xi, yi] = ring[i], [xj, yj] = ring[j];
      if ((yi > lat) !== (yj > lat) && lon < ((xj - xi) * (lat - yi)) / (yj - yi) + xi) inside = !inside;
    }
    return inside;
  };
  return polys.some((p) => inRing(p[0]) && !p.slice(1).some(inRing));
}
// Distance (deg²) to the nearest zone vertex, for resorts just outside a zone's edge.
function nearZone(lon, lat, geom) {
  const pts = (geom.type === 'Polygon' ? [geom.coordinates] : geom.coordinates).flat(2);
  return Math.min(...pts.map(([x, y]) => (x - lon) ** 2 + (y - lat) ** 2));
}

// Each avalanche center writes its own travel advice, sometimes with simple formatting.
// Keep only these tags (links only to http(s) pages, opened in a new tab); any other tag is
// dropped and its text kept, so nothing in the advice can run code or restyle the page.
const AVY_TAGS = new Set(['P', 'BR', 'UL', 'LI', 'B', 'STRONG', 'I', 'EM', 'A']);
function safeAdvice(html) {
  const out = document.createElement('div');
  const copy = (from, to) => {
    for (const n of from.childNodes) {
      if (n.nodeType === Node.TEXT_NODE) to.append(n.textContent);
      else if (n.nodeType !== Node.ELEMENT_NODE || ['SCRIPT', 'STYLE', 'TEMPLATE', 'NOSCRIPT'].includes(n.tagName)) continue;
      else if (!AVY_TAGS.has(n.tagName)) copy(n, to);
      else {
        const href = (n.getAttribute('href') || '').trim();
        if (n.tagName === 'A' && !/^https?:\/\//i.test(href)) { copy(n, to); continue; }
        const el = document.createElement(n.tagName);
        if (n.tagName === 'A') Object.assign(el, { href, target: '_blank', rel: 'noopener' });
        copy(n, el);
        to.append(el);
      }
    }
  };
  // DOMParser builds an inert document: nothing in it loads or runs.
  copy(new DOMParser().parseFromString(String(html), 'text/html').body, out);
  return out.innerHTML;
}
const escHtml = (t) => String(t ?? '').replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

// The zone map covers every US avalanche center and is large, so it loads only once the
// Mountain tab (where the card is) is open, not on every page view. While the tab stays open
// this runs every minute, so a rating stops showing as today's the minute it expires.
async function loadAvalanche() {
  if (state.view !== 'resort' || state.tab !== 'mountain' || document.hidden) return;
  const r = resort();
  const el = $('avalanche');
  if (avyShown.id !== r.id) { avyShown = { id: r.id, html: '' }; el.innerHTML = '<p class="hint">Loading…</p>'; }
  let html;
  try {
    if (!avyLayer || Date.now() - avyAskedAt > AVY_FRESH_MS) {
      avyAskedAt = Date.now();
      const asked = fetch('https://api.avalanche.org/v2/public/products/map-layer')
        .then((res) => { if (!res.ok) throw new Error(`HTTP ${res.status}`); return res.json(); });
      // With an older map, draw from it meanwhile: a slow or failed answer mustn't leave an expired rating up.
      if (avyLayer) asked.then(() => { avyLayer = asked; loadAvalanche(); }).catch((e) => console.warn('Avalanche update failed', e));
      else avyLayer = asked.catch((e) => { avyLayer = null; throw e; });
    }
    html = avalancheHTML(r, await avyLayer);
  } catch (e) {
    console.warn('Avalanche data unavailable', e);
    html = '<p class="hint">Avalanche danger is unavailable right now.</p>';
  }
  if (r.id !== state.resortId || (avyShown.id === r.id && avyShown.html === html)) return; // unchanged: leave it be
  avyShown = { id: r.id, html };
  el.innerHTML = html;
}
setInterval(loadAvalanche, 60e3);

function avalancheHTML(r, layer) {
  const zones = layer.features.filter((f) => f.geometry);
  let zone = zones.find((f) => insidePolygon(r.lon, r.lat, f.geometry));
  if (!zone) {
    const near = zones.map((f) => [f, nearZone(r.lon, r.lat, f.geometry)]).sort((a, b) => a[1] - b[1])[0];
    if (near && near[1] < 0.3 ** 2) zone = near[0];
  }
  if (!zone) {
    return r.state === 'BC' || r.state === 'AB'
      ? `<p class="hint">Avalanche Canada covers ${escHtml(r.name)}: <a href="https://avalanche.ca/map" target="_blank" rel="noopener">avalanche.ca</a>.</p>`
      : '<p class="hint">No avalanche forecast zone found near this resort.</p>';
  }
  const p = zone.properties;
  const { issued, expires, past, status } = avalancheStatus(p);
  const names = { 1: 'Low', 2: 'Moderate', 3: 'Considerable', 4: 'High', 5: 'Extreme' };
  const rating = `${p.danger_level} – ${names[p.danger_level]}`;
  const color = (c) => (/^#?[\w(),.% ]+$/.test(c || '') ? c : '');
  const link = /^https?:\/\//i.test(p.link || '') ? escHtml(p.link) : 'https://avalanche.org/';
  // Only a current rating gets the danger color and its travel advice.
  const old = status === 'expired' || status === 'undated';
  const badge = old
    ? `<span class="avy-level avy-old">${status === 'expired' ? 'Expired' : 'No date'}</span>`
    : `<span class="avy-level" style="background:${color(p.color)};color:${color(p.font_color)}">${status === 'current' ? rating : p.off_season ? 'Off season' : 'No rating'}</span>`;
  const when = (ms) => new Date(ms).toLocaleString('en-US', { timeZone: r.tz, weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short' });
  const dates = issued == null && expires == null ? (status === 'none' ? '' : 'Issue and expiry times not given')
    : [issued == null ? 'Issue time not given' : `Issued ${when(issued)}`,
      expires == null ? 'Expiry time not given' : `${past ? 'Expired' : 'Expires'} ${when(expires)}`].join('<br>');
  const note = status === 'expired' ? `The last rating was ${rating}. Don’t rely on it: check the full forecast for a new one.`
    : status === 'undated' ? `The listed rating is ${rating}, but it has no expiry time, so it may be old. Check the full forecast.` : '';
  return `<div class="avy">${badge}
      <span><b>${escHtml(p.name)}</b><br><small class="muted">${escHtml(p.center)}</small></span></div>
      ${dates ? `<p class="avy-dates">${dates}</p>` : ''}
      ${note ? `<p class="avy-advice">${note}</p>` : ''}
      ${p.travel_advice && !old && !past ? `<div class="avy-advice">${safeAdvice(p.travel_advice)}</div>` : ''}
      <p class="hint"><a href="${link}" target="_blank" rel="noopener">Full forecast</a> · Backcountry and sidecountry only; inbounds terrain is managed by ski patrol.</p>`;
}

// ---------- trail map ----------

function loadLeaflet() {
  if (window.L) return Promise.resolve();
  const css = document.createElement('link');
  css.rel = 'stylesheet';
  css.href = 'https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.css';
  document.head.append(css);
  return new Promise((ok, fail) => {
    const js = document.createElement('script');
    js.src = 'https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.js';
    js.onload = ok;
    js.onerror = fail;
    document.head.append(js);
  });
}

// Trail map, two ways: the resort's own published trail map (newest winter map on
// skimap.org, data/trail-maps.json; tap for the full-size original), or OpenSkiMap's
// interactive map (runs from OpenStreetMap). Loaded only when the Mountain tab is open.
let trailMaps = null;
state.mapMode = store.get('mapMode') === 'live' ? 'live' : 'resort';
state.mapIdx = 0; // which of a resort's area maps is shown (Vail: Front Side, Back Bowls, Blue Sky Basin)
async function showTrailMap() {
  if (state.view !== 'resort' || state.tab !== 'mountain') return;
  trailMaps ||= fetch('data/trail-maps.json', { cache: 'no-cache' }).then((r) => r.json()).then((d) => d.resorts).catch(() => ({}));
  const all = await trailMaps;
  const r = resort();
  const entry = all[r.id];
  const list = entry?.maps || (entry ? [entry] : []); // older files had one map per resort
  if (state.mapIdx >= list.length) state.mapIdx = 0;
  const mode = list.length ? state.mapMode : 'live';
  document.querySelectorAll('#mapSeg button').forEach((b) => b.classList.toggle('on', b.dataset.map === mode));
  $('mapSeg').hidden = !list.length;
  const box = $('trailMap');
  const key = `${r.id}:${mode}:${mode === 'resort' ? state.mapIdx : ''}`;
  if (box.dataset.key === key) return;
  box.dataset.key = key;
  box.classList.toggle('resort-map', mode === 'resort');
  const site = r.website ? ` · <a href="${r.website}" target="_blank" rel="noopener">${r.name} website →</a>` : '';
  if (mode === 'resort') {
    const m = list[state.mapIdx];
    const full = `https://skimap.org/skimaps/view/${m.id}`;
    const n = list.length;
    // More than one map: thumbnails to switch between the resort's areas.
    const thumbs = n > 1 ? `<div class="map-thumbs" role="group" aria-label="${r.name} maps">${list.map((t, i) =>
      `<button data-map-idx="${i}" class="${i === state.mapIdx ? 'on' : ''}" aria-label="Map ${i + 1} of ${n}" aria-pressed="${i === state.mapIdx}">
        <picture>${t.avif ? `<source srcset="${t.avif.split(' ')[0]}" type="image/avif">` : ''}<img src="${t.img}" alt="" width="${Math.round((56 * t.w) / t.h)}" height="56" decoding="async"></picture></button>`).join('')}</div>` : '';
    box.innerHTML = `${thumbs}<a href="${full}" target="_blank" rel="noopener" title="Open the full-size map">
      <picture>${m.avif ? `<source srcset="${m.avif}" sizes="(min-width: 900px) 860px, 100vw" type="image/avif">` : ''}
        <img class="map-main" src="${m.img}" width="${m.w}" height="${m.h}" alt="${r.name} trail map${n > 1 ? ` ${state.mapIdx + 1} of ${n}` : ''} (${m.year})" decoding="async"></picture></a>`;
    $('mapLinks').innerHTML = `${n > 1 ? `${r.name}'s ${m.year} trail maps: ${n} areas, tap a thumbnail to switch. ` : `${r.name}'s ${m.year} trail map. `}${m.artist ? `Art by ${m.artist}. ` : ''}<a href="${full}" target="_blank" rel="noopener">Open full size to zoom →</a>
      · via <a href="https://skimap.org/skiareas/view/${m.area}" target="_blank" rel="noopener">skimap.org</a>${site}`;
  } else {
    box.innerHTML = `<iframe src="https://openskimap.org/#13.6/${r.lat}/${r.lon}" title="${r.name} ski map" loading="lazy" allow="geolocation"></iframe>`;
    $('mapLinks').innerHTML = `Interactive map: <a href="https://openskimap.org/" target="_blank" rel="noopener">OpenSkiMap</a> (from OpenStreetMap; green easy,
      blue intermediate, black advanced; pinch or scroll to zoom)${site}`;
  }
}
$('mapSeg').addEventListener('click', (e) => {
  const mode = e.target.closest('button')?.dataset.map;
  if (!mode || mode === state.mapMode) return;
  state.mapMode = mode;
  store.set('mapMode', mode);
  showTrailMap();
});
$('trailMap').addEventListener('click', (e) => {
  const b = e.target.closest('button[data-map-idx]');
  if (!b) return;
  state.mapIdx = +b.dataset.mapIdx;
  showTrailMap();
});

// Road-condition sites by state/province (closures, chain and traction laws, cams).
const ROAD_SITES = {
  CO: [['COtrip (CDOT)', 'https://www.cotrip.org/'], ['Colorado traction law', 'https://www.codot.gov/travel/winter-driving/tractionlaw']],
  UT: [['UDOT Traffic', 'https://udottraffic.utah.gov/']],
  CA: [['Caltrans QuickMap', 'https://quickmap.dot.ca.gov/'], ['Highway conditions by number', 'https://roads.dot.ca.gov/']],
  WA: [['WSDOT mountain passes', 'https://wsdot.com/travel/real-time/mountainpasses'], ['WSDOT travel map', 'https://wsdot.com/travel/real-time/map/']],
  OR: [['TripCheck (ODOT)', 'https://www.tripcheck.com/']],
  ID: [['Idaho 511', 'https://511.idaho.gov/']],
  MT: [['Montana 511', 'https://www.511mt.net/']],
  WY: [['WYDOT road conditions', 'https://map.wyoroad.info/']],
  NV: [['NVroads (NDOT)', 'https://www.nvroads.com/']],
  AZ: [['AZ511 (ADOT)', 'https://www.az511.gov/']],
  NM: [['NMRoads (NMDOT)', 'https://nmroads.com/']],
  AK: [['Alaska 511', 'https://511.alaska.gov/']],
  BC: [['DriveBC', 'https://www.drivebc.ca/']],
  AB: [['511 Alberta', 'https://511.alberta.ca/']],
  QC: [['Québec 511', 'https://www.quebec511.info/en/']],
  VT: [['New England 511', 'https://newengland511.org/']],
  NH: [['New England 511', 'https://newengland511.org/']],
  ME: [['New England 511', 'https://newengland511.org/']],
  NY: [['511NY', 'https://511ny.org/']],
  WV: [['WV511', 'https://wv511.org/']],
};
// Canyon roads with their own status page (closures for avalanche control, traction rules).
const COTTONWOODS = ['alta', 'snowbird', 'brighton', 'solitude'];

// Current status of the main road(s) to each mountain (data/roads.json, written every
// 3 hours from free state feeds: Caltrans chain controls, WSDOT pass reports, MDT, DriveBC,
// UDOT Cottonwood Canyons). Mountains without a keyless feed show only the links.
let roadsLoad = null;
const ROAD_STALE_MS = 12 * 3600e3;
// "2:10 PM" today at the mountain, "Sun 2:10 PM" on another day.
function roadWhen(ms) {
  const tz = resort().tz;
  const day = (t) => new Date(t).toLocaleDateString('en-US', { timeZone: tz });
  return new Date(ms).toLocaleString('en-US', { timeZone: tz, ...(day(ms) === day(Date.now()) ? {} : { weekday: 'short' }), hour: 'numeric', minute: '2-digit' });
}
function roadStatusHTML(list) {
  const rows = (list || []).filter((e) => e.at && Date.now() - Date.parse(e.checked || e.at) < ROAD_STALE_MS);
  if (!rows.length) return '';
  const sev = (s) => (s == null ? 'rs-info' : `rs-${Math.max(0, Math.min(3, s))}`);
  const label = ['Open', 'Advisory', 'Restrictions', 'Closed or chains on all'];
  const src = (e) => (/^https:\/\//.test(e.url || '') ? `<a href="${escHtml(e.url)}" target="_blank" rel="noopener">${escHtml(e.source)}</a>` : escHtml(e.source));
  return `<ul class="road-status">${rows.map((e) => `
      <li class="${sev(e.severity)}">
        <span class="rs-dot" ${e.severity == null ? 'aria-hidden="true"' : `role="img" aria-label="${label[e.severity] || ''}"`}></span>
        <div><b>${escHtml(e.road)}:</b> ${escHtml(e.status)}${e.where ? ` <span class="rs-where">near ${escHtml(e.where)}</span>` : ''}
          <span class="rs-meta">· ${roadWhen(Date.parse(e.at))}, ${src(e)}</span>
          ${e.detail ? `<div class="rs-detail">${escHtml(e.detail)}</div>` : ''}</div>
      </li>`).join('')}</ul>
    <p class="rs-note">Checked every 3 hours from the official road feed. Tap a source or the links below for live conditions.</p>`;
}
let roadsLoadedAt = 0;
const ROAD_RELOAD_MS = 30 * 60e3; // the file changes every 3 hours; look again after half an hour
async function showRoadStatus(id) {
  if (!roadsLoad || Date.now() - roadsLoadedAt > ROAD_RELOAD_MS) {
    roadsLoadedAt = Date.now();
    roadsLoad = fetch('data/roads.json', { cache: 'no-cache' }).then((r) => (r.ok ? r.json() : null)).catch(() => null);
  }
  const data = await roadsLoad;
  if (!data) roadsLoad = null; // try again next time
  const box = $('roadStatus');
  if (!box || state.resortId !== id) return;
  box.innerHTML = roadStatusHTML(data?.mountains?.[id]);
  box.hidden = !box.innerHTML;
}

// About: the mountain's vital stats, terrain, passes and nearest airports, from data/about.json
// (built by scripts/about.cjs from OpenSkiMap, Wikipedia and OurAirports; every fact keeps its
// source, and numbers the sources disagree on are left out).
let aboutLoad = null;
const ABOUT_SRC = { both: 'Wikipedia + OpenStreetMap', osm: 'OpenStreetMap', wikipedia: 'Wikipedia', ourairports: 'OurAirports' };
async function renderAbout() {
  if (state.view !== 'resort') return;
  const r = resort();
  $('aboutTitle').textContent = `About ${r.name}`;
  aboutLoad ||= fetch('data/about.json', { cache: 'no-cache' }).then((x) => (x.ok ? x.json() : null)).catch(() => null);
  const data = await aboutLoad;
  if (resort().id !== r.id) return;
  const a = data?.resorts?.[r.id];
  if (!a) { aboutLoad = data ? aboutLoad : null; $('about').innerHTML = `<p class="hint">No details for ${escHtml(r.name)} yet.</p>`; return; }
  const f = a.facts || {};
  const ft = (v) => `${v.toLocaleString()} ft`;
  const stat = (key, label, fmt) => (f[key] ? `<div class="rp"><div class="rp-v">${fmt(f[key].value)}</div><div class="rp-k">${label}</div><div class="rp-s">${ABOUT_SRC[f[key].source] || ''}${f[key].lifts ? ` · lifts reach ${ft(f[key].lifts)}` : ''}</div></div>` : '');
  const stats = [
    stat('top', 'Summit', ft), stat('base', 'Base', ft), stat('vertical', 'Vertical', ft),
    stat('acres', 'Skiable acres', (v) => v.toLocaleString()), stat('runs', 'Runs', String), stat('lifts', 'Lifts', String),
    stat('snowfall', 'Average snowfall', (v) => `${v}"`),
  ].join('');
  const missing = [['acres', 'skiable acres'], ['runs', 'runs'], ['lifts', 'lifts'], ['snowfall', 'average snowfall']].filter(([k]) => !f[k]).map(([, l]) => l);
  const t = f.terrain?.value;
  const terrain = t ? `<h3 class="sub-head">Terrain</h3>
    <div class="terrain-bar" role="img" aria-label="Beginner ${t.beginner}%, intermediate ${t.intermediate}%, advanced ${t.advanced}%, expert ${t.expert}%">
      ${['beginner', 'intermediate', 'advanced', 'expert'].filter((k) => t[k] > 0).map((k) => `<span class="tb-${k}" style="flex:${t[k]}"></span>`).join('')}
    </div>
    <div class="terrain-key">${[['beginner', 'Beginner'], ['intermediate', 'Intermediate'], ['advanced', 'Advanced'], ['expert', 'Expert']].map(([k, l]) => `<span><i class="tb-${k}"></i>${l} ${t[k]}%</span>`).join('')}</div>
    <p class="hint">Share of the runs mapped on OpenStreetMap, by difficulty.</p>` : '';
  const passes = passesFor(r.id);
  const ap = (x) => `${escHtml(x.name)} (${escHtml(x.iata)}), about ${x.miles} miles away`;
  const where = [
    f.town ? `<li><b>Nearest city:</b> ${escHtml(f.town.value)}</li>` : `<li><b>Area:</b> ${escHtml(r.region)}</li>`,
    f.airport ? `<li><b>Nearest airport:</b> ${ap(f.airport.value)}</li>` : '',
    f.bigAirport ? `<li><b>Nearest major airport:</b> ${ap(f.bigAirport.value)}</li>` : '',
  ].join('');
  const own = typeof REPORT_LINKS !== 'undefined' ? REPORT_LINKS[r.id] : null;
  const links = [
    r.website ? `<a class="road-btn primary" href="${escHtml(r.website)}" target="_blank" rel="noopener">${escHtml(r.name)} website →</a>` : '',
    own ? `<a class="road-btn" href="${escHtml(own)}" target="_blank" rel="noopener">Their snow report →</a>` : '',
    a.wiki ? `<a class="road-btn" href="${escHtml(a.wiki.url)}" target="_blank" rel="noopener">Wikipedia →</a>` : '',
  ].join('');
  $('about').innerHTML = `
    ${stats ? `<div class="report-grid">${stats}</div>` : ''}
    ${missing.length ? `<p class="hint">Not listed in our sources: ${missing.join(', ')}.</p>` : ''}
    ${terrain}
    ${passes.length ? `<h3 class="sub-head">Passes</h3><p class="about-pass">${passLinks(r.id)} ${passes.length > 1 ? 'are' : 'is'} good here. Partner resorts can have blackout dates or day limits. Tap a pass to see all its mountains, ranked by the snow coming.</p>` : `<h3 class="sub-head">Passes</h3><p class="hint">Not on the Epic, Ikon or Indy pass.</p>`}
    <p class="about-more"><a href="${browseHref(null, r.state)}">Every ${escHtml(STATE_NAMES[r.state] || r.state)} mountain, ranked by the snow coming →</a></p>
    <h3 class="sub-head">Getting there</h3><ul class="about-list">${where}</ul>
    <div class="road-links">${links}</div>
    <p class="hint about-credit">Sources: ${a.wiki ? `the <a href="${escHtml(a.wiki.url)}" target="_blank" rel="noopener">Wikipedia article</a> (CC BY-SA 4.0), ` : ''}OpenStreetMap contributors via OpenSkiMap (ODbL) and OurAirports. Airport distances are straight-line. Listed elevations are checked against the mapped lifts, and lift counts against OpenStreetMap; numbers the sources disagree on are left out.</p>`;
}

function renderGettingThere() {
  const r = resort();
  const [lat, lon] = r.base;
  const dt = driveTo(r.id);
  const link = ([label, url]) => `<a class="road-btn" href="${url}" target="_blank" rel="noopener">${label} →</a>`;
  const roads = [...(COTTONWOODS.includes(r.id) ? [['Cottonwood Canyons (UDOT)', 'https://cottonwoodcanyons.udot.utah.gov/']] : []), ...(ROAD_SITES[r.state] || [])];
  $('gettingThere').innerHTML = `
    <p class="drive-line">${dt != null ? `🚗 About <b>${fmtDrive(dt)}</b> from ${state.drive.label || 'your location'} in good conditions.` : '🚗 Set your location on Upcoming Snow to see the drive time.'}</p>
    <div class="road-links">
      <a class="road-btn primary" href="https://www.google.com/maps/dir/?api=1&destination=${lat},${lon}" target="_blank" rel="noopener">Google Maps directions →</a>
      <a class="road-btn" href="https://maps.apple.com/?daddr=${lat},${lon}" target="_blank" rel="noopener">Apple Maps →</a>
    </div>
    <h3 class="sub-head">Road conditions</h3>
    <div id="roadStatus" hidden></div>
    <div class="road-links">${roads.map(link).join('')}</div>
    <p class="hint">Directions go to the main base area. Mountain roads close for storms and avalanche control; check before you leave on a powder day.</p>`;
  showRoadStatus(r.id);
}

// ---------- trends, model agreement, best day ----------

// How this day's forecast has changed across the daily forecast logs (data/forecast-trend.json,
// blend water at the resort's SNOTEL station before the lead correction): latest vs ~3 days earlier.
function trendOf(d) {
  const st = resort().stations[0];
  const byDate = st && state.trend?.stations?.[st.id];
  // A ski day runs 4 pm the day before to 4 pm, so it spans two calendar days of the log;
  // add both, per log, for the logs that have both.
  const cur = byDate?.[d.date], prevDay = byDate?.[addDays(d.date, -1)];
  if (!cur || !prevDay) return null;
  const prevByMade = Object.fromEntries(prevDay);
  const series = cur.filter(([m]) => m in prevByMade).map(([m, mm]) => [m, mm + prevByMade[m]]);
  if (series.length < 2) return null;
  const [latestMade, latest] = series.at(-1);
  const cutoff = addDays(latestMade, -3);
  const [olderMade, older] = [...series].reverse().find(([m]) => m <= cutoff) || series[0];
  if (olderMade === latestMade || Math.max(latest, older) < 3) return null; // ~3 mm water ≈ an inch or two of snow
  const pct = older > 0 ? latest / older - 1 : 1;
  if (Math.abs(pct) < 0.25) return null;
  return { pct, olderMade, isNew: older < 1 };
}
const dayName = (date) => new Date(date + 'T12:00:00').toLocaleDateString('en-US', { weekday: 'short' });
function trendText(t) {
  if (t.isNew) return `new since ${dayName(t.olderMade)}`;
  if (t.pct >= 1) return `${(t.pct + 1).toFixed(1).replace('.0', '')}× bigger than on ${dayName(t.olderMade)}`;
  return t.pct > 0 ? `up ${Math.round(t.pct * 100)}% since ${dayName(t.olderMade)}` : `down ${Math.round(-t.pct * 100)}% since ${dayName(t.olderMade)}`;
}
function trendChip(d) {
  const t = trendOf(d);
  // Rising trends only matter on days with real snow; tiny far-out amounts swing wildly.
  if (!t || (t.pct > 0 && d.snow < 1)) return '';
  const up = t.pct > 0;
  const amount = t.isNew ? 'new' : t.pct >= 1 ? `${(t.pct + 1).toFixed(1).replace('.0', '')}×` : `${Math.round(Math.abs(t.pct) * 100)}%`;
  return `<span class="chip ${up ? 'trend-up' : 'trend-down'}" title="Forecast for this day ${trendText(t)}">${up ? '↑' : '↓'} ${amount}</span>`;
}

// How many blend models show real snow this day (≥1" or ≥40% of the blend).
function agreementOf(d) {
  if (d.snow < 1) return null;
  const vals = MODELS.filter((m) => !m.ref && d.perModel[m.id] != null).map((m) => d.perModel[m.id]);
  if (vals.length < 2) return null;
  const need = Math.max(1, 0.4 * (d.rawSnow ?? d.snow));
  return { agree: vals.filter((v) => v >= need).length, total: vals.length };
}
function agreeChip(d) {
  const a = agreementOf(d);
  if (!a) return '';
  const share = a.agree / a.total;
  const cls = share <= 0.34 ? 'agree-low' : share < 0.67 ? 'agree-mid' : 'agree-high';
  return `<span class="chip ${cls}" title="${a.agree} of ${a.total} models show at least ${fmtIn(Math.max(1, 0.4 * (d.rawSnow ?? d.snow)))} this day">${a.agree}/${a.total} models</span>`;
}

// Wind-hold risk from the strongest lift-hours gust. Model gusts are for the model's
// smoothed terrain, not a ridgetop lift, so this is a risk, never a closure call.
const liftGust = (d) => d.liftGust ?? d.gust; // saved forecasts from before liftGust existed
function windHold(d) {
  const g = liftGust(d);
  if (g >= 55) return { likely: true, gust: g, short: 'Holds likely', label: 'Wind holds likely (upper lifts)' };
  if (g >= 40) return { likely: false, gust: g, short: 'Holds possible', label: 'Wind holds possible' };
  return null;
}
function windChip(d) {
  const w = windHold(d);
  if (!w) return '';
  return `<span class="chip wind-hold ${w.likely ? 'likely' : ''}" title="${w.label}: gusts to ${Math.round(w.gust)} mph during lift hours">💨 ${w.short}</span>`;
}

// ---------- crowds and sky ----------

// Day of the month of the nth weekday (0 = Sun) in month m (0-based); n = -1 for the last.
function nthWeekday(y, m, wd, n) {
  if (n < 0) {
    const last = new Date(Date.UTC(y, m + 1, 0));
    return last.getUTCDate() - ((last.getUTCDay() - wd + 7) % 7);
  }
  const first = new Date(Date.UTC(y, m, 1)).getUTCDay();
  return 1 + ((wd - first + 7) % 7) + 7 * (n - 1);
}

// Holiday period a date falls in, from the calendar alone. Long weekends are packed
// every day; holiday weeks are busy on weekdays. Canadian mountains skip US Thanksgiving
// and MLK; BC and Alberta Family Day falls on Presidents' Day, the 3rd Monday of Feb.
const CANADA = ['BC', 'AB', 'QC'];
function holidayOf(date, resortId) {
  const [y, mo, dd] = date.split('-').map(Number);
  const m = mo - 1;
  const prov = RESORTS.find((r) => r.id === resortId)?.state;
  const bc = CANADA.includes(prov);
  const inWeekend = (mondayDay) => dd >= mondayDay - 2 && dd <= mondayDay; // Sat–Mon
  // Thanksgiving Thu–Sun can run into December (Thanksgiving on Nov 28).
  const sinceThu = (Date.UTC(y, m, dd) - Date.UTC(y, 10, nthWeekday(y, 10, 4, 4))) / 86400000;
  if (!bc && sinceThu >= 0 && sinceThu <= 3) return { name: 'Thanksgiving weekend', long: true };
  if ((m === 11 && dd >= 20) || (m === 0 && dd <= 3)) return { name: 'Christmas holidays', long: false };
  if (!bc && m === 0 && inWeekend(nthWeekday(y, 0, 1, 3))) return { name: 'MLK weekend', long: true };
  if (prov !== 'QC' && m === 1 && inWeekend(nthWeekday(y, 1, 1, 3))) return { name: bc ? 'Family Day weekend' : "Presidents' Day weekend", long: true };
  if (m === 2 && dd >= 8 && dd <= 28) return { name: 'spring break', long: false };
  return null;
}

// Best-guess crowds: weekends and holiday weeks are busy, holiday weekends packed,
// and a 6"+ powder morning brings everyone out (one level up).
const CROWD_LABELS = ['Quiet', 'Busy', 'Packed'];
function crowdOf(d, resortId = state.resortId) {
  const dow = new Date(d.date + 'T12:00:00Z').getUTCDay();
  const weekend = dow === 0 || dow === 6;
  const hol = holidayOf(d.date, resortId);
  let level = hol ? (hol.long || weekend ? 2 : 1) : weekend ? 1 : 0;
  const powder = d.overnight >= POWDER_DAY_IN;
  if (powder) level = Math.min(2, level + 1);
  const why = [hol ? hol.name : weekend ? 'weekend' : 'weekday'];
  if (powder) why.push('powder day');
  return { level, label: CROWD_LABELS[level], why: why.join(', ') };
}
// One to three small people, so the level reads from shape as well as the word.
const personSVG = (x) => `<circle cx="${x}" cy="3.2" r="2.2"/><path d="M${x - 3.2} 12v-2.6a3.2 3.2 0 0 1 6.4 0V12z"/>`;
const crowdIcon = (level) => `<svg class="crowd-ico" viewBox="0 0 ${8 + 7 * level} 12" aria-hidden="true">${[0, 1, 2].slice(0, level + 1).map((i) => personSVG(4 + 7 * i)).join('')}</svg>`;
function crowdChip(d) {
  const c = crowdOf(d);
  // Quiet is the normal case, so only Busy and Packed get a chip (the day detail still says Quiet).
  if (c.label === 'Quiet') return '';
  return `<span class="chip crowd lvl-${c.level}" title="Crowds (estimate): ${c.label.toLowerCase()} · ${c.why}">${crowdIcon(c.level)}${c.label}</span>`;
}

// Sky during lift hours from average cloud cover. Days with snow or rain while the
// lifts run get nothing: the snow is already shown.
function skyOf(d, days = state.days) {
  if (d.cloud == null || d.lifts >= 0.1 || d.rainIn >= 0.05) return null;
  const prev = days[days.indexOf(d) - 1];
  // New snow: the previous ski day, or the 24 hours before lifts open.
  const fresh = prev ? Math.max(prev.snow, prev.lifts + d.overnight) : d.overnight;
  if (d.cloud < 30) return fresh >= 4
    ? { key: 'bluebird', label: 'Bluebird', why: `clear after ${fmtIn(fresh)} of new snow` }
    : { key: 'sunny', label: 'Sunny', why: 'mostly clear' };
  if (d.cloud > 80) return { key: 'flat', label: 'Flat light', why: 'overcast, low contrast' };
  return null;
}
function skyChip(d) {
  const s = skyOf(d);
  if (!s) return '';
  return `<span class="chip sky ${s.key}" title="${s.label}: ${Math.round(d.cloud)}% cloud in lift hours, ${s.why}">${s.key === 'flat' ? '🌫️' : '☀️'} ${s.label}</span>`;
}
// Rain/snow line. snowLevel is feet (core.js); resort elevations are meters, so compare in
// meters and print with ftLabel. Rounded to 100 ft: the estimate is no finer than that.
const ftToM = (ft) => ft / 3.28084;
const levelLabel = (ft) => ftLabel(ftToM(Math.round(ft / 100) * 100));
// Rain at the base: precipitation expected (≥ 0.05" of water) and the snow level above the base.
function rainLine(d, r = resort()) {
  const water = mmToIn(d.swe) + d.rainIn;
  if (d.snowLevel == null || water < 0.05 || ftToM(d.snowLevel) <= r.elevations.base) return null;
  const toTop = ftToM(d.snowLevel) >= r.elevations.summit;
  return { toTop, text: toTop ? 'Rain to the summit' : `Rain below ${levelLabel(d.snowLevel)}` };
}
function rainChip(d) {
  const w = rainLine(d);
  if (!w) return '';
  return `<span class="chip rain-line" title="Snow level about ${levelLabel(d.snowLevel)}; the base is ${ftLabel(resort().elevations.base)}">🌧 ${w.text}</span>`;
}

// Best day to ski in the next 7: snow by first chair counts most, then snow while
// open; drier snow, lighter wind and smaller crowds (crowdOf) score higher, plus a
// bluebird bonus (skyOf) for a clear day right after a storm. Dry weeks fall back to weather.
function bestDay({ days = state.days, todayStr = state.todayStr, tz = resort().tz, resortId = state.resortId } = {}) {
  const up = days.slice(Math.max(0, days.findIndex((d) => d.date === todayStr))).slice(0, 7);
  const hour = +nowLocalHour(tz).slice(11, 13);
  const skiable = up.filter((d, i) => !(i === 0 && hour >= LIFTS_CLOSE));
  if (skiable.length < 2) return null;
  const score = (d) => {
    const dry = !d.slr ? 1 : d.slr >= 15 ? 1.25 : d.slr >= 11.5 ? 1.1 : d.slr >= 8 ? 1 : 0.75;
    // One wind factor on lift-hour gusts, stepped at the wind-hold thresholds (no extra hold penalty).
    const g = liftGust(d);
    const wind = g >= 55 ? 0.45 : g >= 40 ? 0.6 : g >= 30 ? 0.8 : 1;
    const cold = d.hi < 10 ? 0.85 : 1;
    const crowds = [1, 0.9, 0.8][crowdOf(d, resortId).level];
    const bluebird = skyOf(d, days)?.key === 'bluebird' ? 2 : 0;
    const weather = ((100 - d.cloud) / 100) * 0.5 + (g < 25 ? 0.5 : 0); // tie-breaker for dry weeks
    return (d.overnight + 0.5 * d.lifts) * dry * wind * cold * crowds + bluebird + weather;
  };
  const best = skiable.reduce((a, d) => (score(d) > score(a) ? d : a));
  const parts = [];
  if (best.overnight >= 1) parts.push(`${fmtIn(best.overnight)} by 9 am${best.slr ? ` (${snowType(best.slr).label.toLowerCase()})` : ''}`);
  else if (best.snow >= 1) parts.push(`${fmtIn(best.snow)} during the day`);
  const sky = skyOf(best, days)?.key;
  if (sky === 'bluebird') parts.push('bluebird after the storm');
  else if (best.snow < 1) parts.push(best.cloud < 30 ? 'sunny' : best.cloud < 70 ? 'partly cloudy' : 'cloudy');
  const bg = liftGust(best);
  const hold = windHold(best);
  parts.push(hold ? `but wind ${hold.likely ? 'will likely' : 'may'} close some lifts (gusts to ${Math.round(bg)} mph)` : bg < 20 ? 'light winds' : `gusts to ${Math.round(bg)} mph`);
  parts.push(`high ${Math.round(best.hi)}°F`);
  if (crowdOf(best, resortId).level) parts.push(`likely ${crowdOf(best, resortId).label.toLowerCase()}`);
  // Short form for the glance tiles: the snow by first chair, else the sky.
  const short = best.overnight >= 1 ? `${fmtIn(best.overnight)} by 9 am` : best.snow >= 1 ? `${fmtIn(best.snow)} in the day`
    : sky === 'bluebird' ? 'Bluebird' : best.cloud < 30 ? 'Sunny' : best.cloud < 70 ? 'Partly cloudy' : 'Cloudy';
  return { d: best, why: parts.join(', '), short, hold };
}

// ---------- daily list ----------

function dayDetail(d, lead) {
  const split = todaySplit(d);
  const conf = confidence(d, lead);
  const r = d.range && !d.past ? d.range : null;
  const models = MODELS.filter((m) => d.perModel[m.id] != null).map((m) => `${m.name}${m.ref ? ' (ref)' : ''} <b>${fmtIn(d.perModel[m.id])}</b>`).join(' · ');
  const rows = d.hours.map((h) => {
    const slr = h.swe > 0.05 ? h.snow / mmToIn(h.swe) : null;
    const hr = new Date(`${h.time}:00`).toLocaleTimeString('en-US', { hour: 'numeric' });
    const open = h.date === d.date && h.hour >= LIFTS_OPEN && h.hour < LIFTS_CLOSE;
    const sep = h.date === d.date && (h.hour === 0 || h.hour === LIFTS_OPEN)
      ? `<tr class="sep"><td colspan="12">${h.hour === 0 ? dayLabel(d.date, state.todayStr).long : 'Lifts open'}</td></tr>` : '';
    return `${sep}<tr class="${open ? 'open' : ''}"><td>${hr}</td><td>${icon({ snow: h.snow * 6, rainIn: mmToIn(h.rain) * 6, cloud: h.cloud })}</td>
      <td class="heat" ${heat(h.snow * 6)}>${h.snow >= 0.05 ? h.snow.toFixed(1) + '"' : ''}</td>
      <td>${slr ? Math.round(slr) + ':1' : ''}</td>
      <td>${h.pop != null ? h.pop + '%' : ''}</td>
      <td>${Math.round(h.tempF)}°</td><td>${Math.round(h.feelsF)}°</td><td>${compass(h.dir)} ${Math.round(h.wind)}</td><td>${Math.round(h.gust)}</td>
      <td>${Math.round(h.rh)}%</td><td>${Math.round(h.cloud)}%</td><td>${h.freezeFt ? (Math.round((h.freezeFt - 1000) / 100) * 100).toLocaleString() : ''}</td></tr>`;
  }).join('');
  return `<div class="detail">
    <p class="d-summary">${daySummary(d)}</p>
    <dl>
      ${split ? `<dt>Already fell</dt><dd>${fmtIn(split.fell)} <span class="muted">since 4 pm yesterday, by the forecast</span></dd>
      <dt>Still to come</dt><dd>${split.ahead >= 0.5 ? `${fmtIn(split.ahead)} by 4 pm` : 'little or none'}</dd>` : ''}
      <dt>Before lifts open</dt><dd>${fmtIn(d.overnight)}</dd>
      <dt>While lifts open</dt><dd>${fmtIn(d.lifts)}</dd>
      ${r ? `<dt>Could be</dt><dd>${fmtRange(r.lo, r.hi)}${conf ? ` · ${conf.toLowerCase()} confidence` : ''}</dd>` : ''}
      ${powderTimesHTML(d)}
      ${d.pop != null ? `<dt>Chance of precip</dt><dd>${d.pop}%</dd>` : ''}
      ${trendOf(d) ? `<dt>Forecast trend</dt><dd>${trendText(trendOf(d))}</dd>` : ''}
      ${agreementOf(d) ? `<dt>Models showing snow</dt><dd>${agreementOf(d).agree} of ${agreementOf(d).total}</dd>` : ''}
      ${d.leadFactor && d.leadFactor < 0.97 ? `<dt>Before over-forecast correction</dt><dd>${fmtIn(d.rawSnow)} <span class="muted">(shown ${Math.round((1 - d.leadFactor) * 100)}% lower)</span></dd>` : ''}
      <dt>Snow water</dt><dd>${mmToIn(d.swe).toFixed(2)}"</dd>
      ${d.rainIn >= 0.05 ? `<dt>Rain</dt><dd>${d.rainIn.toFixed(2)}"</dd>` : ''}
      <dt>Wind (lift hours)</dt><dd>${compass(d.dir)} ${Math.round(d.wind)} mph, gusts ${Math.round(liftGust(d))}</dd>
      ${windHold(d) ? `<dt>Wind holds</dt><dd>💨 ${windHold(d).label} <span class="muted">· model gusts, a risk not a closure</span></dd>` : ''}
      <dt>Feels like</dt><dd>${Math.round(d.feelsLo)}° to ${Math.round(d.feelsHi)}°F</dd>
      <dt>Humidity (lift hours)</dt><dd>${Math.round(d.rh)}%</dd>
      <dt>Cloud cover (lift hours)</dt><dd>${Math.round(d.cloud)}%${skyOf(d) ? ` · ${skyOf(d).label}` : ''}</dd>
      <dt>Crowds</dt><dd>${crowdIcon(crowdOf(d).level)} ${crowdOf(d).label} <span class="muted">· ${crowdOf(d).why}; an estimate from the calendar and new snow</span></dd>
      ${d.snowLevel != null ? `<dt>Snow level</dt><dd>~${levelLabel(d.snowLevel)}${rainLine(d) ? ` <span class="muted">· ${rainLine(d).toTop ? 'rain even at the summit' : `rain below that (base ${ftLabel(resort().elevations.base)})`}</span>` : ''}</dd>` : ''}
    </dl>
    <p class="hint">${models}</p>
    ${hourlyChart(d.hours)}
    <details class="hour-table"><summary>Hourly table</summary>
      <div class="table-wrap"><table>
        <tr><th>Time</th><th></th><th>Snow</th><th>Ratio</th><th>Precip</th><th>Temp</th><th>Feels</th><th>Wind</th><th>Gust</th><th>RH</th><th>Cloud</th><th>Snow lvl</th></tr>
        <tr class="sep"><td colspan="12">From 4 pm the day before</td></tr>${rows}
      </table></div>
    </details>
  </div>`;
}

function renderDays() {
  $('days').innerHTML = upcoming().map((d, i) => {
    const lbl = dayLabel(d.date, state.todayStr);
    const type = d.slr && d.snow >= 0.5 ? snowType(d.slr) : null;
    const open = state.selected === d.date;
    // Today: what's still coming is the number, with what already fell under it. Once it's all
    // down, the fallen amount stands alone, muted, so it can't read as snow on the way.
    const split = todaySplit(d);
    const more = split && split.ahead >= 0.5;
    const snow = !split ? `<span class="d-snow ${d.snow >= POWDER_DAY_IN ? 'big' : ''}">${fmtIn(d.snow)}</span>`
      : more ? `<span class="d-snow ${split.ahead >= POWDER_DAY_IN ? 'big' : ''}">+${fmtIn(split.ahead)}<small>${fmtIn(split.fell)} fell</small></span>`
      : `<span class="d-snow fell">${fmtIn(split.fell)}<small>already fell</small></span>`;
    return `<div class="drow ${open ? 'open' : ''}" data-date="${d.date}">
      <button class="dmain" aria-expanded="${open}">
        <span class="d-day"><b>${lbl.short === 'Today' || lbl.short === 'Tmw' ? lbl.short : lbl.wk}</b><small>${lbl.md}</small></span>
        <span class="d-icon">${icon(d)}</span>
        ${snow}
        <span class="d-type">${type ? `<span class="${type.cls}">${type.label}</span>` : d.rainIn >= 0.05 ? '<span class="t-rain">Rain</span>' : ''}${trendChip(d)}${agreeChip(d)}${windChip(d)}${gustChip(d)}${rainChip(d)}${mixChip(d)}${skyChip(d)}${crowdChip(d)}</span>
        <span class="d-temp">${Math.round(d.hi)}° <small>${Math.round(d.lo)}°</small></span>
        <span class="d-wind">${compass(d.dir)} ${Math.round(d.wind)}<small> mph</small></span>
        <span class="d-chev">›</span>
        <span class="d-sum">${daySummary(d)}</span>
      </button>
      ${open ? dayDetail(d, i) : ''}
    </div>`;
  }).join('');
  $('days').querySelectorAll('.dmain').forEach((b) => b.addEventListener('click', () => selectDay(b.parentElement.dataset.date)));
}

function selectDay(date, scroll) {
  state.selected = state.selected === date && !scroll ? null : date;
  renderDays();
  renderSnowSummary();
  renderPowderRating();
  if (scroll && state.selected) document.querySelector(`.drow[data-date="${date}"]`)?.scrollIntoView({ behavior: 'smooth', block: 'start' });
}

// ---------- powder by time of day, day summaries, snowmaking, day flags ----------
// All worked out from the ski day's own hours with fixed rules (no extra requests).

// A ski day's hours by when they fall. Like the rest of the page, an hour counts at its
// time stamp: night = 4 pm the day before to 9 am, morning = 9 am to noon,
// midday-to-3 = noon to 3 pm, late = 3 pm until lifts close.
const NOON = 12, MID_AFTERNOON = 15;
function partOf(h, d) {
  if (h.date !== d.date || h.hour < LIFTS_OPEN) return 'night';
  if (h.hour < NOON) return 'morning';
  return h.hour < MID_AFTERNOON ? 'afternoon' : 'late';
}
function dayParts(d) {
  const parts = { night: [], morning: [], afternoon: [], late: [] };
  for (const h of d.hours || []) if (!h.empty) parts[partOf(h, d)].push(h);
  return parts;
}

// Powder by time of day. Each period counts the snow that fell since the one before at full
// weight and earlier snow at a share, since it gets skied off (first chair: everything since
// 4 pm; midday: 9–noon plus half the night's; afternoon: noon–3 plus half the morning's and a
// quarter of the night's). Same dryness, wind and thresholds as powderQuality, so on a typical
// overnight storm the first-chair rating matches the day's. Rain on the snow knocks it down.
const POWDER_PERIODS = [
  { key: 'first', label: 'First chair', at: '9 am', since: '4 pm', weights: { night: 1 } },
  { key: 'midday', label: 'Midday', at: 'noon', since: '9 am', weights: { night: 0.5, morning: 1 } },
  { key: 'afternoon', label: 'Afternoon', at: '3 pm', since: 'noon', weights: { night: 0.25, morning: 0.5, afternoon: 1 } },
];
const POWDER_LEVELS = [null,
  { key: 'okay', label: 'Okay', flakes: 1 }, { key: 'good', label: 'Good', flakes: 2 }, { key: 'excellent', label: 'Excellent', flakes: 3 }];
const dryFactor = (slr) => (!slr ? 1 : slr >= 15 ? 1.25 : slr >= 11.5 ? 1.1 : slr >= 8 ? 1 : 0.7);
const windFactor = (gust) => (gust >= 40 ? 0.7 : gust >= 30 ? 0.85 : 1);
function periodPowder(d, p, parts = dayParts(d)) {
  let snow = 0, swe = 0, rain = 0, gust = 0, fresh = 0;
  for (const [part, w] of Object.entries(p.weights)) {
    for (const h of parts[part]) {
      snow += w * h.snow; swe += w * h.swe; rain += w * h.rain;
      gust = Math.max(gust, h.gust ?? 0); // wind since 4 pm packs every layer still lying there
      if (w === 1) fresh += h.snow;
    }
  }
  const slr = swe > 0.25 ? snow / mmToIn(swe) : d.slr;
  const score = snow * dryFactor(slr) * windFactor(gust);
  let level = score >= 6 ? 3 : score >= 3 ? 2 : score >= 1 ? 1 : 0;
  // Rain share of the water (as in precipClass): mostly rain drops two levels, a mix or
  // more than a trace of rain (0.05") drops one. Anything under 0.25 mm is ignored.
  const rainShare = swe + rain > 0 ? rain / (swe + rain) : 0;
  const wet = rain < 0.25 ? 0 : rainShare > 0.7 ? 2 : rainShare >= 0.25 || rain >= 1.27 ? 1 : 0;
  level = Math.max(0, level - wet);
  return { ...p, q: POWDER_LEVELS[level], fresh, gust, wet, score };
}
const powderTimes = (d) => { const parts = dayParts(d); return POWDER_PERIODS.map((p) => periodPowder(d, p, parts)); };
function periodSay(r) {
  const why = r.wet ? (r.wet > 1 ? ', rain on the snow' : ', some rain or mix') : r.q && r.gust >= 30 ? `, gusts to ${Math.round(r.gust)} mph` : '';
  return `${r.label}: ${r.q ? r.q.label : 'no fresh powder'} · ${fmtIn(r.fresh)} since ${r.since}${why}`;
}

// Day detail line: the three periods, or nothing on a day with no powder at any time.
function powderTimesHTML(d) {
  const times = powderTimes(d);
  if (!times.some((r) => r.q) && !powderQuality(d)) return '';
  const item = (r) => `<span class="pt" title="${periodSay(r)}"><small>${r.label}</small> ${r.q ? `<span class="pq">${flakesHTML(r.q.flakes)}</span> ${r.q.label}` : '<span class="muted">–</span>'}</span>`;
  return `<dt>Powder by time</dt><dd class="pt-list">${times.map(item).join('')}</dd>`;
}

// The Daily tab's grid: First chair / Midday / Afternoon by day, past days (model estimates)
// then the next 15. Scrolls sideways on phones, starting at today.
function renderPowderRating() {
  const el = $('powderRating');
  if (!el || !state.days.length) return;
  const old = el.querySelector('.pr-scroll');
  // Keep where it was scrolled, unless it was hidden (another tab) or shows another mountain or elevation.
  const keep = old && old.clientWidth > 0 && old.dataset.resort === state.resortId && old.dataset.elev === state.elev ? old.scrollLeft : null;
  const ti = todayIndex();
  const days = state.days.slice(0, (ti < 0 ? 0 : ti) + 15);
  const cols = days.map((d) => {
    const past = d.date < state.todayStr;
    const lbl = dayLabel(d.date, state.todayStr);
    const times = powderTimes(d);
    const cells = times.map((r) => `<span class="pr-cell" title="${periodSay(r)}">${r.q ? `<span class="pq">${flakesHTML(r.q.flakes)}</span>` : '<i class="pr-none"></i>'}</span>`).join('');
    const say = `${lbl.long}${past ? ' (past, model estimate)' : ''}: ${times.map((r) => `${r.label.toLowerCase()} ${r.q ? r.q.label.toLowerCase() : 'none'}`).join(', ')}`;
    const tag = past ? 'span' : 'button';
    return `<${tag} class="pr-col${past ? ' past' : ''}${d.date === state.todayStr ? ' is-today' : ''}${d.date === state.selected ? ' sel' : ''}" data-date="${d.date}" ${past ? 'role="group" ' : ''}aria-label="${say}"${past ? ' title="Past day: model estimate"' : ''}>
      <span class="pr-head"><span class="b-wk ${lbl.weekend ? 'wknd' : ''}">${lbl.weekend ? lbl.wk.slice(0, 2) : lbl.wk[0]}</span><span class="b-dt ${lbl.weekend ? 'wknd' : ''} ${d.date === state.todayStr ? 'today' : ''}">${+d.date.slice(8)}</span></span>
      ${cells}
    </${tag}>`;
  }).join('');
  const hasPast = days.some((d) => d.date < state.todayStr);
  el.innerHTML = `<div class="pr">
      <div class="pr-labels" aria-hidden="true"><span class="pr-head"></span>${POWDER_PERIODS.map((p) => `<span class="pr-lbl">${p.label}<small>${p.at}</small></span>`).join('')}</div>
      <div class="pr-scroll" data-resort="${state.resortId}" data-elev="${state.elev}"><div class="pr-cols">${cols}</div></div>
    </div>
    <p class="hint pr-note">Fresh, untracked snow at each time: everything since 4 pm by first chair; by midday and afternoon earlier snow counts for less because it gets skied off. Drier snow rates higher; wind and rain rate lower.${hasPast ? ' Dimmed days are past: model estimates, not measured.' : ''}</p>`;
  el.querySelectorAll('button.pr-col').forEach((b) => b.addEventListener('click', () => selectDay(b.dataset.date, true)));
  const sc = el.querySelector('.pr-scroll');
  if (keep != null) sc.scrollLeft = keep;
  else if (sc.scrollWidth > sc.clientWidth) {
    const t = sc.querySelector('.is-today');
    if (t) sc.scrollLeft = t.offsetLeft - 2; // .pr-scroll is position: relative
  }
}

// The Summary tab's highlights, under the snow bars: the next day with powder and its rating by time of day, the
// day in a sentence, and the forecasters' first key message (nws.js). Each line opens the full
// version on the Daily tab.
const HL_DAYS = 10; // beyond this a rating by time of day is guesswork
function renderHighlights() {
  const el = $('highlights');
  if (!el) return;
  const up = upcoming().slice(0, HL_DAYS);
  if (!up.length) { el.hidden = true; el.innerHTML = ''; return; }
  const hour = +nowLocalHour(resort().tz).slice(11, 13);
  const isToday = (d) => d.date === state.todayStr;
  const name = (d) => { const s = dayLabel(d.date, state.todayStr).short; return s === 'Today' ? s : s === 'Tmw' ? 'Tomorrow' : fullDay(d.date); };
  // Today counts only while one of its rated times is still ahead.
  const ahead = { first: 9, midday: 12, afternoon: 15 };
  const pow = up.find((d) => powderTimes(d).some((r) => r.q && (!isToday(d) || hour < ahead[r.key])));
  const row = (go, date, key, body) => `<button class="hl-row" data-go="${go}"${date ? ` data-date="${date}"` : ''}><span class="hl-main"><span class="hl-k">${key}</span>${body}</span><span class="hl-go" aria-hidden="true">›</span></button>`;
  const rating = pow
    ? row('days', pow.date, `Next powder: ${name(pow)}`, `<span class="hl-times">${powderTimes(pow).map((r) => `<span class="hl-t"><small>${r.label}</small><span class="hl-q">${r.q ? `<span class="pq">${flakesHTML(r.q.flakes)}</span> ${r.q.label}` : '<span class="muted">None</span>'}</span></span>`).join('')}</span>`)
    : row('powderRating', '', 'Next powder', `<span class="hl-text">None in the next ${up.length} days.</span>`);
  const day = hour >= LIFTS_CLOSE && isToday(up[0]) && up[1] ? up[1] : up[0];
  const notes = typeof nwsLine !== 'undefined' && nwsLine?.resortId === state.resortId && nwsLine.text
    ? row('nwsCard', '', 'Forecaster notes', `<span class="hl-text hl-clamp">${escHtml(nwsLine.text)}</span>`) : '';
  el.innerHTML = rating + row('days', day.date, name(day), `<span class="hl-text">${daySummary(day)}</span>`) + notes;
  el.hidden = false;
}
$('snowSummary').addEventListener('click', (e) => {
  const b = e.target.closest('.hl-row');
  if (!b) return;
  state.tab = 'daily';
  store.set('tab', 'daily');
  applyTab();
  if (b.dataset.date) selectDay(b.dataset.date, true);
  else $(b.dataset.go).closest('.card').scrollIntoView({ behavior: 'smooth', block: 'start' });
});

// Rain and snow by hour: each wet hour (≥ 0.1 mm of water) is snow, mix (25–70% of the water
// as rain) or rain (> 70%), as in precipClass. A kind counts when it adds up to 1 mm (~0.04").
function precipPhases(d) {
  const hs = (d.hours || []).filter((h) => !h.empty && h.swe + h.rain >= 0.1);
  const kindOf = (h) => { const s = h.rain / (h.rain + h.swe); return s > 0.7 ? 'rain' : s >= 0.25 ? 'mix' : 'snow'; };
  const by = { snow: [], mix: [], rain: [] };
  hs.forEach((h) => by[kindOf(h)].push(h));
  const water = (list) => sum(list.map((h) => h.swe + h.rain));
  const has = (k) => water(by[k]) >= 1;
  const center = (list) => sum(list.map((h) => Date.parse(h.time + ':00Z') * (h.swe + h.rain))) / water(list);
  let kind = null, at = [];
  if (has('snow') && has('rain')) {
    // Changeover: which came first, by the water-weighted middle of each.
    const snowFirst = center(by.snow) < center(by.rain);
    kind = snowFirst ? 'snow-to-rain' : 'rain-to-snow';
    const later = snowFirst ? [...by.rain, ...by.mix] : by.snow;
    const firstLater = later.filter((h) => !snowFirst || Date.parse(h.time + ':00Z') > center(by.snow)).sort((a, b) => (a.time < b.time ? -1 : 1))[0];
    at = firstLater ? [firstLater] : later;
  } else if (has('mix')) { kind = 'mix'; at = by.mix; } else if (has('rain')) { kind = 'rain'; at = by.rain; }
  return { kind, at, by };
}

// "overnight", "in the afternoon", "overnight and through the day"... from where most of the water (or snow) fell.
const PART_WORDS = { night: 'overnight', morning: 'in the morning', afternoon: 'in the afternoon', late: 'in the afternoon' };
function whenPhrase(hours, d, amount = (h) => h.swe + h.rain) {
  const by = {};
  for (const h of hours) { const p = partOf(h, d) === 'late' ? 'afternoon' : partOf(h, d); by[p] = (by[p] || 0) + amount(h); }
  const total = sum(Object.values(by));
  if (!total) return '';
  const main = ['night', 'morning', 'afternoon'].filter((p) => (by[p] || 0) >= 0.25 * total);
  if (main.length === 1) return PART_WORDS[main[0]];
  if (main.length === 3) return 'on and off all day';
  if (main[0] === 'night') return main[1] === 'morning' ? 'overnight into the morning' : 'overnight and in the afternoon';
  return 'during the day';
}

// Day flags: rain, a rain/snow mix or changeover, and gusts of 45+ mph at any hour of the day.
const GUST_FLAG_MPH = 45;
function dayFlags(d) {
  const ph = precipPhases(d);
  const flags = [];
  if (d.rainIn >= 0.05 && (d.snow < 1 || ph.kind === 'rain')) flags.push({ key: 'rain', label: 'Rain', say: `rain, ${d.rainIn.toFixed(2)}" of water` });
  else if (ph.kind && ph.kind !== 'rain') {
    const label = ph.kind === 'snow-to-rain' ? 'Snow to rain' : ph.kind === 'rain-to-snow' ? 'Rain to snow' : 'Rain/snow mix';
    flags.push({ key: 'mix', label, kind: ph.kind, say: `${label.toLowerCase()} ${whenPhrase(ph.at, d)}` });
  }
  if (d.gust >= GUST_FLAG_MPH) flags.push({ key: 'gust', label: `Gusts ${GUST_FLAG_MPH}+`, say: `gusts to ${Math.round(d.gust)} mph` });
  return flags;
}
const flagsSay = (d) => dayFlags(d).map((f) => `, ${f.say}`).join('');
function flagsMark(d) {
  const f = dayFlags(d);
  if (!f.length) return '';
  const say = f.map((x) => x.say[0].toUpperCase() + x.say.slice(1)).join('; ');
  return `<span class="dflags" title="${say}">${f.map((x) => FLAG_ICONS[x.key]).join('')}</span>`;
}
// Daily list chips. Rain is already the row's "Rain" label or rainChip, and lift-hour wind
// holds are windChip, so these only add a mix/changeover and gusts outside that.
function mixChip(d) {
  const f = dayFlags(d).find((x) => x.key === 'mix');
  if (!f) return '';
  const ico = f.kind === 'rain-to-snow' ? '🌧→🌨' : f.kind === 'snow-to-rain' ? '🌨→🌧' : '🌨🌧';
  return `<span class="chip rain-line" title="${f.say[0].toUpperCase() + f.say.slice(1)} at this elevation">${ico} ${f.kind === 'mix' ? 'Mix' : f.label}</span>`;
}
function gustChip(d) {
  const f = dayFlags(d).find((x) => x.key === 'gust');
  if (!f || windHold(d)) return '';
  return `<span class="chip wind-hold" title="Gusts to ${Math.round(d.gust)} mph at some point in the day (${Math.round(liftGust(d))} mph during lift hours)">💨 ${f.label}</span>`;
}

// One or two plain sentences for a ski day, from its own numbers (no AI): when and how much
// snow, its type, rain or a mix, then sky, wind and the high. Kept to about 30 words.
const TYPE_WORDS = { 't-wet': 'heavy and wet', 't-med': 'medium density', 't-light': 'light', 't-dry': 'light and dry' };
function skyWord(cloud) {
  if (cloud == null) return '';
  return cloud < 20 ? 'sunny' : cloud < 45 ? 'mostly sunny' : cloud < 75 ? 'partly cloudy' : cloud < 90 ? 'mostly cloudy' : 'cloudy';
}
function daySummary(d, days = state.days) {
  const first = [], second = [];
  const snow = d.snow, night = d.overnight, lifts = d.lifts;
  const ph = precipPhases(d);
  const line = d.snowLevel != null && typeof resort === 'function' && resort() ? rainLine(d) : null;
  const where = line ? (line.toTop ? ', even up top' : ` below ${levelLabel(d.snowLevel)}`) : '';
  const split = todaySplit(d);
  if (split) {
    const type = snow >= 1 && d.slr ? ` of ${TYPE_WORDS[snowType(d.slr).cls].replace(' density', '-density')} snow` : '';
    first.push(`About ${fmtIn(split.fell)}${type} already fell since 4 pm yesterday, ${split.ahead >= 0.5 ? `with ${fmtIn(split.ahead)} more to come by 4 pm` : 'with little or no more to come'}.`);
  } else if (snow >= 0.5) {
    const light = snow < 1 ? 'Light snow' : 'Snow';
    let s;
    if (ph.kind === 'rain-to-snow') s = `Rain turning to snow ${whenPhrase(ph.at, d)}${where}, about ${fmtIn(snow)}${night >= 0.5 && lifts >= 0.5 ? ` (${fmtIn(night)} by first chair)` : ''}`;
    else if (night >= 0.7 * snow) s = `${light} ${lifts >= 0.1 ? 'mostly ' : ''}overnight, about ${fmtIn(night)} by first chair`;
    else if (lifts >= 0.7 * snow) {
      const when = whenPhrase(dayParts(d).morning.concat(dayParts(d).afternoon, dayParts(d).late), d, (h) => h.snow);
      s = `${light} ${when === 'in the morning' || when === 'in the afternoon' ? when : 'during lift hours'}, about ${fmtIn(lifts)}`;
    } else s = `${light} overnight and during the day, about ${fmtIn(snow)} (${fmtIn(night)} by first chair)`;
    if (snow >= 1 && d.slr) s += `, ${TYPE_WORDS[snowType(d.slr).cls]}`;
    first.push(s + '.');
  } else if (snow >= 0.1) first.push('A few flurries, under half an inch.');

  if (ph.kind === 'snow-to-rain') first.push(`${snow >= 0.5 ? 'Turning to rain' : 'Snow turning to rain'} ${whenPhrase(ph.at, d)}${where}.`);
  else if (ph.kind === 'rain-to-snow' && snow < 0.5) first.push(`Rain turning to snow ${whenPhrase(ph.at, d)}${where}.`);
  else if (ph.kind === 'mix') first.push(`Rain and snow mixed ${whenPhrase(ph.at, d)}${where}.`);
  else if (ph.kind === 'rain' && d.rainIn >= 0.05) first.push(`Rain ${whenPhrase(ph.at, d)}${where}, about ${d.rainIn < 0.1 ? d.rainIn.toFixed(2) : d.rainIn.toFixed(1)}" of water.`);

  // Sky only when the lifts aren't running in snow or rain (that already says it).
  const wetLifts = lifts >= 0.5 || sum(dayParts(d).morning.concat(dayParts(d).afternoon, dayParts(d).late).map((h) => h.rain)) >= 1.27;
  const sky = skyOf(d, days)?.key === 'bluebird' ? 'bluebird' : skyWord(d.cloud);
  const g = liftGust(d);
  const wind = g >= 30 ? `gusts to ${Math.round(g)} mph` : d.wind < 10 ? 'light winds' : `winds around ${Math.round(d.wind)} mph`;
  const high = `high ${Math.round(d.hi)}°F`;
  const dry = !first.length;
  if (dry) second.push(sky ? `Dry and ${sky}` : 'Dry');
  else if (!wetLifts && sky) second.push(sky[0].toUpperCase() + sky.slice(1));
  second.push(wind, high);
  const join = (two) => (first.join(' ') + ' ' + (two.length ? two.join(', ').replace(/^./, (c) => c.toUpperCase()) + '.' : '')).trim();
  let out = join(second);
  // Over ~30 words: drop the sky, then a calm wind.
  const words = (t) => t.split(/\s+/).length;
  if (words(out) > 30 && !dry && second.length > 2) { second.shift(); out = join(second); }
  if (words(out) > 30 && g < 30) { second.splice(second.indexOf(wind), 1); out = join(second); }
  return out;
}

// Snowmaking weather: wet-bulb temperature (Stull 2011) from temperature and humidity, over
// the night before a ski day (4 pm–9 am, when most resorts make snow).
function wetBulbF(tempF, rh) {
  if (tempF == null || rh == null || !(rh > 0)) return null;
  const T = ((tempF - 32) * 5) / 9;
  const RH = Math.min(99, Math.max(5, rh));
  const stull = (t) => t * Math.atan(0.151977 * Math.sqrt(RH + 8.313659)) + Math.atan(t + RH) - Math.atan(RH - 1.676331)
    + 0.00391838 * RH ** 1.5 * Math.atan(0.023101 * RH) - 4.686035;
  // The fit holds from -20 °C up; colder, keep the depression it gives at -20 °C.
  const t = Math.max(-20, T);
  return cToF(Math.min(T, T - (t - stull(t))));
}
const SNOWMAKING = [
  { key: 'prime', label: 'Prime', below: 20, hours: 8 },
  { key: 'good', label: 'Good', below: 24, hours: 6 },
  { key: 'marginal', label: 'Marginal', below: 27, hours: 4 },
];
function snowmakingOf(d) {
  const wbs = dayParts(d).night.map((h) => wetBulbF(h.tempF, h.rh)).filter((x) => x != null);
  if (wbs.length < 12) return null;
  const count = (f) => wbs.filter((w) => w <= f).length;
  const lvl = SNOWMAKING.find((s) => count(s.below) >= s.hours);
  return { key: lvl?.key || 'none', label: lvl?.label || 'None', hours: count(27), coldest: Math.min(...wbs) };
}
function renderSnowmaking() {
  const el = $('snowmaking');
  if (!el) return;
  const nights = upcoming().filter((d) => d.date > state.todayStr).slice(0, 10)
    .map((d) => ({ d, s: snowmakingOf(d), eve: addDays(d.date, -1) })).filter((x) => x.s);
  if (!nights.length) { el.innerHTML = '<p class="hint">No humidity data for the nights ahead.</p>'; return; }
  const tiles = nights.map(({ s, eve, d }) => {
    const lbl = dayLabel(eve, state.todayStr);
    const name = lbl.short === 'Today' ? 'Tonight' : lbl.wk;
    const say = `${name === 'Tonight' ? 'Tonight' : `${lbl.wk} night`} (4 pm ${lbl.wk} to 9 am ${dayLabel(d.date, state.todayStr).wk}): ${s.label}. ${s.hours} hours with wet-bulb at or below 27°F, coldest ${Math.round(s.coldest)}°F`;
    return `<div class="sm-tile sm-${s.key}" title="${say}" aria-label="${say}">
      <span class="sm-day">${name}${name === 'Tonight' ? '' : `<small>${lbl.md}</small>`}</span>
      <b class="sm-rate">${s.label}</b>
      <span class="sm-hrs">${s.hours} hr</span>
      <span class="sm-min">${Math.round(s.coldest)}°F</span>
    </div>`;
  }).join('');
  el.innerHTML = `<div class="sm-row">${tiles}</div>
    <p class="hint sm-note">Wet-bulb temperature (air temperature and humidity together) from 4 pm to 9 am at ${ftLabel(resort().elevations[state.elev])}, the ${state.elev} elevation in the header; most snowmaking happens near the base. Hours = wet-bulb 27°F or colder; °F = coldest. Prime: 8+ hours at 20°F or colder · Good: 6+ at 24°F · Marginal: 4+ at 27°F. Resorts decide when to run their guns.</p>`;
}

// ---------- lift-hours chart ----------

function renderChart() {
  const days = upcoming();
  if (!days.length) { $('chart').innerHTML = ''; return; }
  const W = Math.max(720, days.length * 48), H = 260, padL = 34, padB = 44, padT = 34;
  // Scale to the bars, with headroom. The likely range is a soft band behind each bar,
  // clipped at the top of the chart; its exact numbers are in the tooltip.
  const maxV = Math.max(4, ...days.map((d) => d.snow * 1.35));
  const step = niceStep(maxV);
  const top = Math.ceil(maxV / step) * step;
  const y = (v) => padT + (H - padT - padB) * (1 - Math.min(v, top) / top);
  const bw = (W - padL - 10) / days.length;
  const far = days.findIndex((d, i) => i >= 7); // past a week out the forecast is much less sure
  let s = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Snow before and during lift hours">
    <defs><linearGradient id="lhNight" x1="0" y1="0" x2="0" y2="1"><stop offset="0" class="g-night-top"/><stop offset="1" class="g-night-bot"/></linearGradient>
    <linearGradient id="lhDay" x1="0" y1="0" x2="0" y2="1"><stop offset="0" class="g-day-top"/><stop offset="1" class="g-day-bot"/></linearGradient>
    <pattern id="lhFell" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect class="g-fell" width="3" height="6"/></pattern></defs>`;
  s += `<rect class="today" x="${padL + 3}" y="${padT - 26}" width="${bw - 6}" height="${H - padT - padB + 62}" rx="10"/>`;
  for (let v = step; v <= top; v += step) {
    s += `<line class="grid" x1="${padL}" x2="${W - 5}" y1="${y(v)}" y2="${y(v)}"/><text x="${padL - 8}" y="${y(v) + 4}" text-anchor="end">${v}"</text>`;
  }
  s += `<line class="base" x1="${padL}" x2="${W - 5}" y1="${y(0)}" y2="${y(0)}"/>`;
  if (far > 0) {
    const fx = padL + far * bw;
    s += `<line class="far-line" x1="${fx}" x2="${fx}" y1="${padT - 18}" y2="${y(0)}"/><text class="far-lbl" x="${fx + 6}" y="${padT - 8}">Less certain →</text>`;
  }
  days.forEach((d, i) => {
    const x = padL + i * bw, cx = x + bw / 2;
    const bwid = Math.min(30, bw * 0.58), bx = cx - bwid / 2;
    const r = d.range && d.range.hi - d.range.lo > 0.1 ? d.range : null;
    const split = todaySplit(d);
    const tip = `${fullDay(d.date)}: ${fmtIn(d.snow)} total${split ? ` (${fmtIn(split.fell)} already fell)` : ''} · ${fmtIn(d.overnight)} before lifts open, ${fmtIn(d.lifts)} while open${r ? ` · likely ${fmtRange(r.lo, r.hi)}` : ''}`;
    s += `<g class="bar ${far > 0 && i >= far ? 'far' : ''}" data-date="${d.date}"><title>${tip}</title>`;
    s += `<rect class="hit" x="${x}" y="${padT - 20}" width="${bw}" height="${H - padT - padB + 20}"/>`;
    if (r && d.snow >= 0.1) s += `<rect class="band" x="${bx - 4}" y="${y(r.hi)}" width="${bwid + 8}" height="${Math.max(0, y(r.lo) - y(r.hi))}" rx="${(bwid + 8) / 2}"/>`;
    // Stacked bar with a rounded top: night (before lifts) below, day (while open) above.
    const yTop = y(d.snow), yMid = y(d.overnight), yBase = y(0), rad = Math.min(6, bwid / 2, Math.max(0, yBase - yTop));
    const roundTop = (y0, y1, cls) => (y1 - y0 < 0.5 ? '' : `<path class="${cls}" d="M${bx},${y1} V${y0 + rad} Q${bx},${y0} ${bx + rad},${y0} H${bx + bwid - rad} Q${bx + bwid},${y0} ${bx + bwid},${y0 + rad} V${y1} Z"/>`);
    if (d.snow >= 0.05) {
      if (d.lifts >= 0.05) s += roundTop(yTop, yMid, 'day') + (yBase - yMid >= 0.5 ? `<rect class="night" x="${bx}" y="${yMid}" width="${bwid}" height="${yBase - yMid}"/>` : '');
      else s += roundTop(yTop, yBase, 'night');
    } else s += `<circle class="dry" cx="${cx}" cy="${yBase - 3}" r="2.5"/>`;
    // Today: stripes over the part that already fell, as on the Summary bars.
    if (split) s += `<rect class="fell" x="${bx}" y="${y(split.fell)}" width="${bwid}" height="${yBase - y(split.fell)}"/>`;
    s += '</g>';
    if (split) {
      if (split.ahead >= 0.5) s += `<text class="val ${split.ahead >= POWDER_DAY_IN ? 'pow' : ''}" x="${cx}" y="${yTop - 20}" text-anchor="middle">+${fmtIn(split.ahead)}</text>`;
      s += `<text class="fell-lbl" x="${cx}" y="${yTop - 7}" text-anchor="middle">${fmtIn(split.fell)} fell</text>`;
    } else if (d.snow >= 0.5) s += `<text class="val ${d.snow >= POWDER_DAY_IN ? 'pow' : ''}" x="${cx}" y="${yTop - 7}" text-anchor="middle">${fmtIn(d.snow)}</text>`;
    const lbl = dayLabel(d.date, state.todayStr);
    s += `<text class="day-lbl ${i === 0 ? 'today-lbl' : ''} ${lbl.weekend ? 'wknd' : ''}" x="${cx}" y="${H - padB + 18}" text-anchor="middle">${lbl.short === 'Today' || lbl.short === 'Tmw' ? lbl.short : lbl.wk}</text>`;
    s += `<text class="date-lbl" x="${cx}" y="${H - padB + 33}" text-anchor="middle">${+d.date.slice(5, 7)}/${+d.date.slice(8)}</text>`;
  });
  $('chart').innerHTML = s + '</svg>';
  $('chart').querySelectorAll('.bar').forEach((b) => b.addEventListener('click', () => selectDay(b.dataset.date, true)));
}

// ---------- details ----------

// A round axis step (inches) that gives at most 6 gridlines up to max.
function niceStep(max) {
  return [1, 2, 3, 4, 6, 12, 24, 36, 48, 60, 120, 240].find((st) => max / st <= 6) ?? Math.ceil(max / 6);
}

function heat(v) {
  if (v == null || v < 0.1) return '';
  return `style="background: rgba(95,179,255,${Math.min(0.85, 0.12 + v / 14).toFixed(2)})"`;
}

// ---------- precipitation by model (12-hour blocks) ----------

const MODEL_COLORS = {
  ncep_hrrr_conus: '#e11d48', ncep_nbm_conus: '#16a34a', ecmwf_ifs: '#2563eb', gfs_global: '#f59e0b',
  gem_seamless: '#dc2626', icon_seamless: '#0891b2', ukmo_seamless: '#9333ea',
  ecmwf_aifs025_single: '#64748b', ncep_aigfs025: '#a16207',
};
let stormTotals = false; // table shows running totals instead of per-block amounts
let runTrend = null; // { resortId, elev, delta: { modelId: inches } } from the previous-runs API

// Each ski day splits into two 12-hour blocks: night (4 pm–4 am) and day (4 am–4 pm).
function blocks() {
  return upcoming().flatMap((d) => [
    { label: dayLabel(d.date, state.todayStr), part: 'Night', hours: d.hours.filter((h) => h.date !== d.date || h.hour < 4) },
    { label: dayLabel(d.date, state.todayStr), part: 'Day', hours: d.hours.filter((h) => h.date === d.date && h.hour >= 4) },
  ]).filter((b) => b.hours.length);
}

// Rain / mix / snow / heavy snow, from how much of the water fell as rain.
function precipClass(snowIn, rainIn) {
  if (snowIn < 0.05 && rainIn < 0.01) return '';
  const rainShare = rainIn / (rainIn + snowIn / 10);
  if (rainShare > 0.7) return 'p-rain';
  if (rainShare > 0.25) return 'p-mix';
  return snowIn >= 6 ? 'p-heavy' : 'p-snow';
}

function renderModels() {
  const bl = blocks();
  const head = `<tr><th class="name">Model</th>${bl.map((b) => `<th>${b.label.short}<br><small>${b.part === 'Night' ? 'night' : 'day'}</small></th>`).join('')}<th>Total</th><th title="Change in each model's next-7-day snow since its run 24 hours earlier">vs. yesterday</th></tr>`;
  const row = (name, note, cells, cls, trend) => {
    let run = 0;
    const tds = cells.map((c) => {
      if (!c) return '<td></td>';
      run += c.snow;
      const v = stormTotals ? run : c.snow;
      return `<td class="pcell ${precipClass(c.snow, c.rain)}" title="${fmtIn(c.snow)} snow, ${c.rain.toFixed(2)}&quot; rain">${v >= 0.05 ? v.toFixed(1) : c.rain >= 0.01 ? '0' : ''}</td>`;
    }).join('');
    const total = sum(cells.filter(Boolean).map((c) => c.snow));
    const t = trend == null ? '' : `<span class="${trend >= 0.5 ? 'up' : trend <= -0.5 ? 'down' : 'muted'}">${trend > 0 ? '+' : ''}${trend.toFixed(1)}"</span>`;
    return `<tr class="${cls}"><td class="name">${name}${note ? `<br><small class="muted">${note}</small>` : ''}</td>${tds}<td><b>${fmtIn(total)}</b></td><td>${t}</td></tr>`;
  };
  const blendCells = bl.map((b) => ({ snow: sum(b.hours.map((h) => h.snow)), rain: mmToIn(sum(b.hours.map((h) => h.rain))) }));
  const modelCells = (id) => bl.map((b) => {
    const hs = b.hours.filter((h) => h.perModel[id] != null);
    return hs.length >= 6 ? { snow: sum(hs.map((h) => h.perModel[id])), rain: sum(hs.map((h) => h.perRain?.[id] ?? 0)) } : null;
  });
  const trend = runTrend?.resortId === state.resortId && runTrend.elev === state.elev ? runTrend.delta : {};
  const rows = [
    row('Blend', 'weighted', blendCells, 'blend', null),
    // Models with no data here (hidden at this resort, or outside their coverage) get no row.
    ...MODELS.map((m) => [m, modelCells(m.id)]).filter(([, cells]) => cells.some(Boolean))
      .map(([m, cells]) => row(`<i class="mdot" style="background:${MODEL_COLORS[m.id]}"></i>${m.name}`, m.note, cells, m.ref ? 'ref' : '', trend[m.id] ?? null)),
  ];
  $('models').innerHTML = `<table class="ptable">${head}${rows.join('')}</table>`;
  renderRuns();
}

// How each model's next-7-day snow changed since its run 24 hours earlier. The
// previous-runs API reports raw model snowfall, so the change is scaled into our
// calibrated inches using each model's current calibrated/raw ratio.
async function loadRunTrend() {
  if (state.view !== 'resort' || state.tab !== 'models') return;
  const r = resort(), elev = state.elev;
  if (runTrend?.resortId === r.id && runTrend.elev === elev) return;
  const ids = MODELS.map((m) => m.id);
  const q = new URLSearchParams({
    latitude: r.lat, longitude: r.lon, elevation: r.elevations[elev], hourly: 'snowfall,snowfall_previous_day1,snowfall_previous_day2',
    models: ids.join(','), forecast_days: 7, timezone: r.tz,
  });
  try {
    const data = await (await fetch(`https://previous-runs-api.open-meteo.com/v1/forecast?${q}`)).json();
    const h = data.hourly, now = nowLocalHour(r.tz);
    const ours = Object.fromEntries(upcoming().flatMap((d) => d.hours).map((x) => [x.time, x]));
    const delta = {};
    for (const id of ids) {
      const cur = h[`snowfall_${id}`], prev = h[`snowfall_previous_day1_${id}`];
      if (!cur || !prev) continue;
      let curRaw = 0, prevRaw = 0, ourTotal = 0, n = 0;
      h.time.forEach((t, i) => {
        if (t < now || cur[i] == null || prev[i] == null) return;
        curRaw += cur[i]; prevRaw += prev[i]; ourTotal += ours[t]?.perModel[id] ?? 0; n++;
      });
      if (n < 24) continue;
      // Raw cm → our inches: use this model's own ratio when it has snow, else Open-Meteo's 7:1 → ~10:1.
      const f = curRaw >= 0.5 ? ourTotal / curRaw : (10 / 7) / 2.54;
      delta[id] = ourTotal - prevRaw * f;
    }
    const runs = lastRuns(h, ids, ours, now);
    if (r.id !== state.resortId) return;
    runTrend = { resortId: r.id, elev, delta, runs };
    renderModels();
  } catch (e) {
    console.warn('Previous runs unavailable', e);
    runsFailed = `${r.id}:${elev}`;
    renderRuns();
  }
}

// Each model's next-7-day snow as forecast by its run now, 24 h ago and 48 h ago, over the same
// valid hours, in our calibrated inches (same conversion as the "vs. yesterday" change).
// A model whose run from 48 h ago doesn't reach far enough (HRRR, or the end of a 7-day model)
// compares only its last two runs. h: the previous-runs API's hourly block; ours: time -> hour.
// Returns { modelId: { d2, d1, now, hours } } with d2 null when only two runs line up.
function lastRuns(h, ids, ours, now) {
  const out = {};
  for (const id of ids) {
    const cur = h[`snowfall_${id}`], p1 = h[`snowfall_previous_day1_${id}`], p2 = h[`snowfall_previous_day2_${id}`];
    if (!cur || !p1) continue;
    const tally = (useP2) => {
      let c = 0, a = 0, b = 0, ourTotal = 0, n = 0;
      h.time.forEach((t, i) => {
        if (t < now || cur[i] == null || p1[i] == null || (useP2 && p2?.[i] == null)) return;
        c += cur[i]; a += p1[i]; b += useP2 ? p2[i] : 0; ourTotal += ours[t]?.perModel[id] ?? 0; n++;
      });
      const f = c >= 0.5 ? ourTotal / c : (10 / 7) / 2.54;
      return { d2: useP2 ? b * f : null, d1: a * f, now: ourTotal, hours: n };
    };
    const three = p2 ? tally(true) : null;
    const row = three && three.hours >= 24 ? three : tally(false);
    if (row.hours >= 24) out[id] = row;
  }
  return out;
}

// Rising / falling / steady, from the oldest run shown to now: a change of 1" and 15% or more.
function runTrendWord(row) {
  const old = row.d2 ?? row.d1, ch = row.now - old;
  const big = Math.max(1, 0.15 * Math.max(old, row.now));
  return ch >= big ? 'rising' : ch <= -big ? 'falling' : 'steady';
}

let runsFailed = null; // "resortId:elev" whose previous runs couldn't be loaded

function renderRuns() {
  const el = $('runs');
  if (!el) return;
  const key = `${state.resortId}:${state.elev}`;
  const t = runTrend?.resortId === state.resortId && runTrend.elev === state.elev ? runTrend.runs : null;
  if (!t) { el.innerHTML = `<p class="hint">${runsFailed === key ? 'Earlier model runs are unavailable right now.' : 'Loading earlier model runs…'}</p>`; return; }
  const rows = MODELS.filter((m) => t[m.id]).map((m) => {
    const row = t[m.id], word = runTrendWord(row);
    const days = row.hours / 24;
    const covers = days < 6.5 ? `<br><small class="muted">next ${days < 1.5 ? `${Math.round(row.hours)} hr` : `${Math.round(days * 2) / 2} days`}</small>` : '';
    const arrow = { rising: '↑', falling: '↓', steady: '→' }[word];
    return `<tr class="${m.ref ? 'ref' : ''}"><td class="name"><i class="mdot" style="background:${MODEL_COLORS[m.id]}"></i>${m.name}${covers}</td>
      <td>${row.d2 == null ? '<span class="muted" title="Its run 48 hours ago doesn\'t reach these hours">–</span>' : fmtIn(row.d2)}</td><td>${fmtIn(row.d1)}</td><td><b>${fmtIn(row.now)}</b></td>
      <td class="run-word ${word === 'rising' ? 'up' : word === 'falling' ? 'down' : 'muted'}" title="${word}">${arrow}<span class="run-word-text"> ${word}</span></td></tr>`;
  });
  el.innerHTML = rows.length
    ? `<table class="ptable runs-table"><tr><th class="name">Model</th><th>2 days<br>ago</th><th>Yester&shy;day</th><th>Now</th><th>Trend</th></tr>${rows.join('')}</table>`
    : '<p class="hint">No model has enough overlapping hours to compare its runs.</p>';
}

// ---------- forecast range (cumulative snowfall by model) ----------

function renderRange() {
  syncRangeSeg();
  if (rangeKind !== 'snow') return renderRangeWeather(rangeKind);
  const up = upcoming().slice(0, 15);
  if (!up.length) { $('range').innerHTML = ''; return; }
  const W = 720, H = 240, padL = 34, padR = 12, top = 14, bottom = 30;
  const x = (i) => padL + ((W - padL - padR) * (i + 1)) / up.length;
  const cum = (vals) => { let t = 0; return vals.map((v) => (v == null ? null : (t += v))); };
  const blend = cum(up.map((d) => d.snow));
  const lines = MODELS.map((m) => {
    const vals = [];
    for (const d of up) { if (d.perModel[m.id] == null) break; vals.push(d.perModel[m.id]); }
    return { m, pts: cum(vals) };
  }).filter((l) => l.pts.length);
  // Likely range of the running total, from ensemble members that cover every day so far.
  const band = up.map((d, i) => {
    const days = up.slice(0, i + 1).map((x) => state.ens[x.date] || {});
    const keys = Object.keys(days[0]).filter((k) => days.every((e) => k in e));
    return scaledRangeOf(blend[i], Object.fromEntries(keys.map((k) => [k, sum(days.map((e) => e[k]))])));
  });
  const top_ = Math.max(4, ...blend, ...lines.flatMap((l) => l.pts), ...band.map((b) => b?.hi ?? 0));
  const step = niceStep(top_);
  const yMax = Math.ceil(top_ / step) * step;
  const y = (v) => top + (H - top - bottom) * (1 - v / yMax);
  let s = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Cumulative snowfall by model">`;
  for (let v = 0; v <= yMax; v += step) s += `<line class="grid" x1="${padL}" x2="${W - padR}" y1="${y(v)}" y2="${y(v)}"/><text x="${padL - 6}" y="${y(v) + 4}" text-anchor="end">${v}"</text>`;
  up.forEach((d, i) => { if (i % 2 === 0) s += `<text x="${x(i)}" y="${H - 12}" text-anchor="middle">${dayLabel(d.date, state.todayStr).short}</text>`; });
  const pts = band.map((b, i) => (b ? [x(i), b] : null)).filter(Boolean);
  if (pts.length > 1) s += `<path class="rng-band" d="M${pts.map(([px, b]) => `${px},${y(b.hi)}`).join('L')}L${pts.slice().reverse().map(([px, b]) => `${px},${y(b.lo)}`).join('L')}Z"/>`;
  const path = (vals) => vals.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join('');
  for (const l of lines) s += `<path class="m-line ${l.m.ref ? 'ref' : ''}" style="stroke:${MODEL_COLORS[l.m.id]}" d="${path(l.pts)}"><title>${l.m.name}: ${fmtIn(l.pts.at(-1))}</title></path>`;
  s += `<path class="blend-line" d="${path(blend)}"/>`;
  // Legend under the chart, biggest total first.
  const legend = [{ name: 'Blend', v: blend.at(-1), cls: 'blend' }, ...lines.map((l) => ({ name: l.m.name, v: l.pts.at(-1), color: MODEL_COLORS[l.m.id], ref: l.m.ref }))]
    .sort((a, b) => b.v - a.v)
    .map((l) => `<span class="${l.ref ? 'muted' : ''}"><i class="mline ${l.cls || ''} ${l.ref ? 'ref' : ''}" ${l.color ? `style="border-color:${l.color}"` : ''}></i>${l.name} <b>${fmtIn(l.v)}</b></span>`).join('');
  $('range').innerHTML = s + `</svg><div class="q-legend range-legend">${legend}</div>`;
}

// The same card can show each model's temperature, wind, gusts or snow level instead of snow.
// Values come from h.pmx (core.js processModels), which saved forecasts leave out.
const RANGE_KINDS = {
  snow: { hint: 'Running snow total by model · shaded = likely range' },
  t: { hint: 'Temperature by model, every 3 hours · thick line = blend · dashed = 32°F', blend: (h) => h.tempF, agg: 'avg', unit: '°' },
  w: { hint: 'Average wind by model, every 3 hours (mph) · thick line = blend', blend: (h) => h.wind, agg: 'avg', unit: ' mph' },
  g: { hint: 'Strongest gust by model in each 3 hours (mph) · thick line = blend', blend: (h) => h.gust, agg: 'max', unit: ' mph' },
  sl: { hint: 'Snow level by model, every 3 hours: rain below the line, snow above · dashed = base and summit', blend: (h) => (h.freezeFt == null ? null : Math.max(0, h.freezeFt - SNOW_BELOW_FREEZE_FT)), agg: 'avg', unit: '′' },
};
let rangeKind = RANGE_KINDS[store.get('rangeKind')] ? store.get('rangeKind') : 'snow';
function syncRangeSeg() {
  document.querySelectorAll('#rangeSeg button').forEach((b) => b.classList.toggle('on', b.dataset.kind === rangeKind));
  $('rangeHint').textContent = RANGE_KINDS[rangeKind].hint;
}
$('rangeSeg').addEventListener('click', (e) => {
  const k = e.target.closest('button')?.dataset.kind;
  if (!k || k === rangeKind || !RANGE_KINDS[k]) return;
  rangeKind = k;
  store.set('rangeKind', k);
  renderRange();
});
const fmtFt = (ft) => `${Math.round(ft / 100) * 100 >= 1000 ? (Math.round(ft / 100) / 10).toLocaleString() + 'k' : Math.round(ft / 100) * 100}′`;
// Exact to 100 ft, for labels and tooltips: 9,500′.
const fmtFtFull = (ft) => `${(Math.round(ft / 100) * 100).toLocaleString()}′`;
const fmtKind = (kind, v) => (v == null ? '–' : kind === 'sl' ? fmtFt(v) : `${Math.round(v)}${RANGE_KINDS[kind].unit}`);

// 3-hour points over the next 15 days: { time, date, hour, blend, models: { id: v } }.
function rangeWeatherPoints(kind) {
  const now = nowLocalHour(resort().tz), K = RANGE_KINDS[kind];
  // From the start of the current 3-hour block on.
  const from = `${now.slice(0, 11)}${String(Math.floor(+now.slice(11, 13) / 3) * 3).padStart(2, '0')}:00`;
  const hours = upcoming().slice(0, 15).flatMap((d) => d.hours).filter((h) => h.time >= from);
  const bins = new Map();
  for (const h of hours) {
    const key = `${h.date}T${Math.floor(h.hour / 3)}`;
    if (!bins.has(key)) bins.set(key, []);
    bins.get(key).push(h);
  }
  const agg = (vals) => (vals.length ? (K.agg === 'max' ? Math.max(...vals) : sum(vals) / vals.length) : null);
  return [...bins.values()].map((hs) => {
    const models = {};
    for (const m of MODELS) {
      const vals = hs.map((h) => h.pmx?.[kind]?.[m.id]).filter((v) => v != null);
      if (vals.length) models[m.id] = agg(vals);
    }
    return { time: hs[0].time, date: hs[0].date, hour: hs[0].hour, blend: agg(hs.map(K.blend).filter((v) => v != null)), models };
  });
}

function renderRangeWeather(kind) {
  const up = upcoming();
  if (!up.length) { $('range').innerHTML = ''; return; }
  // A forecast restored from this device's save has no per-model weather; a fresh one is on its way.
  if (!up.slice(0, 15).flatMap((d) => d.hours).some((h) => h.pmx)) {
    $('range').innerHTML = `<p class="hint range-wait">${state.refreshing ? 'Loading model details…' : 'Model details come with a fresh forecast. Tap refresh to load them.'}</p>`;
    return;
  }
  const pts = rangeWeatherPoints(kind);
  if (pts.length < 2) { $('range').innerHTML = ''; return; }
  const r = resort(), K = RANGE_KINDS[kind];
  const W = 720, H = 240, padL = 42, padR = 12, top = 14, bottom = 30, n = pts.length;
  const x = (i) => padL + ((W - padL - padR) * (i + 0.5)) / n;
  const lines = MODELS.map((m) => ({ m, vals: pts.map((p) => p.models[m.id] ?? null) })).filter((l) => l.vals.some((v) => v != null));
  const blend = pts.map((p) => p.blend);
  const all = [...blend, ...lines.flatMap((l) => l.vals)].filter((v) => v != null);
  const elevFt = { base: mToFt(r.elevations.base), mid: mToFt(r.elevations.mid), summit: mToFt(r.elevations.summit) };
  let lo, hi, step;
  if (kind === 't') {
    lo = Math.min(...all, 32); hi = Math.max(...all, 32);
    step = hi - lo > 60 ? 20 : 10;
  } else if (kind === 'sl') {
    lo = Math.max(0, Math.min(...all, elevFt.base)); hi = Math.max(...all, elevFt.summit);
    step = [500, 1000, 2000, 2500, 5000].find((st) => (hi - lo) / st <= 6) ?? 5000;
  } else {
    lo = 0; hi = Math.max(10, ...all);
    step = [5, 10, 20, 25, 50].find((st) => hi / st <= 5) ?? 50;
  }
  lo = Math.floor(lo / step) * step; hi = Math.ceil(hi / step) * step;
  if (hi === lo) hi = lo + step;
  const y = (v) => top + (H - top - bottom) * (1 - (v - lo) / (hi - lo));
  let s = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${K.hint}">`;
  for (let v = lo; v <= hi + 1e-9; v += step) s += `<line class="grid" x1="${padL}" x2="${W - padR}" y1="${y(v)}" y2="${y(v)}"/><text x="${padL - 6}" y="${y(v) + 4}" text-anchor="end">${kind === 'sl' ? fmtFt(v) : `${v}${kind === 't' ? '°' : ''}`}</text>`;
  // Day separators at midnight, the day's name at its middle.
  const starts = pts.map((p, i) => (i === 0 || p.date !== pts[i - 1].date ? i : -1)).filter((i) => i >= 0);
  starts.forEach((a, k) => {
    const b = (starts[k + 1] ?? n) - 1, x0 = x(a) - (W - padL - padR) / n / 2;
    if (a > 0) s += `<line class="day-sep" x1="${x0}" x2="${x0}" y1="${top}" y2="${H - bottom}"/>`;
    if (b - a >= 3) s += `<text x="${(x(a) + x(b)) / 2}" y="${H - 12}" text-anchor="middle">${dayLabel(pts[a].date, state.todayStr).short}</text>`;
  });
  if (kind === 't') s += `<line class="ref-line freeze" x1="${padL}" x2="${W - padR}" y1="${y(32)}" y2="${y(32)}"/><text class="ref-lbl freeze-lbl" x="${W - padR - 2}" y="${y(32) - 4}" text-anchor="end">32°</text>`;
  if (kind === 'sl') {
    for (const k of ['base', 'mid', 'summit']) {
      if (k === 'mid' && state.elev !== 'mid') continue;
      const v = elevFt[k];
      s += `<line class="ref-line ${k === state.elev ? 'on' : ''}" x1="${padL}" x2="${W - padR}" y1="${y(v)}" y2="${y(v)}"/><text class="ref-lbl ${k === state.elev ? 'on' : ''}" x="${W - padR - 2}" y="${y(v) - 4}" text-anchor="end">${k[0].toUpperCase() + k.slice(1)} ${fmtFtFull(v)}</text>`;
    }
  }
  // Lines break where a model has no data (past the end of its range).
  const path = (vals) => vals.map((v, i) => (v == null ? '' : `${i && vals[i - 1] != null ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`)).join('');
  const span = (vals) => { const v = vals.filter((x) => x != null); return v.length ? [Math.min(...v), Math.max(...v)] : null; };
  for (const l of lines) {
    const [a, b] = span(l.vals);
    s += `<path class="m-line ${l.m.ref ? 'ref' : ''}" style="stroke:${MODEL_COLORS[l.m.id]}" d="${path(l.vals)}"><title>${l.m.name}: ${fmtKind(kind, a)} to ${fmtKind(kind, b)}</title></path>`;
  }
  s += `<path class="blend-line" d="${path(blend)}"/>`;
  // Legend: wind and gusts give each model's peak; temperature and snow level its low to high.
  const val = (vals) => {
    const sp = span(vals);
    if (!sp) return '–';
    if (kind === 'w' || kind === 'g') return `peak ${fmtKind(kind, sp[1])}`;
    const [a, b] = sp.map((v) => fmtKind(kind, v));
    return a === b ? a : `${a} to ${b}`;
  };
  const legend = [{ name: 'Blend', v: val(blend), cls: 'blend' }, ...lines.map((l) => ({ name: l.m.name, v: val(l.vals), color: MODEL_COLORS[l.m.id], ref: l.m.ref }))]
    .map((l) => `<span class="${l.ref ? 'muted' : ''}"><i class="mline ${l.cls || ''} ${l.ref ? 'ref' : ''}" ${l.color ? `style="border-color:${l.color}"` : ''}></i>${l.name} <b>${l.v}</b></span>`).join('');
  $('range').innerHTML = s + `</svg><div class="q-legend range-legend">${legend}</div>`;
}

// scaledRange (core.js) for any total and its members.
const scaledRangeOf = (total, members) => (Object.keys(members).length >= 10 ? scaledRange(total, members) : null);

// ---------- webcams ----------
// Tiles on the Summary tab; tapping one opens the cam viewer, which shows that mountain's cams
// big (snow stake first) and swipes between them. "All snow stakes" lists every mountain's
// snow-stake cam. Pictures always load straight from the camera's own host: nothing is saved,
// copied or proxied, and the service worker leaves them alone (sw.js).

const isStake = (c) => /snow (stake|depth)/i.test(c.name);
// Cache-busting stamp that changes every `every` ms, so the browser asks for a new picture.
const camSrc = (c, every) => `${c.img}${c.img.includes('?') ? '&' : '?'}t=${Math.floor(Date.now() / every)}`;
const camTime = (ms) => new Date(ms).toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });

function renderCams() {
  const cams = CAMS[state.resortId] || [];
  const page = CAM_PAGES[state.resortId];
  $('camsCard').hidden = !cams.length && !page;
  if (!cams.length && !page) return;
  const grid = $('cams');
  grid.hidden = !cams.length;
  grid.innerHTML = cams.map((c, i) => `<a class="cam" href="${c.live || page || c.img}" target="_blank" rel="noopener" data-i="${i}" aria-label="${escHtml(c.name)}: see it bigger">
      <img src="${camSrc(c, 300e3)}" alt="${escHtml(c.name)} webcam" loading="lazy"><span>${escHtml(c.name)}</span>${c.lapse ? '<i class="cam-lapse">Timelapse</i>' : ''}</a>`).join('');
  // A camera that fails to load drops its tile; with none left only the link shows.
  grid.querySelectorAll('img').forEach((img) => img.addEventListener('error', () => {
    img.parentElement.remove();
    if (!grid.children.length) grid.hidden = true;
  }));
  $('camsLink').hidden = !page;
  if (page) $('camsLink').innerHTML = `<a href="${page}" target="_blank" rel="noopener">All webcams on ${resort().name}'s site →</a>`;
}

// A plain tap opens the viewer; Ctrl/⌘-click or a middle click still opens the live view in a tab.
$('cams').addEventListener('click', (e) => {
  const tile = e.target.closest('.cam');
  if (!tile || e.metaKey || e.ctrlKey || e.shiftKey || e.button) return;
  e.preventDefault();
  const cams = CAMS[state.resortId] || [];
  const tiles = [...$('cams').querySelectorAll('.cam')]; // cams that failed to load are gone already
  openCamViewer(tiles.map((t) => ({ cam: cams[+t.dataset.i], resortId: state.resortId })), tiles.indexOf(tile), resort().name);
});

// ---- the cam viewer ----

const camView = { items: [], at: 0, timer: 0, stakes: false };
const CAM_REFRESH_MS = 60e3;

function openCamViewer(items, at = 0, title = 'Cams', { stakes = false } = {}) {
  if (!items.length) return;
  Object.assign(camView, { items, at: Math.max(0, at), stakes });
  $('cvTitle').textContent = title;
  $('cvTrack').innerHTML = items.map(({ cam, resortId }, i) => `<figure class="cv-slide" data-i="${i}">
      <img alt="${escHtml(stakes ? `${resortName(resortId)} snow stake` : `${cam.name} webcam`)}" hidden>
      <figcaption class="cv-wait">Loading…</figcaption></figure>`).join('');
  $('cvTrack').querySelectorAll('img').forEach((img) => {
    img.addEventListener('load', () => { img.dataset.at = Date.now(); img.nextElementSibling.hidden = true; img.hidden = false; renderCamFoot(); });
    img.addEventListener('error', () => {
      img.hidden = true;
      Object.assign(img.nextElementSibling, { hidden: false, textContent: 'This cam isn\'t sending a picture right now.' });
    });
  });
  const dlg = $('camViewer');
  if (!dlg.open) dlg.showModal();
  document.documentElement.classList.add('cam-open');
  $('cvTrack').scrollLeft = camView.at * $('cvTrack').clientWidth;
  showCamSlide(camView.at);
  $('cvClose').focus();
  startCamTimer();
}

// Loads the shown cam and its neighbors (so a swipe lands on a picture), then redraws the footer.
function showCamSlide(i) {
  camView.at = Math.max(0, Math.min(camView.items.length - 1, i));
  const imgs = $('cvTrack').querySelectorAll('img');
  for (const j of [camView.at, camView.at + 1, camView.at - 1]) {
    const img = imgs[j];
    if (img && !img.getAttribute('src')) img.src = camSrc(camView.items[j].cam, CAM_REFRESH_MS);
  }
  renderCamFoot();
}

function renderCamFoot() {
  const n = camView.items.length;
  const item = camView.items[camView.at];
  if (!item) return;
  const { cam, resortId } = item;
  const img = $('cvTrack').querySelectorAll('img')[camView.at];
  const at = +img?.dataset.at;
  $('cvCount').textContent = n > 1 ? `${camView.at + 1} of ${n}` : '';
  $('cvPrev').disabled = camView.at === 0;
  $('cvNext').disabled = camView.at === n - 1;
  const btn = (href, label, cls = '') => `<a class="ghost ${cls}" href="${escHtml(href)}" target="_blank" rel="noopener">${label}</a>`;
  $('cvFoot').innerHTML = `<p class="cv-name"><b>${escHtml(camView.stakes ? resortName(resortId) : cam.name)}</b>${camView.stakes && !isStake(cam) ? ` · ${escHtml(cam.name)}` : ''}</p>
    <p class="hint">${at ? `Loaded ${camTime(at)} · reloads every minute while open` : 'Reloads every minute while open'}</p>
    <div class="cv-actions">
      ${cam.lapse ? btn(cam.lapse, `▶ ${escHtml(cam.lapseLabel || 'Timelapse')} ↗`, 'cv-lapse') : ''}
      ${cam.live ? btn(cam.live, 'Live view ↗') : ''}
      ${camView.stakes ? `<button class="ghost" data-go="${resortId}">${escHtml(resortName(resortId))} forecast</button>` : ''}
    </div>`;
}

// New pictures every minute for the cams that have been shown, only while the page is visible.
function startCamTimer() {
  clearInterval(camView.timer);
  camView.timer = setInterval(() => {
    if (document.visibilityState !== 'visible') return;
    $('cvTrack').querySelectorAll('img').forEach((img, i) => {
      if (img.getAttribute('src') && Math.abs(i - camView.at) <= 1) img.src = camSrc(camView.items[i].cam, CAM_REFRESH_MS);
    });
  }, CAM_REFRESH_MS);
}

function closeCamViewer() { if ($('camViewer').open) $('camViewer').close(); }
$('camViewer').addEventListener('close', () => {
  clearInterval(camView.timer);
  $('cvTrack').innerHTML = ''; // stops any picture still loading
  if (!$('stakes').open) document.documentElement.classList.remove('cam-open');
});
$('cvClose').addEventListener('click', closeCamViewer);
const camStep = (d) => {
  const track = $('cvTrack');
  track.scrollTo({ left: (camView.at + d) * track.clientWidth, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
};
$('cvPrev').addEventListener('click', () => camStep(-1));
$('cvNext').addEventListener('click', () => camStep(1));
$('camViewer').addEventListener('keydown', (e) => {
  if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); camStep(e.key === 'ArrowLeft' ? -1 : 1); }
});
// Swiping (or the arrows) scrolls the track; the slide closest to center is the shown one.
let camScrollFrame = 0;
$('cvTrack').addEventListener('scroll', () => {
  cancelAnimationFrame(camScrollFrame);
  camScrollFrame = requestAnimationFrame(() => {
    const track = $('cvTrack');
    const i = Math.round(track.scrollLeft / (track.clientWidth || 1));
    if (i !== camView.at) showCamSlide(i);
  });
});
// Turning the phone keeps the same cam in view.
window.addEventListener('resize', () => { if ($('camViewer').open) $('cvTrack').scrollLeft = camView.at * $('cvTrack').clientWidth; });
$('cvFoot').addEventListener('click', (e) => {
  const go = e.target.closest('[data-go]');
  if (!go) return;
  closeCamViewer();
  if ($('stakes').open) $('stakes').close();
  switchResort(go.dataset.go);
});

// ---- every snow stake, favorites first ----

function stakeList() {
  const all = RESORTS.map((r) => ({ cam: (CAMS[r.id] || []).find(isStake), resortId: r.id, name: r.name })).filter((x) => x.cam);
  const favs = state.favorites.map((id) => all.find((x) => x.resortId === id)).filter(Boolean);
  const rest = all.filter((x) => !state.favorites.includes(x.resortId)).sort((a, b) => a.name.localeCompare(b.name));
  return { favs, rest, order: [...favs, ...rest] };
}

function openStakes() {
  const { favs, rest, order } = stakeList();
  const tile = (x) => `<button class="cam" data-stake="${order.indexOf(x)}" aria-label="${escHtml(x.name)} snow stake: see it bigger">
      <img src="${camSrc(x.cam, 300e3)}" alt="${escHtml(x.name)} snow stake" loading="lazy"><span>${escHtml(x.name)}</span></button>`;
  const group = (label, list) => (list.length
    ? `<section class="pk-group" aria-label="${label}"><h3>${label}<span>${list.length}</span></h3><div class="cams">${list.map(tile).join('')}</div></section>` : '');
  $('skList').innerHTML = group('★ Favorites', favs) + group(favs.length ? 'Other mountains' : 'All mountains', rest);
  // A stake that fails to load drops its tile, like on the Summary tab.
  $('skList').querySelectorAll('img').forEach((img) => img.addEventListener('error', () => img.parentElement.remove()));
  const dlg = $('stakes');
  if (!dlg.open) dlg.showModal();
  document.documentElement.classList.add('cam-open');
  $('skList').scrollTop = 0;
  $('skClose').focus();
}
$('stakesBtn').addEventListener('click', openStakes);
$('skClose').addEventListener('click', () => $('stakes').close());
$('stakes').addEventListener('click', (e) => { if (e.target === $('stakes')) $('stakes').close(); });
$('stakes').addEventListener('close', () => { if (!$('camViewer').open) document.documentElement.classList.remove('cam-open'); });
$('skList').addEventListener('click', (e) => {
  const tile = e.target.closest('[data-stake]');
  if (!tile) return;
  const { order } = stakeList();
  const shown = [...$('skList').querySelectorAll('[data-stake]')].map((t) => order[+t.dataset.stake]);
  openCamViewer(shown, shown.indexOf(order[+tile.dataset.stake]), 'Snow stakes', { stakes: true });
});

// ---------- right now ----------

function renderRightNow() {
  const now = nowLocalHour(resort().tz);
  const h = state.days.flatMap((d) => d.hours).find((x) => x.time === now);
  const st = currentStation();
  if (!h) { $('rightNow').innerHTML = '<p class="hint">Loading…</p>'; return; }
  const sky = h.snow >= 0.05 ? 'Snowing' : h.rain >= 0.1 ? 'Rain' : h.cloud < 20 ? 'Clear' : h.cloud < 45 ? 'Mostly sunny' : h.cloud < 75 ? 'Partly cloudy' : 'Cloudy';
  $('rightNow').innerHTML = `<div class="rn-main">
      <span class="rn-icon">${icon({ snow: h.snow * 6, rainIn: mmToIn(h.rain) * 6, cloud: h.cloud })}</span>
      <span class="rn-temp">${Math.round(h.tempF)}°</span>
      <span class="rn-desc"><b>${sky}</b><br><span class="muted">Feels like ${Math.round(h.feelsF)}°</span></span>
    </div>
    <dl class="rn-list">
      <dt>Wind</dt><dd>${compass(h.dir)} ${Math.round(h.wind)} mph, gusts ${Math.round(h.gust)}</dd>
      <dt>Humidity</dt><dd>${Math.round(h.rh)}%</dd>
      ${h.freezeFt ? `<dt>Snow level</dt><dd>${(Math.round((h.freezeFt - 1000) / 100) * 100).toLocaleString()} ft</dd>` : ''}
      ${h.pop != null ? `<dt>Precip chance</dt><dd>${h.pop}% this hour</dd>` : ''}
      ${st?.tempF != null ? `<dt>Measured</dt><dd>${Math.round(st.tempF)}°F at ${st.station}</dd>` : ''}
    </dl>
    <p class="hint">Model blend at ${ftLabel(resort().elevations[state.elev])} for ${new Date(`${now}:00`).toLocaleTimeString('en-US', { hour: 'numeric' })}.</p>`;
}

function renderCalibration() {
  renderStormCheck(); // storm-check.json loads with the calibration, so show it without waiting for the forecast
  const c = state.calibration?.resorts?.[state.resortId];
  const r = resort();
  if (!c) {
    $('calib').innerHTML = `<p class="hint">${r.stations.length
      ? `${r.name} hasn't been calibrated yet`
      : `${r.name} has no snow station within 80 km`}, so its forecast uses the models without correction.</p>`;
    return;
  }
  const rows = MODELS.filter((m) => c.models[m.id]).map((m) => {
    const x = c.models[m.id];
    const pct = Math.round((x.ratio - 1) * 100);
    return `<tr><td class="name">${m.name}</td><td>${pct >= 0 ? '+' : ''}${pct}%</td><td>${x.r.toFixed(2)}</td><td>${x.weight.toFixed(2)}</td></tr>`;
  }).join('');
  const k = c.check;
  const src = c.borrowedFrom
    ? `${r.name} has no station ${r.stations.length ? 'with enough history' : 'of its own'}, so it uses the calibration for <b>${c.borrowedFrom}</b> (${c.stations.join(' + ')}).`
    : `Calibration for ${r.name} against ${c.stations.join(' + ')}, ${c.period}.`;
  $('calib').innerHTML = `<p class="hint">${src}
    Raw models forecast <b>${k.rawPctOfObserved}%</b> of the precipitation that fell; after calibration, <b>${k.calibratedPctOfObserved}%</b>.${SEASON_TRIM[r.id]
      ? ` This season the models have run wetter than the station measured, so ${r.name}'s forecast is trimmed another ${Math.round((1 - SEASON_TRIM[r.id]) * 100)}% until the next retune.`
      : ''}</p>
    <table><tr><th class="name">Model</th><th>Correction</th><th>Skill (r)</th><th>Weight</th></tr>${rows}</table>`;
}

// Forecast check (Models tab): how much each lead time's forecasts over-promised,
// from the daily scoring (data/lead-bias.json), and the correction applied.
function renderLeadCheck() {
  const lb = state.leadBias;
  if (!lb) { $('leadCheck').innerHTML = '<p class="hint">Not available yet.</p>'; return; }
  const rows = Object.keys(lb.factors).map(Number).sort((a, b) => a - b).map((L) => {
    const s = lb.leads?.[L] || {}, f = lb.factors[L];
    const promised = s.ratio ? `${Math.round(100 / s.ratio)}%` : '–';
    return `<tr><td>${L} day${L > 1 ? 's' : ''}</td><td><b>${f < 1 ? '−' : '+'}${Math.abs(Math.round((1 - f) * 100))}%</b></td>
      <td>${lb.measuredShare?.[L] ? `${lb.measuredShare[L]}% this season, ${100 - lb.measuredShare[L]}% past winters` : L <= 7 ? 'Past winters' : 'Day 7 (not yet measured)'}</td>
      <td>${s.snowyDates ?? s.snowyDays ?? 0}</td><td>${promised}</td></tr>`;
  }).join('');
  $('leadCheck').innerHTML = `<p class="hint">On snowy days, forecasts tend to promise more snow than actually falls. Each day's snow is reduced by the
    amount below for how far ahead it is (never raised), and from day 5 on the forecast leans more and more toward the middle of the 82 ensemble runs,
    which swing far less than the few models that reach that far: by day 12 the middle run is 80% of the number.
    Scoring started ${new Date(lb.logsSince + 'T12:00:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric' })}. Each correction blends what this
    season's scoring has measured with past winters, leaning more on this season as separate snowy dates add up (past winters count as ${lb.priorDates ?? 30} dates;
    one storm hits many stations, so it counts once per date, not once per station).</p>
    <div class="table-wrap"><table><tr><th class="name">Days ahead</th><th>Correction</th><th>Based on</th><th>Snowy dates scored</th><th>Forecast as % of what fell</th></tr>${rows}</table></div>`;
}

// How did we do? (Models tab): the primary SNOTEL station's last few storms, from
// data/storm-check.json, forecasts as the site showed them (after the lead correction).
const shortDate = (d) => new Date(d + 'T12:00:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
function stormDates(s) {
  if (s.from === s.to) return shortDate(s.from);
  return s.from.slice(5, 7) === s.to.slice(5, 7) ? `${shortDate(s.from)}–${+s.to.slice(8)}` : `${shortDate(s.from)}–${shortDate(s.to)}`;
}
// Within 25% (or 2") counts as close; otherwise say which way it missed.
function missText(fc, measured) {
  if (fc == null) return '';
  if (Math.abs(fc - measured) <= Math.max(2, 0.25 * measured)) return 'close';
  return fc < measured ? 'too low' : 'too high';
}
function avgMiss(storms, key) {
  const s = storms.filter((x) => x[key] != null);
  const fc = sum(s.map((x) => x[key])), m = sum(s.map((x) => x.measuredIn));
  if (s.length < 2 || m < 2) return null;
  const pct = Math.round((fc / m - 1) * 100);
  return Math.abs(pct) < 5 ? 'about right' : `${Math.abs(pct)}% ${pct < 0 ? 'low' : 'high'}`;
}
function renderStormCheck() {
  const st = resort().stations[0];
  const storms = ['snotel', 'asws', 'acis', 'eccc'].includes(st?.source) ? state.stormCheck?.stations?.[st.id] : null;
  $('stormCheckCard').hidden = !storms?.length;
  if (!storms?.length) return;
  const cell = (fc, m) => (fc == null ? '–' : `<b>${fmtIn(fc)}</b><br><small class="muted">${missText(fc, m)}</small>`);
  const rows = storms.map((s) => `<tr><td class="name">${stormDates(s)}</td><td>${cell(s.ahead1In, s.measuredIn)}</td><td>${cell(s.ahead3In, s.measuredIn)}</td><td><b>${fmtIn(s.measuredIn)}</b></td></tr>`).join('');
  const a1 = avgMiss(storms, 'ahead1In'), a3 = avgMiss(storms, 'ahead3In');
  const n = storms.length;
  const summary = a1 || a3
    ? `Last ${n} storm${n > 1 ? 's' : ''}: ${[a1 && `1-day forecasts averaged ${a1}`, a3 && `3-day ${a3}`].filter(Boolean).join(', ')}.`
    : `${n === 1 ? 'One storm' : `${n} storms`} scored so far; an average needs a few more.`;
  $('stormCheck').innerHTML = `<p class="storm-summary"><b>${summary}</b></p>
    <div class="table-wrap"><table class="storm-check"><tr><th class="name">Storm</th><th>Forecast<br>1 day out</th><th>Forecast<br>3 days out</th><th>Measured</th></tr>${rows}</table></div>
    <p class="hint">Measured at ${st.name} station from daily snow-depth gains. Forecasts are what the site showed (after the over-forecast
    correction) at the station, turned from snow water into inches with each storm's measured snow-to-water ratio, so this scores how much fell,
    not how fluffy it was. "Close" = within 25% or 2".</p>`;
}

function renderResort() {
  drawnHour = nowLocalHour(resort().tz);
  renderSnowSummary();
  renderRightNow();
  renderSnowReport();
  renderDays();
  renderPowderRating();
  renderSnowmaking();
  renderHourly();
  renderChart();
  renderRange();
  renderModels();
  renderLeadCheck();
  renderStormCheck();
  renderSkiToday();
}

// ---------- ski day log ----------

// One entry per date: { date, resortId, newSnow (in), quality (1–3 or null) }, newest first.
// Kept in localStorage only, so Export/Import moves it between devices.
const LOG_KEY = 'skiLog';
const canStore = (() => { try { localStorage.setItem('_t', '1'); localStorage.removeItem('_t'); return true; } catch { return false; } })();
const validEntry = (e) => e && /^\d{4}-\d{2}-\d{2}$/.test(e.date) && typeof e.resortId === 'string';
function loadLog() {
  try { return (JSON.parse(store.get(LOG_KEY)) || []).filter(validEntry); } catch { return []; }
}
function saveLog(log) {
  store.set(LOG_KEY, JSON.stringify([...log].sort((a, b) => (a.date < b.date ? 1 : -1))));
}
const resortName = (id) => RESORTS.find((r) => r.id === id)?.name || id;
let logNote = ''; // last Import result, shown in the card
let replaced = null; // the other resort's entry that "I skied today" replaced, so Undo restores it

// A season runs Aug 1 to Jul 31 and is named for both years ("2026–27").
function seasonOf(date) {
  const y = +date.slice(0, 4), start = +date.slice(5, 7) >= 8 ? y : y - 1;
  return `${start}–${String(start + 1).slice(2)}`;
}

// New snow for today's entry: the resort report's last 24 hours, else today's forecast by 9 am.
function todayEntry() {
  const r = resort(), date = nowLocalHour(r.tz).slice(0, 10);
  const day = state.days.find((d) => d.date === date);
  const rep = currentReport();
  const newSnow = rep?.new24 ?? day?.overnight ?? null;
  return { date, resortId: r.id, newSnow: newSnow == null ? null : Math.round(newSnow * 10) / 10, quality: powderQuality(day)?.flakes ?? null };
}

function renderSkiToday() {
  const el = $('skiToday');
  if (!canStore) { el.innerHTML = '<p class="hint">Your browser isn\'t allowing saved data here, so the ski day log is off.</p>'; return; }
  const r = resort(), date = nowLocalHour(r.tz).slice(0, 10);
  const had = loadLog().find((e) => e.date === date);
  el.innerHTML = had?.resortId === r.id
    ? `<span>✓ <b>Skied ${r.name} today</b> · in My ski days on Favorites</span><button class="link-btn" data-log="undo">Undo</button>`
    : `<button class="ghost" data-log="add">⛷️ I skied today</button>${had ? `<span class="muted">Today is logged at ${resortName(had.resortId)}</span>` : ''}`;
}

function logToday() {
  const entry = todayEntry(), log = loadLog();
  const had = log.find((e) => e.date === entry.date);
  if (had && had.resortId !== entry.resortId && !confirm(`Today is logged at ${resortName(had.resortId)}. Change it to ${resortName(entry.resortId)}?`)) return;
  replaced = had && had.resortId !== entry.resortId ? had : null;
  saveLog([entry, ...log.filter((e) => e.date !== entry.date)]);
  renderSkiToday();
}
function undoToday() {
  const date = nowLocalHour(resort().tz).slice(0, 10);
  const rest = loadLog().filter((e) => !(e.date === date && e.resortId === state.resortId));
  saveLog(replaced?.date === date ? [replaced, ...rest] : rest);
  replaced = null;
  renderSkiToday();
}

function skiLogHTML() {
  if (!canStore) return '<div class="card ski-log"><div class="card-head"><h2>My ski days</h2></div><p class="hint">Your browser isn\'t allowing saved data here, so the ski day log is off.</p></div>';
  const log = loadLog();
  const season = seasonOf(nowLocalHour(resort().tz).slice(0, 10));
  const days = log.filter((e) => seasonOf(e.date) === season);
  const stat = (v, k) => `<div class="stat"><div class="k">${k}</div><div class="v">${v}</div></div>`;
  const tally = `<div class="summary small">${stat(days.length, 'Days skied')}${stat(days.filter((e) => e.newSnow >= POWDER_DAY_IN).length, `Powder days (${POWDER_DAY_IN}"+)`)}`
    + `${stat(new Set(days.map((e) => e.resortId)).size, 'Resorts')}${stat(fmtIn(sum(days.map((e) => e.newSnow || 0))), 'New snow skied')}</div>`;
  // Every day, newest first, with a season line where one season ends.
  let last = season;
  const rows = log.map((e) => {
    const head = seasonOf(e.date) !== last ? `<li class="log-season">${(last = seasonOf(e.date))} season</li>` : '';
    const lbl = new Date(e.date + 'T12:00:00').toLocaleDateString('en-US', { weekday: 'short', month: 'numeric', day: 'numeric' });
    const q = e.quality ? `<span class="pq" aria-label="Powder quality ${e.quality} of 3">${flakesHTML(e.quality)}</span>` : '';
    return `${head}<li class="log-row"><span class="log-date">${lbl}</span><span class="log-name">${resortName(e.resortId)}</span>`
      + `<span class="log-snow">${e.newSnow == null ? '' : `${fmtIn(e.newSnow)} new`}</span>${q}`
      + `<button class="link-btn" data-log="del" data-date="${e.date}" aria-label="Delete ${lbl}">✕</button></li>`;
  }).join('');
  return `<div class="card ski-log" id="skiLogCard"><div class="card-head"><h2>My ski days</h2><span class="hint">${season} season (Aug 1–Jul 31)</span></div>
    ${tally}
    ${log.length ? `<ul class="log-list">${rows}</ul>` : '<p class="hint">No days yet. On a resort\'s Summary, tap “I skied today”.</p>'}
    <div class="log-tools"><button class="ghost" data-log="export" ${log.length ? '' : 'disabled'}>Export</button><button class="ghost" data-log="import">Import</button>
      <input type="file" id="logFile" accept="application/json,.json" hidden></div>
    ${logNote ? `<p class="hint">${logNote}</p>` : ''}
    <p class="hint">Saved on this device only. Export, then Import on another device to move it.</p></div>`;
}

function exportLog() {
  const blob = new Blob([JSON.stringify({ skiDays: loadLog() }, null, 1)], { type: 'application/json' });
  const a = Object.assign(document.createElement('a'), { href: URL.createObjectURL(blob), download: `ski-days-${new Date().toISOString().slice(0, 10)}.json` });
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}
// Merges by date: an imported day replaces this device's entry for the same date.
async function importLog(file) {
  try {
    const data = JSON.parse(await file.text());
    const incoming = (Array.isArray(data) ? data : data.skiDays || []).filter(validEntry)
      .map(({ date, resortId, newSnow, quality }) => ({ date, resortId, newSnow: Number.isFinite(newSnow) ? newSnow : null, quality: [1, 2, 3].includes(quality) ? quality : null }));
    const log = loadLog(), have = new Set(log.map((e) => e.date)), dates = new Set(incoming.map((e) => e.date));
    saveLog([...incoming, ...log.filter((e) => !dates.has(e.date))]);
    logNote = `Imported ${incoming.length} day${incoming.length === 1 ? '' : 's'} (${incoming.filter((e) => !have.has(e.date)).length} new).`;
  } catch { logNote = "Couldn't read that file. Pick a file made with Export."; }
  redrawLog();
}
// Redraw just the log card (the forecast cards around it stay as they are).
function redrawLog() {
  const el = $('skiLogCard');
  if (el) el.outerHTML = skiLogHTML();
}

// ---------- favorites overview ----------

function favCard(r, c) {
  const body = c?.days ? summaryHTML(c.days, c.ens || {}, c.todayStr, { interactive: false, barPx: 62, tz: r.tz })
    : `<p class="hint">${c?.failed ? "Couldn't load this forecast." : 'Loading…'}</p>`;
  const when = c?.failed ? "couldn't refresh" : c?.savedAt ? ago(c.savedAt) : '';
  return `<div class="card fav-card" role="button" tabindex="0" data-id="${r.id}">
    <div class="fc-head">
      <span><b class="fc-name">${state.view === 'shared' && state.favorites.includes(r.id) ? '★ ' : ''}${r.name}</b> <span class="muted">${ftLabel(r.elevations[state.elev])} · ${r.state}</span></span>
      <span class="muted fc-when">${when}</span>
    </div>
    ${favGlanceHTML(r, c)}
    <div class="fc-new">${nwsAlertBadge(r.id)}${recentBadge(r.id)}</div>
    ${body}
  </div>`;
}

// A shared list ('#favs=...'): the same cards as Favorites, under a card that offers to copy
// the list into this device's favorites. Nothing changes until one of its buttons is tapped.
function sharedActionsHTML() {
  const ids = state.shared, have = state.favorites;
  const fresh = ids.filter((id) => !have.includes(id));
  const what = !have.length ? "You don't have any favorites yet."
    : !fresh.length ? 'All of these are already in your favorites.'
    : fresh.length === ids.length ? `None of these are in your ${have.length} favorites yet.`
    : `${fresh.length} of these ${fresh.length === 1 ? "isn't" : "aren't"} in your favorites yet.`;
  const same = have.length === ids.length && ids.every((id, i) => have[i] === id);
  return `<section class="card shared-card">
    <p>Someone shared a list of ${ids.length} mountain${ids.length === 1 ? '' : 's'} with you. ${state.sharedNote || what}</p>
    <div class="shared-actions">
      <button class="loc-btn" data-shared="add" ${fresh.length ? '' : 'disabled'}>Add all to my favorites</button>
      <button class="ghost" data-shared="replace" ${same ? 'disabled' : ''}>Replace my favorites</button>
      ${state.sharedNote ? '<a class="link-btn" href="#favorites">Open my favorites →</a>' : ''}
    </div>
  </section>`;
}
function sharedAction(act) {
  const ids = state.shared;
  if (act === 'add') {
    const fresh = ids.filter((id) => !state.favorites.includes(id));
    if (!fresh.length) return;
    state.favorites = [...state.favorites, ...fresh];
    state.sharedNote = `Added ${fresh.length} mountain${fresh.length === 1 ? '' : 's'} to your favorites.`;
  } else if (act === 'replace') {
    const n = state.favorites.length;
    if (n && !confirm(`Replace your ${n} favorite${n === 1 ? '' : 's'} with these ${ids.length} mountain${ids.length === 1 ? '' : 's'}? Your current list will be gone.`)) return;
    state.favorites = [...ids];
    state.sharedNote = 'Your favorites are now this list.';
  } else return;
  store.set('favorites', JSON.stringify(state.favorites));
  const el = document.querySelector('#favView .shared-card');
  if (el) el.outerHTML = sharedActionsHTML();
  document.querySelectorAll('#favView .fc-name').forEach((b) => { // the ★ in front of names already in favorites
    const id = b.closest('.fav-card')?.dataset.id;
    if (id) b.textContent = `${state.favorites.includes(id) ? '★ ' : ''}${RESORTS.find((r) => r.id === id).name}`;
  });
}

let favSeq = 0;
async function loadFavView() {
  const seq = ++favSeq;
  renderHeader();
  const shared = state.view === 'shared';
  const resorts = (shared ? state.shared : state.favorites).map((id) => RESORTS.find((r) => r.id === id)).filter(Boolean);
  if (!resorts.length) {
    $('favView').innerHTML = shared
      ? '<p class="card hint">None of the mountains in this link are on this site. <a href="#upcoming">See every mountain on Upcoming Snow →</a></p>'
      : '<p class="card hint">No favorites yet. Open a mountain and tap ☆ next to its name.</p>' + skiLogHTML();
    return;
  }
  const cards = Object.fromEntries(resorts.map((r) => [r.id, savedForecast(r, state.elev)]));
  const draw = () => {
    if (seq !== favSeq) return;
    $('favView').innerHTML = (shared ? sharedActionsHTML() : '') + `<div class="fav-storms">${stormsHTML(resorts.map((r) => r.id))}</div>`
      + resorts.map((r) => favCard(r, cards[r.id])).join('') + (shared ? '' : skiLogHTML()) + `<div class="card">${QUALITY_LEGEND}</div>`;
  };
  draw();
  loadUpcoming().then(draw); // fills in the last-48-hours badges
  // Each card refreshes on its own; ensembles are skipped to keep this light.
  await Promise.all(resorts.map(async (r) => {
    if (cards[r.id] && Date.now() - cards[r.id].savedAt < STALE_MS) return;
    try {
      const f = await getForecast(r, r.elevations[state.elev], state.calibration?.resorts?.[r.id], { ensemble: false, leadBias: state.leadBias });
      if (seq !== favSeq) return;
      if (f.offline && cards[r.id] && cards[r.id].savedAt >= (f.savedAt || 0)) return; // the saved card is newer
      saveForecast(r.id, state.elev, f);
      cards[r.id] = { ...f, savedAt: f.offline ? f.savedAt || 0 : Date.now() };
    } catch (e) {
      console.error(e);
      cards[r.id] = { ...(cards[r.id] || {}), failed: true };
    }
    draw();
  }));
}

// "❄ 4" last 48 hrs" from data/upcoming.json (resort report or station).
function recentBadge(id) {
  const rec = state.upcoming?.resorts?.[id]?.recent48;
  if (!rec) return '';
  return `<span class="fc-recent ${rec.inches >= 1 ? 'has' : ''}" title="${rec.source}">${fmtRecent(rec)} last 48 hrs</span>`;
}

// Overnight new snow the way a resort reports it: lift close (4 pm) to opening (9 am),
// mountain time. Before 9 am it's the night so far, 9 am to 4 pm last night's total,
// after 4 pm tonight so far. Measured at the station when its numbers cover this same
// night (data/upcoming.json); otherwise the models' estimate from the card, marked "~".
function overnightWindow(tz) {
  const now = nowLocalHour(tz), today = now.slice(0, 10), hr = +now.slice(11, 13);
  const start = hr >= 16 ? `${today}T16:00` : `${addDays(today, -1)}T16:00`;
  const end = hr >= 16 ? now : `${today}T09:00`;
  return { start, end: end < now ? end : now, label: hr >= 16 ? 'since 4 pm' : hr < 9 ? 'overnight so far' : 'overnight' };
}
function overnightOf(r, c) {
  const w = overnightWindow(r.tz);
  const st = state.upcoming?.resorts?.[r.id]?.overnight;
  const hours = c?.days ? c.days.flatMap((d) => d.hours || []) : [];
  // Forecast hours carry the snow of the hour that ends at their label, so a window from A to B is (A, B].
  const modeled = (from, to) => sum(hours.filter((h) => h.time > from && h.time <= to).map((h) => h.snow));
  let inches = null, est = false, src = '';
  if (st && st.start === w.start) {
    // Station numbers are refreshed every few hours; fill any gap since its last reading with the models.
    const gap = st.asOf < w.end && hours.length ? modeled(st.asOf, w.end) : 0;
    inches = st.inches + gap; est = gap >= 0.5;
    src = `${st.source}, 4 pm to 9 am${est ? ', plus the forecast since its last reading' : ''}`;
  } else if (hours.some((h) => h.time > w.start && h.time <= w.end)) {
    inches = modeled(w.start, w.end); est = true;
    src = 'Forecast models\' estimate, 4 pm to 9 am (no station reading for this night)';
  }
  if (inches == null) return null;
  const shown = est ? (inches < 0.5 ? '0"' : `~${fmtIn(inches)}`) : fmtIn(inches);
  return { inches, shown, label: w.label, src };
}

// Favorites card: the same three answers as the mountain page's glance tiles, smaller.
function favGlanceHTML(r, c) {
  if (!c?.days) return '';
  const ti = c.days.findIndex((d) => d.date === c.todayStr);
  if (ti < 0) return '';
  const next = c.days.slice(ti, ti + 5);
  const ahead = Math.max(0, sum(next.map((d) => d.snow)) - fallenOf(next[0], r.tz));
  const night = overnightOf(r, c);
  const best = bestDay({ days: c.days, todayStr: c.todayStr, tz: r.tz, resortId: r.id });
  const bl = best ? dayLabel(best.d.date, c.todayStr) : null;
  const bestName = !bl ? '' : bl.short === 'Today' ? 'Today' : bl.short === 'Tmw' ? 'Tmrw' : bl.wk;
  const nightLabel = night?.label === 'since 4 pm' ? 'Since 4 pm' : 'Overnight';
  return `<div class="glance mini">
    <div class="gl gl-next ${next.some((d) => d.snow >= POWDER_DAY_IN || d.overnight >= 4) ? 'pow' : ''}"><div class="gl-k">Next 5 days</div><div class="gl-v">${fmtIn(ahead)}</div></div>
    ${night ? `<div class="gl gl-24 ${night.inches >= POWDER_DAY_IN ? 'pow' : ''}" title="${night.label}: ${night.src}"><div class="gl-k">${nightLabel}</div><div class="gl-v">${night.shown}</div></div>` : ''}
    ${best ? `<div class="gl gl-best" title="Best day to ski: ${fullDay(best.d.date)}, ${best.why}"><div class="gl-k">Best day</div><div class="gl-v">${bestName}</div></div>` : ''}
  </div>`;
}

// ---------- upcoming snow (every resort, ranked) ----------

let upcomingLoad = null;
function loadUpcoming(force) {
  if (!upcomingLoad || force) {
    upcomingLoad = fetch('data/upcoming.json', { cache: 'no-cache' }).then((r) => r.json())
      .then((d) => { state.upcoming = d; applyStationPicks(); return d; })
      .catch((e) => { console.warn('No upcoming snow data', e); upcomingLoad = null; return null; });
  }
  return upcomingLoad;
}

// Where a visitor picked another snow station for a mountain, swap that station's own
// numbers into the mountain's entry. Resort-reported numbers stay as they are.
function applyStationPicks() {
  const d = state.upcoming;
  if (!d?.resorts) return;
  d.byDefault ||= {};
  for (const r of RESORTS) {
    const e = d.resorts[r.id];
    if (!e) continue;
    const keys = ['recent24', 'recent48', 'recent7', 'overnight', 'season', 'depth', 'pctNormal'];
    // Start from the published (default station) numbers each time, so switching back works.
    if (!d.byDefault[r.id]) d.byDefault[r.id] = Object.fromEntries(keys.map((k) => [k, e[k]]));
    Object.assign(e, d.byDefault[r.id]);
    const st = pickedStation(r);
    if (!st || st.id === r.stations[0]?.id) continue;
    const v = d.stations?.[st.id] || {};
    const fromStation = (k) => !e[k] || e[k].est || / station$/.test(e[k].source || '');
    const swap = Object.fromEntries(keys.map((k) => [k, fromStation(k)]));
    const src = `${st.name} station`;
    // Field by field: a resort's own report wins, a missing reading never becomes a measured zero,
    // and a labeled model estimate stays rather than the default station's number.
    const put = (k, val, make) => {
      if (!swap[k]) return;
      if (val != null) e[k] = make(val);
      else if (!e[k]?.est) delete e[k];
    };
    const inches = (x) => ({ inches: x, source: src });
    put('recent24', v.g24, inches);
    put('recent48', v.g48, inches);
    put('recent7', v.g7, inches);
    put('overnight', v.night, (n) => ({ ...n, source: src }));
    put('season', v.season, inches);
    put('depth', v.depth, inches);
    if (swap.season) { if (v.pctNormal != null) e.pctNormal = v.pctNormal; else delete e.pctNormal; }
  }
}

// ---------- drive times (from the viewer's location) ----------

// Saved on this device only: { lat, lon, at, times: { resortId: seconds } }.
state.drive = (() => {
  try {
    const d = JSON.parse(store.get('drive2'));
    return d && Date.now() - d.at < 30 * 86400e3 ? d : null;
  } catch { return null; }
})();

const fmtDrive = (sec) => {
  if (sec == null) return '–';
  const m = Math.round(sec / 60);
  return m < 60 ? `${m}m` : `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, '0')}m`;
};
const driveTo = (id) => state.drive?.times?.[id] ?? null;

// Place names come from public map data (OpenStreetMap, GeoNames) and are drawn as HTML,
// so angle brackets are dropped: a vandalized name can't inject markup into the page.
const plainName = (s) => String(s).replace(/[<>]/g, '');

// Ask for the location (rounded to ~1 km), then get driving times to every resort
// in one request from the public OSRM router. Estimates ignore winter road closures.
async function routeFrom(lat, lon, label, accuracy) {
  lat = +lat.toFixed(2); lon = +lon.toFixed(2);
  label = label && plainName(label);
  // Route to each resort's base area, not the ski-area center (which can snap to a back road).
  const coords = [[lon, lat], ...RESORTS.map((r) => (r.base ? [r.base[1], r.base[0]] : [r.lon, r.lat]))].map(([x, y]) => `${x},${y}`).join(';');
  const res = await fetch(`https://router.project-osrm.org/table/v1/driving/${coords}?sources=0&annotations=duration`);
  const data = await res.json();
  if (data.code !== 'Ok') throw new Error(data.message || 'routing failed');
  const times = Object.fromEntries(RESORTS.map((r, i) => [r.id, data.durations[0][i + 1]]));
  state.drive = { lat, lon, label, accuracy, at: Date.now(), times };
  // 'drive2': times to base areas (older 'drive' saves routed to ski-area centers).
  store.set('drive2', JSON.stringify(state.drive));
}

// Device location. Laptops often locate by Wi-Fi or internet provider, which can be
// miles off, so we keep the reported accuracy and show the place it resolved to.
async function locateAndRoute() {
  const pos = await new Promise((ok, fail) => navigator.geolocation.getCurrentPosition(ok, fail, { enableHighAccuracy: true, timeout: 15000, maximumAge: 600e3 }));
  const { latitude: lat, longitude: lon, accuracy } = pos.coords;
  let label = `${lat.toFixed(2)}, ${lon.toFixed(2)}`;
  try {
    const r = await (await fetch(`https://nominatim.openstreetmap.org/reverse?format=json&zoom=12&lat=${lat.toFixed(2)}&lon=${lon.toFixed(2)}`)).json();
    const a = r.address || {};
    const place = a.city || a.town || a.village || a.hamlet || a.suburb || a.county;
    if (place) label = `${place}${a['ISO3166-2-lvl4'] ? `, ${a['ISO3166-2-lvl4'].split('-')[1]}` : ''}`;
  } catch {}
  await routeFrom(lat, lon, label, accuracy);
}

// Typed town or ZIP code (Open-Meteo geocoding). Returns the candidate places.
// Matches are ranked toward ski country: western US states, then the rest of the US,
// then Canada, then elsewhere.
const WEST = ['Colorado', 'Utah', 'California', 'New Mexico', 'Arizona', 'Wyoming', 'Nevada', 'Idaho', 'Montana', 'Oregon', 'Washington'];
async function findPlaces(query) {
  const q = new URLSearchParams({ name: query.trim(), count: 30, language: 'en' });
  const d = await (await fetch(`https://geocoding-api.open-meteo.com/v1/search?${q}`)).json();
  const rank = (p) => (p.country_code === 'US' ? (WEST.includes(p.admin1) ? 0 : 1) : p.country_code === 'CA' ? 2 : 3);
  return (d.results || []).map((p, i) => ({ p, i })).sort((a, b) => rank(a.p) - rank(b.p) || a.i - b.i).slice(0, 6).map(({ p }) => ({
    rank: rank(p),
    lat: p.latitude, lon: p.longitude,
    label: plainName(`${p.name}${p.admin1 ? `, ${p.admin1}` : ''}${p.country_code && p.country_code !== 'US' ? ` (${p.country_code})` : ''}`),
  }));
}

// ---------- storm tracker ----------

// Groups resorts whose biggest 3-day window (≥ 6") starts within a day of each
// other into storms, biggest first. Returns up to two storms.
function findStorms(ids) {
  const d = state.upcoming;
  if (!d) return [];
  const hits = [];
  for (const id of ids) {
    const days = d.resorts[id]?.days;
    if (!days || days.length < 3) continue;
    let best = null;
    for (let i = 0; i + 3 <= days.length; i++) {
      const win = days.slice(i, i + 3), total = sum(win.map((x) => x.snow));
      if (!best || total > best.total) best = { total, win };
    }
    if (best.total < 6) continue;
    const snowy = best.win.filter((x) => x.snow >= 0.5);
    hits.push({ id, total: best.total, start: snowy[0].date, end: snowy.at(-1).date, today: days[0].date });
  }
  hits.sort((a, b) => b.total - a.total);
  const storms = [];
  const gap = (a, b) => Math.abs(Date.parse(a) - Date.parse(b)) / 86400e3;
  for (const h of hits) {
    const s = storms.find((x) => gap(x.start, h.start) <= 1);
    if (s) { s.hits.push(h); if (h.end > s.end) s.end = h.end; } else storms.push({ start: h.start, end: h.end, today: h.today, hits: [h] });
  }
  return storms.filter((s) => s.hits.length >= 2 || s.hits[0].total >= 12).slice(0, 2);
}

// "Thu Dec 17" style, so a banner can't be read as last week.
const fullDay = (dt) => new Date(dt + 'T12:00:00').toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' }).replace(',', '');
state.stormOpen = new Set(); // storms whose full list is open, by start date
function stormsHTML(ids) {
  return findStorms(ids).map((s) => {
    const diff = Math.round((Date.parse(s.start) - Date.parse(s.today)) / 86400e3);
    const soon = diff <= 0 ? 'starting today' : diff === 1 ? 'starting tomorrow' : `starting in ${diff} days`;
    const when = s.start === s.end ? fullDay(s.start) : `${fullDay(s.start)} to ${fullDay(s.end)}`;
    const name = (id) => RESORTS.find((r) => r.id === id);
    const top = s.hits.slice(0, 5).map((h) => `<a href="#${h.id}" data-open="${h.id}">${name(h.id).name} <b>${fmtIn(h.total)}</b></a>`).join(' · ');
    const rows = s.hits.map((h, i) => {
      const r = name(h.id);
      const span = h.start === h.end ? fullDay(h.start) : `${fullDay(h.start)} to ${fullDay(h.end)}`;
      return `<a class="storm-row" href="#${h.id}" data-open="${h.id}"><span class="up-rank">${i + 1}</span>
        <span><b>${r.name}</b> <small class="muted">${r.state}${span !== when ? ` · ${span}` : ''}</small></span><b class="storm-in">${fmtIn(h.total)}</b></a>`;
    }).join('');
    const open = state.stormOpen.has(s.start);
    return `<details class="storm" data-storm="${s.start}" ${open ? 'open' : ''}>
      <summary><span class="storm-title">🌨️ <b>Storm forecast:</b> ${when} <span class="muted">(${soon})</span></span>
        <span class="storm-top">${top}</span>
        <span class="storm-more">${open ? 'Hide list' : `See all ${s.hits.length} mountains`} <span aria-hidden="true">▾</span></span></summary>
      <div class="storm-list"><p class="hint">Forecast snow over the storm's three snowiest days, most first. Tap a mountain for its forecast.</p>${rows}</div>
    </details>`;
  }).join('');
}
// Keep a storm's list open when the page redraws.
document.addEventListener('toggle', (e) => {
  const d = e.target.closest?.('details[data-storm]');
  if (!d) return;
  if (d.open) state.stormOpen.add(d.dataset.storm); else state.stormOpen.delete(d.dataset.storm);
  const m = d.querySelector('.storm-more');
  if (m) m.firstChild.textContent = d.open ? 'Hide list ' : `See all ${d.querySelectorAll('.storm-row').length} mountains `;
}, true);

// ---------- upcoming snow page ----------

const UP_SORTS = {
  next7: { label: 'Next 7 days', group: 'coming', value: (e) => e.next7 ?? -1 },
  tomorrow: { label: 'By 9 am tomorrow', group: 'coming', value: (e) => e.tomorrowBy9 ?? -1 },
  recent24: { label: 'Last 24 hours', group: 'fell', value: (e) => e.recent24?.inches ?? -1 },
  recent48: { label: 'Last 48 hours', group: 'fell', value: (e) => e.recent48?.inches ?? -1 },
  recent7: { label: 'Last 7 days', group: 'fell', value: (e) => e.recent7?.inches ?? -1 },
  season: { label: 'Season so far', group: 'fell', value: (e) => e.season?.inches ?? -1 },
  drive: { label: 'Drive time', group: 'other', value: (e, id) => -(driveTo(id) ?? Infinity) },
};
const UP_GROUPS = { coming: 'Snow coming (forecast)', fell: 'Snow that already fell', other: 'Other' };
const PAST_COL = { recent24: 'Past 24h', recent48: 'Past 48h', recent7: 'Past 7d' };
// Measured snow, with "~" when it's the models' estimate (no station nearby).
const fmtRecent = (rec) => (rec ? `${rec.est ? '~' : ''}${fmtIn(rec.inches)}` : '–');
state.upPass = 'any';
state.upDrive = 0; // max drive hours, 0 = any
state.upMode = 'list'; // or 'map'

function upcomingRows() {
  const d = state.upcoming;
  return RESORTS
    .filter((r) => d.resorts[r.id]?.days)
    .filter((r) => state.upFilter === 'all' || (state.upFilter === 'fav' ? state.favorites.includes(r.id) : r.state === state.upFilter))
    .filter((r) => state.upPass === 'any' || PASSES[state.upPass].resorts.includes(r.id))
    .filter((r) => !state.upDrive || (driveTo(r.id) != null && driveTo(r.id) <= state.upDrive * 3600))
    .map((r) => ({ r, e: d.resorts[r.id] }))
    .sort(upOrder);
}
// Most first by the chosen sort, then A–Z (shared by Upcoming Snow and the pass and state pages).
const upOrder = (a, b) => UP_SORTS[state.upSort].value(b.e, b.r.id) - UP_SORTS[state.upSort].value(a.e, a.r.id) || a.r.name.localeCompare(b.r.name);

function passBadges(id) {
  return passesFor(id).map((k) => `<span class="pass pass-${k}">${PASSES[k].name}</span>`).join('');
}
// The same badges as links to each pass's page (only where they aren't inside a button).
function passLinks(id) {
  return passesFor(id).map((k) => `<a class="pass pass-${k}" href="${browseHref(k, null)}" title="Every ${PASSES[k].name} mountain">${PASSES[k].name}</a>`).join('');
}

// ---------- plan a day: where to ski on a chosen day ----------

state.planDay = null; // 'YYYY-MM-DD', null = the default day
state.planMore = false; // top 10 instead of top 5

// The viewer's own calendar date (their device clock).
const viewerToday = () => new Date().toLocaleDateString('en-CA');

// Days to choose from: today (mornings only, while it's still worth going) through 6 days out.
// Dates come from all mountains together: a mountain whose forecast failed keeps its older days,
// so no single entry is trusted to cover the whole week.
function planDays() {
  const dates = new Set();
  for (const e of Object.values(state.upcoming?.resorts || {})) for (const x of e.days || []) dates.add(x.date);
  const today = viewerToday(), last = addDays(today, 6);
  const out = [...dates].sort().filter((dt) => dt <= last && (dt > today || (dt === today && new Date().getHours() < 12)));
  return out.slice(-6); // six tiles fit one row on a phone; the coming Saturday always stays in
}

// Default: tomorrow on a Friday or Saturday, otherwise the coming Saturday.
function planDefaultDay(days) {
  const today = viewerToday(), wd = new Date().getDay();
  const want = wd === 5 || wd === 6 ? addDays(today, 1) : addDays(today, 6 - wd);
  return days.includes(want) ? want : days.at(-1);
}

// Open that day by data/seasons.json: not closed for the season, not before opening day, not past
// the last day. Mountains whose opening day isn't announced (tba) stay in, with a note.
function openOn(id, date) {
  const s = seasons[id];
  if (!s) return true;
  if (s.status === 'closed' || (s.close && date > s.close)) return false;
  return !(s.open && s.status !== 'open' && s.status !== 'tba' && date < s.open);
}

// Ranking (kept simple on purpose):
//   fresh = snow by 9 am (4 pm the day before to 9 am) + half the snow while lifts are open (9 am–4 pm)
//   fresh counts 60% when wind holds are likely (lift-hour gusts ≥ 55 mph), 85% when possible (≥ 40)
//   score = fresh − 2" for every hour of driving beyond 2 hours (only once a location is set)
// Ties (a dry day) go to the shorter drive, then the deeper base.
const PLAN_FREE_DRIVE_H = 2, PLAN_IN_PER_HOUR = 2;
function planRows(date) {
  const d = state.upcoming;
  return RESORTS
    .filter((r) => state.upPass === 'any' || PASSES[state.upPass].resorts.includes(r.id))
    .filter((r) => openOn(r.id, date) && (!state.drive || driveTo(r.id) != null))
    .map((r) => {
      const e = d.resorts[r.id], x = e?.days?.find((y) => y.date === date);
      if (!x) return null;
      // Files from before n/l existed: only tomorrow's 9 am number is known; the rest counts as daytime snow.
      const by9 = x.n ?? (date === addDays(e.todayStr, 1) ? e.tomorrowBy9 ?? 0 : 0);
      const day = x.l ?? Math.max(0, x.snow - by9);
      const wind = windHold({ liftGust: x.g ?? null });
      const fresh = (by9 + 0.5 * day) * (wind ? (wind.likely ? 0.6 : 0.85) : 1);
      const dt = driveTo(r.id);
      const penalty = dt != null ? PLAN_IN_PER_HOUR * Math.max(0, dt / 3600 - PLAN_FREE_DRIVE_H) : 0;
      return { r, e, by9, day, wind, dt, score: fresh - penalty };
    })
    .filter(Boolean)
    .sort((a, b) => b.score - a.score || (a.dt ?? 0) - (b.dt ?? 0)
      || (b.e.depth?.inches ?? 0) - (a.e.depth?.inches ?? 0) || a.r.name.localeCompare(b.r.name));
}

function planHTML() {
  const days = planDays();
  if (!days.length) return '';
  if (!days.includes(state.planDay)) state.planDay = planDefaultDay(days);
  const date = state.planDay, today = viewerToday();
  const dayChips = days.map((dt) => {
    const l = dayLabel(dt, today);
    const wk = l.short === 'Today' || l.short === 'Tmw' ? l.short : l.wk;
    return `<button data-plan-day="${dt}" class="${dt === date ? 'on' : ''}" aria-pressed="${dt === date}" aria-label="${fullDay(dt)}"><small>${wk}</small><b>${+dt.slice(8)}</b></button>`;
  }).join('');
  const passes = [['any', 'Any pass'], ...Object.entries(PASSES).map(([k, p]) => [k, p.name])]
    .map(([k, l]) => `<button data-pass="${k}" class="${state.upPass === k ? 'on' : ''}" aria-pressed="${state.upPass === k}">${l}</button>`).join('');
  const all = planRows(date);
  const shown = all.slice(0, state.planMore ? 10 : 5);
  const dry = all.length && all[0].by9 + all[0].day < 1;
  const rows = shown.map(({ r, by9, day, wind, dt }, i) => {
    const note = seasonInfo(r.id, date)?.short || '';
    const info = [`${r.state}${passBadges(r.id)}`, dt != null ? `🚗 ${fmtDrive(dt)}` : '', /^(Opening TBA|Opens)/.test(note) ? note : '']
      .filter(Boolean).join(' · ');
    return `<button class="plan-row" data-id="${r.id}">
      <span class="up-rank">${i + 1}</span>
      <span class="plan-name"><b>${state.favorites.includes(r.id) ? '★ ' : ''}${r.name}</b><small>${info}</small>${wind
        ? `<span class="chip wind-hold ${wind.likely ? 'likely' : ''}" title="${wind.label}: model gusts to ${Math.round(wind.gust)} mph during lift hours">💨 ${wind.short}</span>` : ''}</span>
      <span class="plan-num ${by9 >= POWDER_DAY_IN ? 'big' : ''}" title="Snow from 4 pm the day before to 9 am"><b>${fmtIn(by9)}</b><small>by 9 am</small></span>
      <span class="plan-num day" title="Snow while lifts are open, 9 am to 4 pm"><b>${day >= 0.05 ? '+' : ''}${fmtIn(day)}</b><small>daytime</small></span>
    </button>`;
  }).join('');
  const how = `Ranked by snow by 9 am plus half the daytime snow${state.drive
    ? `; every hour of driving past ${PLAN_FREE_DRIVE_H} hours counts as ${PLAN_IN_PER_HOUR}" less` : ''}. Likely wind holds count against a mountain.`;
  return `<section class="card plan" id="planCard" aria-labelledby="planTitle">
    <div class="card-head"><h2 id="planTitle">📅 Plan a day</h2><span class="hint">Where to ski ${date === today ? 'today' : date === addDays(today, 1) ? 'tomorrow' : `on ${fullDay(date)}`}</span></div>
    <div class="chips plan-days" role="group" aria-label="Day">${dayChips}</div>
    <div class="chips plan-passes" role="group" aria-label="Pass">${passes}</div>
    <p class="hint plan-how">${how}${state.drive ? '' : ' <button class="link-btn" id="planLoc">📍 Set your location</button> to count drive time.'}</p>
    ${dry ? `<p class="hint plan-dry">Little or no new snow forecast that day, so ${state.drive ? 'the closest mountains' : 'the deepest bases'} come first.</p>` : ''}
    <div class="plan-list">${rows || '<p class="hint">No open mountains match this pass.</p>'}</div>
    ${all.length > 5 ? `<button class="link-btn plan-more" id="planMore">${state.planMore ? 'Show top 5' : 'Show top 10'}</button>` : ''}
  </section>`;
}

// The Sort by choices, grouped (drive time only once a location is set).
function upSortOptions() {
  return Object.entries(UP_GROUPS).map(([g, gl]) => {
    const opts = Object.entries(UP_SORTS).filter(([k, v]) => v.group === g && (k !== 'drive' || state.drive))
      .map(([k, v]) => `<option value="${k}" ${state.upSort === k ? 'selected' : ''}>${v.label}</option>`).join('');
    return opts ? `<optgroup label="${gl}">${opts}</optgroup>` : '';
  }).join('');
}

// The ranked rows: daily snow bars, next 7 days and measured snow (Upcoming Snow, pass and state pages).
function upListHTML(rows) {
  // The middle measured column follows the chosen window: 24 hours, 48 hours or 7 days.
  const pastKey = PAST_COL[state.upSort] ? state.upSort : 'recent48';
  const max = Math.max(3, ...rows.flatMap(({ e }) => e.days.map((x) => x.snow)));
  const first = rows[0]?.e;
  const dayHead = first ? first.days.map((x) => {
    const l = dayLabel(x.date, first.todayStr);
    return `<span class="${l.weekend ? 'wknd' : ''}">${l.short === 'Today' ? 'Tdy' : l.weekend ? l.wk.slice(0, 2) : l.wk[0]}</span>`;
  }).join('') : '';
  // Phones show one extra column: whatever the list is sorted by (or last 48h).
  const extraKey = state.upSort === 'next7' ? 'recent48' : state.upSort;
  const extra = (r, e) => ({
    tomorrow: [fmtIn(e.tomorrowBy9), 'by 9am'], recent24: [fmtRecent(e.recent24), 'last 24h'],
    recent48: [fmtRecent(e.recent48), 'last 48h'], recent7: [fmtRecent(e.recent7), 'last 7 days'],
    season: [e.season ? fmtIn(e.season.inches) : '–', 'season'], drive: [fmtDrive(driveTo(r.id)), 'drive'],
  })[extraKey];
  const list = rows.map(({ r, e }, i) => {
    const bars = e.days.map((x) => {
      const h = x.snow < 0.05 ? 2 : Math.max(4, (x.snow / max) * 34);
      return `<span class="ub ${x.snow < 0.05 ? 'none' : QUALITY[x.q] || 'q-med'} ${x.snow >= POWDER_DAY_IN ? 'pow' : ''}" style="height:${h}px" title="${x.date}: ${fmtIn(x.snow)}"></span>`;
    }).join('');
    const [xv, xl] = extra(r, e);
    const dt = driveTo(r.id);
    const season = seasonInfo(r.id, nowLocalHour(r.tz).slice(0, 10))?.short;
    return `<button class="up-row" data-id="${r.id}">
      <span class="up-rank">${i + 1}</span>
      <span class="up-name"><b>${state.favorites.includes(r.id) ? '★ ' : ''}${r.name}</b>
        <small>${r.state} · ${ftLabel(r.elevations.mid)}${dt != null ? ` · 🚗 ${fmtDrive(dt)}` : ''} ${passBadges(r.id)}</small>${season ? `<small class="up-season">${season}</small>` : ''}</span>
      <span class="up-bars">${bars}</span>
      <span class="up-num ${state.upSort === 'next7' ? 'sorted' : ''}"><b>${fmtIn(e.next7)}</b><small>next 7 days</small></span>
      <span class="up-num wide ${state.upSort === 'tomorrow' ? 'sorted' : ''}"><b>${fmtIn(e.tomorrowBy9)}</b><small>by 9am tmw</small></span>
      <span class="up-num wide ${state.upSort === pastKey ? 'sorted' : ''}"><b>${fmtRecent(e[pastKey])}</b><small>${{ recent24: 'last 24h', recent48: 'last 48h', recent7: 'last 7 days' }[pastKey]}</small></span>
      <span class="up-num wide ${state.upSort === 'season' ? 'sorted' : ''}"><b>${e.season ? fmtIn(e.season.inches) : '–'}</b><small>${e.pctNormal != null ? `${e.pctNormal}% of normal` : 'season'}</small></span>
      <span class="up-num narrow sorted"><b>${xv}</b><small>${xl}</small></span>
    </button>`;
  }).join('');
  return `<div class="up-head"><span></span><span>Resort</span><span class="up-bars">${dayHead}</span><span>Next 7d</span>
        <span class="wide">Tmw 9am</span><span class="wide">${PAST_COL[pastKey]}</span><span class="wide">Season</span><span class="narrow"></span></div>
    <div class="up-list">${list || '<p class="hint">No resorts match.</p>'}</div>`;
}

function renderUpcoming() {
  const d = state.upcoming;
  if (!d) { $('upcomingView').innerHTML = '<p class="card hint">Loading every resort…</p>'; return; }
  const chip = (attr, k, label, on) => `<button data-${attr}="${k}" class="${on ? 'on' : ''}">${label}</button>`;
  const regions = [['all', 'All'], ['fav', '★ Favorites'], ...Object.entries(STATE_NAMES)]
    .map(([k, l]) => chip('filter', k, l, state.upFilter === k)).join('');
  const passes = [['any', 'Any pass'], ...Object.entries(PASSES).map(([k, p]) => [k, p.name])]
    .map(([k, l]) => chip('pass', k, l, state.upPass === k)).join('');
  const sorts = upSortOptions();
  // A pass or state picked here also has its own page, with a link to share.
  const pgPass = state.upPass !== 'any' ? state.upPass : null, pgRegion = Object.hasOwn(STATE_NAMES, state.upFilter) ? state.upFilter : null;
  const pageLink = pgPass || pgRegion
    ? `<p class="up-page-link"><a href="${browseHref(pgPass, pgRegion)}">${browseTitle({ pass: pgPass, region: pgRegion })} page, with a link to share →</a></p>` : '';
  const drive = state.drive
    ? `<label class="up-sort">🚗 Within <select id="upDrive">${[[0, 'any time'], [1, '1 hour'], [2, '2 hours'], [3, '3 hours'], [5, '5 hours'], [8, '8 hours']]
      .map(([h, l]) => `<option value="${h}" ${state.upDrive === h ? 'selected' : ''}>${l}</option>`).join('')}</select></label>`
    : '';
  const approx = state.drive?.accuracy > 3000;
  const from = state.drive
    ? `<div class="drive-from ${approx ? 'warn' : ''}">🚗 Drive times from <b>${state.drive.label || 'your location'}</b>${state.drive.accuracy ? ` (±${state.drive.accuracy >= 1000 ? `${Math.round(state.drive.accuracy / 1000)} km` : `${Math.round(state.drive.accuracy)} m`})` : ''}
        ${approx ? ' · your device only knows your location roughly, so type your town for better times.' : ''}
        <button class="link-btn" id="changeLoc">Change</button></div>`
    : '';
  const locForm = `<form class="loc-form" id="locForm" ${state.drive && !state.locEditing ? 'hidden' : ''}>
      <button type="button" class="loc-btn" id="locate">📍 Use my location</button>
      <span class="muted">or</span>
      <input id="locQuery" type="text" inputmode="search" placeholder="Town or ZIP code" autocomplete="postal-code" value="">
      <button type="submit" class="loc-btn">Set</button>
      <span id="locResults" class="chips"></span>
    </form>`;
  const rows = upcomingRows();
  const ids = rows.map((x) => x.r.id);
  radarStop(); // the map (and its radar layers) is rebuilt below

  let body;
  if (state.upMode === 'map') {
    body = stormWinHTML() + radarBarHTML() + '<div id="snowMap" class="snow-map"></div><div id="mapLegend" class="smap-legend"></div><div id="mapTop" class="smap-top"></div>';
  } else {
    body = upListHTML(rows);
  }

  $('upcomingView').innerHTML = stormsHTML(ids) + planHTML() + `<section class="card">
    ${from}${locForm}
    <div class="up-tools">
      <div class="chips up-regions" role="group" aria-label="State">${regions}</div>
      <div class="seg mode-seg"><button data-mode="list" class="${state.upMode === 'list' ? 'on' : ''}">List</button><button data-mode="map" class="${state.upMode === 'map' ? 'on' : ''}">Map</button></div>
    </div>
    <div class="up-tools">
      <div class="chips">${passes}</div>
      <div class="up-tools-right">${drive}${state.upMode === 'map' ? '' : `<label class="up-sort">Sort by <select id="upSort">${sorts}</select></label>`}</div>
    </div>
    ${pageLink}
    ${body}
    <p class="hint">Forecasts are the model blend at each resort's mid-mountain, updated ${ago(Date.parse(d.generated))}. Snow that already fell is measured: the resort's own report where available, otherwise the nearest snow station (station season totals count early snow that has since melted). A ~ marks mountains with no station, where it's the forecast models' estimate. Passes are 2025–26 lineups; check the pass site before you go. Drive times are estimates that ignore winter road closures.</p>
  </section>`;
  if (state.upMode === 'map') renderSnowMap(rows);
}

// ---------- pass and state pages ('#pass=ikon', '#region=CO') ----------
// The Upcoming Snow ranking for one pass or state (or both), as its own page with its own link.

function browseResorts() {
  const b = state.browse;
  return b ? RESORTS.filter((r) => (!b.pass || PASSES[b.pass].resorts.includes(r.id)) && (!b.region || r.state === b.region)) : [];
}

function renderBrowse() {
  const b = state.browse, d = state.upcoming;
  const all = browseResorts();
  const chip = (attr, k, label, on, href) => `<a class="chip-link ${on ? 'on' : ''}" href="${href}" data-${attr}="${k}" ${on ? 'aria-current="page"' : ''}>${label}</a>`;
  // Chips move to another page; "Any pass" with "All" goes back to Upcoming Snow.
  const to = (pass, region) => (pass || region ? browseHref(pass, region) : '#upcoming');
  const passes = [['any', 'Any pass'], ...Object.entries(PASSES).map(([k, p]) => [k, p.name])]
    .map(([k, l]) => chip('bpass', k, l, (b.pass || 'any') === k, to(k === 'any' ? null : k, b.region))).join('');
  const regions = [['all', 'All'], ...Object.entries(STATE_NAMES)
    .filter(([k]) => k === b.region || RESORTS.some((r) => r.state === k && (!b.pass || PASSES[b.pass].resorts.includes(r.id))))]
    .map(([k, l]) => chip('bregion', k, l, (b.region || 'all') === k, to(b.pass, k === 'all' ? null : k))).join('');
  // Laid out like Upcoming Snow: states, then passes with the sort beside them.
  const tools = (sort) => `<div class="up-tools"><div class="chips up-regions" role="group" aria-label="State">${regions}</div></div>
    <div class="up-tools"><div class="chips" role="group" aria-label="Pass">${passes}</div>${sort}</div>`;
  if (!d) { $('browseView').innerHTML = `<section class="card">${tools('')}<p class="hint">Loading the forecast for ${all.length} mountains…</p></section>`; return; }
  const rows = all.filter((r) => d.resorts[r.id]?.days).map((r) => ({ r, e: d.resorts[r.id] })).sort(upOrder);
  const missing = all.length - rows.length;
  $('browseView').innerHTML = stormsHTML(rows.map((x) => x.r.id)) + `<section class="card">
    ${tools(`<div class="up-tools-right"><label class="up-sort">Sort by <select id="browseSort">${upSortOptions()}</select></label></div>`)}
    ${upListHTML(rows)}
    <p class="hint">${missing ? `${missing} more ${missing === 1 ? 'has' : 'have'} no forecast in this update. ` : ''}Forecasts are the model blend at each resort's mid-mountain, updated ${ago(Date.parse(d.generated))}. Snow that already fell is measured where a station or resort report is nearby; a ~ marks the models' estimate.${b.pass ? ' Pass lineups change every year and partners can have blackout dates; check the pass site before you go.' : ''}
      <a href="#upcoming">All mountains on Upcoming Snow →</a></p>
  </section>`;
}

async function loadBrowseView(force) {
  renderHeader();
  renderBrowse();
  await loadUpcoming(force);
  if (state.view === 'browse') { renderHeader(); renderBrowse(); }
}

// ---------- storm map ----------
// Every mountain as a dot, colored and sized by how much snow is coming (or just fell) in
// the chosen window, so you can see at a glance where a storm is hitting. It follows the
// list's state, pass and drive filters.

// Windows. Days are ski days (4 pm to 4 pm), so "Next 3 days" is the rest of today plus two more.
// next24 is counted hour by hour in scripts/upcoming.cjs; files from before it was added lack it.
const STORM_WINS = {
  past24: { label: 'Last 24h', long: 'last 24 hours', value: (e) => e.recent24?.inches, text: (e) => fmtRecent(e.recent24) },
  next24: { label: 'Next 24h', long: 'next 24 hours', value: (e) => e.next24 },
  next3: { label: 'Next 3 days', long: 'next 3 days', value: (e) => (e.days ? sum(e.days.slice(0, 3).map((x) => x.snow)) : null) },
  next7: { label: 'Next 7 days', long: 'next 7 days', value: (e) => e.next7 },
};
const stormText = (w, e) => (STORM_WINS[w].text || ((x) => fmtIn(STORM_WINS[w].value(x))))(e);
// Snow scale, most first: [from inches, color, legend label]. Inches are rounded first, so a dot
// labeled 3" is in the 3–6" color.
const STORM_SCALE = [[12, '#db2777', '12"+'], [6, '#7c3aed', '6–12"'], [3, '#2563eb', '3–6"'], [1, '#60a5fa', '1–3"'], [0, '#a3acb9', 'Under 1"']];
const stormBucket = (v) => STORM_SCALE.find(([min]) => (v >= 0.95 ? Math.round(v) : v) >= min) || STORM_SCALE.at(-1);
// Fixed sizes (not scaled to the biggest total), so a light week doesn't look like a big storm.
const stormRadius = (v) => 4 + 2.6 * Math.sqrt(Math.min(Math.max(v || 0, 0), 40));
state.mapWin = STORM_WINS[store.get('stormWin')] ? store.get('stormWin') : 'next3';
const hasNext24 = () => Object.values(state.upcoming?.resorts || {}).some((e) => e.next24 != null);

function stormWinHTML() {
  if (state.mapWin === 'next24' && !hasNext24()) state.mapWin = 'next3';
  const wins = Object.entries(STORM_WINS).filter(([k]) => k !== 'next24' || hasNext24());
  return `<div class="seg smap-win" role="group" aria-label="Snow window">${wins.map(([k, w]) =>
    `<button data-win="${k}" class="${state.mapWin === k ? 'on' : ''}" aria-pressed="${state.mapWin === k}">${w.label}</button>`).join('')}</div>`;
}

const EAST = ['QC', 'VT', 'NH', 'ME', 'NY', 'WV'];
let snowMap = null, snowLayer = null, snowRenderer = null, snowRows = [], stormLabels = [];

async function renderSnowMap(rows) {
  try { await loadLeaflet(); } catch { $('snowMap').innerHTML = '<p class="hint">The map couldn\'t load.</p>'; return; }
  if (!$('snowMap')) return; // switched away while Leaflet loaded
  snowRows = rows;
  const dark = getComputedStyle(document.documentElement).colorScheme === 'dark';
  // The container is re-created on each render, so the map is too.
  if (snowMap) snowMap.remove();
  snowMap = L.map('snowMap', { scrollWheelZoom: false });
  // Standard OpenStreetMap tiles; in dark mode CSS inverts them (see .dark-tiles).
  L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 12, className: 'base-tiles', attribution: '© OpenStreetMap contributors' }).addTo(snowMap);
  $('snowMap').classList.toggle('dark-tiles', dark);
  snowLayer = L.layerGroup().addTo(snowMap);
  // Canvas draws 100+ dots quickly; tolerance widens each dot's tap target past its edge.
  snowRenderer = L.canvas({ tolerance: 8 });
  // The West, the East and Alaska are far apart, so with mountains in more than one the map
  // opens on the part with the chosen mountain; zoom out for the rest.
  const area = (st) => (st === 'AK' ? 'ak' : EAST.includes(st) ? 'east' : 'west');
  const home = area(resort()?.state);
  const near = rows.filter(({ r }) => area(r.state) === home);
  const pts = (near.length ? near : rows).map(({ r }) => [r.lat, r.lon]);
  const focus = RESORTS.find((r) => r.id === state.mapFocus); // set by a Summary card's "Radar →"
  if (focus) snowMap.setView([focus.lat, focus.lon], 8);
  else if (pts.length) snowMap.fitBounds(pts, { padding: [24, 24], maxZoom: 9 });
  else snowMap.setView([42, -112], 5);
  snowMap.on('moveend', () => requestAnimationFrame(declutterLabels)); // after every pan and zoom
  drawStorm();
  if (state.radar) radarStart();
}

// Dots, labels, legend and the top list for the chosen window. Changing the window redraws only
// these, so the map keeps its zoom.
function drawStorm() {
  if (!snowMap || !snowLayer) return;
  const w = STORM_WINS[state.mapWin];
  const dark = getComputedStyle(document.documentElement).colorScheme === 'dark';
  snowLayer.clearLayers();
  const renderer = snowRenderer;
  const items = snowRows.map(({ r, e }) => ({ r, e, v: w.value(e) }))
    .sort((a, b) => (a.v ?? -1) - (b.v ?? -1)); // smallest first, so the biggest dots are drawn on top
  // Labels for the snowiest few (1"+): the top 25 get one, then declutterLabels keeps the first
  // 6 (phone) or 10 that don't overlap a snowier one, so a cluster can't hide the rest of the West.
  const ranked = items.filter((x) => x.v >= 0.95).reverse();
  const labelled = new Set(ranked.slice(0, 25).map((x) => x.r.id));
  stormLabels = [];
  for (const { r, e, v } of items) {
    const [, color] = stormBucket(v ?? 0);
    const rad = stormRadius(v);
    const m = L.circleMarker([r.lat, r.lon], {
      renderer, radius: rad, fillColor: v == null ? 'transparent' : color, fillOpacity: 0.9,
      color: dark ? 'rgba(255,255,255,0.85)' : 'rgba(15,26,44,0.6)', weight: 1,
    }).addTo(snowLayer);
    if (labelled.has(r.id)) {
      m.bindTooltip(`${r.name} <b>${stormText(state.mapWin, e)}</b>`, { permanent: true, direction: 'top', offset: [0, -rad], className: 'map-label' });
      stormLabels.push(m.getTooltip());
    }
    const rows = Object.keys(STORM_WINS).filter((k) => k !== 'next24' || e.next24 != null)
      .map((k) => `<span class="${k === state.mapWin ? 'on' : ''}">${STORM_WINS[k].label}</span><b class="${k === state.mapWin ? 'on' : ''}">${stormText(k, e)}</b>`).join('');
    m.bindPopup(`<div class="smap-pop"><b class="smap-pop-name">${r.name}</b> <small class="muted">${r.state}</small>
      <div class="smap-pop-big">${stormText(state.mapWin, e)} <small>${w.long}</small></div>
      <div class="smap-pop-grid">${rows}</div>
      ${driveTo(r.id) != null ? `<div class="muted">🚗 ${fmtDrive(driveTo(r.id))}</div>` : ''}
      <a href="#${r.id}" data-open="${r.id}">Open forecast →</a></div>`, { maxWidth: 240 });
  }
  stormLabels.reverse(); // snowiest first, so it keeps its label when two overlap
  if (state.drive) L.circleMarker([state.drive.lat, state.drive.lon], { renderer, radius: 6, color: '#fff', weight: 2, fillColor: '#16a34a', fillOpacity: 1 }).addTo(snowLayer).bindTooltip('You');
  requestAnimationFrame(declutterLabels);

  $('mapLegend').innerHTML = `<b>${w.label}:</b>` + [...STORM_SCALE].reverse()
    .map(([, c, l]) => `<span><i class="smap-key" style="background:${c}"></i>${l}</span>`).join('')
    + `<span class="muted">Bigger dot = more snow. Tap a dot for details${state.mapWin === 'past24' ? '; ~ is the models\' estimate (no station)' : ''}.</span>`;
  const top = ranked.slice(0, 5);
  $('mapTop').innerHTML = top.length
    ? `<span class="muted">Most snow, ${w.long}:</span> ` + top.map((x, i) => `<a href="#${x.r.id}" data-open="${x.r.id}">${i + 1}. ${x.r.name} <b>${stormText(state.mapWin, x.e)}</b></a>`).join('')
    : `<span class="muted">No mountain shown ${state.mapWin === 'past24' ? 'got' : 'gets'} 1" or more in the ${w.long}.</span>`;
}

// Show the snowiest labels that don't overlap each other or run off the map, up to a few.
function declutterLabels() {
  const box = $('snowMap')?.getBoundingClientRect();
  if (!box) return;
  const max = box.width < 600 ? 6 : 10, shown = [];
  for (const t of stormLabels) {
    const el = t?.getElement?.();
    if (!el) continue;
    el.style.visibility = '';
    el.style.marginLeft = '';
    let b = el.getBoundingClientRect();
    // A label hanging off the left or right edge slides back inside; one off the top or bottom hides.
    const dx = b.left < box.left + 2 ? box.left + 2 - b.left : b.right > box.right - 2 ? box.right - 2 - b.right : 0;
    if (dx) { el.style.marginLeft = `${dx}px`; b = el.getBoundingClientRect(); }
    const off = b.top < box.top || b.bottom > box.bottom || b.width > box.width;
    const hit = shown.some((s) => b.left < s.right + 2 && b.right > s.left - 2 && b.top < s.bottom + 1 && b.bottom > s.top - 1);
    if (off || hit || shown.length >= max) el.style.visibility = 'hidden'; else shown.push(b);
  }
}

// ---------- live radar (RainViewer) ----------
// Free tier (since Jan 2026): one color scheme (Universal Blue), 256 px tiles, zoom 7 at most,
// 100 requests a minute per IP, attribution required. Tiles past zoom 7 are scaled up, not fetched.
const RADAR_API = 'https://api.rainviewer.com/public/weather-maps.json';
const RADAR_STEP = 3; // every third 10-minute frame: 5 frames over 2 hours keeps a load or pan under the request limit
const RADAR_REFRESH_MS = 10 * 60e3; // RainViewer adds a frame every 10 minutes
const RADAR_OPACITY = 0.55; // low enough that the snow dots stay readable on top
state.radar = store.get('radar') === 'on';
state.mapFocus = null; // resort id to center the snow map on (Summary card "Radar →")
const radar = { list: null, listAt: 0, layers: [], idx: 0, playing: true, timer: null, refresh: null, seq: 0 };

const radarTime = (t) => new Date(t * 1000).toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' }).toLowerCase();

function radarBarHTML() {
  return `<div class="radar-bar">
    <label class="switch"><input type="checkbox" id="radarToggle" ${state.radar ? 'checked' : ''}> Radar</label>
    <button id="radarPlay" class="ghost small" ${state.radar ? '' : 'hidden'} aria-label="Pause radar">⏸</button>
    <span id="radarLabel" class="radar-label" aria-live="off">${state.radar ? 'Loading radar…' : 'Past 2 hours of rain and snow'}</span>
  </div>`;
}

// The frame list, reused for up to 10 minutes across map redraws.
async function radarFrames() {
  if (!radar.list || Date.now() - radar.listAt > RADAR_REFRESH_MS) {
    const d = await (await fetch(RADAR_API)).json();
    const past = d.radar?.past || [];
    // Every third frame, always ending on the newest.
    radar.list = past.filter((_, i) => (past.length - 1 - i) % RADAR_STEP === 0)
      .map((f) => ({ time: f.time, url: `${d.host}${f.path}/256/{z}/{x}/{y}/2/1_1.png` }));
    radar.listAt = Date.now();
  }
  return radar.list;
}

function radarLayer(f) {
  return L.tileLayer(f.url, {
    pane: 'radar', opacity: 0, maxNativeZoom: 7, maxZoom: 12, tileSize: 256, className: 'radar-tiles',
    updateWhenIdle: true, // no tile requests mid-pan or mid-zoom
    attribution: '<a href="https://www.rainviewer.com/" target="_blank" rel="noopener">RainViewer</a>',
  });
}

// Loads every frame (hidden), then animates. Safe to call again: it replaces what's there.
async function radarStart() {
  const seq = ++radar.seq, map = snowMap;
  radarClear();
  if (!map || map.getContainer() !== $('snowMap')) return; // map still loading; renderSnowMap starts radar
  $('radarLabel').textContent = 'Loading radar…';
  let frames;
  try { frames = await radarFrames(); } catch { frames = null; }
  if (seq !== radar.seq || map !== snowMap) return; // stopped or redrawn meanwhile
  if (!frames?.length) { $('radarLabel').textContent = 'Radar unavailable right now'; return; }
  if (!map.getPane('radar')) map.createPane('radar').style.zIndex = 350; // above the base map, below the dots
  radar.layers = frames.map((f) => radarLayer(f).addTo(map));
  // Preload: wait for each frame's tiles (or 10 s, so one slow tile doesn't stall it).
  await Promise.all(radar.layers.map((l) => new Promise((ok) => { l.once('load', ok); setTimeout(ok, 10e3); })));
  if (seq !== radar.seq) return;
  radar.idx = radar.layers.length - 1;
  radarShow();
  radarTick();
  radar.refresh = setInterval(() => { if (map === snowMap) radarStart(); }, RADAR_REFRESH_MS);
}

function radarShow() {
  radar.layers.forEach((l, i) => l.setOpacity(i === radar.idx ? RADAR_OPACITY : 0));
  const f = radar.list[radar.idx], last = radar.idx === radar.layers.length - 1;
  $('radarLabel').innerHTML = `<b>${radarTime(f.time)}</b>${last ? ' · latest' : ''}`;
  const b = $('radarPlay');
  b.hidden = false;
  b.textContent = radar.playing ? '⏸' : '▶';
  b.setAttribute('aria-label', radar.playing ? 'Pause radar' : 'Play radar');
}

// Half a second per frame, with a longer hold on the newest one.
function radarTick() {
  clearTimeout(radar.timer);
  if (!radar.playing || !radar.layers.length) return;
  const hold = radar.idx === radar.layers.length - 1 ? 1500 : 500;
  radar.timer = setTimeout(() => {
    radar.idx = (radar.idx + 1) % radar.layers.length;
    radarShow();
    radarTick();
  }, hold);
}

function radarClear() {
  clearTimeout(radar.timer);
  clearInterval(radar.refresh);
  radar.layers.forEach((l) => l.remove());
  radar.layers = [];
}

// Stops the animation, the 10-minute refresh and any load in progress.
function radarStop() {
  radar.seq++;
  radarClear();
}

async function loadUpcomingView() {
  renderHeader();
  renderUpcoming();
  await loadUpcoming(true);
  if (state.view === 'upcoming') renderUpcoming();
}

// ---------- compare resorts ----------

state.compare = (() => {
  try { const c = JSON.parse(store.get('compare')); if (Array.isArray(c) && c.length >= 2) return c; } catch {}
  return [state.favorites[0] || DEFAULT_RESORT, state.favorites.find((id) => id !== state.favorites[0]) || 'wolf-creek'];
})();
const compareData = {}; // resortId -> forecast (mid-mountain, no ensemble); fetchedAt is set once fetched here
const compareLoading = new Set();

async function loadCompareView() {
  renderHeader();
  renderCompare();
  loadUpcoming().then(() => state.view === 'compare' && renderCompare());
  await Promise.all(state.compare.map(async (id) => {
    const r = RESORTS.find((x) => x.id === id);
    // Refetch on each visit once the data is older than STALE_MS, like the mountain page.
    if (!r || compareLoading.has(id) || Date.now() - (compareData[id]?.fetchedAt || 0) < STALE_MS) return;
    compareData[id] ||= savedForecast(r, 'mid');
    compareLoading.add(id);
    try {
      const f = await getForecast(r, r.elevations.mid, state.calibration?.resorts?.[id], { ensemble: false, leadBias: state.leadBias });
      // Offline, a forecast saved on this phone that's newer than the offline copy stays.
      if (!(f.offline && compareData[id]?.savedAt >= (f.savedAt || 0))) compareData[id] = { ...f, fetchedAt: f.offline ? f.savedAt || 0 : Date.now() };
    } catch (e) { console.warn(`Compare: ${r.name}`, e); }
    compareLoading.delete(id);
    if (state.view === 'compare') renderCompare();
  }));
}

function renderCompare() {
  const picks = state.compare.map((id) => RESORTS.find((r) => r.id === id)).filter(Boolean);
  const pickers = picks.map((r, i) => `<div class="cmp-pick"><button class="cmp-pick-btn" data-slot="${i}" aria-haspopup="dialog" aria-label="Mountain ${i + 1}: ${r.name}. Change">${r.name}<small>${r.state}</small><svg class="name-caret" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg></button>
      ${picks.length > 2 ? `<button class="link-btn" data-remove="${i}" aria-label="Remove">✕</button>` : ''}</div>`).join('')
    + (picks.length < 3 ? '<button class="loc-btn" id="cmpAdd">+ Add a third</button>' : '');

  // Per resort: the next 7 ski days from its forecast, plus measured numbers from upcoming.json.
  const info = picks.map((r) => {
    const f = compareData[r.id];
    const ti = f?.days?.findIndex((d) => d.date === f.todayStr) ?? -1;
    const days = ti >= 0 ? f.days.slice(ti, ti + 15) : [];
    const wk = days.slice(0, 7), next3 = days.slice(0, 3);
    const best = wk.slice(1).reduce((a, d) => (!a || d.overnight + 0.5 * d.lifts > a.overnight + 0.5 * a.lifts ? d : a), null);
    return {
      r, days, wk, todayStr: f?.todayStr, loaded: days.length > 0,
      snow7: sum(wk.map((d) => aheadOf(d, r.tz))), snow15: sum(days.map((d) => aheadOf(d, r.tz))),
      by9: days[1]?.overnight ?? null, best,
      wind: next3.length ? avg(next3.map((d) => d.wind)) : null, gust: next3.length ? Math.max(...next3.map((d) => d.gust)) : null,
      hiLo: next3.length ? [Math.min(...next3.map((d) => d.lo)), Math.max(...next3.map((d) => d.hi))] : null,
      up: state.upcoming?.resorts?.[r.id] || {}, drive: driveTo(r.id),
    };
  });
  const loaded = info.every((x) => x.loaded);
  // Highlight the best value in a row (most snow, least wind, shortest drive).
  const row = (label, vals, better) => {
    const nums = vals.map((v) => (typeof v === 'object' && v ? v.n : v));
    const valid = nums.filter((n) => n != null && !Number.isNaN(n));
    const winner = better && valid.length > 1 && new Set(valid).size > 1 ? (better === 'max' ? Math.max(...valid) : Math.min(...valid)) : null;
    return `<tr><th class="name">${label}</th>${vals.map((v, i) => `<td class="${winner != null && nums[i] === winner ? 'cmp-win' : ''}">${typeof v === 'object' && v ? v.t : v ?? '–'}</td>`).join('')}</tr>`;
  };
  const N = (n, t) => ({ n, t });
  const head = `<tr><th></th>${info.map((x) => `<th><a href="#${x.r.id}" data-open="${x.r.id}">${x.r.name}</a><br><small class="muted">${x.r.state} · ${passBadges(x.r.id) || 'no Epic/Ikon/Indy'}</small></th>`).join('')}</tr>`;
  const table = `<table class="cmp-table">${head}
    ${row('Next 7 days', info.map((x) => (x.loaded ? N(x.snow7, `<b>${fmtIn(x.snow7)}</b>`) : '…')), 'max')}
    ${row('Next 15 days', info.map((x) => (x.loaded ? N(x.snow15, fmtIn(x.snow15)) : '…')), 'max')}
    ${row('By 9 am tomorrow', info.map((x) => (x.by9 != null ? N(x.by9, fmtIn(x.by9)) : '–')), 'max')}
    ${row('Best powder day', info.map((x) => (x.best && x.best.overnight + x.best.lifts >= 1 ? `${dayLabel(x.best.date, x.todayStr).short}: ${fmtIn(x.best.overnight)} by 9 am` : 'none this week')))}
    ${row('Last 48 hours', info.map((x) => (x.up.recent48 ? N(x.up.recent48.inches, fmtIn(x.up.recent48.inches)) : '–')), 'max')}
    ${row('Season so far', info.map((x) => (x.up.season ? N(x.up.season.inches, fmtIn(x.up.season.inches)) : '–')), 'max')}
    ${row('Snow depth', info.map((x) => (x.up.depth ? N(x.up.depth.inches, fmtIn(x.up.depth.inches)) : '–')), 'max')}
    ${row('Wind, next 3 days', info.map((x) => (x.wind != null ? N(x.gust, `${Math.round(x.wind)} mph, gusts ${Math.round(x.gust)}`) : '–')), 'min')}
    ${row('Temps, next 3 days', info.map((x) => (x.hiLo ? `${Math.round(x.hiLo[0])}° to ${Math.round(x.hiLo[1])}°F` : '–')))}
    ${row('Drive', info.map((x) => (x.drive != null ? N(x.drive, fmtDrive(x.drive)) : '–')), 'min')}
    ${row('Summit / vertical', info.map((x) => `${ftLabel(x.r.elevations.summit)} / ${(Math.round(mToFt(x.r.elevations.summit - x.r.elevations.base) / 10) * 10).toLocaleString()}′`))}
  </table>`;

  // Day by day: snow, gusts and high for each resort; the snowiest cell each day is highlighted.
  const ref = info.find((x) => x.loaded);
  const grid = ref ? `<table class="cmp-table cmp-days"><tr><th></th>${info.map((x) => `<th>${x.r.name}</th>`).join('')}</tr>
    ${ref.wk.map((d0, k) => {
      // Like "Next 7 days" above, only snow still to come; what already fell today is noted apart.
      const cells = info.map((x) => {
        const d = x.wk.find((w) => w.date === d0.date);
        return d && { ...d, snow: aheadOf(d, x.r.tz), split: todaySplit(d, x.todayStr, x.r.tz) };
      });
      const most = Math.max(...cells.map((d) => d?.snow ?? 0));
      const lbl = dayLabel(d0.date, ref.todayStr);
      return `<tr><th class="name">${lbl.short === 'Today' || lbl.short === 'Tmw' ? lbl.short : lbl.wk} <small class="muted">${lbl.md}</small></th>${cells.map((d) => (d
        ? `<td class="${most >= 1 && d.snow === most ? 'cmp-win' : ''}">${icon(d)} <b>${fmtIn(d.snow)}</b>${d.split ? ` <small class="muted">more · ${fmtIn(d.split.fell)} fell</small>` : ''}<br><small class="muted">gusts ${Math.round(d.gust)} · ${Math.round(d.hi)}°</small></td>`
        : '<td>–</td>')).join('')}</tr>`;
    }).join('')}</table>` : '';

  // One-line verdict.
  let verdict = '';
  if (loaded) {
    const bySnow = [...info].sort((a, b) => b.snow7 - a.snow7);
    const [a, b] = bySnow;
    verdict = a.snow7 - b.snow7 >= 1
      ? `<b>${a.r.name}</b> gets the most snow over the next 7 days (${fmtIn(a.snow7)} vs ${bySnow.slice(1).map((x) => `${fmtIn(x.snow7)} at ${x.r.name}`).join(', ')}).`
      : `Snow over the next 7 days is about even (${info.map((x) => `${x.r.name} ${fmtIn(x.snow7)}`).join(', ')}).`;
    const drives = info.filter((x) => x.drive != null).sort((p, q) => p.drive - q.drive);
    if (drives.length > 1 && drives[1].drive - drives[0].drive >= 20 * 60) verdict += ` ${drives[0].r.name} is ${fmtDrive(drives[1].drive - drives[0].drive)} closer than ${drives[1].r.name}.`;
  }
  $('compareView').innerHTML = `<section class="card">
      <div class="cmp-picks">${pickers}</div>
      ${verdict ? `<p class="best-day">${verdict}</p>` : '<p class="hint">Loading forecasts…</p>'}
      <div class="table-wrap">${table}</div>
      ${!state.drive ? '<p class="hint">Set your location on Upcoming Snow to see drive times here.</p>' : ''}
    </section>
    ${grid ? `<section class="card"><div class="card-head"><h2>Day by day</h2><span class="hint">Highlighted = most snow that day</span></div><div class="table-wrap">${grid}</div></section>` : ''}`;
}

// ---------- powder alerts (public per-resort ntfy channels) ----------

state.alertQuery = '';
function renderAlerts() {
  const q = state.alertQuery.trim().toLowerCase();
  const match = (r) => !q || `${r.name} ${r.region} ${STATE_NAMES[r.state]}`.toLowerCase().includes(q);
  const row = (r) => `<div class="alert-row">
      <span class="up-name"><a href="#${r.id}" data-open="${r.id}">${r.name}</a><small>${r.region}</small></span>
      <span class="alert-btns">${ALERT_TIERS.map((t) => `<a class="road-btn" href="https://ntfy.sh/${alertTopic(r.id, t)}" target="_blank" rel="noopener" title="${t}&quot; or more in a day">${t}"+</a>
        <button class="ghost small copy" data-copy="${alertTopic(r.id, t)}" aria-label="Copy the ${t}-inch channel name for ${r.name}" title="Copy channel name">⧉</button>`).join('')}</span>
    </div>`;
  const favs = RESORTS.filter((r) => state.favorites.includes(r.id) && match(r));
  const groups = Object.entries(STATE_NAMES).map(([code, label]) => {
    const rs = RESORTS.filter((r) => r.state === code && !state.favorites.includes(r.id) && match(r));
    return rs.length ? `<h3 class="sub-head">${label}</h3>${rs.map(row).join('')}` : '';
  }).join('');
  // Weekend outlook channels: one per region plus all regions (scripts/weekend-alert.cjs).
  const regionName = (id) => (id === 'all' ? 'All regions' : STATE_NAMES[id.toUpperCase()]);
  const regionNote = (id) => { // a region with fewer than 5 mountains names them instead (BC is just Whistler)
    const rs = RESORTS.filter((r) => r.state.toLowerCase() === id);
    return id === 'all' ? 'Top 5 anywhere' : rs.length > 5 ? 'Top 5 in the region' : rs.map((r) => r.name).join(', ');
  };
  const weekendRows = WEEKEND_REGIONS.filter((id) => !q || `${regionName(id)} weekend`.toLowerCase().includes(q)).map((id) => `<div class="alert-row">
      <span class="up-name"><b>${regionName(id)}</b><small>${regionNote(id)}</small></span>
      <span class="alert-btns"><a class="road-btn" href="https://ntfy.sh/${weekendTopic(id)}" target="_blank" rel="noopener">Subscribe</a>
        <button class="ghost small copy" data-copy="${weekendTopic(id)}" aria-label="Copy the weekend channel name for ${regionName(id)}" title="Copy channel name">⧉</button></span>
    </div>`).join('');
  const weekend = weekendRows && `<h3 class="sub-head">Weekend outlook</h3>
      <p class="hint">Arrives Thursday evening, or Friday morning if our alert job runs late: the 5 mountains with the best Saturday and Sunday (snow falling Friday counts toward Saturday),
        with the best day called out. On a quiet weekend it names the best bet and its base depth.</p>${weekendRows}`;
  $('alertsView').innerHTML = `
    <section class="card">
      <div class="card-head"><h2>How it works</h2></div>
      <ol class="steps">
        <li>Get the free <b>ntfy</b> app: <a href="https://apps.apple.com/us/app/ntfy/id1625396347" target="_blank" rel="noopener">iPhone</a> ·
          <a href="https://play.google.com/store/apps/details?id=io.heckel.ntfy" target="_blank" rel="noopener">Android</a>. No account needed.</li>
        <li>Pick a mountain and a size below. <b>4"+</b> alerts on any day forecast to get 4 inches or more; <b>8"+</b> and <b>12"+</b> only on bigger days.
          Subscribe to one size per mountain.</li>
        <li>Tap the size to open the channel, then subscribe. Or tap ⧉ to copy its name, and in the ntfy app tap <b>+</b> and paste it.</li>
      </ol>
      <p class="hint">Alerts go out once an evening, from 5 pm Mountain time, and look at the next 3 ski days. The free service that starts them can run late, so some arrive overnight. You get a heads-up the first evening a powder day shows up,
        then a final call the night before (with the amount by 9 am). Forecasts can change, so heads-ups can fade. Channels are public: share them with friends.
        To mute a channel for a while, long-press it in the ntfy app.</p>
    </section>
    <section class="card">
      <div class="up-tools"><input id="alertSearch" class="alert-search" type="search" placeholder="Find a mountain" value="${state.alertQuery.replace(/"/g, '&quot;')}" aria-label="Find a mountain"></div>
      ${weekend}
      ${favs.length ? `<h3 class="sub-head">★ Your favorites</h3>${favs.map(row).join('')}` : ''}
      ${groups || (favs.length || weekend ? '' : '<p class="hint">No mountains match.</p>')}
    </section>`;
}

function applyView() {
  document.body.classList.toggle('fav-mode', state.view === 'favorites' || state.view === 'shared');
  document.body.classList.toggle('list-mode', state.view !== 'resort');
  $('favView').hidden = state.view !== 'favorites' && state.view !== 'shared'; // a shared list uses the Favorites cards
  $('upcomingView').hidden = state.view !== 'upcoming';
  $('browseView').hidden = state.view !== 'browse';
  if (state.view !== 'upcoming') { radarStop(); state.mapFocus = null; }
  $('compareView').hidden = state.view !== 'compare';
  $('alertsView').hidden = state.view !== 'alerts';
}

// ---------- loading ----------

async function loadCalibration() {
  // no-cache: always revalidate, so a recalibration shows up right away.
  const get = (f) => fetch(f, { cache: 'no-cache' }).then((r) => r.json()).catch((e) => { console.warn(`No ${f}`, e); return null; });
  [state.calibration, state.leadBias, state.trend, state.stormCheck] = await Promise.all([get('data/calibration.json'), get('data/lead-bias.json'), get('data/forecast-trend.json'), get('data/storm-check.json')]);
}

async function loadStation() {
  const r = resort();
  state.station = null;
  try {
    const sid = pickedStation(r)?.id;
    const st = await stationReport(r);
    // A newer resort or station pick may have started while this one was loading.
    if (r.id !== state.resortId || pickedStation(r)?.id !== sid) return;
    state.station = st && { ...st, id: r.id };
    renderSnowReport();
    renderRightNow();
    if (state.days.length) renderSnowSummary();
  } catch (e) { console.warn('No station data', e); }
}

async function loadReports() {
  try { state.reports = await (await fetch('data/reports.json', { cache: 'no-cache' })).json(); }
  catch (e) { console.warn('No resort reports', e); }
}

// Station history (history.js) loads only once the History tab is open: it costs a call to the
// station network plus the long-term averages file (data/season-normals.json, ~270 KB).
let historyShown = null; // mountain:station the History tab was last loaded for
function showHistory() {
  if (state.view !== 'resort' || state.tab !== 'history') return;
  const r = resort(), key = `${r.id}:${pickedStation(r)?.id}`;
  if (key === historyShown) return;
  historyShown = key;
  // A failed load (offline, station network down) is retried the next time History is shown.
  loadHistory(r).then((ok) => { if (ok === false && historyShown === key) historyShown = null; });
}

// Everything about the current resort that isn't the model forecast.
function loadResortExtras() {
  renderCams();
  showHistory();
  loadStation();
  loadAvalanche();
  loadNwsNotes();
  loadNearbyStations();
  loadNwsAlerts(); // nws.js: the weather alert banner
  showTrailMap();
  renderGettingThere();
  loadRunTrend();
  renderAbout();
}

// Draw the last saved forecast for the current resort, if any (no network).
function showSaved() {
  const r = resort();
  renderHeader();
  renderCalibration();
  const saved = savedForecast(r, state.elev);
  if (saved) {
    Object.assign(state, { days: saved.days, ens: saved.ens || {}, todayStr: saved.todayStr, fetchedAt: saved.savedAt, refreshing: true, hasEnsemble: !!Object.keys(saved.ens || {}).length, missing: [], partial: false, offline: false, rangePending: false });
    renderResort();
    renderStatus();
  } else {
    Object.assign(state, { days: [], ens: {}, fetchedAt: null, refreshing: true, offline: false, rangePending: false });
    renderResort();
    $('status').className = 'status';
    $('status').textContent = 'Loading forecast models…';
  }
}

let loadSeq = 0;
async function load({ redraw = true } = {}) {
  const seq = ++loadSeq;
  const r = resort();
  const elevM = r.elevations[state.elev];
  if (redraw) showSaved();
  else { renderCalibration(); state.refreshing = true; renderStatus(); }
  // Say so when the weather service is slow, instead of a silent "Loading…".
  const slow = setTimeout(() => {
    if (seq !== loadSeq || state.fetchedAt) return;
    $('status').textContent = 'Still loading. The weather service (Open-Meteo) is slow right now; this can take up to a minute…';
  }, 8000);
  try {
    // Show the models that came in if some are slow; the rest fill in when they land.
    const onPartial = (p) => {
      // Keep a saved full forecast from the last few hours over a partial fresh one.
      if (seq !== loadSeq || (state.days.length && Date.now() - state.fetchedAt < 6 * 3600e3)) return;
      Object.assign(state, { days: p.days, ens: p.ens, todayStr: p.todayStr, fetchedAt: p.offline ? p.savedAt : Date.now(), refreshing: true, hasEnsemble: p.hasEnsemble, missing: p.missing, partial: true, offline: p.offline });
      renderResort();
      renderStatus();
    };
    // The likely range (ensemble) is slow at times; it fills in when it lands, or is left out.
    let keep = false;
    const onRange = (full) => {
      if (seq !== loadSeq) return;
      state.rangePending = false;
      if (full && !keep) {
        if (!full.missing.length) saveForecast(r.id, state.elev, full);
        Object.assign(state, { days: full.days, ens: full.ens, hasEnsemble: full.hasEnsemble });
        renderResort();
      }
      renderStatus();
    };
    const f = await getForecast(r, elevM, state.calibration?.resorts?.[r.id], { leadBias: state.leadBias, onPartial, onRange });
    if (seq !== loadSeq) return; // a newer request replaced this one
    // Offline, a forecast saved on this phone that's newer than the offline copy stays up.
    keep = f.offline && state.days.length && !state.partial && state.fetchedAt && (!f.savedAt || state.fetchedAt >= f.savedAt);
    if (keep) {
      Object.assign(state, { refreshing: false, offline: true });
      renderStatus();
      return;
    }
    if (!f.missing.length) saveForecast(r.id, state.elev, f);
    Object.assign(state, { days: f.days, ens: f.ens, todayStr: f.todayStr, fetchedAt: f.offline ? f.savedAt : Date.now(), refreshing: false, hasEnsemble: f.hasEnsemble, missing: f.missing, partial: false, offline: f.offline, rangePending: !!f.rangePending });
    renderResort();
    renderStatus();
  } catch (e) {
    if (seq !== loadSeq) return;
    console.error(e);
    state.refreshing = false;
    // No connection at all: say so calmly with the saved forecast's age, rather than as an error.
    if (state.fetchedAt && !navigator.onLine) {
      state.offline = true;
      renderStatus();
      return;
    }
    $('status').className = 'status err';
    $('status').textContent = state.fetchedAt
      ? `Showing the forecast from ${ago(state.fetchedAt)}; couldn't refresh (${e.message})`
      : `Couldn't load the forecast: ${e.message}. Tap ↻ to try again.`;
  } finally { clearTimeout(slow); }
}

// Each view gets its own step in the browser's history, so Back returns to the list a mountain
// was opened from. When the address already changed (Back, Forward, a tapped #link), the step
// exists and is only tidied up. The page being left keeps its scroll position for the way back.
function setAddress(url, move) {
  if (!move || new URL(url, location.href).href === location.href) { history.replaceState(history.state, '', url); return; }
  history.replaceState({ y: window.scrollY }, '');
  history.pushState(null, '', url);
}

function switchResort(id, { move = true } = {}) {
  const route = parseRoute(id);
  if (route) { // a pass or state page, or a shared list
    state.elev = 'mid';
    applyRoute(route);
    setAddress('#' + routeHash(route), move);
    applyView();
    window.scrollTo(0, 0);
    if (route.view === 'shared') loadFavView(); else loadBrowseView();
    return;
  }
  if (LIST_VIEWS.includes(id)) {
    state.elev = 'mid'; // every mountain and view starts at mid-mountain
    state.view = id;
    setAddress('#' + id, move);
    applyView();
    window.scrollTo(0, 0);
    // Alerts has no loader of its own, so it draws the header here (it kept the last view's title).
    if (id === 'favorites') loadFavView(); else if (id === 'upcoming') loadUpcomingView(); else if (id === 'compare') loadCompareView(); else { renderHeader(); renderAlerts(); }
    return;
  }
  if (!id || (id === state.resortId && state.view === 'resort')) return;
  state.elev = 'mid';
  state.view = 'resort';
  state.resortId = id;
  resetPastWeather();
  noteRecent(id);
  state.selected = null;
  state.mapIdx = 0;
  setAddress(id === DEFAULT_RESORT ? location.pathname : '#' + id, move);
  applyView();
  window.scrollTo(0, 0);
  load();
  loadResortExtras();
}

$('topnav').addEventListener('click', (e) => {
  const v = e.target.closest('button[data-view]')?.dataset.view;
  if (v) switchResort(v);
});
// A changed #mountain in the address (the iPhone app's Nearby list, its widget and alerts,
// a pasted link, or Back and Forward) opens that mountain without reloading the page.
window.addEventListener('hashchange', () => {
  const raw = location.hash.slice(1), y = history.state?.y;
  // Back with a full-screen sheet open: close it, or it would cover the page returned to.
  document.querySelectorAll('dialog[open]').forEach((d) => d.close());
  if (parseRoute(raw)) switchResort(raw, { move: false }); // '#pass=ikon', '#region=CO', '#favs=...'
  else {
    const id = raw ? decodeURIComponent(raw) : DEFAULT_RESORT; // the default mountain has no #name
    if (LIST_VIEWS.includes(id) || RESORTS.some((r) => r.id === id)) switchResort(id, { move: false });
  }
  if (y) window.scrollTo(0, y); // where it was scrolled when it was left
});
// Links to a resort inside banners, map popups etc. (data-open="resortId").
document.addEventListener('click', (e) => {
  const a = e.target.closest('[data-open]');
  if (!a) return;
  e.preventDefault();
  switchResort(a.dataset.open);
});
$('upcomingView').addEventListener('click', async (e) => {
  const b = e.target.closest('button');
  if (!b) return;
  if (b.dataset.filter || b.dataset.pass || b.dataset.mode) state.mapFocus = null;
  if (b.dataset.filter) { state.upFilter = b.dataset.filter; renderUpcoming(); return; }
  if (b.dataset.pass) { state.upPass = b.dataset.pass; renderUpcoming(); return; }
  if (b.dataset.mode) { state.upMode = b.dataset.mode; renderUpcoming(); return; }
  if (b.dataset.planDay) { state.planDay = b.dataset.planDay; renderUpcoming(); return; }
  if (b.id === 'planMore') { state.planMore = !state.planMore; renderUpcoming(); return; }
  if (b.id === 'planLoc') {
    state.locEditing = true;
    renderUpcoming();
    $('locForm')?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    $('locQuery')?.focus({ preventScroll: true });
    return;
  }
  if (b.dataset.win) { // storm map window: redraw the dots only, keeping the zoom
    state.mapWin = b.dataset.win;
    store.set('stormWin', b.dataset.win);
    document.querySelectorAll('.smap-win button').forEach((x) => { x.classList.toggle('on', x === b); x.setAttribute('aria-pressed', x === b); });
    drawStorm();
    return;
  }
  if (b.id === 'radarPlay') {
    radar.playing = !radar.playing;
    if (radar.layers.length) { radarShow(); radarTick(); }
    return;
  }
  if (b.id === 'changeLoc') { state.locEditing = true; renderUpcoming(); $('locQuery')?.focus(); return; }
  if (b.id === 'locate') {
    b.disabled = true;
    b.textContent = 'Finding drive times…';
    try {
      await locateAndRoute();
      state.locEditing = false;
    } catch (err) {
      alert(err.code === 1 ? 'Location permission was denied. You can type your town or ZIP code instead.' : `Couldn't get drive times: ${err.message}`);
    }
    renderUpcoming();
    return;
  }
  if (b.dataset.place) {
    const p = JSON.parse(b.dataset.place);
    b.disabled = true;
    try { await routeFrom(p.lat, p.lon, p.label, null); state.locEditing = false; } catch (err) { alert(`Couldn't get drive times: ${err.message}`); }
    renderUpcoming();
    return;
  }
  if (b.classList.contains('up-row') || b.classList.contains('plan-row')) switchResort(b.dataset.id);
});
// Typed town / ZIP: one match routes straight away; several show as choices.
$('upcomingView').addEventListener('submit', async (e) => {
  if (e.target.id !== 'locForm') return;
  e.preventDefault();
  const q = $('locQuery').value;
  if (!q.trim()) return;
  const out = $('locResults');
  out.textContent = 'Searching…';
  try {
    const places = await findPlaces(q);
    if (!places.length) { out.textContent = 'No match. Try a town name or 5-digit ZIP.'; return; }
    // A US ZIP, a single match, or a single western-US match needs no choosing.
    const zip = /^\d{5}$/.test(q.trim()) && places.find((p) => p.rank <= 1);
    const west = places.filter((p) => p.rank === 0);
    const pick = zip || (places.length === 1 ? places[0] : west.length === 1 ? west[0] : null);
    if (pick) {
      await routeFrom(pick.lat, pick.lon, pick.label, null);
      state.locEditing = false;
      renderUpcoming();
      return;
    }
    out.innerHTML = places.map((p) => `<button type="button" data-place='${JSON.stringify(p).replace(/'/g, '&#39;')}'>${p.label}</button>`).join('');
  } catch (err) { out.textContent = `Search failed: ${err.message}`; }
});
$('compareView').addEventListener('click', (e) => {
  const b = e.target.closest('button');
  if (!b) return;
  if (b.dataset.slot != null) {
    const slot = +b.dataset.slot;
    openPicker({
      title: `Compare: mountain ${slot + 1}`, exclude: state.compare.filter((_, i) => i !== slot),
      onPick: (id) => { state.compare[slot] = id; store.set('compare', JSON.stringify(state.compare)); loadCompareView(); },
    });
    return;
  }
  if (b.id === 'cmpAdd') {
    openPicker({
      title: 'Add a mountain to compare', exclude: state.compare,
      onPick: (id) => { state.compare.push(id); store.set('compare', JSON.stringify(state.compare)); loadCompareView(); },
    });
    return;
  } else if (b.dataset.remove != null) state.compare.splice(+b.dataset.remove, 1);
  else return;
  store.set('compare', JSON.stringify(state.compare));
  loadCompareView();
});
$('alertsView').addEventListener('input', (e) => {
  if (e.target.id !== 'alertSearch') return;
  state.alertQuery = e.target.value;
  renderAlerts();
  const box = $('alertSearch');
  box.focus();
  box.setSelectionRange(box.value.length, box.value.length);
});
$('alertsView').addEventListener('click', async (e) => {
  const b = e.target.closest('button[data-copy]');
  if (b) { // copy a channel name to paste into the ntfy app
    try { await navigator.clipboard.writeText(b.dataset.copy); b.textContent = '✓'; } catch { prompt('Channel name:', b.dataset.copy); }
    setTimeout(() => { b.textContent = '⧉'; }, 1500);
  }
});
$('upcomingView').addEventListener('change', (e) => {
  if (e.target.id === 'radarToggle') {
    state.radar = e.target.checked;
    store.set('radar', state.radar ? 'on' : 'off');
    if (state.radar) { radar.playing = true; radarStart(); } else {
      radarStop();
      $('radarPlay').hidden = true;
      $('radarLabel').textContent = 'Past 2 hours of rain and snow';
    }
    return;
  }
  if (e.target.id === 'upSort' || e.target.id === 'upDrive') state.mapFocus = null;
  if (e.target.id === 'upSort') { state.upSort = e.target.value; renderHeader(); renderUpcoming(); }
  if (e.target.id === 'upDrive') { state.upDrive = +e.target.value; renderUpcoming(); }
});
$('skiToday').addEventListener('click', (e) => {
  const act = e.target.closest('[data-log]')?.dataset.log;
  if (act === 'add') logToday(); else if (act === 'undo') undoToday();
});
$('browseView').addEventListener('click', (e) => {
  const row = e.target.closest('button.up-row');
  if (row) switchResort(row.dataset.id);
});
$('browseView').addEventListener('change', (e) => {
  if (e.target.id === 'browseSort') { state.upSort = e.target.value; renderHeader(); renderBrowse(); }
});
$('favView').addEventListener('click', (e) => {
  const sh = e.target.closest('button[data-shared]');
  if (sh) { sharedAction(sh.dataset.shared); return; }
  const act = e.target.closest('[data-log]')?.dataset.log;
  if (act === 'export') exportLog();
  else if (act === 'import') $('logFile').click();
  else if (act === 'del') {
    const date = e.target.closest('[data-log]').dataset.date;
    if (confirm(`Delete your ski day on ${shortDate(date)}?`)) { saveLog(loadLog().filter((x) => x.date !== date)); logNote = ''; redrawLog(); }
  }
  if (act) return;
  const card = e.target.closest('.fav-card');
  if (card) switchResort(card.dataset.id);
});
$('favView').addEventListener('change', (e) => {
  if (e.target.id === 'logFile' && e.target.files[0]) importLog(e.target.files[0]);
});
$('favView').addEventListener('keydown', (e) => {
  const card = e.target.closest('.fav-card');
  if (card && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); switchResort(card.dataset.id); }
});
$('favBtn').addEventListener('click', () => {
  const id = state.resortId;
  state.favorites = state.favorites.includes(id) ? state.favorites.filter((x) => x !== id) : [...state.favorites, id];
  store.set('favorites', JSON.stringify(state.favorites));
  renderHeader();
});
// Share text from the current forecast: the biggest day in the next 7 and the week's total.
function shareText() {
  const r = resort();
  // Only snow still to come: today's already-fallen part isn't news to whoever gets this.
  const week = upcoming().slice(0, 7).map((d) => ({ ...d, snow: aheadOf(d), split: todaySplit(d) }));
  if (!week.length) return `${r.name} snow forecast`;
  const total = sum(week.map((d) => d.snow));
  const best = week.reduce((a, d) => (d.snow > a.snow ? d : a));
  if (best.snow < 1) return `${r.name}: no big snow in the next 7 days (${fmtIn(total)} total)`;
  const l = dayLabel(best.date, state.todayStr);
  const when = l.short === 'Today' ? 'today' : l.short === 'Tmw' ? 'tomorrow' : l.wk;
  const morning = best.overnight >= 1 && !best.split ? ` (${fmtIn(best.overnight)} by 9 am)` : '';
  return `${r.name}: ${fmtIn(best.snow)} ${best.split ? 'more ' : ''}${when}${morning} · next 7 days ${fmtIn(total)}`;
}
// The default resort opens on the bare URL, so it's shared without a hash.
const shareURL = () => location.origin + location.pathname + (state.resortId === DEFAULT_RESORT ? '' : '#' + state.resortId);

// Favorites and a shared list share a '#favs=' link (short ids, at most MAX_SHARED);
// a pass or state page shares its own address.
function listShareData() {
  const base = location.origin + location.pathname;
  if (state.view === 'browse') {
    const t = browseTitle(state.browse);
    return { title: `${t} · Snow Forecast`, text: `${t}: mountains ranked by the snow coming`, url: base + '#' + routeHash({ view: 'browse', ...state.browse }) };
  }
  const ids = (state.view === 'shared' ? state.shared : state.favorites).slice(0, MAX_SHARED);
  const names = ids.map(resortName);
  return {
    title: 'Ski mountains · Snow Forecast',
    text: `${ids.length} mountain${ids.length === 1 ? '' : 's'}: ${names.slice(0, 5).join(', ')}${names.length > 5 ? ` and ${names.length - 5} more` : ''}`,
    url: base + '#' + routeHash({ view: 'shared', ids }),
  };
}

// The share button opens a menu: "Share link" (below) or "Share as picture" (share-image.js).
let shareMsgTimer;
async function shareLink() {
  const data = state.view === 'resort' ? { title: `${resort().name} Snow Forecast`, text: shareText(), url: shareURL() } : listShareData();
  if (navigator.share) {
    try { await navigator.share(data); } catch {} // closing the share sheet throws AbortError
    return;
  }
  try { await navigator.clipboard.writeText(data.url); } catch { prompt('Link:', data.url); return; }
  const cut = state.view === 'favorites' && state.favorites.length > MAX_SHARED;
  $('shareMsg').textContent = cut ? `Link copied (first ${MAX_SHARED})` : 'Link copied';
  clearTimeout(shareMsgTimer);
  shareMsgTimer = setTimeout(() => { $('shareMsg').textContent = ''; }, 2000);
}
$('shareBtn').addEventListener('click', (e) => (state.view === 'resort' && typeof toggleShareMenu === 'function' ? toggleShareMenu(e) : shareLink()));
$('elevSeg').addEventListener('click', (e) => {
  const k = e.target.closest('button')?.dataset.elev;
  if (!k) return;
  state.elev = k;
  loadRunTrend();
  showPastWeather();
  if (state.view === 'favorites' || state.view === 'shared') loadFavView(); else if (state.view === 'resort') load();
});
$('refresh').addEventListener('click', () => { load(); roadsLoadedAt = 0; showRoadStatus(state.resortId); });
// Summary card "Radar →": the Upcoming Snow map, centered here, radar on.
$('radarLink').addEventListener('click', () => {
  state.radar = true;
  store.set('radar', 'on');
  radar.playing = true;
  state.upMode = 'map';
  state.mapFocus = state.resortId;
  switchResort('upcoming');
});

// Reopening the app later (it stays in memory on iPhone) refreshes a stale forecast.
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState !== 'visible') { radarStop(); return; } // reopening redraws the map, radar too
  if (state.view === 'favorites' || state.view === 'shared') loadFavView();
  else if (state.view === 'upcoming') loadUpcomingView();
  else if (state.view === 'browse') loadBrowseView(true);
  else if (state.view === 'compare') loadCompareView();
  else {
    if (!state.fetchedAt || Date.now() - state.fetchedAt > STALE_MS) { load(); loadStation(); }
    keepTodayCurrent();
    showRoadStatus(state.resortId); // road status changes through the day; it reloads the file once it's half an hour old
    loadNwsAlerts(); // asks again once the last answer is 10 minutes old
    loadAvalanche(); // a rating may have expired meanwhile
  }
});
setInterval(renderStatus, 60e3);
// Back online after showing a saved forecast: fetch a fresh one.
window.addEventListener('online', () => { if (state.view === 'resort' && state.offline) { load({ redraw: false }); loadStation(); } });

applyView();
// Appearance: a look (looks.css; Timberline is the site's own design) and light or dark,
// where Auto follows the phone. Both are remembered on this device.
const LOOKS = ['classic', 'storm', 'diamond', 'alpenglow'];
const looksWork = !!window.CSS?.supports?.('color', 'light-dark(#fff, #000)');
let theme = store.get('theme') || 'auto';
let look = looksWork && LOOKS.includes(store.get('look')) ? store.get('look') : 'classic';
function applyTheme() {
  const root = document.documentElement;
  if (theme === 'auto') delete root.dataset.theme;
  else root.dataset.theme = theme;
  if (look === 'classic') delete root.dataset.look;
  else root.dataset.look = look;
  $('lkGrid').querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', b.dataset.lookPick === look));
  $('lkTheme').querySelectorAll('button').forEach((b) => { b.classList.toggle('on', b.dataset.themePick === theme); b.setAttribute('aria-pressed', b.dataset.themePick === theme); });
  // The phone's status bar: the page color, or the top of the header in the other looks.
  const bg = look === 'classic' ? getComputedStyle(root).getPropertyValue('--bg').trim() : getComputedStyle(document.querySelector('.hero')).backgroundColor;
  document.querySelectorAll('meta[name="theme-color"]').forEach((m) => {
    if (look === 'classic' && theme === 'auto') m.content = m.media.includes('dark') ? '#0e0e10' : '#f2f4f7';
    else m.content = bg;
  });
}
$('lkGrid').hidden = !looksWork;
$('themeBtn').addEventListener('click', () => $('looks').showModal());
$('lkClose').addEventListener('click', () => $('looks').close());
$('looks').addEventListener('click', (e) => {
  if (e.target === $('looks')) { $('looks').close(); return; } // a tap outside the sheet
  const b = e.target.closest('[data-look-pick], [data-theme-pick]');
  if (!b) return;
  if (b.dataset.lookPick) { look = b.dataset.lookPick; store.set('look', look); }
  else { theme = b.dataset.themePick; store.set('theme', theme); }
  applyTheme();
  if (b.dataset.lookPick) applyTab(); // the snow strip is wider in some looks
});
window.matchMedia?.('(prefers-color-scheme: dark)').addEventListener?.('change', applyTheme);
// Tabs: Summary · Daily · Hourly · Models · History · Mountain · About (remembered per device).
function applyTab() {
  document.querySelectorAll('main [data-tab]').forEach((el) => el.classList.toggle('tab-off', el.dataset.tab !== state.tab));
  document.querySelectorAll('#tabs button').forEach((b) => {
    b.classList.toggle('on', b.dataset.tab === state.tab);
    b.setAttribute('aria-current', b.dataset.tab === state.tab ? 'true' : 'false'); // screen readers announce the open section
  });
  if (state.view !== 'resort') return;
  if (state.tab === 'summary' && state.days.length) renderSnowSummary(); // strip needs to be visible to scroll
  if (state.tab === 'daily' && state.days.length) renderPowderRating(); // same for the powder grid
  if (state.tab === 'daily' || state.tab === 'summary') loadNwsNotes(); // nws.js
  if (state.tab === 'mountain') { showTrailMap(); loadAvalanche(); loadNearbyStations(); }
  if (state.tab === 'history') { showHistory(); showPastWeather(); }
  if (state.tab === 'models') loadRunTrend();
  if (state.tab === 'about') renderAbout();
}
$('tabs').addEventListener('click', (e) => {
  const t = e.target.closest('button')?.dataset.tab;
  if (!t || t === state.tab) return;
  state.tab = t;
  store.set('tab', t);
  applyTab();
  const top = $('tabs').getBoundingClientRect().top + window.scrollY;
  if (window.scrollY > top) window.scrollTo({ top, behavior: 'smooth' });
});
applyTab();
$('nearbyStationsCard').addEventListener('toggle', () => loadNearbyStations());
$('stormToggle').addEventListener('change', (e) => { stormTotals = e.target.checked; renderModels(); });
applyTheme();

// Saved forecast first so the app opens instantly; calibration and fresh data follow.
if (state.view === 'resort') showSaved();
if (state.view === 'alerts') { renderHeader(); renderAlerts(); }
if (state.view === 'browse') loadBrowseView(); // needs only the ranking file, not calibration
loadCalibration().then(() => (state.view === 'favorites' || state.view === 'shared' ? loadFavView() : state.view === 'upcoming' ? loadUpcomingView()
  : state.view === 'compare' ? loadCompareView() : state.view === 'alerts' || state.view === 'browse' ? null : load({ redraw: false })));
loadSeasons().then(() => {
  renderHeader();
  if (state.view === 'upcoming' && state.upcoming) renderUpcoming();
  if (state.view === 'browse' && state.upcoming) renderBrowse();
});
loadReports().then(() => { if (state.view === 'resort') { renderSnowReport(); if (state.days.length) renderSnowSummary(); } });
if (state.view === 'resort') loadResortExtras();

// Keep today's fallen/still-coming split current while the page stays open: redraw once an
// hour has passed, and on reopening the app (no new requests; the forecast already holds the hours).
// Past midnight at the mountain, fetch a fresh forecast so yesterday stops showing as "Today"
// (a tab left open and visible overnight never gets the refresh-on-reopen in visibilitychange).
function keepTodayCurrent() {
  if (state.view !== 'resort' || !state.days.length || document.hidden) return;
  const key = nowLocalHour(resort().tz);
  if (key.slice(0, 10) > state.todayStr) { if (!state.refreshing) load({ redraw: false }); return; }
  if (key === drawnHour) return;
  drawnHour = key;
  const table = document.querySelector('#days .hour-table')?.open; // keep an open hourly table open
  renderSnowSummary();
  renderDays();
  renderChart();
  if (table) document.querySelector('#days .hour-table')?.setAttribute('open', '');
}
setInterval(keepTodayCurrent, 5 * 60e3);

if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
