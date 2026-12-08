/* Host-side protocol tests against the staged native adapter. */
const assert=require("node:assert/strict");
const fs=require("node:fs");
const vm=require("node:vm");
const timers=new Map(), listeners={}, navigations=[];
let timerId=0;
const document={
    body:{appendChild(frame){frame.parentNode=this;navigations.push(frame.src);}},
    createElement(tag){assert.equal(tag,"iframe");return {style:{},contentWindow:{set location(value){navigations.push(value);}}};},
    createEvent(){return {initEvent(name){this.name=name;}};},
    dispatchEvent(ev){(listeners[ev.name]||[]).forEach(f=>f(ev));},
    addEventListener(name,fn){(listeners[name]||(listeners[name]=[])).push(fn);}
};
const ctx={document,Date,Math,JSON,console,setTimeout(fn,delay){const i=++timerId;timers.set(i,{fn,delay});return i;},clearTimeout(i){timers.delete(i);}};
ctx.window=ctx;
vm.createContext(ctx);
vm.runInContext(fs.readFileSync(process.argv[2],"utf8"),ctx);
for(const name of ["Commander","Librarian","Unzipper","MediaRB","MediaErrorRB","MinstrelNative"]) assert.ok(ctx[name],name);
const bridge=ctx.MinstrelNative;
let ready=0;
document.addEventListener("deviceready",()=>ready++);
bridge.connect("test-token");bridge.connect("ignored-token");
assert.equal(ready,1);
let result=null;
ctx.Commander.createEvent("filesystemInfo","{}",x=>{result=x;},()=>assert.fail("Unexpected failure"));
function runTimer(){const n=timers.entries().next().value;if(n){timers.delete(n[0]);n[1].fn();}}
runTimer();
assert.ok(navigations[0].includes("test-token"));
const req=JSON.parse(bridge.drain())[0];
assert.equal(req.service,"Commander");assert.equal(req.action,"commander");
assert.equal(req.args[0].command,"filesystemInfo");
bridge.resolve(req.id,true,"ok");bridge.resolve(req.id,true,"unexpected");
assert.equal(result,"ok");assert.equal(bridge.debug().pending,0);
for(let i=0;i<70;i++)bridge.exec(null,null,"Commander","commander",[]);
assert.equal(JSON.parse(bridge.drain()).length,32);
assert.equal(JSON.parse(bridge.drain()).length,32);
assert.equal(JSON.parse(bridge.drain()).length,6);
assert.equal(JSON.parse(bridge.drain()).length,0);
let mediaStatus=null;
const player=new ctx.MediaRB("/tmp/test.m4a",null,null,s=>{mediaStatus=s;},"");
const create=JSON.parse(bridge.drain())[0];
assert.equal(create.action,"create");
assert.match(player.id,/^[a-f0-9-]+$/);
ctx.MediaRB.onStatus(player.id,ctx.MediaRB.MEDIA_DURATION,12);
ctx.MediaRB.onStatus(player.id,ctx.MediaRB.MEDIA_STATE,ctx.MediaRB.MEDIA_RUNNING);
assert.equal(player.getDuration(),12);assert.equal(mediaStatus,ctx.MediaRB.MEDIA_RUNNING);
let lifecycle=0;document.addEventListener("pause",()=>lifecycle++);
bridge.lifecycle("pause");assert.equal(lifecycle,1);
console.log("Native bridge: module exports, queue batching, callback routing, media events, lifecycle PASS");
