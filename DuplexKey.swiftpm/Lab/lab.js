// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const $=id=>document.getElementById(id);
const pads=[...document.querySelectorAll('.pad')], active=new Map();
let stream, start, count, overlap, deletes, travel;
function render() {
  const preview=stream.preview();
  let n=stream.value.length;
  while(n && !preview.startsWith(stream.value.slice(0,n))) n--;
  $('text').textContent=preview.slice(0,n);
  $('pending').textContent=preview.slice(n);
  const out=$('text').parentNode;
  out.scrollTop=out.scrollHeight;
  $('stats').textContent='操作 '+count+'　重なり '+overlap+'　削除 '+deletes+'　移動 '+Math.round(travel)+'px　'+(start===null?0:((performance.now()-start)/1000).toFixed(1))+'秒';
}
function reset() {
  for(const p of active.values()) restore(p);
  active.clear(); stream=new Stream(); start=null; count=overlap=deletes=travel=0;
  render();
}
function restore(p) {
  p.key.classList.remove('active'); p.key.textContent=p.label;
}
function update(p,e) {
  p.distance+=Math.hypot(e.clientX-p.lastX,e.clientY-p.lastY);
  p.lastX=e.clientX; p.lastY=e.clientY;
  if(p.index<12) p.char=flick(p.index,e.clientX-p.x,e.clientY-p.y,p.radius);
  p.key.textContent=p.index<12?p.char:p.label;
}
function finish(e,cancel) {
  const p=active.get(e.pointerId);
  if(!p) return;
  if(!cancel) {
    update(p,e); travel+=p.distance; count++;
    if(p.overlap) overlap++;
    if(p.char==='⌫') deletes++;
  }
  active.delete(e.pointerId); restore(p); stream.finish(p,cancel); render();
}
pads.forEach((pad,side)=>{
  [...rows.map(r=>r[0]),'⌫','空白','改行'].forEach((label,index)=>{
    const key=document.createElement('button');
    key.textContent=label; pad.append(key);
    key.onpointerdown=e=>{
      if(e.button!==0 || [...active.values()].some(p=>p.key===key)) return;
      e.preventDefault(); key.setPointerCapture(e.pointerId);
      if(start===null) start=performance.now();
      const p={key,index,label,side,x:e.clientX,y:e.clientY,lastX:e.clientX,lastY:e.clientY,
        distance:0,radius:Number($('radius').value),char:index===13?' ':index===14?'\n':label,
        overlap:[...active.values()].some(other=>other.side!==side)};
      active.set(e.pointerId,p); stream.begin(p); key.classList.add('active'); render();
    };
    key.onpointermove=e=>{
      const p=active.get(e.pointerId);
      if(p){ update(p,e); render(); }
    };
    key.onpointerup=e=>finish(e,false);
    key.onpointercancel=key.onlostpointercapture=e=>finish(e,true);
  });
});
$('mode').onchange=()=>{
  const mode=$('mode').selectedIndex;
  pads[0].hidden=mode===1; pads[1].hidden=mode===2;
  $('pads').classList.toggle('single',mode!==0);
  $('pads').style.justifyContent=mode===2?'flex-start':'';
};
$('width').oninput=()=>$('pads').style.setProperty('--width',$('width').value+'px');
$('reset').onclick=reset;
window.onblur=()=>{for(const id of active.keys()) finish({pointerId:id},true);};
reset();
