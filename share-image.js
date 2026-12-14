// "Share as picture": the share button (⇪) on a mountain page opens a small menu with
// "Share link" (shareLink in app.js) and "Share as picture", which draws the forecast as a
// 1080×1350 PNG on a <canvas> (no libraries, no server) and hands it to the phone's share
// sheet. Where the browser can't share files, the picture downloads instead; inside the
// iPhone app (a web view, where share and downloads may be missing) it opens full screen
// to press and hold. Uses app.js globals: state, resort, upcoming, bestDay, fmtIn, …

// The site's light colors (:root in styles.css). The picture is always light, even in dark
// mode, so it looks the same on everyone's phone.
const SI = {
  bg: '#eef2f7', panel: '#ffffff', panel2: '#f2f5f9', line: '#e0e6ee', text: '#0f1a2c', muted: '#526073',
  accent: '#1a5fd6', onAccent: '#ffffff', big: '#dd7700', bigText: '#b35600', good: '#13733f',
  hero1: '#0c1f4d', hero2: '#1648b5', hero3: '#2f8bd8', heroSoft: 'rgba(255, 255, 255, 0.86)',
  q: { 'q-wet': '#8592a8', 'q-med': '#1f55c9', 'q-light': '#1099d6', 'q-dry': '#a352f2' },
};
const SI_W = 1080, SI_H = 1350, SI_PAD = 64;
const siFont = () => getComputedStyle(document.documentElement).getPropertyValue('--font').trim()
  || '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif';

function siRound(ctx, x, y, w, h, r) {
  const rr = Array.isArray(r) ? r : [r, r, r, r]; // top-left, top-right, bottom-right, bottom-left
  ctx.beginPath();
  ctx.moveTo(x + rr[0], y);
  ctx.arcTo(x + w, y, x + w, y + h, rr[1]);
  ctx.arcTo(x + w, y + h, x, y + h, rr[2]);
  ctx.arcTo(x, y + h, x, y, rr[3]);
  ctx.arcTo(x, y, x + w, y, rr[0]);
  ctx.closePath();
}
// Largest font size (down to min) at which text fits in maxW.
function siFit(ctx, text, weight, size, maxW, min = 20) {
  const font = siFont();
  for (; size > min; size -= 2) {
    ctx.font = `${weight} ${size}px ${font}`;
    if (ctx.measureText(text).width <= maxW) break;
  }
  return size;
}
// Splits text into lines no wider than maxW (with the current font).
function siWrap(ctx, text, maxW) {
  const lines = [];
  let line = '';
  for (const w of text.split(' ')) {
    const t = line ? `${line} ${w}` : w;
    if (line && ctx.measureText(t).width > maxW) { lines.push(line); line = w; } else line = t;
  }
  if (line) lines.push(line);
  return lines;
}

