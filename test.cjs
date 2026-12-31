// SPDX-License-Identifier: GPL-3.0-only
const assert=require('node:assert/strict');
const {Stream,flick,apply}=require('./DuplexKey.swiftpm/Lab/engine.js');
assert.equal([[1,1],[-16,0],[0,-20],[25,0],[0,30]].map(([x,y])=>flick(1,x,y,16)).join(''),'かきくけこ');
assert.equal(apply('き','゛'),'ぎ');
assert.equal(apply('ば','゛'),'ぱ');
assert.equal(apply('きよ','゛'),'きょ');
assert.equal(apply('つ','゛'),'っ');
assert.equal(apply('','⌫'),'');
for(const order of ['012','021','102','120','201','210']){
  for(let cancel=-1;cancel<3;cancel++){
    const s=new Stream(), strokes=[...'か゛く'].map(char=>({char}));
    strokes.forEach(p=>s.begin(p));
    assert.equal(s.preview(),'がく');
    for(const i of order)s.finish(strokes[i],Number(i)===cancel);
    assert.equal(s.value,['がく','く','かく','が'][cancel+1]);
    assert.equal(s.pending.length,0);
  }
}
console.log('OK: 24 release/cancel cases, flick, modifier and delete');

// Replay pointer events without a browser. This does not test native pointer capture.
const fs=require('node:fs'), vm=require('node:vm');
function element(){
  return {children:[],classList:{add(){},remove(){},toggle(){}},append(c){this.children.push(c)},setPointerCapture(){},parentNode:{}};
}
const pads=[element(),element()], ids={radius:{value:16}};
const document={querySelectorAll:()=>pads,createElement:element,getElementById:id=>ids[id]??=element()};
const context=vm.createContext({document,window:{},performance});
for(const name of ['engine','lab'])vm.runInContext(fs.readFileSync('DuplexKey.swiftpm/Lab/'+name+'.js','utf8'),context);
const left=pads[0].children[1],right=pads[1].children[9];
const a={button:0,pointerId:1,clientX:80,clientY:60,preventDefault(){}};
const b={...a,pointerId:2};
left.onpointerdown(a); a.clientX-=30; left.onpointermove(a);
right.onpointerdown(b);right.onpointerup(b);
assert.equal(ids.pending.textContent,'ぎ');
left.onpointerup(a);
assert.equal(ids.text.textContent,'ぎ');
left.onpointerdown(a);right.onpointerdown(b);right.onpointerup(b);left.onpointercancel(a);
assert.equal(ids.text.textContent,'き');
console.log('OK: simulated overlapping pointers and cancellation');
