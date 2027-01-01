'use strict';
const bars=[
  [
    "\n<button class=\"lang\" type=\"button\" lang=\"en\" hreflang=\"en\" aria-label=\"English\" title=\"English\">\n  <svg aria-hidden=\"true\" width=\"27\" height=\"18\" viewBox=\"0 0 60 30\">\n    <path fill=\"#012169\" d=\"M0 0h60v30H0z\"/>\n    <path stroke=\"#fff\" stroke-width=\"6\" d=\"m0 0 60 30m0-30L0 30\"/>\n    <path fill=\"#c8102e\" d=\"m0 0 20 10h-4L0 2zm60 0L40 10V8L56 0zM0 30l20-10v2L4 30zm60 0L40 20h4l16 8z\"/>\n    <path stroke=\"#fff\" stroke-width=\"10\" d=\"M30 0v30M0 15h60\"/>\n    <path stroke=\"#c8102e\" stroke-width=\"6\" d=\"M30 0v30M0 15h60\"/>\n  </svg>\n</button>\n<header class=\"top wrap\">\n  <a class=\"brand\" href=\"https://nixithos.org/ru/\"><img src=\"../img/nixithos-symbolic.svg\" alt=\"\">NixithOS</a>\n  <button class=\"menu\" aria-controls=\"sections\" aria-expanded=\"false\">Меню</button>\n  <a class=\"menu-fallback\" href=\"https://nixithos.org/ru/#sections\">Меню</a>\n  <nav id=\"sections\" aria-label=\"Разделы\">\n    <a href=\"https://nixithos.org/ru/#download\">Скачать</a>\n    <a href=\"https://nixithos.org/ru/#diff\">Совместимость</a>\n    <a href=\"https://nixithos.org/ru/#install\">Установка</a>\n    <a href=\"https://nixithos.org/ru/#nixith\">nixith</a>\n    <a href=\"https://nixithos.org/ru/#update\">Обновления</a>\n    <a href=\"https://nixithos.org/ru/#guide\">Справка</a>\n    <a href=\"https://github.com/YoungEscapist/nixithos\">GitHub <svg aria-hidden=\"true\" width=\"15\" height=\"15\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M6 18 18 6M6 6h12v12\"/></svg></a>\n  </nav>\n</header>\n",
    "<footer class=\"wrap\" id=\"footer\">\n  <span>NixithOS — независимый дистрибутив на базе NixOS и Nixpkgs.</span>\n  <span><a href=\"https://github.com/YoungEscapist/nixithos/blob/main/LICENSE\">MIT</a> <a href=\"https://github.com/YoungEscapist/nixithos\">YoungEscapist/nixithos</a></span>\n  <small class=\"credit\" lang=\"en\">by <a href=\"https://github.com/dlldotusha\">dlldotusha</a> with ♥</small>\n</footer>\n"
  ],
  [
    "\n<button class=\"lang\" type=\"button\" lang=\"ru\" hreflang=\"ru\" aria-label=\"Русский\" title=\"Русский\">\n  <svg aria-hidden=\"true\" width=\"27\" height=\"18\" viewBox=\"0 0 60 40\">\n    <path fill=\"#fff\" d=\"M0 0h60v40H0z\"/>\n    <path fill=\"#0039a6\" d=\"M0 13.333h60V40H0z\"/>\n    <path fill=\"#d52b1e\" d=\"M0 26.667h60V40H0z\"/>\n  </svg>\n</button>\n<header class=\"top wrap\">\n  <a class=\"brand\" href=\"https://nixithos.org/\"><img src=\"../img/nixithos-symbolic.svg\" alt=\"\">NixithOS</a>\n  <button class=\"menu\" aria-controls=\"sections\" aria-expanded=\"false\">Menu</button>\n  <a class=\"menu-fallback\" href=\"https://nixithos.org/#sections\">Menu</a>\n  <nav id=\"sections\" aria-label=\"Sections\">\n    <a href=\"https://nixithos.org/#download\">Download</a>\n    <a href=\"https://nixithos.org/#diff\">Compatibility</a>\n    <a href=\"https://nixithos.org/#install\">Install</a>\n    <a href=\"https://nixithos.org/#nixith\">nixith</a>\n    <a href=\"https://nixithos.org/#update\">Updates</a>\n    <a href=\"https://nixithos.org/#guide\">Documentation</a>\n    <a href=\"https://github.com/YoungEscapist/nixithos\">GitHub <svg aria-hidden=\"true\" width=\"15\" height=\"15\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M6 18 18 6M6 6h12v12\"/></svg></a>\n  </nav>\n</header>\n",
    "<footer class=\"wrap\" id=\"footer\">\n  <span>NixithOS is an independent distribution based on NixOS and Nixpkgs.</span>\n  <span><a href=\"https://github.com/YoungEscapist/nixithos/blob/main/LICENSE\">MIT</a> <a href=\"https://github.com/YoungEscapist/nixithos\">YoungEscapist/nixithos</a></span>\n  <small class=\"credit\" lang=\"en\">by <a href=\"https://github.com/dlldotusha\">dlldotusha</a> with ♥</small>\n</footer>\n"
  ]
];
const $=id=>document.getElementById(id);
let en=0;
const t=(ru,eng)=>en?eng:ru;
const fmt=n=>n.toLocaleString(t('ru-RU','en-GB'),{maximumFractionDigits:1}).replace(/(\d)(?=(\d{3})+$)/g,'\u202f');
const pad=n=>String(n).padStart(2,'0');
const date=i=>new Date(base+i*day*minute);
const label=i=>date(i).toLocaleDateString(t('ru-RU','en-GB'),{day:'numeric',month:'short',timeZone:'UTC'}).replace('.','');
const full=i=>date(i).toLocaleDateString(t('ru-RU','en-GB'),{day:'numeric',month:'long',year:'numeric',timeZone:'UTC'});
// A fixed UTC offset changes the displayed wall clock, never the sample times.
const offsets=[...new Set([...Array.from({length:27},(_,i)=>(i-12)*60),-570,-210,210,270,330,345,390,525,570,630,765,825])].sort((a,b)=>a-b);
let zone=0;
try{const saved=Number(localStorage.getItem('nixithos.stats.utcOffset'));if(offsets.includes(saved))zone=saved}catch{}
const zoneText=o=>o?'UTC'+(o<0?'−':'+')+pad(Math.floor(Math.abs(o)/60))+':'+pad(Math.abs(o)%60):'UTC';
const stamp=(v,o=zone)=>new Date(base+(v+o)*minute).toISOString().slice(0,16);
const value=id=>(Date.parse($(id).value+'Z')-base)/minute-zone;
const localDay=m=>Math.floor((m+zone)/day);
function updateZone(){
 $('zone').textContent=zoneText(zone);
 $('zone').setAttribute('aria-label',t('Часовой пояс ','Time zone ')+zoneText(zone));
 for(const id of ['from','to']){$(id).min=stamp(0);$(id).max=stamp(limit-1)}
}
function switchZone(next){
 if(!offsets.includes(next))return;
 const prev=[value('from'),value('to')];
 zone=next;
 try{localStorage.setItem('nixithos.stats.utcOffset',String(zone))}catch{}
 updateZone();
 ['from','to'].forEach((id,i)=>{if(Number.isFinite(prev[i]))$(id).value=stamp(prev[i])});
 refresh();
}
const names=()=>t(['Просмотры','Визиты','Клики по ISO','Клики · графический ISO','Клики · консольный ISO','Первые визиты за сутки'],['Page views','Visits','ISO clicks','Graphical ISO clicks','Console ISO clicks','First visits of the day']);
const styles=()=>t(['Линия','Пунктир','Столбцы','Область'],['Line','Dashed line','Bars','Area']);
const factors=[1,60,1440];
let unitIndex=2,committed=1;
const quantum=()=>unitIndex===0?5:1;
const validStep=n=>Number.isSafeInteger(n)&&n>=quantum()&&n%quantum()===0&&Number.isSafeInteger(n*factors[unitIndex]);
const stepHelp=()=>unitIndex===0?t('Укажите 5, 10, 15 минут или другое число, кратное 5.','Enter 5, 10, 15 or another positive multiple of 5.'):t('Введите целое число от 1.','Enter a whole number of 1 or more.');
function unitOptions(){
 $('unit').innerHTML=t(['Мин','Часы','Дни'],['Min','Hours','Days']).map((s,i)=>'<button type="button" data-unit="'+i+'" aria-pressed="'+(i===unitIndex)+'">'+s+'</button>').join('');
 $('interval').min=String(quantum());$('interval').step=String(quantum());
 $('minus').disabled=committed<=quantum();
}
function applyStep(n){
 if(!validStep(n))return;
 committed=n;$('interval').value=String(n);
 $('interval').setAttribute('aria-invalid','false');$('minus').disabled=n===quantum();
 refresh();
}
function changeUnit(i){
 unitIndex=i;
 const q=quantum();
 const next=Math.max(q,Math.ceil(committed/q)*q);
 unitOptions();applyStep(validStep(next)?next:q);
 document.querySelector('[data-unit="'+i+'"]')?.focus({preventScroll:true});
}
$('unit').onclick=e=>{
 const b=e.target.closest('button[data-unit]');if(b)changeUnit(+b.dataset.unit);
};
$('minus').onclick=()=>applyStep(Math.max(quantum(),committed-quantum()));
$('plus').onclick=()=>applyStep(committed+quantum());
$('interval').oninput=()=>{
 const n=Number($('interval').value);
 if(validStep(n)){applyStep(n);return}
 $('interval').setAttribute('aria-invalid','true');
 $('error').textContent=stepHelp();$('error').hidden=false;
};
function finishStep(){
 const n=Number($('interval').value);
 applyStep(validStep(n)?n:committed);
}
$('interval').onblur=finishStep;
$('interval').onkeydown=e=>{
 if(e.key==='Enter'||e.key==='Escape'){
  if(e.key==='Escape')$('interval').value=String(committed);
  e.preventDefault();$('interval').blur()
 }
};
const metrics=[{key:0,style:3},{key:1,style:1}];
const colors=['#fafafa','#b7b7b7','#989898','#d1d1d1','#acacac','#eee','#c5c5c5','#858585'];
const dash=['','7 5','2 4','12 4 2 4','3 5','9 5','5 3 2 3','1 4'];
const ds=(i,s)=>s===1?dash[i]||'7 5':'';
const patterns=(i,s)=>s===1?' stroke-dasharray="'+ds(i,s)+'"':'';
function icon(i,s){
 const glyph=s===2?'<path fill="currentColor" d="M1 15V9H6V15H1M10 15V3H15V15H10M19 15V6H24V15H19"/>':(s===3?'<path d="M0 9H25V16H0Z" fill="currentColor" opacity=".3"/>':'')+'<path d="M0 9H25" stroke="currentColor" stroke-width="2.3"'+patterns(i,s)+'/>';
 return '<svg width="25" height="18" viewBox="0 0 25 18" aria-hidden="true" style="color:'+colors[i]+'">'+glyph+'</svg>'
}
let rows=[],pos=0,geom=null;
const shortDay=m=>label(localDay(m));
const clock=m=>stamp(m).slice(11);
const stampLabel=m=>shortDay(m)+' '+clock(m);
function language(){
 document.documentElement.lang=t('ru','en');
 $('mast').innerHTML=bars[en][0];$('foot').innerHTML=bars[en][1];
 document.querySelector('.lang').onclick=()=>{en=1-en;language()};
 const menu=document.querySelector('.menu');
 menu.onclick=()=>menu.setAttribute('aria-expanded',menu.getAttribute('aria-expanded')!=='true');
 const title=t('Статистика','Statistics');document.title='NixithOS — '+title;
 $('title').textContent=title;
 $('rangeName').textContent=t('Период и шаг','Time range and interval');
 $('metricName').textContent=t('Показатели','Metrics');
 $('start').textContent=t('Начало','From');$('finish').textContent=t('Конец','To');
 $('stepTitle').textContent=t('Шаг','Step');
 $('unit').setAttribute('aria-label',t('Единица времени','Time unit'));
 $('minus').setAttribute('aria-label',t('Уменьшить шаг','Decrease interval'));
 $('plus').setAttribute('aria-label',t('Увеличить шаг','Increase interval'));
 $('add').textContent=t('+ Добавить','+ Add');
 $('cancel').setAttribute('aria-label',t('Закрыть','Close'));
 updateZone();unitOptions();
 $('plot').setAttribute('aria-label',t('Значения графика. Листайте стрелками','Chart values. Use arrow keys'));
 editors();refresh();
}
const chevron='<svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true"><path d="m3 6 5 5 5-5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>';
function mini(style){
 const points='M2 23 L13 13 L22 18 L34 5 L44 12 L54 4';
 let ink=style===2?'<path fill="currentColor" d="M3 25V17H10V25ZM14 25V9H21V25ZM25 25V14H32V25ZM36 25V3H43V25ZM47 25V8H54V25Z"/>':
 (style===3?'<path d="'+points+'V26H2Z" fill="currentColor" opacity=".32"/>':'')+
 '<path d="'+points+'" stroke="currentColor" fill="none" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" '+(style===1?'stroke-dasharray="4 5"':'')+'/>';
 return '<svg viewBox="0 0 56 28" aria-hidden="true" width="56" height="28">'+ink+'</svg>'
}
function editors(){
 $('lines').innerHTML=metrics.map(({key,style},i)=>{
 const title=names()[key],remove=t('Убрать ','Remove ')+title;
 return '<div class="track"><div class="trackHead"><button type="button" class="metric" aria-haspopup="dialog" data-k="'+i+'">'+icon(i,style)+'<span>'+title+'</span>'+chevron+'</button>'+
 '<button type="button" class="remove" aria-label="'+remove+'" title="'+remove+'" data-r="'+i+'" '+(metrics.length===1?'disabled':'')+'><svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 3L13 13M13 3L3 13" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/></svg></button></div>'+
 '<div class="kinds" role="group" aria-label="'+t('Вид графика для ','Chart style for ')+title+'">'+styles().map((name,v)=>
 '<button type="button" data-row="'+i+'" data-style="'+v+'" aria-pressed="'+(style===v)+'">'+mini(v)+'<span>'+name+'</span></button>').join('')+'</div></div>';
 }).join('');
 $('add').hidden=metrics.length===names().length;
}
function update(k){
 editors();refresh();
 if(k)document.querySelector(k)?.focus({preventScroll:true});
}
let onPick=null;
function picker(title,choices,action){
 $('pickTitle').textContent=title;
 $('choices').innerHTML=choices.map(o=>'<button type="button" data-choice="'+o.id+'" aria-pressed="'+!!o.current+'"><span>'+o.label+'</span><small>'+(o.hint||'')+'</small><span class="check" aria-hidden="true">'+(o.current?'✓':'')+'</span></button>').join('');
 onPick=action;$('picker').showModal();
 const active=$('choices').querySelector('[aria-pressed=true]')||$('choices').querySelector('button');
 active?.focus({preventScroll:true});active?.scrollIntoView({block:'nearest'});
}
$('choices').onclick=e=>{
 const b=e.target.closest('[data-choice]');if(!b)return;
 $('picker').close();onPick(+b.dataset.choice);
};
$('cancel').onclick=()=>$('picker').close();
$('picker').onclick=e=>{
 const d=$('picker');if(e.target!==d)return;const r=d.getBoundingClientRect();
 if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom)d.close()
};
function chooseMetric(i){
 const free=names().map((label,id)=>({id,label,current:metrics[i]?.key===id})).filter(o=>o.current||!metrics.some(m=>m.key===o.id));
 if(!free.length)return;
 picker(i===metrics.length?t('Добавить показатель','Add metric'):t('Выбрать показатель','Choose metric'),free,key=>{
  if(i===metrics.length)metrics.push({key,style:[0,1,2,3][i%4]});else metrics[i].key=key;
  update('[data-k="'+i+'"]')
 });
}
$('add').onclick=()=>chooseMetric(metrics.length);
$('lines').onclick=e=>{
 const b=e.target.closest('button');if(!b)return;
 const {r,k,row,style}=b.dataset;
 if(k!=null){chooseMetric(+k);return}
 if(r!=null&&metrics.length>1){
  metrics.splice(+r,1);update('[data-k="'+Math.min(+r,metrics.length-1)+'"]');return;
 }
 if(style!=null){
  metrics[row].style=+style;
  update('[data-row="'+row+'"][data-style="'+style+'"]');
 }
};
$('zone').onclick=()=>{
 const now=new Date(),device=-now.getTimezoneOffset();
 const choices=offsets.map(id=>({id,label:zoneText(id),current:id===zone,
  hint:(id===device?t('Устройство · ','Device · '):'')+new Date(+now+id*minute).toISOString().slice(11,16)}));
 picker(t('Часовой пояс','Time zone'),choices,switchZone)
};
const cal=$('calendar'),endpoints=['from','to'];
const calendarIcon='<svg aria-hidden="true" width="17" height="17" fill="none" stroke="currentColor" stroke-width="1.6" viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 3v5M17 3v5M3 11h18"/></svg>';
let draft=[],edge=0,month;
function renderDates(){
 endpoints.forEach((id,i)=>{
  const v=value(id),str=stamp(v);
  $(id).innerHTML='<span>'+str.slice(0,10).split('-').reverse().join('.')+' &nbsp;'+clock(v)+'</span>'+calendarIcon;
  $(id).setAttribute('aria-label',(i?t('Конец','To'):t('Начало','From'))+' '+stampLabel(v)+' '+zoneText(zone));
 });
}
const dayZero=m=>localDay(m)*day-zone;
const clampDate=m=>Math.max(0,Math.min(limit-1,m));
function showMonth(){
 const first=new Date(month),y=first.getUTCFullYear(),m=first.getUTCMonth();
 const monthDay=d=>(Date.UTC(y,m,d)-base)/minute-zone;
 const lo=monthDay(1),hi=monthDay(new Date(Date.UTC(y,m+1,0)).getUTCDate());
 $('monthText').textContent=first.toLocaleDateString(t('ru-RU','en-GB'),{month:'long',year:'numeric',timeZone:'UTC'});
 $('prevMonth').disabled=lo<=0;$('nextMonth').disabled=hi+day>=limit;
 $('week').innerHTML=t(['Пн','Вт','Ср','Чт','Пт','Сб','Вс'],['Mo','Tu','We','Th','Fr','Sa','Su']).map(s=>'<span>'+s+'</span>').join('');
 const a=dayZero(draft[0]),b=dayZero(draft[1]),chosen=dayZero(draft[edge]);
 let cells='<span></span>'.repeat((first.getUTCDay()+6)%7);
 for(let v=lo,i=1;v<=hi;v+=day,i++){
  const bounds=v===a||v===b,style=(v>=a&&v<=b?'within ':'')+(bounds?'cap ':'')+(v===chosen?'current':'');
  cells+='<button type="button" class="'+style+'" data-day="'+v+'" aria-label="'+full(localDay(v))+'" aria-pressed="'+(v===chosen)+'" '+(v+day<=0||v>=limit?'disabled':'')+'><span>'+i+'</span></button>';
 }
 $('days').innerHTML=cells;
}
function calCheck(){
 const valid=draft[0]<=draft[1];
 $('calApply').disabled=!valid;$('calError').hidden=valid;
 $('calError').textContent=t('Конец периода раньше начала. Измените одну из дат.','End precedes start. Adjust one of the dates.');
 ['calFrom','calTo'].forEach((id,i)=>{
  $(id).innerHTML='<span>'+$(i?'finish':'start').textContent+'</span><b>'+stampLabel(draft[i])+'</b>';
  $(id).setAttribute('aria-pressed',String(i===edge));
 });
}
function resetClock(){
 const [h,m]=clock(draft[edge]).split(':');$('hours').value=h;$('minutes').value=m;calCheck()
}
function focusEdge(i){
 edge=i;const iso=stamp(draft[i]);month=Date.parse(iso.slice(0,7)+'-01T00:00Z');
 resetClock();showMonth()
}
function openCal(i){
 draft=endpoints.map(value);
 $('calTitle').textContent=t('Дата и время','Date and time');
 $('calZone').textContent=zoneText(zone);
 $('calCancel').textContent=t('Отмена','Cancel');$('calApply').textContent=t('Применить','Apply');
 for(const [id,ru,eng] of [['calClose','Закрыть','Close'],['prevMonth','Предыдущий месяц','Previous month'],['nextMonth','Следующий месяц','Next month'],['hours','Часы','Hours'],['minutes','Минуты','Minutes']])$(id).setAttribute('aria-label',t(ru,eng));
 cal.querySelectorAll('[data-adjust]').forEach(b=>b.setAttribute('aria-label',({'-60':t('Минус час','Subtract hour'),60:t('Плюс час','Add hour'),'-1':t('Минус минута','Subtract minute'),1:t('Плюс минута','Add minute')})[b.dataset.adjust]));
 focusEdge(i);cal.showModal()
}
endpoints.forEach((id,i)=>{$(id).onclick=()=>openCal(i);$(i?'calTo':'calFrom').onclick=()=>focusEdge(i)});
$('prevMonth').onclick=()=>moveMonth(-1);$('nextMonth').onclick=()=>moveMonth(1);
function moveMonth(d){const f=new Date(month);month=f.setUTCMonth(f.getUTCMonth()+d);showMonth()}
$('days').onclick=e=>{
 const b=e.target.closest('[data-day]');if(!b||b.disabled)return;
 const v=Number(b.dataset.day),offset=draft[edge]-dayZero(draft[edge]);
 draft[edge]=clampDate(v+offset);
 if(edge===0&&v>dayZero(draft[1]))draft[1]=clampDate(v+day-1);
 if(edge===1&&v<dayZero(draft[0]))draft[0]=clampDate(v);
 resetClock();showMonth();$('days').querySelector('.current')?.focus({preventScroll:true});
};
function adjustClock(v){
 const start=dayZero(draft[edge]);
 draft[edge]=clampDate(start+((v%day)+day)%day);resetClock()
}
cal.onclick=e=>{
 const b=e.target.closest('[data-adjust]');
 if(b)adjustClock(draft[edge]-dayZero(draft[edge])+Number(b.dataset.adjust));
 if(e.target===cal){const r=cal.getBoundingClientRect();if(e.clientY<r.top||e.clientY>r.bottom||e.clientX<r.left||e.clientX>r.right)cal.close()}
};
for(const id of ['hours','minutes']){
 const input=$(id);
 input.onfocus=()=>input.select();
 input.oninput=()=>{
  input.value=input.value.replace(/\D/g,'').slice(0,2);
  if(!input.value)return;
  const h=Math.min(23,Number($('hours').value)),m=Math.min(59,Number($('minutes').value));
  draft[edge]=clampDate(dayZero(draft[edge])+60*h+m);calCheck()
 };
 input.onblur=resetClock;input.onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();input.blur()}}
}
$('calCancel').onclick=$('calClose').onclick=()=>cal.close();
$('calApply').onclick=()=>{
 if($('calApply').disabled)return;
 endpoints.forEach((id,i)=>$(id).value=stamp(draft[i]));
 follow=draft[1]===limit-1;cal.close();renderDates();refresh();
};