// Everything the picture shows, worked out the same way the page does.
function shareImageData() {
  const r = resort(), up = upcoming();
  if (!r || !up.length) return null;
  const ti = todayIndex();
  const p5 = periodTotal(state.days, state.ens, ti, ti + 4);
  const fell = up[0]?.date === state.todayStr ? fallenOf(up[0]) : 0;
  const rep = currentReport(), st = currentStation();
  let l24 = null;
  if (rep?.new24 != null) l24 = { v: rep.new24, src: 'Resort report' };
  else if (st?.h24 != null) l24 = { v: st.h24, src: `${st.station} station` };
  const best = bestDay();
  return {
    r,
    elev: `${state.elev[0].toUpperCase() + state.elev.slice(1)} mountain · ${ftLabel(r.elevations[state.elev])}`,
    days: up.slice(0, 10),
    next5: p5 ? Math.max(0, p5.snow - fell) : null,
    next5Span: up.length >= 5 ? `${dayLabel(up[0].date, state.todayStr).short}–${dayLabel(up[4].date, state.todayStr).wk}` : '',
    l24,
    best: best ? { date: best.d.date, why: best.why } : null,
    updated: state.fetchedAt ? `${state.offline ? 'Saved' : 'Updated'} ${savedWhen(state.fetchedAt)}` : '',
    site: shareURL().replace(/^https?:\/\//, '').replace(/\/(index\.html)?$/, ''),
  };
}

// Draws the picture; returns the canvas, or null when there's no forecast yet.
function drawShareImage() {
  const d = shareImageData();
  if (!d) return null;
  const font = siFont();
  const cv = document.createElement('canvas');
  cv.width = SI_W; cv.height = SI_H;
  const ctx = cv.getContext('2d');
  const x0 = SI_PAD, cw = SI_W - 2 * SI_PAD;
  ctx.textBaseline = 'alphabetic';

  // Page background, then the blue hero band with ridges, like the site's header.
  ctx.fillStyle = SI.bg;
  ctx.fillRect(0, 0, SI_W, SI_H);
  const HERO = 430;
  const g = ctx.createLinearGradient(0, 0, SI_W * 0.42, HERO * 1.6);
  g.addColorStop(0, SI.hero1); g.addColorStop(0.55, SI.hero2); g.addColorStop(1, SI.hero3);
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, SI_W, HERO);
  const glow = ctx.createRadialGradient(SI_W * 0.85, 0, 0, SI_W * 0.85, 0, 560);
  glow.addColorStop(0, 'rgba(120, 214, 255, 0.35)'); glow.addColorStop(1, 'rgba(120, 214, 255, 0)');
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, SI_W, HERO);
  const ridge = (pts, base, fill) => {
    ctx.beginPath();
    ctx.moveTo(0, HERO);
    pts.forEach(([px, py]) => ctx.lineTo(px * SI_W, base + py));
    ctx.lineTo(SI_W, HERO);
    ctx.closePath();
    ctx.fillStyle = fill;
    ctx.fill();
  };
  ridge([[0, 40], [0.12, -10], [0.2, 20], [0.33, -40], [0.45, 10], [0.56, -25], [0.68, 25], [0.8, -50], [0.9, 0], [1, -20]], 300, 'rgba(255, 255, 255, 0.16)');
  ridge([[0, 60], [0.1, 30], [0.22, 55], [0.36, 10], [0.5, 50], [0.63, 25], [0.75, 60], [0.88, 20], [1, 45]], 310, 'rgba(255, 255, 255, 0.28)');
  ridge([[0, 105], [0.25, 95], [0.5, 112], [0.75, 98], [1, 108]], 300, SI.bg);

  // Title: small caps label, the mountain, its region, and the elevation band.
  ctx.fillStyle = SI.heroSoft;
  ctx.font = `700 28px ${font}`;
  if ('letterSpacing' in ctx) ctx.letterSpacing = '4px';
  ctx.fillText('SNOW FORECAST', x0, 104);
  if ('letterSpacing' in ctx) ctx.letterSpacing = '0px';
  ctx.fillStyle = '#ffffff';
  siFit(ctx, d.r.name, 800, 96, cw);
  ctx.fillText(d.r.name, x0, 200);
  ctx.fillStyle = SI.heroSoft;
  siFit(ctx, d.r.region, 500, 40, cw);
  ctx.fillText(d.r.region, x0, 256);
  ctx.font = `700 28px ${font}`;
  const chipW = ctx.measureText(d.elev).width + 44;
  siRound(ctx, x0, 284, chipW, 52, 26);
  ctx.fillStyle = 'rgba(255, 255, 255, 0.18)';
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.32)';
  ctx.lineWidth = 2;
  ctx.stroke();
  ctx.fillStyle = '#ffffff';
  ctx.fillText(d.elev, x0 + 22, 320);

  // Stat tiles: next 5 days, last 24 hours (when the site has it), best day.
  const tiles = [{ k: 'Next 5 days', v: d.next5 != null ? fmtIn(d.next5) : '–', s: d.next5Span, big: d.next5 >= POWDER_DAY_IN }];
  if (d.l24) tiles.push({ k: 'Last 24 hours', v: fmtIn(d.l24.v), s: d.l24.src, big: d.l24.v >= POWDER_DAY_IN });
  if (d.best) {
    const l = dayLabel(d.best.date, state.todayStr);
    tiles.push({ k: 'Best day', v: l.short === 'Tmw' ? 'Tmrw' : l.short, s: new Date(d.best.date + 'T12:00:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric' }), good: true });
  }
  const TY = 372, TH = 196, gap = 20, tw = (cw - gap * (tiles.length - 1)) / tiles.length;
  tiles.forEach((t, i) => {
    const tx = x0 + i * (tw + gap);
    ctx.save();
    ctx.shadowColor = 'rgba(15, 26, 44, 0.10)'; ctx.shadowBlur = 24; ctx.shadowOffsetY = 6;
    siRound(ctx, tx, TY, tw, TH, 28);
    ctx.fillStyle = SI.panel;
    ctx.fill();
    ctx.restore();
    ctx.fillStyle = SI.muted;
    siFit(ctx, t.k, 700, 28, tw - 48);
    ctx.fillText(t.k, tx + 26, TY + 50);
    ctx.fillStyle = t.good ? SI.good : t.big ? SI.bigText : SI.text;
    siFit(ctx, t.v, 800, 84, tw - 48, 40);
    ctx.fillText(t.v, tx + 24, TY + 134);
    ctx.fillStyle = SI.muted;
    siFit(ctx, t.s, 500, 26, tw - 48, 16);
    ctx.fillText(t.s, tx + 26, TY + 172);
  });

  // Chart card: the next 10 days as bars, colored by snow type like the site.
  const CY = TY + TH + 28, CH = 484;
  ctx.save();
  ctx.shadowColor = 'rgba(15, 26, 44, 0.10)'; ctx.shadowBlur = 24; ctx.shadowOffsetY = 6;
  siRound(ctx, x0, CY, cw, CH, 28);
  ctx.fillStyle = SI.panel;
  ctx.fill();
  ctx.restore();
  ctx.fillStyle = SI.text;
  ctx.font = `750 34px ${font}`;
  ctx.fillText(`Next ${d.days.length} days`, x0 + 32, CY + 60);
  ctx.fillStyle = SI.muted;
  ctx.font = `500 24px ${font}`;
  ctx.textAlign = 'right';
  ctx.fillText('Daily snow, inches', x0 + cw - 32, CY + 58);
  ctx.textAlign = 'left';

  const bx = x0 + 24, bw = cw - 48, colW = bw / d.days.length;
  const base = CY + CH - 112, trackH = 290;
  const max = Math.max(3, ...d.days.map((x) => x.snow));
  ctx.fillStyle = SI.line;
  ctx.fillRect(bx, base, bw, 2);
  d.days.forEach((day, i) => {
    const cx = bx + colW * i + colW / 2;
    const h = day.snow < 0.05 ? 0 : Math.max(8, (day.snow / max) * (trackH - 56));
    const barW = Math.min(56, colW * 0.66);
    const quality = SI.q[day.slr ? QUALITY[snowType(day.slr).cls] : 'q-med'] || SI.q['q-med'];
    const today = day.date === state.todayStr;
    const fell = today ? fallenOf(day) : 0;
    if (h) {
      siRound(ctx, cx - barW / 2, base - h, barW, h, [8, 8, 0, 0]);
      if (day.snow >= POWDER_DAY_IN) {
        const pg = ctx.createLinearGradient(0, base, 0, base - h);
        pg.addColorStop(0, quality); pg.addColorStop(0.5, quality); pg.addColorStop(1, SI.big);
        ctx.fillStyle = pg;
      } else ctx.fillStyle = quality;
      ctx.fill();
      // Today: the part that already fell is striped, as on the site.
      if (fell >= 0.5) {
        const fh = Math.min(h, (fell / day.snow) * h);
        ctx.save();
        ctx.beginPath();
        ctx.rect(cx - barW / 2, base - fh, barW, fh);
        ctx.clip();
        ctx.fillStyle = SI.panel;
        ctx.fillRect(cx - barW / 2, base - fh, barW, fh);
        ctx.strokeStyle = quality;
        ctx.globalAlpha = 0.65;
        ctx.lineWidth = 5;
        for (let s = -fh; s < barW + fh; s += 12) {
          ctx.beginPath(); ctx.moveTo(cx - barW / 2 + s, base); ctx.lineTo(cx - barW / 2 + s + fh, base - fh); ctx.stroke();
        }
        ctx.restore();
      }
    }
    // Inches over the bar ("+2"" today when some already fell).
    const ahead = today ? Math.max(0, day.snow - fell) : day.snow;
    const label = fell >= 0.5 ? (ahead >= 0.5 ? `+${fmtIn(ahead)}` : '') : day.snow >= 0.5 ? fmtIn(day.snow) : '';
    ctx.textAlign = 'center';
    if (label) {
      ctx.fillStyle = (fell >= 0.5 ? ahead : day.snow) >= POWDER_DAY_IN ? SI.bigText : SI.text;
      siFit(ctx, label, 800, 34, colW - 4, 18);
      ctx.fillText(label, cx, base - h - 14);
    }
    if (fell >= 0.5) {
      ctx.fillStyle = SI.muted;
      ctx.font = `600 20px ${font}`;
      ctx.fillText(`${fmtIn(fell)} fell`, cx, base - h - (label ? 52 : 14));
    }
    // Weekday letter (weekends bold, two letters) and the date; today in an accent pill.
    const lbl = dayLabel(day.date, state.todayStr);
    ctx.fillStyle = lbl.weekend ? SI.text : SI.muted;
    ctx.font = `${lbl.weekend ? 800 : 600} 30px ${font}`;
    ctx.fillText(lbl.weekend ? lbl.wk.slice(0, 2) : lbl.wk[0], cx, base + 44);
    const dn = String(+day.date.slice(8));
    ctx.font = `${today ? 800 : 500} 26px ${font}`;
    if (today) {
      const pw = Math.max(44, ctx.measureText(dn).width + 22);
      siRound(ctx, cx - pw / 2, base + 58, pw, 38, 19);
      ctx.fillStyle = SI.accent;
      ctx.fill();
      ctx.fillStyle = SI.onAccent;
    } else ctx.fillStyle = lbl.weekend ? SI.text : SI.muted;
    ctx.fillText(dn, cx, base + 86);
    ctx.textAlign = 'left';
  });

  // Best day to ski, in words (wraps to two lines at most).
  let y = CY + CH + 60;
  if (d.best) {
    ctx.font = `750 34px ${font}`;
    const head = `Best day to ski: ${fullDay(d.best.date)}`;
    ctx.fillStyle = SI.good;
    ctx.fillText(head, x0 + 4, y);
    ctx.fillStyle = SI.text;
    ctx.font = `500 30px ${font}`;
    const why = d.best.why.charAt(0).toUpperCase() + d.best.why.slice(1) + '.';
    siWrap(ctx, why, cw - 8).slice(0, 2).forEach((ln, i) => ctx.fillText(ln, x0 + 4, y + 44 + i * 40));
  }

  // Footer: when the forecast was made, and where to see it.
  y = SI_H - 52;
  ctx.fillStyle = SI.line;
  ctx.fillRect(x0, y - 52, cw, 2);
  ctx.font = `500 26px ${font}`;
  ctx.fillStyle = SI.muted;
  ctx.fillText(d.updated, x0, y);
  const siteW = cw - (d.updated ? ctx.measureText(d.updated).width + 32 : 0);
  ctx.fillStyle = SI.accent;
  siFit(ctx, d.site, 700, 26, siteW, 14);
  ctx.textAlign = 'right';
  ctx.fillText(d.site, x0 + cw, y);
  ctx.textAlign = 'left';
  return cv;
}

