const fs=require('fs'); const UA='snow-forecast (personal; github.com/kmaassrock/snow-forecast)';
const get=async(u)=>{try{const r=await fetch(u,{headers:{'User-Agent':UA}});const t=await r.text();return {s:r.status,t};}catch(e){return {s:0,t:e.message};}};
(async()=>{
 const out={};
 for (const u of ['https://www.mtnpowder.com/feed?resortId=60','https://www.mtnpowder.com/robots.txt','https://api.snowbird.com/api/v1/dor/agent-friendly/snow-reports','https://api.mtbachelor.com/api/v1/dor/agent-friendly/snow-reports','https://api.snowbird.com/robots.txt','http://alerts.quicktrax.com/feed?resortId=80&format=json']) {
   const r=await get(u); out[u]={status:r.s,head:r.t.slice(0,1500)}; console.log(u,r.s,r.t.length);
 }
 for (const u of ['https://www.vail.com/terms-of-use.aspx','https://www.vail.com/policies?tc_1=0','https://www.steamboat.com/terms-of-use','https://www.snowbird.com/terms-of-use/']) {
   const r=await get(u); const txt=r.t.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g,' ').replace(/<[^>]+>/g,' ').replace(/\s+/g,' ');
   out[u]={status:r.s,hits:(txt.match(/.{0,250}(robot|scrap|spider|automated|data mining|crawl).{0,250}/gi)||[]).slice(0,4)}; console.log(u,r.s,out[u].hits.length);
 }
 // Vail embedded JSON sample
 const v=await get('https://www.vail.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx');
 const m=v.t.match(/FR\.snowReportData = (\{[\s\S]*?\});/); out.vailData=m?m[1].slice(0,2500):null;
 fs.writeFileSync('scratch/reports-probe2.json',JSON.stringify(out,null,1));
})();
