(() => {
'use strict';
// The interactive examples only use bundled assets and sample data.
const $ = s => document.querySelector(s);
const $$ = s => Array.from(document.querySelectorAll(s));
const icon = name => '<svg aria-hidden="true"><use href="#i-'+name+'"/></svg>';
const clamp = (n,lo=0,hi=1) => Math.max(lo,Math.min(n,hi));
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const compact = matchMedia('(max-width: 700px)');
const navButton = $('.hamburger'), featureButton = $('#features');
const isMultiPage = Boolean($('.locale a'));
// 线上多页模式仅兼容历史 ?lang=zh / ?lang=en 书签跳转，绝不按浏览器语言强跳爬虫
if (isMultiPage && /^https?:$/.test(location.protocol)) {
  const langParam = new URLSearchParams(location.search).get('lang');
  const inZh = location.pathname === '/zh' || location.pathname.startsWith('/zh/');
  if (langParam === 'zh' && !inZh) {
    location.replace(`/zh${location.pathname === '/' ? '/' : location.pathname}${location.hash}`);
    return;
  } else if (langParam === 'en' && inZh) {
    const clean = location.pathname.replace(/^\/zh/, '') || '/';
    location.replace(`${clean}${location.hash}`);
    return;
  }
}
let english = document.documentElement.lang.toLowerCase().startsWith('en');
const byLang=(zh,en)=>english?en:zh;
let toastTimer,chapter=-1;
function notify(text) {
  clearTimeout(toastTimer);
  $('.toast').textContent=text;
  $('.toast').hidden=false;
  toastTimer=setTimeout(()=>$('.toast').hidden=true,2200);
}
function menu(open=false,features=false) {
  navButton.setAttribute('aria-expanded',String(open));
  $('#links').classList.toggle('open',open);
  featureButton.setAttribute('aria-expanded',String(features));
  $('#feature-list').hidden=!features;
}
navButton.onclick=()=>menu(navButton.getAttribute('aria-expanded')!=='true');
featureButton.onclick=()=>menu(false,$('#feature-list').hidden);
document.addEventListener('click',e=>{
  if(!e.target.closest('#features,.hamburger')) menu();
});
document.addEventListener('focusin',e=>{ if(!e.target.closest('header')) menu(); });
document.addEventListener('keydown',e=>{
  if(e.key==='Escape') {
    menu(); stopTour();
  }
});
function help() {
  if(location.hash==='#first-open') $('#first-open').open=true;
}
window.addEventListener('hashchange',help);
help();

function segments(selector,change) {
  const buttons=$$(selector+' button');
  function select(i,animate=true) {
    buttons.forEach((b,j)=>b.setAttribute('aria-pressed',String(j===i)));
    change(i,animate);
  }
  buttons.forEach((b,i)=>b.onclick=()=>select(i));
  return select;
}
// Show how to change examples until the visitor makes their first switch.
// The hint belongs to the button, so clicking the arrow works too.
for(const group of $$('.segments')){
  const choices=Array.from(group.querySelectorAll('button'));
  const hint=document.createElement('span');
  hint.className='switch-guide';
  hint.setAttribute('aria-hidden','true');
  hint.innerHTML=icon('hint')+icon('tap');
  choices[1].append(hint);
  group.addEventListener('click',e=>{
    if(e.target.closest('button[aria-pressed="false"]'))document.body.classList.add('has-switched');
  },true);
  group.addEventListener('keydown',e=>{
    if(!['ArrowLeft','ArrowRight'].includes(e.key)||e.altKey||e.ctrlKey||e.metaKey)return;
    e.preventDefault();
    const next=choices[(choices.indexOf(e.target)+(e.key==='ArrowRight'?1:-1)+choices.length)%choices.length];
    next.focus({preventScroll:true});
    if(next.getAttribute('aria-pressed')==='false')next.click();
  });
}
function drag(el,start,move,end) {
  el.onpointerdown=e=>{
    if(e.button!==0 || !e.isPrimary) return;
    el.setPointerCapture(e.pointerId);
    start(e);
  };
  el.onpointermove=e=>{if(el.hasPointerCapture(e.pointerId)) move(e);};
  el.onlostpointercapture=()=>end?.();
}

// The artwork stays on its natural aspect ratio. Both the still capture and
// the moving selection use this same rectangle in source image coordinates.
const wall=$('.wall'),box=$('.hero-shot'),outline=$('.crop-outline'),ink=$('.ink'),pen=$('.pen-cursor');
const carry=$('.carry'), receiver=$('.chat-photo');
const cleanShot=document.createElement('canvas');
const pinnedLong=matchMedia('(min-width:851px) and (min-height:690px) and (prefers-reduced-motion:no-preference)');
const area={x:652,y:378,w:680,h:340};
const ease=t=>t*t*(3-2*t);
const progress=(t,a,b)=>ease(clamp((t-a)/(b-a)));
const mix=(a,b,t)=>a+(b-a)*t;

// The beach plays only on screen. The still also covers slow connections,
// reduced motion, and devices that disallow muted inline playback.
const coast=$('.coastline'),shore=$('.shore-art');
let rolling=false;
function syncWater(){
  const bottom=shore.getBoundingClientRect().bottom;
  const visible=bottom>0;
  shore.style.opacity=reduced.matches?'':.18+.82*progress(bottom,0,innerHeight*.53);
  const play=visible&&!document.hidden&&!reduced.matches&&!(chapter>=0&&paused);
  if(play===rolling)return;
  rolling=play;
  if(play){
    wall.muted=true;
    wall.play().catch(()=>{rolling=false;});
  }else wall.pause();
}
wall.addEventListener('playing',()=>wall.classList.add('playing'));
wall.addEventListener('error',()=>wall.classList.remove('playing'));

// Two curved pen strokes, in the coordinate system of the finished screenshot.
function trace(ctx,amount){
  ctx.lineCap=ctx.lineJoin='round';ctx.strokeStyle='#fff';ctx.lineWidth=8;
  ctx.shadowColor='rgba(0,60,85,.44)';ctx.shadowBlur=6;ctx.shadowOffsetY=2;
  function curve(x,y,cx,cy,ex,ey,t){
    const ax=mix(x,cx,t),ay=mix(y,cy,t);
    const bx=mix(cx,ex,t),by=mix(cy,ey,t);
    const pt=[mix(ax,bx,t),mix(ay,by,t)];
    if(t>0){
      ctx.beginPath();ctx.moveTo(x,y);ctx.quadraticCurveTo(ax,ay,...pt);ctx.stroke();
    }
    return pt;
  }
  const end=curve(79,207,174,72,309,152,clamp(amount/.7));
  if(amount<=.7)return end;
  const tip=curve(280,100,300,136,311,153,clamp((amount-.7)/.15));
  return amount<=.85?tip:curve(311,153,276,144,246,159,clamp((amount-.85)/.15));
}
// Canvas pixels aren't cloned with the messages. Fill both the annotated
// attachment and the clean poster from the same frame in each view.
function fillChat(root){
  for(const dest of root.querySelectorAll('.chat-photo canvas,.chat-art canvas')){
    dest.width=area.w;dest.height=area.h;
    dest.getContext('2d').drawImage(dest.closest('.chat-photo')?carry:cleanShot,0,0);
  }
}
function capture(){
  const live=wall.readyState>=2&&wall.videoWidth&&wall.classList.contains('playing');
  const source=live?wall:coast;
  const sx=(live?wall.videoWidth:coast.naturalWidth)/wall.width;
  const sy=(live?wall.videoHeight:coast.naturalHeight)/wall.height;
  if(!sx||!sy)return;
  cleanShot.width=carry.width=area.w;cleanShot.height=carry.height=area.h;
  cleanShot.getContext('2d').drawImage(source,area.x*sx,area.y*sy,area.w*sx,area.h*sy,0,0,area.w,area.h);
  const ctx=carry.getContext('2d');
  ctx.drawImage(cleanShot,0,0);
  trace(ctx,1);
  fillChat(document);
}
if(coast.complete&&coast.naturalWidth)capture();
else coast.addEventListener('load',capture,{once:true});

let heroFrame=0,lastInk=-1,replayOnReturn=false;
function heroAt(ms){
  const drag=progress(ms,410,1390),toInk=progress(ms,1570,2090);
  const stroke=progress(ms,2100,3060),settle=progress(ms,3170,3840);
  const w=mix(0,area.w,drag),h=mix(0,area.h,drag);
  let x=mix(w,79,toInk),y=mix(h,207,toInk);
  if(ms<410){x=mix(-74,0,progress(ms,0,410));y=mix(48,0,progress(ms,0,410));}
  outline.style.opacity=progress(ms,388,504);
  outline.style.backgroundColor='rgba(255,255,255,'+(.36*(progress(ms,1360,1440)-progress(ms,1440,1680)))+')';
  outline.style.width=100*drag+'%';outline.style.height=100*drag+'%';
  if(stroke!==lastInk){
    const ctx=ink.getContext('2d');
    ctx.setTransform(2,0,0,2,0,0);ctx.clearRect(0,0,area.w,area.h);
    [x,y]=stroke>0?trace(ctx,stroke):[x,y];
    lastInk=stroke;
  }
  if(stroke===1){x=mix(246,area.w,settle);y=mix(159,area.h,settle);}
  pen.style.left=x/area.w*100+'%';pen.style.top=y/area.h*100+'%';
  pen.style.opacity=progress(ms,0,240);
  pen.style.scale=String(1-.19*(progress(ms,275,410)-progress(ms,410,575)));
}
function finishShot(){
  cancelAnimationFrame(heroFrame);heroFrame=0;
  heroAt(3900);
}
function showShot(){
  replayOnReturn=false;
  cancelAnimationFrame(heroFrame);
  if(reduced.matches||document.hidden){finishShot();return;}
  let start;
  function step(now){
    start??=now;
    heroAt(now-start);
    if(now-start<3900)heroFrame=requestAnimationFrame(step);
    else heroFrame=0;
  }
  heroAt(0);
  heroFrame=requestAnimationFrame(step);
}
compact.addEventListener('change',()=>menu());
reduced.addEventListener('change',()=>{
  stopTour();finishShot();
  if(reduced.matches){seekLong(1);cueFilm(readyAt);}
  else{autoScroll=true;autoPlay=true;if(inView)setPlay(true);}
  onScroll();
});
if(!location.hash||['#top','#demo'].includes(location.hash))showShot();else finishShot();
// Let the returning screenshot settle before starting a fresh capture.
for(const link of $$('a[href="#demo"],a[href="#top"]'))link.addEventListener('click',()=>{
  if(scrollY<innerHeight*.1)showShot();
  else replayOnReturn=true;
});
function resetCarry(){
  carry.hidden=true;receiver.style.opacity='';box.style.opacity='';
}
function handoff(){
  const enabled=(coast.naturalWidth||wall.videoWidth)&&!reduced.matches&&!articles[0].hidden&&autoScroll&&!longPosition;
  let k=1,from,to;
  if(enabled){
    from=box.getBoundingClientRect();
    to=receiver.getBoundingClientRect();
    const narrow=innerWidth<=850;
    const start=from.top-innerHeight*(narrow ? .43 : .41);
    const end=to.top-innerHeight*(narrow ? .5 : .52);
    if(end>start)k=clamp(-start/(end-start));
  }
  if(k<=0||k>=1){
    if(!carry.hidden)resetCarry();
    box.style.opacity=enabled&&k>=1?'0':'';
    return;
  }
  if(carry.hidden){
    if(heroFrame)finishShot();
    capture();
    receiver.style.opacity='0';
    carry.hidden=false;
  }
  const p=ease(k),arch=Math.sin(Math.PI*p);
  const x=mix(from.left,to.left,p)+arch*innerWidth*(innerWidth<=850 ? .015 : .075);
  const y=mix(from.top,to.top,p)-arch*innerHeight*.03;
  const w=mix(from.width,to.width,1-(1-k)**3),h=mix(from.height,to.height,1-(1-k)**3);
  Object.assign(carry.style,{
    width:w+'px',height:h+'px',transform:'translate3d('+x+'px,'+y+'px,0) rotate('+(arch*4)+'deg)',
    borderRadius:Math.round(arch*10+8*p)+'px',opacity:clamp(k*12)
  });
  box.style.opacity=1-progress(k,0,.17);
  carry.style.setProperty('--lift',arch);
}

// Scroll through a conversation or a table. The miniature uses a clone at the same width
// so wrapping, images and the highlighted viewport stay in sync on resize.
const page=$('.viewport'),strip=$('.strip'),mini=$('.mini'),seen=$('.seen'),stitch=$('.stitch');
const captureTrack=$('.capture-track'),capturePanels=$('.capture-panels');
const articles=$$('.viewport article'), readerTitle=$('.reader .mac b');
const longTitle=$('#long-title'),longNote=$('#long-note');
const heightMetric=$('#scroll .metric');
const englishStories=[
  ['Mia','A whole chat. <br>One screenshot.','Scroll through a chat. CutPro stitches the messages and photos into one image.','Full chat'],
  ['Inventory','Every row. <br>One screenshot.','Scroll from the first row to the last. Save the whole table as one image.','Full table']
];
const chineseStories=[
  ['小满','再长的对话，<br>一张截完。','框住聊天窗口，向下滚动。CutPro 会把消息和图片自动拼成一张长图。','聊天记录长截图'],
  ['设备清单','再长的表格，<br>一张截完。','从第一行滚到最后一行，整张表存在一张图里，查看时不用来回翻页。','表格长截图']
];
let article=articles[0],longPosition=0,autoScroll=true,stitchFrame,stitchLast;
let travel=0,thumbScale=1;

// Only read dimensions when the example or the window changes. During scrolling
// the mini, clipping edge and large view share the same source-pixel offset.
function measureLong(){
  const w=article.offsetWidth,h=article.offsetHeight;
  if(!w || !h)return;
  thumbScale=Math.min(strip.clientWidth/w,$('.pair').clientHeight/h);
  travel=Math.max(0,h-page.clientHeight);
  const thumbH=h*thumbScale;
  strip.style.height=thumbH+'px';
  Object.assign(mini.style,{width:w+'px',transform:'translateX(-50%) scale('+thumbScale+')'});
  seen.style.height=(h-travel)*thumbScale+'px';
  renderLong();
}
// The number is the product limit, not the height of the sample. Keep it
// readable throughout, and draw attention to it once per completed capture.
function highlightLimit(){
  if(reduced.matches||heightMetric.classList.contains('at-limit'))return;
  const target=heightMetric.getBoundingClientRect();
  if(target.bottom<0||target.top>=innerHeight)return;
  const source=strip.getBoundingClientRect();
  const dx=source.left-target.right-20;
  if(dx>72){
    const middle=heightMetric.querySelector('strong').offsetHeight/2;
    const dy=source.bottom-6-target.top-middle;
    heightMetric.style.setProperty('--center',middle+'px');
    heightMetric.style.setProperty('--run',Math.hypot(dx,dy)+'px');
    heightMetric.style.setProperty('--slope',Math.atan2(dy,dx)+'rad');
    heightMetric.classList.add('with-trail');
  }
  heightMetric.classList.add('at-limit');
}
function renderLong(){
  const dy=travel*longPosition;
  article.style.transform='translate3d(0,'+-dy+'px,0)';
  seen.style.transform='translateY('+dy*thumbScale+'px)';
  mini.style.setProperty('--tail',(travel-dy)+'px');
  const value=String(Math.round(longPosition*100));
  if(strip.getAttribute('aria-valuenow')!==value){
    strip.setAttribute('aria-valuenow',value);
    if(value==='100')highlightLimit();
    // A small reversal at the end of a trackpad gesture shouldn't replay the cue.
    else if(longPosition<.8)heightMetric.classList.remove('at-limit','with-trail');
  }
}
function scrollLink(){
  const track=captureTrack.getBoundingClientRect();
  const offset=$('header').offsetHeight-track.top;
  const distance=pinnedLong.matches?track.height-capturePanels.getBoundingClientRect().height:$('#scroll').offsetHeight*.46;
  if(pinnedLong.matches)capturePanels.style.setProperty('--held',clamp(offset,0,distance)+'px');
  if(!autoScroll || chapter>=0 || reduced.matches || $('#long-result').open)return;
  const p=clamp(offset/Math.max(1,distance));
  longPosition=clamp((p-.04)/.87);
  renderLong();
}
function pauseLong(){
  cancelAnimationFrame(stitchFrame);stitchFrame=0;stitchLast=null;
}
function tickLong(now) {
  if(stitchLast!=null)longPosition=clamp(longPosition+(now-stitchLast)/4900);
  stitchLast=now;renderLong();
  if(longPosition>=1){
    pauseLong();
  }else stitchFrame=requestAnimationFrame(tickLong);
}
function playLong(){
  pauseLong();autoScroll=false;longPosition=0;renderLong();
  stitchFrame=requestAnimationFrame(tickLong);
}
function seekLong(p){
  autoScroll=false;longPosition=clamp(p);pauseLong();renderLong();
}
function scrub(e){
  const r=strip.getBoundingClientRect();
  seekLong((e.clientY-r.top-seen.offsetHeight/2)/Math.max(1,r.height-seen.offsetHeight));
}
drag(strip,scrub,scrub);
strip.onkeydown=e=>{
  const steps={Home:0,End:1,ArrowUp:longPosition-.07,ArrowDown:longPosition+.07};
  if(e.key in steps){e.preventDefault();seekLong(steps[e.key]);}
};
function cloneStory(){
  const duplicate=article.cloneNode(true);
  duplicate.style.transform='none';
  const photo=duplicate.querySelector('.chat-photo');
  if(photo){photo.style.opacity='';fillChat(duplicate);}
  return duplicate;
}
function selectStory(i){
  articles.forEach((a,j)=>a.hidden=i!==j);
  article=articles[i];
  const duplicate=cloneStory();
  duplicate.setAttribute('aria-hidden','true');
  mini.replaceChildren(duplicate);
  [readerTitle.textContent,longTitle.innerHTML,longNote.textContent]=byLang(chineseStories,englishStories)[i];
  measureLong();
}
const longSelect=segments('#long-types',(i,animate)=>{
  selectStory(i);
  resetCarry();
  if(!animate||reduced.matches)seekLong(reduced.matches?1:0);else playLong();
});
if(reduced.matches)longPosition=1;
selectStory(0);
const resizeLong=new ResizeObserver(measureLong);
[...articles,page,stitch].forEach(el=>resizeLong.observe(el));
// View the same stitched article at full scale or fit its entire length.
const result=$('#long-result'),paper=$('.long-paper'),paperBody=$('.long-body'),fit=$('#fit-long');
function fitPaper(small){
  paper.classList.toggle('fit',small);
  fit.setAttribute('aria-pressed',String(small));
  fit.textContent=small?byLang('放大阅读','Actual size'):byLang('查看全图','Fit to view');
  const scale=Math.min(1,(paper.clientHeight-16)/Math.max(1,paperBody.scrollHeight));
  paperBody.style.transform=small?'scale('+scale+')':'';
  paper.scrollTop=0;
}
$('#open-long').onclick=()=>{
  pauseLong();
  paperBody.replaceChildren(cloneStory());
  $('#result-heading').textContent=byLang(chineseStories,englishStories)[articles.indexOf(article)][3];
  result.showModal();fitPaper(false);
};
fit.onclick=()=>fitPaper(!paper.classList.contains('fit'));
paper.onclick=()=>{if(paper.classList.contains('fit'))fitPaper(false);};
$('#close-long').onclick=()=>result.close();
result.onclick=e=>{if(e.target===result)result.close();};
new ResizeObserver(()=>{if(result.open&&paper.classList.contains('fit'))fitPaper(true);}).observe(paper);

let scheduled=false;
function onScroll(){
  if(scheduled)return;
  scheduled=true;
  requestAnimationFrame(()=>{
    scheduled=false;
    $('header').classList.toggle('scrolled',scrollY>8);
    const r=stitch.getBoundingClientRect();
    if((r.bottom<0||r.top>=innerHeight)&&chapter<0&&!autoScroll){autoScroll=true;pauseLong();}
    scrollLink();
    const read=clamp(scrollY/Math.max(1,document.documentElement.scrollHeight-innerHeight));
    $('header').style.setProperty('--reading',read);
    syncWater();
    handoff();
    if(replayOnReturn&&scrollY<innerHeight*.1)showShot();
    const top=film.getBoundingClientRect().top;
    if(!reduced.matches && top<innerHeight && top>-innerHeight){
      film.style.setProperty('--entry-scale',String(.9+.1*progress(innerHeight-top,0,.57*innerHeight)));
    }
  });
}
window.addEventListener('scroll',onScroll,{passive:true});
window.addEventListener('resize',onScroll);
onScroll();

// A single simulated desktop. Coordinates are hundredths of its width, even
// on a phone. The tab chooses a preset crop, while a manual crop is preserved.
const film=$('.movie'),pointer=$('.film-pointer');
const movie={
  bounds:$('.movie-border'),frame:$('.capture-outline'),arrow:$('.film-pointer svg'),
  content:$('.desktop-content'),window:$('.movie-window'),surface:$('.clip-surface'),shade:$('.outside'),
  size:$('.capture-outline output'),recSize:$('.rec-size'),recorder:$('.recorder'),art:$('.recorder .recorder-art'),
  ready:$$('#rec-mp4,#rec-gif,#media-pointer,#rec-start'),tabs:$$('#formats button'),
  toggle:$('#rec-toggle'),done:$('#rec-done'),close:$('#rec-close'),cursor:$('#media-pointer'),
  mark:$('.mark'),type:$('.signature strong'),waves:$('.waves')
};
// Render one out-of-focus copy for the area surrounding the crop. Clipping
// the sharp layer keeps the boundary crisp even without backdrop filters.
const blurred=movie.content.cloneNode(true);
blurred.classList.add('defocused');
blurred.setAttribute('aria-hidden','true');
movie.shade.append(blurred);
const blurredMark=blurred.querySelector('.mark'),blurredType=blurred.querySelector('.signature strong');
const selectAt=.54, releaseAt=1.18, begin=1.9, clipLength=3, end=begin+clipLength;
const iconClick=begin+.58, duration=end+.94+clipLength+.21;
// Accelerate early and ease into the target. The crop and pointer share this curve.
function pointerProgress(t,from,to){
  const p=clamp((t-from)/(to-from));
  return p*p*(4.5-5*p+1.5*p*p);
}
let format='MP4',videoPos=0,playing=false,raf,last,autoPlay=!reduced.matches,inView=false;
let includeCursor=true,lastRow=-1,areaPicked=null,drawing=null,desktop,points,stoppedAt=null;
const fade=(t,a,b,c,d)=>progress(t,a,b)-progress(t,c,d);
const update=(node,value)=>{if(node.textContent!==value)node.textContent=value;};
const clock=t=>'00:'+String(Math.floor(t)).padStart(2,'0');
const isGif=()=>format==='GIF';
// Use the actual Mac toolbar frames. Selection and playback stay local to the
// sample desktop and never request the visitor's screen or clipboard.
function recorderAt(t){
  const ready=t<begin,active=!ready&&t<end,exporting=t>=end&&t<end+.4;
  const elapsed=Math.max(0,t-begin);
  const row=ready?(includeCursor?0:1):active?(playing?2:7)+Math.floor(elapsed):exporting?12:13;
  movie.frame.classList.toggle('active',active&&playing);
  movie.frame.classList.toggle('paused',active&&!playing);
  movie.recorder.inert=!!drawing||t<releaseAt;
  movie.recorder.style.visibility=movie.recorder.inert?'hidden':'visible';
  movie.recSize.hidden=!ready||!areaPicked;
  if(lastRow===row)return;
  lastRow=row;
  movie.art.style.backgroundPosition=(format==='GIF'?100:0)+'% '+(100*row/13)+'%';
  const state=ready?byLang('准备录制','Ready'):active?
    (playing?byLang('正在录制 ','Recording '):byLang('已暂停 ','Paused '))+clock(elapsed):
    exporting?byLang('正在导出','Exporting'):byLang('已保存并复制','Saved and copied');
  movie.art.setAttribute('aria-label',format+' '+state);
  movie.ready.forEach(el=>el.hidden=!ready);
  movie.toggle.hidden=movie.done.hidden=!active;
  movie.toggle.setAttribute('aria-label',playing?byLang('暂停演示','Pause recording'):byLang('继续演示','Resume recording'));
  movie.cursor.setAttribute('aria-pressed',String(includeCursor));
  movie.close.hidden=exporting;
  $('#show-sample').hidden=$('#copy-sample').hidden=row!==13;
}
// All coordinates use 1/100 of the desktop width, including vertical ones.
// Measure only at layout changes. The same rect drives the mask and final crop.
function anchor(node,u=.5,v=.5){
  let x=node.offsetWidth*u,y=node.offsetHeight*v;
  for(let n=node;n&&n!==movie.bounds;n=n.offsetParent){x+=n.offsetLeft;y+=n.offsetTop;}
  const unit=100/(movie.bounds.clientWidth||1);
  return [unit*x,unit*y];
}
function measureFilm(){
  const unit=100/(movie.bounds.clientWidth||1);
  const w=movie.bounds.clientWidth<=500?80:100*2/3;
  const y=anchor(movie.surface,0,0)[1];
  const pixels=960/w, width=isGif()?450/pixels:w, h=isGif()?width:555/pixels;
  const target={x:(100-width)/2,y:y+(w*555/960-h)/2,w:width,h};
  desktop={height:movie.bounds.clientHeight*unit,pixels,windowBottom:anchor(movie.window,0,1)[1],
    target,barW:movie.recorder.offsetWidth*unit,barH:movie.recorder.offsetHeight*unit};
  planPath();
}
function selection(){
  if(!areaPicked)return desktop.target;
  const {x,y,w,h}=areaPicked;
  return {x,w,y:y*desktop.height,h:h*desktop.height};
}
function planPath(){
  const r=selection(),{height,barW,barH}=desktop;
  const x=clamp(r.x+(r.w-barW)/2,1,99-barW);
  const below=(areaPicked?r.y+r.h:desktop.windowBottom)+1.15;
  const y=below+barH<height-.5?below:r.y>barH+2?r.y-barH-1.15:height-barH-1;
  desktop.panel={x,y};
  const start=[x+barW*299/390,y+barH/2],stop=[x+barW*312/390,y+barH/2];
  const corner=[r.x+r.w,r.y+r.h],logo=[r.x+r.w*.54,r.y+r.h*.56];
  const aside=[r.x+r.w*.81,r.y+r.h*.74];
  // Hold still between short strokes. The last value bends the incoming path.
  points=[
    [releaseAt,...corner],[releaseAt+.24,...corner],
    [begin-.16,...start,.08],[begin+.13,...start],
    [iconClick-.12,...logo,.07],[iconClick+.16,...logo],
    [iconClick+.44,...aside,-.09],[end-.44,...aside],
    [end-.15,...stop,-.06],[duration,...stop]
  ];
}
function paintSelection(t,r,k,zoom){
  const {height,barW,barH,panel,pixels}=desktop;
  const {x,y,w,h}=r,edge=movie.frame.style;
  const selecting=!!drawing||t<releaseAt;
  const opacity=drawing?1:fade(t,selectAt,selectAt+.1,end+.25,end+.57);
  edge.left=x+'%';edge.top=y+'cqw';edge.width=w*k+'%';edge.height=h*k+'cqw';
  edge.opacity=opacity;
  edge.setProperty('--handles',t<begin?1:0);
  // A single cutout blurs the rest of the desktop without blurring the source.
  const l=x+'%',right=(x+w*k)+'%',top=y+'cqw',bottom=(y+h*k)+'cqw';
  movie.shade.style.visibility=opacity===0?'hidden':'visible';
  movie.shade.style.opacity=opacity;
  if(opacity)movie.shade.style.clipPath='polygon(0 0,0 100%,100% 100%,100% 0,0 0,'+
    l+' '+top+','+right+' '+top+','+right+' '+bottom+','+l+' '+bottom+','+l+' '+top+')';
  const label=Math.round(w*k*pixels)+' × '+Math.round(h*k*pixels);
  movie.size.hidden=!selecting||w*k<4||h*k<2;
  movie.size.classList.toggle('below',y<6);
  movie.size.style.left=Math.min(0,100-x-27)+'cqw';
  update(movie.size,label);
  if(areaPicked)update(movie.recSize,label.replaceAll(' ',''));
  const slide=progress(t,releaseAt,releaseAt+.2);
  movie.recorder.style.opacity=slide;
  movie.recorder.style.left=mix(panel.x,(100-barW)/2,zoom)+'%';
  movie.recorder.style.top=(mix(panel.y,height-barH-2.5,zoom)+(1-slide)*1.3)+'cqw';
  // Keep exactly the same pixels when the selected part expands into the result.
  const scale=mix(1,Math.min(88/w,(height-barH-10)/h,3.5),zoom);
  const dx=zoom*((100-w*scale)/2-x*scale);
  const dy=zoom*((height-barH-3-h*scale)/2-y*scale);
  const trim=areaPicked?0:.16;
  movie.content.style.clipPath=zoom?'inset('+[y,100-x-w,height-y-h,x].map(v=>Math.max(0,v+trim)*zoom+'cqw').join(' ')+' round '+zoom*1.3+'cqw)':'none';
  movie.content.style.transform=zoom?'translate('+dx+'cqw,'+dy+'cqw) scale('+scale+')':'none';
  return {dx,dy,scale};
}
function pointAt(t,k,r,view,replay){
  const selecting=t<=releaseAt;
  pointer.classList.toggle('selecting',t>selectAt-.2&&selecting);
  if(drawing||areaPicked&&t<begin){pointer.style.opacity=0;return;}
  if(selecting){
    const approach=pointerProgress(t,0,selectAt-.11);
    const arc=10*approach*(1-approach);
    movePointer(t,mix(56,r.x,approach)-arc+r.w*k,mix(desktop.height-8,r.y,approach)+r.h*k,1,[selectAt,releaseAt]);
    return;
  }
  const cursorTime=replay==null?t:begin+replay;
  const i=points.findIndex(([at])=>at>=cursorTime);
  const [from,x,y]=points[i-1],[to,u,v,bend=0]=points[i];
  const p=pointerProgress(cursorTime,from,to),arc=4*bend*p*(1-p);
  const px=mix(x,u,p)-(v-y)*arc,py=mix(y,v,p)+(u-x)*arc;
  let opacity=1-progress(cursorTime,end+.04,end+.32);
  if(!includeCursor)opacity*=1-fade(cursorTime,begin+.02,begin+.14,end-.52,end-.38);
  if(t>end+.32&&replay==null)opacity=0;
  if(replay!=null&&(!includeCursor||px<r.x||py<r.y||px>r.x+r.w||py>r.y+r.h))opacity=0;
  movePointer(cursorTime,px*view.scale+view.dx,py*view.scale+view.dy,opacity,[begin,iconClick,end]);
}
function movePointer(t,x,y,opacity,clicks){
  const distance=clicks.reduce((d,at)=>Math.abs(t-at)<Math.abs(d)?t-at:d,1);
  const press=fade(distance,-.065,0,0,.11),ring=progress(distance,0,.27);
  pointer.style.transform='translate3d('+x+'cqw,'+y+'cqw,0)';
  pointer.style.opacity=opacity;
  pointer.style.setProperty('--ring',.35+ring);
  pointer.style.setProperty('--alpha',ring>0?1-ring:0);
  movie.arrow.style.transform='scale('+(1-.22*press)+')';
}
// The source uses one deterministic three-second animation. The GIF's first
// and last frames meet, and its square crop always contains the entire icon.
function sourceFrame(seconds){
  const t=clamp(seconds/clipLength),a=t*2*Math.PI;
  const compactCrop=isGif()||(areaPicked&&areaPicked.w<desktop.target.w*.8);
  const spread=compactCrop?0:fade(t,.28,.53,.8,1);
  const bounce=(1-Math.cos(a))*0.5;
  movie.mark.style.transform='translate('+(-17.1*spread)+'cqw,'+(-2.6*bounce)+'cqw) rotate('+
    (isGif()?13*Math.sin(a):4*Math.sin(a*2))+ 'deg) scale('+(1+.14*bounce-.22*spread)+')';
  movie.type.style.opacity=spread;
  movie.type.style.transform='translateX('+(-9*(1-spread))+'cqw)';
  if(movie.shade.style.visibility!=='hidden'){
    blurredMark.style.transform=movie.mark.style.transform;
    blurredType.style.transform=movie.type.style.transform;
    blurredType.style.opacity=spread;
  }
  movie.waves.style.transform='rotate('+(28*bounce)+'deg) scale('+(1+.13*bounce)+')';
}
function videoRender(){
  const t=videoPos*duration;
  const k=drawing?1:pointerProgress(t,selectAt,releaseAt);
  const zoom=progress(t,end+.34,end+.94);
  const replayTime=t-end-.94,limit=stoppedAt??clipLength;
  const replay=replayTime<0?null:isGif()?replayTime%limit:Math.min(limit,replayTime);
  const r=selection(),view=paintSelection(t,r,k,zoom);
  recorderAt(t);
  pointAt(t,k,r,view,replay);
  sourceFrame(replay??Math.min(limit,t-begin));
}
function switchFormat(i){
  format=i===1?'GIF':'MP4';lastRow=-1;
  movie.tabs.forEach((b,j)=>b.setAttribute('aria-pressed',String(i===j)));
  film.classList.toggle('clip',isGif());
  measureFilm();
}
function showScene(i){
  videoPos=0;includeCursor=i===0;
  areaPicked=stoppedAt=null;switchFormat(i);
}
function videoTick(now){
  if(last!=null)videoPos+=(now-last)/(1000*duration);
  last=now;
  if(videoPos>=1){
    if(areaPicked||stoppedAt!=null){videoPos=1;autoPlay=false;setPlay(false);}
    else videoPos=0;
  }
  videoRender();
  if(playing)raf=requestAnimationFrame(videoTick);
}
function setPlay(yes){
  playing=yes;last=null;cancelAnimationFrame(raf);
  if(playing){
    if(videoPos>=1)videoPos=areaPicked?begin/duration:0;
    if(chapter<0)raf=requestAnimationFrame(videoTick);
  }
  film.classList.toggle('playing',playing);
  if(points)recorderAt(videoPos*duration);
}
const readyAt=releaseAt+.37;
function cueFilm(time,play=false){
  stopTour();autoPlay=play;
  videoPos=time/duration;
  setPlay(play);videoRender();
}
function chooseFormat(i){
  if(!areaPicked){
    const {target,height}=desktop;
    areaPicked={...target,y:target.y/height,h:target.h/height};
  }
  stoppedAt=null;switchFormat(i);cueFilm(readyAt);
}
movie.tabs.forEach((tab,i)=>tab.onclick=()=>{
  if(areaPicked){chooseFormat(i);return;}
  showScene(i);
  cueFilm(reduced.matches?readyAt:0,!reduced.matches);
});
movie.toggle.onclick=()=>{
  if(chapter>=0){toggleTour();return;}
  autoPlay=!playing;setPlay(autoPlay);
};
$('#rec-mp4').onclick=()=>chooseFormat(0);
$('#rec-gif').onclick=()=>chooseFormat(1);
movie.cursor.onclick=()=>{includeCursor=!includeCursor;cueFilm(readyAt);};
$('#rec-start').onclick=()=>{stoppedAt=null;cueFilm(begin+.001,true);};
movie.done.onclick=()=>{
  stoppedAt=Math.max(.05,videoPos*duration-begin);
  cueFilm(end+.001,true);
};
$('#show-sample').onclick=()=>cueFilm(end+.94,true);
$('#copy-sample').onclick=()=>notify(byLang('这是网页演示。使用 CutPro 时，录制完成后可直接粘贴文件。','In CutPro, you can paste the file as soon as recording ends.'));
movie.close.onclick=()=>{areaPicked=stoppedAt=null;measureFilm();cueFilm(0);};

// Store the region as fractions of the desktop, independent of viewport scale.
const input=$('.desk-input');
function cursorPosition(e){
  const b=input.getBoundingClientRect();
  return {x:clamp((e.clientX-b.left)/b.width)*100,y:clamp((e.clientY-b.top)/b.height)};
}
input.onpointerdown=e=>{
  if(e.button!==0||!e.isPrimary||drawing)return;
  input.setPointerCapture(e.pointerId);
  drawing={...cursorPosition(e),id:e.pointerId,previous:areaPicked,wasPlaying:playing,position:videoPos};
};
input.onpointermove=e=>{
  if(e.pointerId!==drawing?.id)return;
  const {x,y}=cursorPosition(e);
  const w=Math.abs(x-drawing.x),h=Math.abs(y-drawing.y);
  if(!drawing.moved&&w<1&&h<.015)return;
  drawing.moved=true;
  areaPicked={x:Math.min(x,drawing.x),y:Math.min(y,drawing.y),w:Math.max(.01,w),h:Math.max(.001,h)};
  cueFilm(releaseAt);
};
function dropArea(e){
  if(e.pointerId!==drawing?.id)return;
  if(e.type==='pointerup')input.onpointermove(e);
  const completed=drawing;
  drawing=null;
  if(input.hasPointerCapture(e.pointerId))input.releasePointerCapture(e.pointerId);
  if(!completed.moved){videoRender();return;}
  if(e.type!=='pointerup'||areaPicked.w<6||areaPicked.h<.06){
    areaPicked=completed.previous;
    planPath();cueFilm(completed.position*duration,completed.wasPlaying);
    return;
  }
  stoppedAt=null;
  planPath();
  cueFilm(readyAt);
}
input.onpointerup=input.onpointercancel=input.onlostpointercapture=dropArea;
function layoutFilm(){measureFilm();videoRender();}
showScene(0);if(reduced.matches)videoPos=readyAt/duration;videoRender();
new ResizeObserver(layoutFilm).observe(movie.bounds);
new IntersectionObserver(([entry])=>{
  inView=entry.intersectionRatio>=.55;
  if(chapter>=0)return;
  if(inView&&autoPlay&&!playing&&!document.hidden)setPlay(true);
  if(!inView&&playing)setPlay(false);
  if(!entry.isIntersecting&&autoPlay&&!areaPicked&&stoppedAt==null){videoPos=0;videoRender();}
},{threshold:[0,.55]}).observe(film);
// Keep the entire pinned image within reach, even on the compact layout.
const desk=$('.desk'),pin=$('.ticket'),controls=$('.pin-tools');
let zoom=1, origin, ticketRatio=1,base;
function positionPin(x,y) {
  pin.style.left=clamp(x,5,desk.clientWidth-pin.offsetWidth-5)+'px';
  pin.style.top=clamp(y,5,desk.clientHeight-pin.offsetHeight-5)+'px';
}
function resizePin(amount,reset=false){
  const x=pin.offsetLeft+pin.offsetWidth/2,y=pin.offsetTop+pin.offsetHeight/2;
  if(!base)return;
  const max=Math.min(2,(desk.clientWidth-12)/(base*23),(controls.offsetTop-9)/(base*ticketRatio));
  zoom=clamp(amount,.65,max);
  pin.style.fontSize=(base*zoom)+'px';
  $('#zoom').textContent=Math.round(zoom*100)+'%';
  $('#more').disabled=zoom>=max;$('#less').disabled=zoom<=.65;
  if(reset) {
    pin.style.left='';pin.style.top='';
  } else positionPin(x-pin.offsetWidth/2,y-pin.offsetHeight/2);
}
function alpha(value){
  pin.style.opacity=value;
  $('#opacity').setAttribute('aria-pressed',String(value<1));
  $('#opacity').textContent=value>=1?byLang('半透明','Fade'):byLang('恢复','Restore');
}
function resetTicket(){
  pin.style.fontSize='';
  base=parseFloat(getComputedStyle(pin).fontSize);
  ticketRatio=pin.offsetHeight/base;
  resizePin(1,true);alpha(1);
}
new ResizeObserver(resetTicket).observe(desk);
resetTicket();
$('#more').onclick=()=>resizePin(zoom+.15);
$('#less').onclick=()=>resizePin(zoom-.15);
$('#opacity').onclick=()=>alpha(Number(pin.style.opacity)<1?1:.58);
$('#restore').onclick=resetTicket;
drag(pin,e=>{
  origin=[e.clientX-pin.offsetLeft,e.clientY-pin.offsetTop];
},e=>positionPin(e.clientX-origin[0],e.clientY-origin[1]));
pin.onkeydown=e=>{
  const d={ArrowLeft:[-1,0],ArrowRight:[1,0],ArrowUp:[0,-1],ArrowDown:[0,1]}[e.key];
  if(!d)return;
  e.preventDefault();positionPin(pin.offsetLeft+d[0]*10,pin.offsetTop+d[1]*10);
};
pin.onwheel=e=>{
  if(e.ctrlKey||!e.deltaY||!e.altKey)return;
  e.preventDefault();alpha(clamp(+pin.style.opacity-Math.sign(e.deltaY)*.08,.3,1));
};

// The secondary pin demo is available from the menu, footer and old #pin links.
const pinDialog=$('#pin');
function openPin(){
  if(pinDialog.open)return;
  menu();
  pinDialog.showModal();
  resetTicket();
}
$$('a[href="#pin"]').forEach(link=>link.onclick=e=>{
  if(e.metaKey||e.ctrlKey||e.shiftKey||e.altKey)return;
  e.preventDefault();
  openPin();
});
$('#close-pin').onclick=()=>pinDialog.close();
pinDialog.onclick=e=>{if(e.target===pinDialog)pinDialog.close();};
function pinHash(){if(location.hash==='#pin')openPin();}
window.addEventListener('hashchange',pinHash);
pinHash();

// Local examples only. Copy is an explicit action, including during the tour.
async function copyExample(text,success,field){
  if(!text.trim()){notify(byLang('没有可复制的文字','Nothing to copy'));return;}
  try{await navigator.clipboard.writeText(text);notify(success);}
  catch{
    if(field){field.focus();field.select();notify(byLang('已选中文字，可手动复制','Text selected. Use your copy shortcut.'));}
    else notify(byLang('浏览器未允许复制，请选中文字手动复制','Clipboard access is off. Select the text and copy it manually.'));
  }
}
const stage=$('.ocr-stage'),editor=$('.extracted'),address=$('.extracted textarea');
const scanButton=$('#scan'),lines=$('.source-lines'),join=$('#join');
const englishSamples=['Aug 16 · 7:30 PM\nWest Bank, Hall 3',
  'When the needle dropped,\nthe rain found the beat.\nBy side B, it was quiet.'];
const chineseSamples=['8 月 16 日 19:30\n西岸仓库 · 3 号厅','唱针落下的那一刻，窗外的雨\n也有了节拍。等到一面唱片放完，\n我才发现，雨早就停了。'];
let savedLines=null;
function countText(){
  $('#letter-count').textContent=address.value.replace(/\s/g,'').length+byLang(' 字',' chars');
  join.disabled=!address.value.trim()&&savedLines===null;
}
function editText(){
  savedLines=null;
  join.textContent=byLang('合并换行','Join lines');
  countText();
}
function scan(animate=true){
  editor.hidden=false;
  $('.reopen').hidden=true;
  scanButton.setAttribute('aria-label',byLang('重新演示框选提字','Replay text recognition'));
  address.value=lines.textContent;
  editText();
  stage.classList.remove('scanning');
  if(animate&&!reduced.matches){
    void stage.offsetWidth;
    stage.classList.add('scanning');
  }
}
const chooseText=segments('#ocr-modes',(i,animate)=>{
  stage.classList.toggle('book',i===1);
  $('.poster-art').hidden=i!==0;
  $('.book-art').hidden=i!==1;
  lines.textContent=byLang(chineseSamples,englishSamples)[i];
  scan(animate);
});
chooseText(0,false);
scanButton.onclick=()=>scan();
$('#close-ocr').onclick=()=>{
  editor.hidden=true;
  $('.reopen').hidden=false;
  scanButton.setAttribute('aria-label',byLang('提取文字','Extract text'));
  scanButton.focus({preventScroll:true});
};
address.oninput=editText;
function mergeLines(value){
  return value.trim().split(/\n+/).map(s=>s.trim()).filter(Boolean)
    .reduce((a,b)=>a+(/[0-9]$/.test(a)||(/[a-z,.!?]$/i.test(a)&&/^[a-z]/i.test(b))?' ':'')+b,'');
}
join.onclick=()=>{
  if(savedLines!==null){address.value=savedLines;editText();return;}
  savedLines=address.value;
  address.value=mergeLines(address.value);
  join.textContent=byLang('恢复分行','Undo join');
  countText();
};
$('#copy-text').onclick=()=>copyExample(address.value.trim(),byLang('已复制全部文字','Text copied'),address);

// Use the same image and positions in each language. The temporary original
// disappears after the wipe, leaving just the translated text selectable.
const ticketText={
  en:['Sunset\nSessions','Aug 16  ·  West Bank, Hall 3','Doors at 7 PM · Show at 7:30 PM','Advance ticket','At the door'],
  zh:['落日听歌会','8 月 16 日  ·  西岸仓库 3 号厅','19:00 入场 · 19:30 开演','预售票','现场票'],
  ja:['夕暮れの音楽会','8月16日  ·  西岸倉庫 3号ホール','19:00 開場 · 19:30 開演','前売券','当日券'],
  ko:['노을 음악회','8월 16일  ·  서안 창고 3홀','19:00 입장 · 19:30 공연 시작','예매권','현장 구매']
};
const ask=$('.ask'),gig=$('.gig-page'),language=$('#language'),compare=$('#compare');
const fields=Array.from(gig.querySelectorAll('.gig-cover b,.gig-cover span,.gig-info span'));
const translationTools=$('.translate-tools'),chat=$('.answer'),answer=$('.exchange p');
const aiNote=$('#ai-note'),translationNote='译文就在原文的位置。随时切回原文对照，也能直接选中译文复制。';
let customTarget=false;
language.value = english ? 'en' : 'zh';
const targetLanguage=()=>language.value==='auto'?byLang('zh','en'):language.value;
const sourceLanguage=()=>targetLanguage()==='en'?'zh':'en';
function showTicket(lang,animate=false){
  $('.gig .original')?.remove();
  const before=animate&&!reduced.matches&&gig.lang!==lang?gig.cloneNode(true):null;
  gig.lang=lang;
  fields.forEach((item,i)=>item.textContent=ticketText[lang][i]);
  if(before){
    before.setAttribute('aria-hidden','true');
    before.classList.add('original');
    before.onanimationend=()=>before.remove();
    gig.after(before);
  }
}
function compareTicket(original,animate=false){
  compare.setAttribute('aria-pressed',String(original));
  $('#compare span').textContent=original?byLang('返回译文','Translation'):byLang('对比原文','Original');
  showTicket(original?sourceLanguage():targetLanguage(),animate);
}
function translateTicket(animate){
  if(animate)showTicket(sourceLanguage());
  compareTicket(false,animate);
}
language.onchange=()=>{customTarget=true;compareTicket(false,true);};
compare.onclick=()=>compareTicket(compare.getAttribute('aria-pressed')!=='true');
$('#copy-translation').onclick=()=>{
  const [title,venue,time,advance,door]=ticketText[targetLanguage()];
  copyExample([title,venue,time,advance+' ¥180',door+' ¥220'].join('\n'),byLang('已复制译文','Translation copied'));
};

const englishDialogue=[
  ['How much would two of us save?', 'You’d save ¥80 in total.\nEach advance ticket costs ¥40 less.', 'How much for two?'],
  ['What’s the total for two tickets?', 'Two advance tickets cost ¥360.\nAt the door, you’d pay ¥440.', 'When do doors open?'],
  ['How early can we get in?', 'Doors open at 7 PM.\nThat’s 30 minutes before the show.', 'Check savings again']
];
const chineseDialogue=[
  ['两个人提前买票，能省多少？','两个人一共省 80 元。\n预售票 180 元，比现场票便宜 40 元。','追问「两张多少钱？」'],
  ['那两张预售票一共多少钱？','两张一共 360 元。\n如果到现场买，两张就要 440 元。','追问「几点能入场？」'],
  ['演出前多久能入场？','可以提前半小时。\n19:00 入场，演出从 19:30 开始。','再问一次票价']
];
let aiTask,questionIndex=0;
function askQuestion(i,delay=0,animate=true){
  clearInterval(aiTask);
  questionIndex=i;
  ask.classList.toggle('time-focus',i===2);
  const [question,reply,follow]=byLang(chineseDialogue,englishDialogue)[i];
  $('.question').textContent=question;
  $('#follow-up').textContent=follow;
  $('#copy-answer').disabled=false;
  answer.textContent=reply;
  if(!animate||reduced.matches)return;
  const interval=english?19:35;
  let n=-Math.ceil(delay/interval);
  answer.textContent=byLang('正在看图分析…','Reading the image…');
  $('#copy-answer').disabled=true;
  aiTask=setInterval(()=>{
    if(chapter>=0&&paused)return;
    n++;
    if(n<1)return;
    answer.textContent=reply.slice(0,n);
    if(n>=reply.length){clearInterval(aiTask);$('#copy-answer').disabled=false;}
  },interval);
}
$('#follow-up').onclick=()=>askQuestion((questionIndex+1)%chineseDialogue.length);
$('#copy-answer').onclick=()=>copyExample(answer.textContent,byLang('已复制回答','Answer copied'));
function describeAI(asking){
  aiNote.textContent=asking?
    byLang('圈出票价，问 AI 两人能省多少。还可以接着问几点入场。','Circle the prices to see how much you’d save by booking early. Ask when doors open, too.'):
    byLang(translationNote,'Translate text in place. Compare it with the original or copy the translation.');
}
const selectAI=segments('#ai-modes',(i,animate)=>{
  clearInterval(aiTask);
  const asking=i===1;
  ask.classList.toggle('asking',asking);
  translationTools.hidden=asking;
  chat.hidden=!asking;
  describeAI(asking);
  if(asking){
    compareTicket(false);
    askQuestion(0,950);
  }else translateTicket(animate);
});
$('#close-ai').onclick=()=>{
  selectAI(0,false);
  $('#ai-modes button').focus({preventScroll:true});
};
selectAI(0,false);
if(!reduced.matches){
  const enter=new IntersectionObserver(entries=>{
    for(const entry of entries)if(entry.isIntersecting){
      enter.unobserve(entry.target);
      entry.target.classList.add('reveal');
    }
  },{threshold:.14});
  $$('.copy,.stage,.app-fan,.download h2').forEach(el=>enter.observe(el));
  // Start when enough of each example is on screen to see the action.
  const demonstrate=new IntersectionObserver(entries=>{
    for(const entry of entries)if(entry.intersectionRatio>=.58){
      const el=entry.target;
      demonstrate.unobserve(el);
      if(chapter>=0)continue;
      if(el===stage)scan();
      if(el===ask)translateTicket(true);
    }
  },{threshold:.58});
  for(const el of [stage,ask]){
    demonstrate.observe(el);
    const cancel=()=>demonstrate.unobserve(el);
    el.closest('.feature').addEventListener('pointerdown',cancel,{once:true});
    el.closest('.feature').addEventListener('focusin',cancel,{once:true});
  }
}

// One clock controls the guided tour, including both recording examples.
// User interaction cancels the tour without resetting the example being used.
const panel=$('.tour-control'),pauseButton=$('#tour-pause');
let tourFrame=0,elapsed=0,previousTime=null,paused=false,lead=0,started=false,cueIndex=0;
let held=[],handoffStart=0;
function prepareFilm(i){
  showScene(i);
  setPlay(true);
  videoRender();
}
function guideFilm(ms){
  // End the guided excerpt on its last frame, before the player rewinds.
  videoPos=clamp(Math.min(ms,chapters[chapter].ms-1)/(duration*1000));
  videoRender();
}
const chapters=[
  {id:'demo',title:['截图标注','Annotate'],ms:4450,
    render:t=>heroAt(reduced.matches?3900:t)},
  {id:'scroll',title:['滚动长截图','Scrolling capture'],ms:6000,
    start:()=>{autoScroll=false;},
    render:t=>{
      longPosition=reduced.matches?1:progress(t,100,4640);
      renderLong();
    }},
  {id:'video',title:['录制视频 · MP4','Record MP4'],ms:duration*1000,start:()=>prepareFilm(0),render:guideFilm},
  {id:'video',title:['录制动图 · GIF','Record GIF'],ms:duration*1000,start:()=>prepareFilm(1),render:guideFilm},
  {id:'ocr',title:['离线文字识别','Offline OCR'],ms:6200,start:()=>chooseText(0),
    cues:[[2300,()=>chooseText(1)],[4200,()=>$('#join').click()]]},
  {id:'ai',title:['截图翻译 · 问 AI','Translate and ask AI'],ms:8900,
    start:()=>{customTarget=false;language.value=byLang('zh','en');selectAI(0,false);compareTicket(true);},
    cues:[[1050,()=>compareTicket(false,true)],[3380,()=>selectAI(1)],[6600,()=>askQuestion(1)]]},
  {id:'download',title:['免费下载','Download'],ms:2100}
];
function tourTick(now){
  const step=chapters[chapter];
  if(!step||paused)return;
  if(previousTime!==null)elapsed+=now-previousTime;
  previousTime=now;
  const t=elapsed-lead;
  // Give the screenshot time to travel before the article starts scrolling.
  if(step.id==='scroll'&&lead&&!started){
    const goal=scrollY+captureTrack.getBoundingClientRect().top-$('header').offsetHeight;
    window.scrollTo({top:mix(handoffStart,goal,progress(elapsed,0,lead)),behavior:'instant'});
    handoff();
  }
  if(t>=0){
    if(!started){started=true;step.start?.();}
    step.render?.(t);
    while(step.cues?.[cueIndex]?.[0]<=t)step.cues[cueIndex++][1]();
    panel.style.setProperty('--played',clamp(t/step.ms));
    if(t>=step.ms){next();return;}
  }
  tourFrame=requestAnimationFrame(tourTick);
}
function pauseIcon(){
  pauseButton.setAttribute('aria-label',paused?byLang('继续自动演示','Resume tour'):byLang('暂停自动演示','Pause tour'));
  pauseButton.innerHTML=icon(paused?'play':'pause');
}
function releaseAnimations(){
  held.forEach(animation=>animation.play());
  held=[];
}
function toggleTour(){
  if(chapter<0)return;
  paused=!paused;syncWater();
  pauseIcon();
  const step=chapters[chapter];
  if(started&&step.id==='video')setPlay(!paused);
  if(paused){
    cancelAnimationFrame(tourFrame);
    const section=document.getElementById(step.id);
    held=(section.getAnimations?.({subtree:true})||[]).filter(a=>a.playState==='running');
    held.forEach(a=>a.pause());
  }else{
    releaseAnimations();
    previousTime=null;
    tourFrame=requestAnimationFrame(tourTick);
  }
}
function leaveChapter(){
  cancelAnimationFrame(tourFrame);
  releaseAnimations();
  if(chapters[chapter]?.id==='video')setPlay(false);
  if(chapters[chapter]?.id==='ocr')stage.classList.remove('scanning');
}
function stopTour(){
  if(chapter<0)return;
  const focusInside=panel.contains(document.activeElement);
  const target=document.getElementById(chapters[chapter].id);
  leaveChapter();
  if(chapter===0)finishShot();
  if(chapters[chapter].id==='video')autoPlay=false;
  panel.hidden=true;
  paused=false;chapter=-1;syncWater();
  if(focusInside){
    target.tabIndex=-1;
    target.focus({preventScroll:true});
    target.removeAttribute('tabindex');
  }
}
function next(){
  if(chapter+1>=chapters.length){stopTour();return;}
  const prior=chapters[chapter]?.id;
  leaveChapter();
  const {id,title}=chapters[++chapter];
  paused=false;started=false;elapsed=cueIndex=0;previousTime=null;
  lead=reduced.matches||prior===id||chapter===0?0:680;
  panel.hidden=false;
  panel.style.setProperty('--played',0);
  pauseIcon();
  $('.tour-control span').textContent=byLang(...title);
  $('#tour-next').hidden=chapter===chapters.length-1;
  if(!chapter||$('#tour-next').hidden)pauseButton.focus({preventScroll:true});
  syncWater();
  if(id==='scroll'&&!reduced.matches){
    handoffStart=scrollY;
    lead=1650;
    finishShot();
  }else if(id!==prior){
    const block=id==='demo'||(id==='scroll'&&pinnedLong.matches)?'start':'center';
    const target=document.getElementById(id);
    target.scrollIntoView({block,behavior:reduced.matches?'instant':'smooth'});
  }
  tourFrame=requestAnimationFrame(tourTick);
}
$('#tour').onclick=()=>{
  stopTour();finishShot();pauseLong();setPlay(false);
  longSelect(0,false);autoScroll=true;
  next();
};
pauseButton.onclick=toggleTour;
$('#tour-next').onclick=next;
$('#tour-close').onclick=stopTour;
for(const eventName of ['pointerdown','wheel','keydown','touchstart']){
  document.addEventListener(eventName,e=>{
    if(chapter<0)return;
    if(e.target.closest('.tour-control,.locale')&&eventName!=='wheel')return;
    if(e.target.closest('#rec-toggle')&&chapters[chapter].id==='video')return;
    stopTour();
  },{passive:true,capture:true});
}
let resumeTour=false;
document.addEventListener('visibilitychange',()=>{
  syncWater();
  if(document.hidden){
    resumeTour=chapter>=0&&!paused;
    if(resumeTour)toggleTour();
    if(chapter<0){setPlay(false);pauseLong();finishShot();}
  }else if(resumeTour&&chapter>=0&&paused)toggleTour();
  else if(chapter<0&&inView&&autoPlay)setPlay(true);
});

// Only replace the direct text node. Icons, nested labels and the demos keep
// their original DOM nodes, focus and event handlers across language changes.
const localeButtons = isMultiPage ? [] : $$('.locale button');
const pageText = isMultiPage
  ? []
  : $$('[data-en]').filter(el=>!el.closest('.mini')).map(el=>{
      const node=Array.from(el.childNodes).find(n=>n.nodeType===Node.TEXT_NODE&&n.data.trim());
      return {node,zh:node.data,en:el.dataset.en};
    });
const attributes=[];
if (!isMultiPage) {
  for(const [key,name] of Object.entries({label:'aria-label',value:'value',content:'content',href:'href'})){
    const attr='data-en-'+key;
    for(const el of $$('['+attr+']')){
      if(!el.closest('.mini'))attributes.push({el,name,zh:el.getAttribute(name),en:el.getAttribute(attr)});
    }
  }
}
function preferredLocale(){
  const param=new URLSearchParams(location.search).get('lang');
  if(param==='en'||param==='zh')return param;
  try{return localStorage.getItem('cutpro.locale')==='en'?'en':'zh';}
  catch{return 'zh';}
}
function applyLocale(lang){
  if(english === (lang==='en'))return;
  const current=$$('#demo,#scroll,#video,#ocr,#ai,#download,#faq')
    .find(el=>el.getBoundingClientRect().bottom>innerHeight*.4);
  const priorTop=current?.getBoundingClientRect().top;
  english=lang==='en';
  document.documentElement.lang=byLang('zh-CN','en');
  localeButtons.forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.lang===lang)));
  for(const {node,zh,en} of pageText)node.data=byLang(zh,en);
  for(const {el,name,zh,en} of attributes){
    if(name==='value'&&el.value===el.defaultValue)el.value=byLang(zh,en);
    el.setAttribute(name,byLang(zh,en));
  }
  $('.toast').hidden=true;
  selectStory(articles.indexOf(article));
  lastRow=-1;
  recorderAt(videoPos*duration);
  alpha(Number(pin.style.opacity));

  // Translate the sample while preserving any text the visitor has edited.
  const sample=byLang(chineseSamples,englishSamples)[stage.classList.contains('book')?1:0];
  if(savedLines===lines.textContent){
    savedLines=sample;
    address.value=mergeLines(sample);
  }else if(savedLines===null&&address.value===lines.textContent)address.value=sample;
  lines.textContent=sample;
  join.textContent=savedLines===null?byLang('合并换行','Join lines'):byLang('恢复分行','Undo join');
  scanButton.setAttribute('aria-label',editor.hidden?byLang('提取文字','Extract text'):byLang('重新演示框选提字','Replay text recognition'));
  countText();
  if(!customTarget)language.value=lang;
  compareTicket(compare.getAttribute('aria-pressed')==='true');
  describeAI(!chat.hidden);
  if(!chat.hidden)askQuestion(questionIndex,0,false);
  if(chapter>=0){
    $('.tour-control span').textContent=byLang(...chapters[chapter].title);
    pauseIcon();
  }
  if(current&&scrollY>0){
    const shift=current.getBoundingClientRect().top-priorTop;
    if(shift)window.scrollTo({top:scrollY+shift,behavior:'instant'});
  }
  onScroll();
}
const localeLinks = $$('.locale a');
for (const link of localeLinks) {
  link.addEventListener('click', () => {
    try { localStorage.setItem('cutpro.locale', link.dataset.lang || (link.getAttribute('hreflang') === 'zh-CN' ? 'zh' : 'en')); } catch {}
  });
}
if (!isMultiPage) {
  for(const button of localeButtons)button.onclick=()=>{
    const lang=button.dataset.lang;
    applyLocale(lang);
    try{localStorage.setItem('cutpro.locale',lang);}catch{}
    // A downloaded HTML file may have an opaque origin and no history API.
    if(/^https?:$/.test(location.protocol)){
      const url=new URL(location.href);
      url.searchParams.set('lang',lang);
      history.replaceState(history.state,'',url);
    }
  };
  window.addEventListener('popstate',()=>applyLocale(preferredLocale()));
  applyLocale(preferredLocale());
} else {
  // 多页静态直出模式下，保持各互动模块与当前 <html lang> 完全同步
  compareTicket(false, false);
  describeAI(!chat.hidden);
  alpha(Number(pin.style.opacity || 1));
  join.textContent = byLang('合并换行', 'Join lines');
  scanButton.setAttribute('aria-label', editor.hidden ? byLang('提取文字', 'Extract text') : byLang('重新演示框选提字', 'Replay text recognition'));
  countText();
}
// 预埋 DMG 下载点击事件追踪（仅在配置 GA4 后生效，未配置时完全静默）
document.addEventListener('click', (e) => {
  const link = e.target.closest && e.target.closest('a[href$=".dmg"]');
  if (link && typeof window.gtag === 'function') {
    window.gtag('event', 'download_dmg', {
      link_url: link.href,
      page_path: location.pathname,
    });
  }
});
})();