function refresh(){
 renderDates();
 const begin=value('from'),stop=value('to')+1,duration=stop-begin;
 $('tooltip').hidden=true;

 let error='';
 if(!Number.isFinite(duration)||begin<0||stop>limit)error=t('Доступный период с ','Available from ')+stamp(0).replace('T',' ')+t(' по ',' to ')+stamp(limit-1).replace('T',' ')+' '+zoneText(zone);
 else if(duration<1)error=t('Начало периода должно быть раньше конца.','Start must precede end.');
 const count=Number($('interval').value),step=count*factors[unitIndex];
 if(!error&&!validStep(count))error=stepHelp();
 $('error').textContent=error;$('error').hidden=!error;
 $('plot').style.visibility=error?'hidden':'visible';$('plot').tabIndex=error?-1:0;
 if(error){$('plot').innerHTML='';rows=[];$('legend').textContent=t('Проверьте период и шаг','Check range and interval');$('note').textContent='';return}
 rows=aggregate(begin,stop,step,metrics);
 $('status').textContent=statusText();
 $('retry').textContent=t('Обновить','Retry');
 $('retry').hidden=loadState==='ready'||loadState==='loading';
 $('note').textContent=t('Плановый замер каждые 5 минут. Прирост относится ко времени замера.','Scheduled every 5 minutes. Changes are recorded at sample time.');
 const measured=rows.filter(r=>r.measured);
 $('empty').hidden=!!measured.length;
 $('plot').style.visibility=measured.length?'visible':'hidden';
 $('plot').tabIndex=measured.length?0:-1;
 if(!measured.length){
  rows=[];$('plot').innerHTML='';$('legend').innerHTML='';
  $('empty').textContent=!samples.length?t('Нет данных для графика','No data yet'):
    samples.length===1?t('Первый замер готов. График появится после следующего.','First sample saved. The chart will appear after the next one.'):
    t('За этот период нет замеров.','No samples in this range.');
  return;
 }
 const totals=metrics.map((_,i)=>measured.reduce((s,r)=>s+r.values[i],0));
 $('legend').innerHTML=metrics.map(({key,style},i)=>'<div class="item">'+icon(i,style)+'<span>'+names()[key]+'</span><b>'+fmt(totals[i])+'</b></div>').join('');
 if(measured.length<rows.length||rows.some(r=>r.delayed))$('note').textContent+=t(' Есть пропуски или задержки.',' Missing or delayed samples.');
 if(metrics.some(m=>m.key===5))$('note').textContent+=t(' Первый визит браузера считается раз за сутки по UTC.',' First visits count once per browser per UTC day.');
 pos=rows.length-1;
 $('plot').setAttribute('aria-valuemax',rows.length);
 draw();
}
const textAt=(x,y,s,anchor='middle')=>'<text x="'+x+'" y="'+y+'" text-anchor="'+anchor+'">'+s+'</text>';
function draw(){
 if(!rows.length)return;
 const plot=$('plot'),w=plot.clientWidth,h=plot.clientHeight,n=rows.length;
 const max=rows.reduce((peak,r)=>Math.max(peak,...r.values),1),unit=Math.pow(10,Math.floor(Math.log10(max/4)));
 const tick=Math.max(1,Math.ceil(max/(unit*4))*unit);
 const barIndexes=metrics.map((m,i)=>m.style===2?i:-1).filter(i=>i!==-1),bars=barIndexes.length;
 const edge=w<560?24:36,left=Math.max(edge+10,fmt(tick*4).length*7.5+12),right=w-edge,bottom=h-34;
 const dx=(right-left)/Math.max(1,n-(bars?0:1));
 const x=i=>n===1?(left+right)/2:left+dx*(i+(bars ? .5 : 0));
 const y=v=>bottom-v*(bottom-10)/(tick*4);
 geom={x,y,dx,w,h};$('tooltip').hidden=true;
 const markup=['<svg width="100%" height="100%" viewBox="0 0 '+w+' '+h+'" aria-hidden="true"><defs><linearGradient id="area" x2="0" y2="1"><stop stop-color="#fff" stop-opacity=".18"/><stop offset="1" stop-color="#fff" stop-opacity=".005"/></linearGradient></defs>'];
 for(let j=0;j<=4;j++){
  const yy=y(tick*j);
  markup.push(textAt(left-11,yy+4,fmt(tick*j),'end'),'<line x1="'+left+'" y1="'+yy+'" x2="'+right+'" y2="'+yy+'" stroke="#ffffff30" stroke-dasharray="3 5"/>');
 }
 const labels=Math.min(n,Math.max(2,Math.floor((w-30)/90)),10);
 const times=rows.some(r=>(r.time+zone)%day!==0),days=localDay(rows[n-1].time)!==localDay(rows[0].time);
 for(let j=0;j<labels;j++){
 const i=Math.round((n-1)*j/Math.max(1,labels-1)),m=rows[i].time;
 markup.push(textAt(x(i),h-(times&&days?19:7),times?clock(m):shortDay(m)));
 if(times&&days)markup.push(textAt(x(i),h-4,shortDay(m)));
 }
 const order=[...barIndexes,...metrics.map((m,i)=>m.style!==2?i:-1).filter(i=>i!==-1)];
 for(const i of order){
  const style=metrics[i].style;
  if(style===2){
   const bw=Math.min(48,dx*.77/bars);
   if(bw<1){
    const shift=(barIndexes.indexOf(i)-(bars-1)/2)*bw;
    const d=rows.map((r,j)=>'M'+(x(j)+shift).toFixed(2)+' '+bottom+'V'+y(r.values[i]).toFixed(2)).join('');
    markup.push('<path d="'+d+'" stroke="'+colors[i]+'" stroke-width="'+bw+'" opacity=".65"/>');
    continue;
   }
   rows.forEach((r,j)=>{const a=y(r.values[i]);markup.push('<rect x="'+(x(j)+(barIndexes.indexOf(i)-bars/2)*bw)+'" y="'+a+'" width="'+Math.max(.35,bw*.91)+'" height="'+(bottom-a)+'" fill="'+colors[i]+'" opacity=".65" rx="1"/>')});
   continue;
  }
  // Preserve gaps rather than drawing a fall to zero on a missed run.
  let start=0;
  while(start<n){
   if(!rows[start].measured){start++;continue}
   let j=start,path='';
   while(j<n&&rows[j].measured){
    path+=(j===start?'M':'L')+x(j).toFixed(2)+' '+y(rows[j].values[i]).toFixed(2);
    j++;
   }
   if(style===3)markup.push('<path d="'+path+'V'+bottom+'H'+x(start)+'Z" fill="url(#area)"/>');
   markup.push('<path d="'+path+'" stroke-linejoin="round" fill="none" stroke="'+colors[i]+'" stroke-width="'+(i===0?2.45:2)+'"'+patterns(i,style)+'/>' );
   if(n<=15||j===start+1)for(let k=start;k<j;k++)markup.push('<circle cx="'+x(k)+'" cy="'+y(rows[k].values[i])+'" r="3.6" stroke="'+colors[i]+'" stroke-width="1.8" fill="#080808"/>');
   start=j;
  }
 }
 plot.innerHTML=markup.join('')+'<g id="cursor"></g></svg>';
 describe(false);
}
function describe(show){
 if(!rows[pos])return;
 const plot=$('plot'),r=rows[pos],{x,y,w,h}=geom;
 const endTime=localDay(r.time)===localDay(r.end)?clock(r.end):stampLabel(r.end);
 const str=[stampLabel(r.time)+' – '+endTime+' '+zoneText(zone),...(r.measured?metrics.map((m,i)=>names()[m.key]+'  '+fmt(r.values[i])):[t('Нет замера','No sample')])].join('\n');
 plot.setAttribute('aria-valuenow',pos+1);plot.setAttribute('aria-valuetext',str);
 $('tooltip').hidden=!show;
 $('cursor').innerHTML=show?'<line x1="'+x(pos)+'" x2="'+x(pos)+'" y1="8" y2="'+(h-34)+'" stroke="#aaa" stroke-dasharray="3 4"/>'+(r.measured?r.values:[]).map((v,i)=>'<circle cx="'+x(pos)+'" cy="'+y(v)+'" r="4" fill="'+colors[i]+'" stroke="#111"/>').join(''):'';
 if(show){
 const tip=$('tooltip');tip.textContent=str;tip.style.top='0';
 tip.style.left=Math.max(0,Math.min(w-tip.offsetWidth,x(pos)+(x(pos)>w/2?-tip.offsetWidth-12:12)))+'px';
 }
}
function selectPoint(e){
 if(!rows.length)return;
 const {x,dx}=geom;
 pos=Math.min(rows.length-1,Math.max(0,Math.round((e.clientX-$('plot').getBoundingClientRect().left-x(0))/dx)));describe(true);
}
$('plot').onpointermove=selectPoint;$('plot').onpointerdown=selectPoint;
$('plot').onpointerleave=e=>{if(e.pointerType!=='touch')describe(false)};
$('plot').onblur=()=>describe(false);
$('plot').onkeydown=e=>{
 if(e.key==='Escape')describe(false);
 if(['ArrowLeft','ArrowRight','Home','End'].includes(e.key)){
  e.preventDefault();pos=e.key==='Home'?0:e.key==='End'?rows.length-1:Math.min(rows.length-1,Math.max(0,pos+(e.key==='ArrowRight'?1:-1)));describe(true)
 }
};
window.addEventListener('resize',draw);
$('interval').value='1';$('from').value=stamp(Math.max(0,limit-7*day));$('to').value=stamp(limit-1);
language();
startFetching();
