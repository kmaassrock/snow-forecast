const fs=require('fs');
const urls=[0,1,2,3,4,5,6,7].map(i=>`https://www.vail.com/policies?tc_1=${i}`).concat(['https://www.vail.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx']);
(async()=>{const out=[];
for(const u of urls){try{const r=await fetch(u,{headers:{'User-Agent':'snow-forecast (personal; github.com/kmaassrock/snow-forecast)'}});const h=await r.text();
const t=h.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g,' ').replace(/<[^>]+>/g,' ').replace(/&[a-z#0-9]+;/g,' ').replace(/\s+/g,' ');
out.push(`== ${u} ${r.status} len ${t.length}`);
for(const m of t.matchAll(/website terms/gi)) out.push('WEBTERMS@'+m.index+': '+t.slice(m.index,m.index+300)); out.push('HASDATA '+/snowReportData/.test(h));
for(const m of t.matchAll(/[^.]{0,400}(robot|spider|scrap|crawl|automated|data mining|harvest|bot\b)[^.]{0,400}\./gi)) out.push('HIT: '+m[0].trim());
}catch(e){out.push(`== ${u} ERR ${e.message}`)}}
fs.writeFileSync('scratch/vail-terms.txt',out.join('\n'));})();
