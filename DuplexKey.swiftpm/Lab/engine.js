// SPDX-License-Identifier: GPL-3.0-only
'use strict';
const rows = ['あいうえお','かきくけこ','さしすせそ','たちつてと','なにぬねの','はひふへほ','まみむめも','や「ゆ」よ','らりるれろ','゛','わをんー〜','、。？！…'];
const cycles = ['あぁ','いぃ','うぅゔ','えぇ','おぉ','やゃ','ゆゅ','よょ','つっづ','わゎ',
  ...Array.from('かきくけこさしすせそたちてと', c=>c+c.normalize('NFD')+'\u3099').map(s=>s.normalize('NFC')),
  ...Array.from('はひふへほ',c=>(c+c+'\u3099'+c+'\u309a').normalize('NFC'))];
function flick(index,x,y,radius) {
  const dir = Math.hypot(x,y)<radius ? 0 : Math.abs(x)>Math.abs(y) ? (x<0?1:3) : (y<0?2:4);
  return rows[index][dir] || rows[index][0];
}
function apply(s,c) {
  if (c==='⌫') return Array.from(s).slice(0,-1).join('');
  if (c!=='゛') return s+c;
  if (!s) return s;
  const last=s.slice(-1), group=cycles.find(g=>g.includes(last));
  return group ? s.slice(0,-1)+group[(group.indexOf(last)+1)%group.length] : s;
}
// Completed strokes may preview immediately but commit in contact order.
class Stream {
  constructor() { this.pending=[]; this.value=''; }
  begin(stroke) { this.pending.push(stroke); }
  finish(stroke,cancel=false) {
    stroke.done=true;
    if(cancel) stroke.char='';
    while(this.pending[0]?.done) this.value=apply(this.value,this.pending.shift().char);
  }
  preview() { return this.pending.reduce((s,p)=>apply(s,p.char),this.value); }
}
if(typeof module!=='undefined') module.exports={Stream,flick,apply};
