import assert from 'node:assert/strict';
import {readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {gunzipSync} from 'node:zlib';
import {performance} from 'node:perf_hooks';
import {Grid,Scene,Camera,sceneCount,normalizeScene} from '../website/glph/engine.js';
const scene=new Scene(),root=new URL('../website/glph/assets/',import.meta.url);
const floats=name=>{const b=gunzipSync(readFileSync(new URL(`${name}.bin.gz`,root)));return new Float32Array(b.buffer,b.byteOffset,b.length/4).slice();};
scene.materials=floats('materials');assert.equal(scene.materials.length,9*192*96*3);
for(const id of [-1,4,5,6,7,8,Infinity,NaN])assert.equal(normalizeScene(id),0);
for(let id=0;id<sceneCount;id++)assert.equal(normalizeScene(id),id);
const result=[];
for(const [cols,rows] of [[182,60],[247,93],[55,50]])for(let id=0;id<sceneCount;id++){
 const grid=new Grid(cols,rows),hashes=[];let minCount=Infinity,maxCount=0;
 for(const t of [0,7,31,95]){scene.frame(grid,id,t,14/24);assert.ok(grid.count>10,`empty scene ${id}`);assert.ok(grid.count<=cols*rows);let hash=0;for(let i=0;i<grid.count;i++){const v=grid.occupied[i];assert.ok(grid.glyph[v]>=33&&grid.glyph[v]<=126);assert.ok(grid.priority[v]>=0);for(let j=0;j<3;j++)assert.ok(Number.isFinite(grid.color[v*3+j]));hash=(Math.imul(hash,31)+v*grid.glyph[v])>>>0;}hashes.push(hash);minCount=Math.min(minCount,grid.count);maxCount=Math.max(maxCount,grid.count);}
 assert.ok(new Set(hashes).size>1,`stationary scene ${id}`);
 const times=[];for(let i=0;i<90;i++){const start=performance.now();scene.frame(grid,id,10+i/15,14/24);grid.pack(14,24,0);times.push(performance.now()-start);}times.sort((a,b)=>a-b);result.push({columns:cols,rows,scene:id,minGlyphs:minCount,maxGlyphs:maxCount,cpuMedianMs:+times[45].toFixed(3),cpuP95Ms:+times[85].toFixed(3)});
}
// Priority, clipping and row stamps determine every scene's occlusion.
const g=new Grid(40,30);g.begin();g.put(10,10,64,[1,0,0],10);g.put(10,10,46,[0,1,0],1);assert.equal(g.glyph[410],64);assert.equal(g.count,1);g.begin();g.put(10,10,46,[0,1,0],1);assert.equal(g.glyph[410],46);assert.equal(g.count,1);g.put(0,10,64,[1,1,1]);g.put(10,5,64,[1,1,1]);assert.equal(g.count,1);
for(const t of [0,10,60]){const c=new Camera(.35+t*.065,.52+Math.sin(t*.055)*.2);assert.ok(Math.abs(c.right.reduce((s,v,i)=>s+v*c.forward[i],0))<1e-9);}
const out=new URL('../qa/web/',import.meta.url);mkdirSync(out,{recursive:true});writeFileSync(new URL('simulation-check.json',out),JSON.stringify({date:new Date().toISOString(),runtime:process.version,note:'CPU simulation and packing only, no GPU or browser compositing',checks:result},null,2)+'\n');
console.log(JSON.stringify({passed:result.length,maximumP95Ms:Math.max(...result.map(x=>x.cpuP95Ms)),checks:result.filter(x=>x.columns===182)},null,2));
