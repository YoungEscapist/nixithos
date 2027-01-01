// Fixed-width character map. Values are coordinates in CSS pixels.
function night(w,h){
 const phone=w<700, cell=phone?3.25:4, line=phone?5.5:6.5;
 const cols=Math.ceil(w/cell), rows=Math.ceil(h/line);
 const {sin,cos,hypot,abs,min,max,pow}=Math;
 let seed=127;
 const rand=()=>((seed=seed*16807%2147483647)/2147483647);
 const ink='  ..,:;iosx%X#@', write=v=>ink[Math.round(max(0,min(1,v))*(ink.length-1))];
 const star=['.', '.', '.', ':', '+', '*'];
 const px=w*(phone?.895:.835),py=phone?155:88+min(119,max(82,w*.075)),pr=phone?46:min(w*.079,88);
 const tilt=.315,sky=[];
 for(let j=0;j<rows;j++){
  const y=line*(j+.5),v=y/h;
  let str='';
  for(let i=0;i<cols;i++){
   let x=cell*(i+.5),u=x/w;
   const d=(x-px)/pr,e=(y-py)/pr,r=hypot(d,e),a=cos(tilt)*d-sin(tilt)*e,b=sin(tilt)*d+cos(tilt)*e;
   const orbit=hypot(a,b*5.15);
   const clouds=(v-.35-.18*cos(6*u+.95)-.032*cos(23*u+2*v)+.023*sin(44*u+30*v));
   const dens=.014+.13*Math.exp(-clouds*clouds*190);
   let ch=rand()<dens?star[Math.floor(pow(rand(),3)*star.length)]:' ';
   for(const [xx,yy,size] of [[.105,py+40,128],[.244,py-5,57],[.052,py-44,32],[.56,py+148,105],[.74,h*.54,75]]){
    const dd=x-xx*w,dist=abs(y-yy+.42*dd);
    if(dd>=0&&dd<size&&dist<line*.51)ch=dd<cell*1.6?'@':dd<size*.3?'=':dd<size*.65?'-':'.';
   }
   if(r<1){
    const z=Math.sqrt(1-r*r),lat=b+.12*z,light=-.87*a-.34*b+.29*z;
    const belts=.79+.08*sin(lat*27)+.09*sin(57*lat+sin(7*a))+.15*sin(lat*13+2)+rand()*.16;
    ch=write(max(0,light+.1)*belts+pow(r,12)*.29+.048);
   }
   if((r>=1||b>.165)&&orbit>1.31&&orbit<2.38){
    ch=write((orbit>1.8&&orbit<1.90?.15:orbit<1.54?.42:orbit>2.26?.38:.77)+.12*sin(orbit*47)+.25*rand());
   }
   if(v>.25){
    for(let k=0;k<4;k++){
     const off=k*.112,theta=u*7.7+k*1.96,
      ridge=.45+off+.119*sin(theta)+.036*sin(theta*2.7+.23)+.014*sin(theta*5+.82)+.006*sin(theta*13),
      depth=v-ridge,shade=.45+.35*sin(theta*1.9)+.2*cos(theta*4);
     if(depth<0)continue;
     let terrain=depth*24+.97*sin(u*29+v*35+k)+.47*sin(97*u-42*v)+.21*cos(178*u+v*45);
     const crest=Math.exp(-depth*27), glint=pow(.5+.5*cos(terrain*6.28),7);
     let value=.05+(.55*crest+.31*glint+.13*rand())*(.37+shade);
     ch=depth<.004?'+':write(value);
    }
   }
   if(v>.855){
    const q=(v-.855)/.145,coast=.045+.39*pow(q,1.9)+.054*sin(32*v)+.035*sin(v*92);
    if(abs(u-.5-.129*sin(12*q))<coast){
     const glow=.3+.65*pow(cos((u-.48)*6),8);
     ch=rand()<.09+.33*glow?'-~=:._'[Math.floor(rand()*6)]:' ';
    }
   }
   str+=ch;
  }
  sky.push(str);
 }
 return {cols,rows,cell,line,sky};
}
function landscape(w,h){
 const {cols,cell,line,sky}=night(w,h);
 return '<svg viewBox="0 0 '+w+' '+h+'" width="100%" height="100%" preserveAspectRatio="none" xmlns="http://www.w3.org/2000/svg" xml:space="preserve"><g fill="currentColor" style="font:400 '+cell/.6+'px var(--mono);white-space:pre">'+sky.map((s,i)=>'<text x="0" y="'+(i+.83)*line+'" textLength="'+cols*cell+'" lengthAdjust="spacingAndGlyphs" style="fill:currentColor;font:inherit;white-space:pre">'+s+'</text>').join('')+'</g></svg>'
}

(function(){
 const bg=document.getElementById('sky');let oldW,oldH;
 function fit(){
  const w=document.body.clientWidth,h=document.body.offsetHeight;
  if(!w||!h||w===oldW&&h===oldH)return;
  oldW=w;oldH=h;bg.innerHTML=landscape(w,h);
 }
 fit();
 if(window.ResizeObserver){
  let timer;
  new ResizeObserver(()=>{clearTimeout(timer);timer=setTimeout(fit,120)}).observe(document.body);
 }else window.addEventListener('resize',fit);
})();
