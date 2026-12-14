// Scratch (not for main): what resort snow report pages offer to a plain fetch, and their robots.txt.
const fs = require('fs');
const UA = 'snow-forecast (personal; github.com/kmaassrock/snow-forecast)';
const SITES = [
  ['vail', 'https://www.vail.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx'],
  ['breckenridge', 'https://www.breckenridge.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx'],
  ['park-city', 'https://www.parkcitymountain.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx'],
  ['crested-butte', 'https://www.skicb.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx'],
  ['kirkwood', 'https://www.kirkwood.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx'],
  ['stevens-pass', 'https://www.stevenspass.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx'],
  ['steamboat', 'https://www.steamboat.com/the-mountain/mountain-report'],
  ['winter-park', 'https://www.winterparkresort.com/the-mountain/mountain-report'],
  ['palisades', 'https://www.palisadestahoe.com/mountain-information/snow-and-weather-report'],
  ['mammoth', 'https://www.mammothmountain.com/mountain-information/mountain-report'],
  ['big-bear', 'https://www.bigbearmountainresort.com/mountain-information/mountain-report'],
  ['crystal', 'https://www.crystalmountainresort.com/the-mountain/mountain-report-and-webcams'],
  ['solitude', 'https://www.solitudemountain.com/mountain-and-village/mountain-report'],
  ['schweitzer', 'https://www.schweitzer.com/the-mountain/mountain-report/'],
  ['snowbird', 'https://www.snowbird.com/mountain-report/'],
  ['alta', 'https://www.alta.com/conditions/daily-mountain-report/snow-report'],
  ['arapahoe-basin', 'https://www.arapahoebasin.com/snow-report/'],
  ['telluride', 'https://tellurideskiresort.com/snow-report/'],
  ['loveland', 'https://skiloveland.com/snow-report/'],
  ['jackson-hole', 'https://www.jacksonhole.com/conditions'],
  ['big-sky', 'https://www.bigskyresort.com/the-mountain/mountain-report'],
  ['mt-bachelor', 'https://www.mtbachelor.com/conditions-report/'],
  ['snowbasin', 'https://www.snowbasin.com/the-mountain/mountain-report/'],
  ['sun-valley', 'https://www.sunvalley.com/mountain-report'],
];
const strip = (h) => h.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g, ' ').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ');
(async () => {
  const out = [];
  const robots = {};
  for (const [id, url] of SITES) {
    const u = new URL(url);
    const rec = { id, url };
    if (!robots[u.host]) {
      try { const r = await fetch(`${u.origin}/robots.txt`, { headers: { 'User-Agent': UA } }); robots[u.host] = { status: r.status, text: (await r.text()).slice(0, 3000) }; } catch (e) { robots[u.host] = { err: e.message }; }
    }
    try {
      const r = await fetch(url, { headers: { 'User-Agent': UA }, redirect: 'follow' });
      const html = await r.text();
      const text = strip(html);
      rec.status = r.status; rec.finalUrl = r.url; rec.bytes = html.length;
      rec.textHasSnow = /(24\s*h(ou)?rs?|overnight|new snow|base depth|season total)/i.test(text);
      rec.textSample = (text.match(/.{0,80}(24\s*h(ou)?rs?|new snow|base depth).{0,120}/i) || [''])[0];
      rec.apiRefs = [...new Set((html.match(/https?:\/\/[^"'\s)]*(mtnpowder|api|feed|snowreport|snow-report|conditions)[^"'\s)]*/gi) || []))].slice(0, 15);
      rec.jsVars = [...new Set((html.match(/[A-Za-z_$.]*[Ss]now[A-Za-z_]*\s*=\s*[{\[]/g) || []))].slice(0, 10);
      rec.blocked = /captcha|access denied|cf-chl|perimeterx|are you a human/i.test(html);
    } catch (e) { rec.err = e.message; }
    out.push(rec); console.log(id, rec.status, rec.bytes, rec.textHasSnow, rec.blocked, rec.err || '');
    await new Promise((ok) => setTimeout(ok, 1500));
  }
  fs.writeFileSync('scratch/reports-probe.json', JSON.stringify({ out, robots }, null, 1));
})();
