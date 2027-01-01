'use strict';
// The release metadata endpoint supports cross-origin reads. All samples are
// cumulative totals; only aggregate differences are displayed. No client token.
const releaseAPI='https://api.github.com/repos/YoungEscapist/nixithos/releases/tags/site-stats';
const counters=['views.gif','visits.gif','gui.gif','console.gif','daily.gif'];
const minute=60000,day=1440;
const midnight=ms=>Math.floor(ms/86400000)*86400000;
let base=midnight(Date.now())-6*86400000;
let limit=Math.floor((Date.now()-base)/minute)+1;
let samples=[],lastCheck=0,loadState='loading',busy=false,follow=true;
function validRecord(r){
 return Array.isArray(r)&&r.length===6&&r.every(n=>Number.isSafeInteger(n)&&n>=0)
}
async function decodeHistory(release,now){
 const found=/<!-- nixithos-stats-v1:([a-z0-9+/=]+) -->/i.exec(release.body||'');
 if(!found || !release.prerelease || release.tag_name!=='site-stats')throw Error('missing');
 const payload=Uint8Array.from(atob(found[1]),s=>s.charCodeAt(0));
 const stream=new Blob([payload]).stream().pipeThrough(new DecompressionStream('gzip'));
 const deltas=await new Response(stream).json();
 if(!Array.isArray(deltas)||!deltas.length||deltas.length>150000)throw Error('missing');
 let prev=[0,0,0,0,0,0];
 const points=deltas.map(d=>{
  if(!validRecord(d)||!d[0])throw Error('invalid');
  prev=d.map((n,i)=>n+prev[i]);
  if(!validRecord(prev))throw Error('invalid');
  return prev;
 });
 const live=[now,...counters.map(name=>release.assets.find(a=>a.name===name)?.download_count)];
 if(!validRecord(live)||live.slice(1).some((n,i)=>n<prev[i+1]))throw Error('invalid');
 if(prev[0]-points[0][0]>90*86400 || prev[0]>now+300)throw Error('invalid');
 // Current counts are provisional until the next successful Actions snapshot.
 if(now>prev[0]&&live.some((n,i)=>i>0&&n!==prev[i]))points.push(live);
 return {points,lastSaved:prev[0]};
}
let lastSaved=0;
function installHistory(data,now){
 const firstLoad=!samples.length;
 samples=data.points;lastSaved=data.lastSaved;lastCheck=now;
 base=midnight(samples[0][0]*1000);
 limit=Math.floor((Math.max(now,lastSaved)*1000-base)/minute)+1;
 if(firstLoad){
  const first=Math.floor((samples[0][0]*1000-base)/minute);
  $('from').value=stamp(Math.max(first,limit-7*day));
  if(limit-first<=2*day){unitIndex=0;committed=limit-first<180?5:60;$('interval').value=String(committed);unitOptions()}
 }
 if(!firstLoad&&value("from")<0)$("from").value=stamp(0);
 if(follow||value("to")<0)$("to").value=stamp(limit-1);
 updateZone();
}
async function loadHistory(){
 if(busy||document.hidden||$('calendar').open||$('interval')===document.activeElement)return;
 busy=true;
 const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),15000);
 try{
  const req=await fetch(releaseAPI,{cache:'no-store',credentials:'omit',referrerPolicy:'no-referrer',signal:controller.signal});
  if(!req.ok)throw Error(req.status===404?'missing':req.status===403||req.status===429?'rate':'offline');
  const now=Math.floor(Date.now()/1000);
  const data=await decodeHistory(await req.json(),now);
  if(!$('calendar').open){installHistory(data,now);loadState='ready'}
 }catch(error){
  loadState=['rate','missing'].includes(error.message)?error.message:'offline';
 }finally{
  busy=false;clearTimeout(timer);refresh()
 }
}
function statusText(){
 if(loadState==='loading')return t('Получаем статистику…','Loading statistics…');
 if(loadState==='rate')return t('Лимит GitHub API. Повторим запрос позже.','GitHub rate limit. Retrying later.');
 if(loadState==='missing')return t('Пока нет снимков счётчиков.','No counter snapshots yet.');
 if(loadState!=='ready')return t('Не удалось получить данные с GitHub.','Could not fetch data from GitHub.');
 return t('Снимок ','Snapshot ')+stampLabel(Math.floor((lastSaved*1000-base)/minute))+' '+zoneText(zone);
}
function aggregate(begin,stop,step,metrics){
 const result=Array.from({length:Math.ceil((stop-begin)/step)},(_,i)=>({
  time:begin+i*step,end:Math.min(stop,begin+(i+1)*step)-1,
  values:metrics.map(()=>0),measured:false,delayed:false
 }));
 for(let j=1;j<samples.length;j++){
  const prev=samples[j-1],s=samples[j],minuteOfSample=Math.floor((s[0]*1000-base)/minute);
  if(minuteOfSample<begin||minuteOfSample>=stop)continue;
  const slot=result[Math.floor((minuteOfSample-begin)/step)];
  const diff=s.map((v,k)=>v-prev[k]);
  const values=[diff[1],diff[2],diff[3]+diff[4],diff[3],diff[4],diff[5]];
  slot.measured=true;
  slot.delayed ||= diff[0]>600;
  metrics.forEach(({key},i)=>slot.values[i]+=values[key]);
 }
 return result;
}
function startFetching(){
 $('retry').onclick=loadHistory;
 loadHistory();
 setInterval(loadHistory,120000);
 document.addEventListener('visibilitychange',()=>{
  if(!document.hidden&&Date.now()/1000-lastCheck>=120)loadHistory()
 });
}