// The picture as a PNG file, drawn once per forecast (when the menu opens, so the share
// sheet can open straight from the tap: Safari only allows it right after a tap).
let shareImg = { key: null, file: null };
function shareImageKey() {
  return [state.resortId, state.elev, state.fetchedAt, state.todayStr, state.days.length, !!currentReport(), !!currentStation()].join('|');
}
// force: draw it again even if nothing in the key changed (a new station reading or the clock
// moving on can change the picture too), as happens each time the menu opens.
function prepareShareImage(force = false) {
  const key = shareImageKey();
  if (!force && shareImg.key === key) return shareImg.file;
  const cv = drawShareImage();
  const name = `${state.resortId}-snow-forecast.png`;
  shareImg = {
    key,
    file: !cv ? Promise.resolve(null) : new Promise((res) => {
      try { cv.toBlob((b) => res(b ? new File([b], name, { type: 'image/png' }) : null), 'image/png'); } catch { res(null); }
    }),
  };
  shareImg.file.then((f) => { if (shareImg.key === key) shareImg.ready = f; });
  return shareImg.file;
}

const inApp = () => document.documentElement.classList.contains('in-app');
function flashShare(text) {
  $('shareMsg').textContent = text;
  clearTimeout(flashShare.t);
  flashShare.t = setTimeout(() => { $('shareMsg').textContent = ''; }, 2500);
}

