'use strict';
// The Pages build exports only cumulative snapshots, never a GitHub token.
const minute=60000,day=1440;
const midnight=ms=>Math.floor(ms/86400000)*86400000;
let base=midnight(Date.now())-6*86400000;
let limit=Math.floor((Date.now()-base)/minute)+1;
let samples=[],lastCheck=0,loadState='loading',busy=false,follow=true;
function validRecord(r){
 return Array.isArray(r)&&r.length===6&&r.every(n=>Number.isSafeInteger(n)&&n>=0)
}
function decodeHistory(points){
 if(!Array.isArray(points)||!points.length)throw Error('missing');
 if(points.length>150000)throw Error('invalid');
 let prev=[0,0,0,0,0,0];
 for(const row of points){
  if(!validRecord(row)||row[0]<=prev[0]||row.some((v,i)=>v<prev[i]))throw Error('invalid');
  prev=row;
 }
 if(prev[0]-points[0][0]>90*86400)throw Error('invalid');
 return {points,lastSaved:prev[0]};
}
let lastSaved=0;
function installHistory(data,now){
 const firstLoad=!samples.length;
 samples=data.points;lastSaved=data.lastSaved;lastCheck=now;
 base=midnight(samples[0][0]*1000);
 limit=Math.floor((lastSaved*1000-base)/minute)+1;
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
  const req=await fetch('stats.json',{cache:'no-store',credentials:'omit',referrerPolicy:'no-referrer',signal:controller.signal});
  if(!req.ok)throw Error(req.status===404?'missing':'offline');
  const now=Math.floor(Date.now()/1000);
  const data=decodeHistory(await req.json());
  if(!$('calendar').open&&data.lastSaved>=lastSaved){
   installHistory(data,now);loadState='ready'
  }
 }catch(error){
  loadState=error.message==='missing'?'missing':'offline';
 }finally{
  busy=false;clearTimeout(timer);refresh()
 }
}
function statusText(){
 if(loadState==='loading')return t('Получаем статистику…','Loading statistics…');
 if(loadState==='missing')return t('Пока нет снимков счётчиков.','No counter snapshots yet.');
 if(loadState!=='ready')return t('Не удалось обновить статистику.','Could not refresh statistics.');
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
