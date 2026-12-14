const fs=require('fs');
const urls=['https://www.vail.com/policies','https://www.epicpass.com/policies.aspx','https://www.vail.com/terms-of-use','https://www.vailresorts.com/terms-of-use'];
(async()=>{const out=[];
for(const u of urls){try{const r=await fetch(u,{headers:{'User-Agent':'Mozilla/5.0 (compatible; snow-forecast terms check)'}});const h=await r.text();
const t=h.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g,' ').replace(/<[^>]+>/g,' ').replace(/&[a-z#0-9]+;/g,' ').replace(/\s+/g,' ');
out.push(`== ${u} ${r.status} len ${t.length}`);
const i=t.search(/website terms/i); if(i>=0) out.push('WEBTERMS@'+i+': '+t.slice(i,i+400));
for(const m of t.matchAll(/[^.]{0,400}(robot|spider|scrap|crawl|automated|data mining|harvest|bot\b)[^.]{0,400}\./gi)) out.push('HIT: '+m[0].trim());
}catch(e){out.push(`== ${u} ERR ${e.message}`)}}
fs.writeFileSync('scratch/vail-terms.txt',out.join('\n'));})();