async function sharePicture() {
  const file = shareImg.key === shareImageKey() && shareImg.ready ? shareImg.ready : await prepareShareImage();
  if (!file) { flashShare('No forecast to share yet'); return; }
  let canFiles = false;
  try { canFiles = !!(navigator.share && navigator.canShare && navigator.canShare({ files: [file] })); } catch {}
  if (canFiles) {
    try { await navigator.share({ files: [file] }); return; } catch (e) {
      if (e?.name === 'AbortError') return; // closed the share sheet
    }
  }
  // No file sharing (or it failed): download it in a browser; in the iPhone app, where a
  // download could replace the page, show it full screen to press and hold instead.
  if (!inApp() && 'download' in HTMLAnchorElement.prototype) {
    const url = URL.createObjectURL(file);
    const a = Object.assign(document.createElement('a'), { href: url, download: file.name });
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 60e3);
    flashShare('Picture downloaded');
    return;
  }
  showSharePreview(file);
}

// Full-screen look at the picture: press and hold to save or share it (iPhone app), or
// a download button where downloads work.
function showSharePreview(file) {
  let dlg = $('sharePreview');
  if (!dlg) {
    dlg = document.createElement('dialog');
    dlg.id = 'sharePreview';
    dlg.className = 'share-preview';
    dlg.setAttribute('aria-label', 'Forecast picture');
    dlg.innerHTML = `<img alt="Snow forecast picture">
      <p class="hint">Press and hold the picture to save or share it.</p>
      <div class="sp-actions"><a class="ghost sp-save" download>Download</a><button class="ghost sp-done" type="button">Done</button></div>`;
    document.body.append(dlg);
    dlg.querySelector('.sp-done').addEventListener('click', () => dlg.close());
    dlg.addEventListener('click', (e) => { if (e.target === dlg) dlg.close(); });
    dlg.addEventListener('close', () => { const u = dlg.dataset.url; if (u) URL.revokeObjectURL(u); dlg.dataset.url = ''; });
  }
  const url = URL.createObjectURL(file);
  dlg.dataset.url = url;
  dlg.querySelector('img').src = url;
  const save = dlg.querySelector('.sp-save');
  save.href = url;
  save.download = file.name;
  save.hidden = inApp();
  try { dlg.showModal(); } catch { dlg.setAttribute('open', ''); }
}

