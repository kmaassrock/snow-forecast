// Accuracy scoreboard (scoreboard.html): how the site's forecasts did against what
// each mountain's SNOTEL station measured. Reads data/scoreboard.json, written every
// morning by scripts/verify-forecasts.cjs; until that file exists it falls back to
// data/storm-check.json (each station's last 5 storms). Also reads data/lead-bias.json
// for the "further out" table. Nothing here changes a forecast.

(() => {
  const MIN_STORMS = 3; // fewer scored storms than this: listed, but not graded or ranked
  const LEAN_OK = 0.05; // within 5% either way counts as "about right" (same as the Models tab)
  // Grades from the share of forecasts that were close (1 and 3 days out together).
  const GRADES = [[0.8, 'A'], [0.65, 'B'], [0.5, 'C'], [0.35, 'D'], [0, 'F']];

  const sum = (a) => a.reduce((s, x) => s + x, 0);
  const median = (a) => {
    if (!a.length) return null;
    const s = [...a].sort((x, y) => x - y), m = (s.length - 1) / 2;
    return (s[Math.floor(m)] + s[Math.ceil(m)]) / 2;
  };
  // Same rule as "How did we do?" on the Models tab: within 25% or 2" is close.
  const isClose = (fc, m) => Math.abs(fc - m) <= Math.max(2, 0.25 * m);
  // A storm whose snow depth didn't rise (rain, or snow that melted or settled as it
  // fell) can't be scored in inches of snow, so it's left out.
  const usable = (s) => s.measuredIn >= 1;

  // One lead time (1 or 3 days out) over a list of storms.
  function leadStats(storms, key) {
    const s = storms.filter((x) => x[key] != null);
    return {
      n: s.length,
      close: s.filter((x) => isClose(x[key], x.measuredIn)).length,
      miss: median(s.map((x) => Math.abs(x[key] - x.measuredIn))),
      fc: sum(s.map((x) => x[key])),
      measured: sum(s.map((x) => x.measuredIn)),
    };
  }

  // Scores for one station, or for several pooled (the overall summary).
  function score(storms, days) {
    const used = storms.filter(usable);
    const a1 = leadStats(used, 'ahead1In'), a3 = leadStats(used, 'ahead3In');
    const forecasts = a1.n + a3.n, close = a1.close + a3.close;
    const measured = a1.measured + a3.measured;
    const lean = measured >= 2 ? (a1.fc + a3.fc) / measured - 1 : null;
    const share = forecasts ? close / forecasts : null;
    const graded = used.length >= MIN_STORMS;
    return {
      storms: used.length, skipped: storms.length - used.length, a1, a3, forecasts, close, share, lean,
      grade: graded ? GRADES.find(([min]) => share >= min)[1] : null, days: days || null,
    };
  }

  // Station records from either file, storms oldest first.
  function stationsFrom(board, stormCheck) {
    if (board?.stations) return { partial: false, stations: board.stations };
    const out = {};
    for (const [id, storms] of Object.entries(stormCheck?.stations || {})) out[id] = { storms: [...storms].reverse(), days: null };
    return { partial: true, stations: out };
  }

  function addDays(day, src) {
    if (!src) return day;
    for (const L of [1, 3]) {
      const d = src[L];
      if (!d) continue;
      const t = (day[L] ||= { scored: 0, snowyDays: 0, caught: 0, falseAlarms: 0 });
      for (const k of Object.keys(t)) t[k] += d[k] || 0;
    }
    return day;
  }

  // Station networks the daily check scores (scripts/verify-forecasts.cjs).
  const GRADED = ['snotel', 'asws', 'acis'];

  // Every mountain with its station's score; stations shared by several mountains are
  // scored once (pooled numbers count each station once).
  function build(resorts, stations) {
    const byStation = {};
    const rows = resorts.map((r) => {
      const st = r.stations?.[0];
      if (!GRADED.includes(st?.source)) return { r, st, kind: 'none' };
      const rec = stations[st.id];
      if (!byStation[st.id]) byStation[st.id] = rec ? score(rec.storms || [], rec.days) : null;
      const sc = byStation[st.id];
      return { r, st, sc, from: rec?.from, kind: sc?.grade ? 'graded' : 'few' };
    });
    const shared = {};
    for (const row of rows) if (GRADED.includes(row.st?.source)) (shared[row.st.id] ||= []).push(row.r.name);
    for (const row of rows) if (row.st) row.sharedWith = (shared[row.st.id] || []).filter((n) => n !== row.r.name);
    return rows;
  }

  function overall(rows, stations) {
    const ids = [...new Set(rows.filter((x) => x.kind !== 'none').map((x) => x.st.id))];
    const storms = ids.flatMap((id) => stations[id]?.storms || []);
    let days = null;
    for (const id of ids) if (stations[id]?.days) days = addDays(days || {}, stations[id].days);
    const sc = score(storms, days);
    sc.stations = ids.filter((id) => (stations[id]?.storms || []).some(usable)).length;
    return sc;
  }

  function rank(rows) {
    return rows.filter((x) => x.kind === 'graded').sort((a, b) =>
      b.sc.share - a.sc.share || (a.sc.a1.miss ?? 99) - (b.sc.a1.miss ?? 99) || b.sc.storms - a.sc.storms || a.r.name.localeCompare(b.r.name));
  }

  if (typeof module !== 'undefined') module.exports = { score, build, overall, rank, stationsFrom, isClose, median, MIN_STORMS, GRADES };
  if (typeof document === 'undefined') return;

  // ---------- page ----------

  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
  const fmtIn = (x) => (x == null ? '–' : x < 0.05 ? '0"' : x < 1 ? `${x.toFixed(1)}"` : `${Math.round(x)}"`);
  const fmtMiss = (x) => (x == null ? '–' : x < 9.95 ? `${x.toFixed(1)}"` : `${Math.round(x)}"`);
  const pct = (x) => (x == null ? '–' : `${Math.round(x * 100)}%`);
  const shortDate = (d) => new Date(d + 'T12:00:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
  const stormDates = (s) => {
    if (s.from === s.to) return shortDate(s.from);
    return s.from.slice(5, 7) === s.to.slice(5, 7) ? `${shortDate(s.from)}–${+s.to.slice(8)}` : `${shortDate(s.from)}–${shortDate(s.to)}`;
  };
  const leanText = (lean) => (lean == null ? '–' : Math.abs(lean) < LEAN_OK ? 'About right' : `${Math.round(Math.abs(lean) * 100)}% ${lean > 0 ? 'high' : 'low'}`);
  const missText = (fc, m) => (fc == null ? '' : isClose(fc, m) ? 'close' : fc < m ? 'too low' : 'too high');
  const gradeCls = (g) => (g === 'A' || g === 'B' ? 'g-good' : g === 'C' ? 'g-mid' : 'g-low');

  const view = { rows: [], stations: {}, partial: false, board: null, leadBias: null, state: 'all' };

  function leadCell(a, label) {
    if (!a.n) return `<span class="sb-lead"><span class="k">${label}</span><b>–</b><small>not scored</small></span>`;
    return `<span class="sb-lead"><span class="k">${label}</span><b>${a.close} of ${a.n} close</b><small><span class="wide-only">typical </span>miss ${fmtMiss(a.miss)}</small></span>`;
  }

  function daysLine(days) {
    const d1 = days?.[1];
    if (!d1?.snowyDays && !d1?.falseAlarms) return '';
    return `<p class="hint">Day by day, 1 day out: caught ${d1.caught} of ${d1.snowyDays} snowy day${d1.snowyDays === 1 ? '' : 's'}${
      days[3]?.snowyDays ? ` (3 days out: ${days[3].caught} of ${days[3].snowyDays})` : ''}; ${d1.falseAlarms} false alarm${d1.falseAlarms === 1 ? '' : 's'}.</p>`;
  }

  function stormTable(storms) {
    const cell = (fc, m) => (fc == null ? '–' : `<b>${fmtIn(fc)}</b><br><small class="muted">${missText(fc, m)}</small>`);
    const rows = [...storms].reverse().map((s) => usable(s)
      ? `<tr><td class="name">${stormDates(s)}</td><td>${cell(s.ahead1In, s.measuredIn)}</td><td>${cell(s.ahead3In, s.measuredIn)}</td><td><b>${fmtIn(s.measuredIn)}</b></td></tr>`
      : `<tr class="sb-skip"><td class="name">${stormDates(s)}</td><td colspan="3"><small class="muted">${s.waterIn}" of water, no snow-depth gain: not scored</small></td></tr>`).join('');
    return `<div class="table-wrap"><table class="storm-check"><tr><th class="name">Storm</th><th>Forecast<br>1 day out</th><th>Forecast<br>3 days out</th><th>Measured</th></tr>${rows}</table></div>`;
  }

  function rowHTML(x, i) {
    const { r, st, sc } = x;
    const where = `${esc(r.state)} · ${esc(st.name)} station${x.sharedWith.length ? ` <span class="muted">(also ${x.sharedWith.map(esc).join(', ')})</span>` : ''}`;
    const storms = view.stations[st.id]?.storms || [];
    return `<details class="sb-row">
      <summary>
        <span class="sb-rank">${i + 1}</span>
        <span class="sb-grade ${gradeCls(sc.grade)}" aria-label="Grade ${sc.grade}">${sc.grade}</span>
        <span class="sb-name"><b>${esc(r.name)}</b><small>${where}</small></span>
        <span class="sb-stats">
          ${leadCell(sc.a1, '1 day out')}
          ${leadCell(sc.a3, '3 days out')}
          <span class="sb-lead"><span class="k">Lean</span><b>${leanText(sc.lean)}</b><small>${sc.storms} storms</small></span>
        </span>
      </summary>
      <div class="sb-more">
        ${stormTable(storms)}
        ${daysLine(sc.days)}
        <p class="hint"><a href="./#${encodeURIComponent(r.id)}">Open the ${esc(r.name)} forecast →</a></p>
      </div>
    </details>`;
  }

  function render() {
    const rows = view.rows.filter((x) => view.state === 'all' || x.r.state === view.state);
    const ranked = rank(rows);
    const few = rows.filter((x) => x.kind === 'few').sort((a, b) => (b.sc?.storms || 0) - (a.sc?.storms || 0) || a.r.name.localeCompare(b.r.name));
    const none = rows.filter((x) => x.kind === 'none').sort((a, b) => a.r.name.localeCompare(b.r.name));
    const o = overall(rows, view.stations);
    const where = view.state === 'all' ? 'every scored mountain' : STATE_NAMES[view.state] || view.state;

    // Summary tiles
    const tiles = [
      ['Storms scored', o.storms, `at ${o.stations} station${o.stations === 1 ? '' : 's'}`],
      ['Close, 1 day out', pct(o.a1.n ? o.a1.close / o.a1.n : null), o.a1.n ? `${o.a1.close} of ${o.a1.n} storms` : 'none yet'],
      ['Close, 3 days out', pct(o.a3.n ? o.a3.close / o.a3.n : null), o.a3.n ? `${o.a3.close} of ${o.a3.n} storms` : 'none yet'],
      ['Typical miss', o.a1.n ? fmtMiss(o.a1.miss) : '–', o.a3.n ? `1 day out · ${fmtMiss(o.a3.miss)} at 3 days` : '1 day out'],
      ['Lean', leanText(o.lean), 'all forecasts vs. measured'],
    ];
    const d1 = o.days?.[1];
    if (d1?.snowyDays) tiles.push(['Snowy days caught', pct(d1.caught / d1.snowyDays), `1 day out · ${d1.falseAlarms} false alarm${d1.falseAlarms === 1 ? '' : 's'}`]);
    const graded = new Set(ranked.map((x) => x.r.id)).size;
    const lines = [];
    if (o.storms) {
      lines.push(`For ${where}, the forecast the site showed 1 day before a storm was within 25% (or 2") of what the station measured
        ${pct(o.a1.n ? o.a1.close / o.a1.n : null)} of the time${o.a3.n ? `, and ${pct(o.a3.close / o.a3.n)} of the time 3 days before` : ''}.`);
    } else lines.push(`No storms have been scored for ${where} yet.`);
    lines.push(`${graded} of ${rows.length} mountains have ${MIN_STORMS}+ storms and a grade.${few.length ? ` ${few.length} have too few storms so far.` : ''}${none.length ? ` ${none.length} have no SNOTEL station and aren't scored.` : ''}`);
    $('sbSummary').innerHTML = `<div class="summary">${tiles.map(([k, v, r]) => `<div class="stat"><div class="k">${k}</div><div class="v">${v}</div><div class="r">${r}</div></div>`).join('')}</div>
      <p class="sb-lede">${lines.join(' ')}</p>
      ${view.partial ? `<p class="hint">For now this uses each station's last 5 storms; the season-long scoreboard builds with the next morning's scoring run.</p>` : ''}`;

    // Ranked list
    $('sbList').innerHTML = ranked.length
      ? `<div class="sb-head" aria-hidden="true"><span></span><span>Grade</span><span>Mountain</span><span class="sb-stats"><span>1 day out</span><span>3 days out</span><span>Lean</span></span></div>${ranked.map(rowHTML).join('')}`
      : `<p class="hint">No mountain${view.state === 'all' ? '' : ` in ${esc(STATE_NAMES[view.state] || view.state)}`} has ${MIN_STORMS} scored storms yet.</p>`;

    // Too few / not scored
    const fewList = few.map((x) => {
      const n = x.sc?.storms || 0;
      const since = x.from && view.board ? ` · scoring since ${shortDate(x.from)}` : '';
      return `<li><a href="./#${encodeURIComponent(x.r.id)}">${esc(x.r.name)}</a> <small class="muted">${esc(x.r.state)} · ${n} storm${n === 1 ? '' : 's'}${since}</small></li>`;
    }).join('');
    const noneList = none.map((x) => `<li><a href="./#${encodeURIComponent(x.r.id)}">${esc(x.r.name)}</a> <small class="muted">${esc(x.r.state)}${x.st ? ` · ${x.st.source === 'cdec' ? 'California state sensor' : 'non-SNOTEL station'}` : ' · no station nearby'}</small></li>`).join('');
    $('sbOthers').hidden = !few.length && !none.length;
    $('sbOthers').innerHTML = `${few.length ? `<details class="fold"><summary><h2>Too few storms to grade (${few.length})</h2></summary>
        <p class="hint">Fewer than ${MIN_STORMS} storms measured and forecast at the station so far. Mountains added recently start with none.</p><ul class="sb-names">${fewList}</ul></details>` : ''}
      ${few.length && none.length ? '<hr class="sb-hr">' : ''}
      ${none.length ? `<details class="fold"><summary><h2>Not scored (${none.length})</h2></summary>
        <p class="hint">No SNOTEL station to score against. California state sensors and Canadian stations aren't in the daily scoring yet.</p><ul class="sb-names">${noneList}</ul></details>` : ''}`;
  }

  function renderLeads(lb) {
    if (!lb?.leads) { $('sbLeadCard').hidden = true; return; }
    const rows = [1, 2, 3, 5, 7, 10].filter((L) => lb.leads[L]).map((L) => {
      const s = lb.leads[L], f = lb.factors?.[L];
      return `<tr><td class="name">${L} day${L > 1 ? 's' : ''}</td><td><b>${s.ratio ? `${Math.round(100 / s.ratio)}%` : '–'}</b></td>
        <td>${f != null ? (f < 1 ? `−${Math.round((1 - f) * 100)}%` : 'none') : '–'}</td><td>${s.snowyDates ?? '–'}</td></tr>`;
    }).join('');
    $('sbLeads').innerHTML = `<p class="hint">Across every station, on days the raw models called for a snowy day: how much they promised compared with what fell,
      and the cut the site now makes for that lead time before showing it. Over 100% means the models over-promised.</p>
      <div class="table-wrap"><table><tr><th class="name">Days ahead</th><th>Models promised<br><small>% of what fell</small></th><th>Site's<br>correction</th><th>Snowy<br>dates</th></tr>${rows}</table></div>`;
  }

  function renderFilters() {
    const states = [...new Set(view.rows.map((x) => x.r.state))];
    const btn = (v, label) => `<button data-state="${v}" class="${view.state === v ? 'on' : ''}" aria-pressed="${view.state === v}">${label}</button>`;
    $('sbFilters').innerHTML = btn('all', 'All') + states.map((s) => btn(s, s)).join('');
  }

  $('sbFilters').addEventListener('click', (e) => {
    const b = e.target.closest('button[data-state]');
    if (!b) return;
    view.state = b.dataset.state;
    history.replaceState(null, '', view.state === 'all' ? location.pathname : `#${view.state}`);
    renderFilters();
    render();
  });

  (async () => {
    const get = (f) => fetch(f, { cache: 'no-cache' }).then((r) => (r.ok ? r.json() : null)).catch(() => null);
    const [board, lead, stormCheck] = await Promise.all([get('data/scoreboard.json'), get('data/lead-bias.json'), get('data/storm-check.json')]);
    const { partial, stations } = stationsFrom(board, stormCheck);
    if (!board && !stormCheck) {
      $('sbSummary').innerHTML = '<p class="status err">Couldn\'t load the scores. Check your connection and reload.</p>';
      return;
    }
    Object.assign(view, { stations, partial, board, leadBias: lead, rows: build(RESORTS, stations) });
    const h = location.hash.slice(1).toUpperCase();
    if (view.rows.some((x) => x.r.state === h)) view.state = h;
    const updated = board?.updated || stormCheck?.updated;
    const since = board?.since || lead?.logsSince;
    $('sbSub').textContent = `Forecasts checked against what each mountain's station measured${since ? `, since ${shortDate(since)}` : ''}${updated ? ` · updated ${shortDate(updated)}` : ''}`;
    renderFilters();
    render();
    renderLeads(lead);
  })();
})();