// ---------- the share button's menu ----------

const SHARE_MENU_ICONS = {
  link: '<path d="M10 14a4.5 4.5 0 0 0 6.4 0l3.2-3.2a4.5 4.5 0 0 0-6.4-6.4L11.8 5.8"/><path d="M14 10a4.5 4.5 0 0 0-6.4 0l-3.2 3.2a4.5 4.5 0 0 0 6.4 6.4l1.4-1.4"/>',
  image: '<rect x="3.5" y="4.5" width="17" height="15" rx="2.5"/><path d="M3.5 16l5-5 4 4 2.5-2.5 5.5 5.5"/><circle cx="15.5" cy="9" r="1.6"/>',
};
function shareMenu() {
  let m = $('shareMenu');
  if (m) return m;
  m = document.createElement('div');
  m.id = 'shareMenu';
  m.className = 'share-menu';
  m.setAttribute('role', 'menu');
  m.hidden = true;
  m.innerHTML = [['link', 'Share link'], ['image', 'Share as picture']].map(([k, t]) =>
    `<button type="button" role="menuitem" data-share="${k}"><svg viewBox="0 0 24 24" aria-hidden="true">${SHARE_MENU_ICONS[k]}</svg>${t}</button>`).join('');
  document.body.append(m);
  m.addEventListener('click', (e) => {
    const k = e.target.closest('[data-share]')?.dataset.share;
    if (!k) return;
    closeShareMenu();
    if (k === 'link') shareLink(); else sharePicture();
  });
  m.addEventListener('keydown', (e) => {
    const items = [...m.querySelectorAll('button')];
    const i = items.indexOf(document.activeElement);
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      items[(i + (e.key === 'ArrowDown' ? 1 : items.length - 1)) % items.length].focus();
    } else if (e.key === 'Escape' || e.key === 'Tab') { closeShareMenu(e.key === 'Escape'); }
  });
  return m;
}
function placeShareMenu() {
  const m = $('shareMenu'), b = $('shareBtn').getBoundingClientRect();
  const w = m.offsetWidth, vw = document.documentElement.clientWidth;
  const left = Math.max(8, Math.min(b.left + b.width / 2 - w / 2, vw - w - 8));
  m.style.left = `${left + window.scrollX}px`;
  m.style.top = `${b.bottom + 6 + window.scrollY}px`;
}
function openShareMenu(byKeyboard) {
  const m = shareMenu();
  const canPicture = !!upcoming().length;
  m.querySelector('[data-share="image"]').disabled = !canPicture;
  m.hidden = false;
  placeShareMenu();
  $('shareBtn').setAttribute('aria-expanded', 'true');
  if (byKeyboard) m.querySelector('button:not(:disabled)').focus();
  if (canPicture) setTimeout(() => prepareShareImage(true), 0); // draw it fresh now, ready for the tap
}
function closeShareMenu(refocus) {
  const m = $('shareMenu');
  if (!m || m.hidden) return;
  m.hidden = true;
  $('shareBtn').setAttribute('aria-expanded', 'false');
  if (refocus) $('shareBtn').focus();
}
// Called by the share button (app.js).
function toggleShareMenu(e) {
  const m = $('shareMenu');
  if (m && !m.hidden) closeShareMenu();
  else openShareMenu(e?.detail === 0);
}
$('shareBtn').setAttribute('aria-haspopup', 'menu');
$('shareBtn').setAttribute('aria-expanded', 'false');
document.addEventListener('pointerdown', (e) => {
  if (!e.target.closest('#shareMenu, #shareBtn')) closeShareMenu();
});
document.addEventListener('keydown', (e) => { if (e.key === 'Escape') closeShareMenu(true); });
window.addEventListener('resize', closeShareMenu);
window.addEventListener('hashchange', closeShareMenu);
