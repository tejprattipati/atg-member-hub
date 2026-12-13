const fs=require('fs'),vm=require('vm'),assert=require('assert/strict');
(async()=>{
 const code=fs.readFileSync(fs.existsSync(__dirname+'/member-client.js.base')?__dirname+'/member-client.js.base':__dirname+'/../member-client.js','utf8').replace('export function','function');
 const ctx={};vm.createContext(ctx);vm.runInContext(code,ctx);
 let result={error:null},calls=0;
 const client=ctx.createMemberClient({auth:{signInWithOtp:async()=>{calls++;return result}}});
 assert.equal(await client.requestCode(' TPRATTIP '),'tprattip@umich.edu');
 for(const error of [{status:429},{code:'over_email_send_rate_limit'},{code:'over_request_rate_limit'}]){result={error};await assert.rejects(client.requestCode('tprattip'),e=>e.code==='AUTH_RATE_LIMIT'&&e.message.includes('already received a code'));}
 result={error:{status:500}};await assert.rejects(client.requestCode('tprattip'),/Unable to send a code/);
 const before=calls;await assert.rejects(client.requestCode('bad@domain'),/uniqname/);assert.equal(calls,before);
 const html=fs.readFileSync(fs.existsSync(__dirname+'/index.html.base')?__dirname+'/index.html.base':__dirname+'/../src/index.html.base','utf8');
 const block=html.slice(html.indexOf('let googleRedirectPending=false;'),html.indexOf("$('google-signin').onclick="));
 const handler=html.match(/\$\('google-signin'\)\.onclick=async\(\)=>\{.*\};/)[0];
 const elements={login:{classList:{contains:()=>false}},'google-signin':{disabled:false},'atg-overlay-copy':{textContent:''}};
 const events={},docEvents={};let doneCount=0,timer;
 const c={$:id=>elements[id],window:{location:{origin:'https://members.atgumich.com',pathname:'/'},addEventListener:(n,f)=>events[n]=f},document:{visibilityState:'visible',addEventListener:(n,f)=>docEvents[n]=f},done:()=>doneCount++,busy:text=>elements['atg-overlay-copy'].textContent=text,status:()=>{},setTimeout:f=>{timer=f;return 1},clearTimeout:()=>{},client:{signInWithGoogle:async()=>{}}};
 vm.createContext(c);vm.runInContext(block+handler,c);
 await elements['google-signin'].onclick();assert.equal(elements['google-signin'].disabled,false);assert.equal(doneCount,1);
 elements['atg-overlay-copy'].textContent='Taking you to Michigan sign-in.';events.pageshow();assert.equal(doneCount,2);
 elements['atg-overlay-copy'].textContent='Checking your member access.';events.pageshow();assert.equal(doneCount,2);
 let resolve;c.client.signInWithGoogle=()=>new Promise(r=>resolve=r);const pending=elements['google-signin'].onclick();assert.equal(elements['google-signin'].disabled,true);events.focus();assert.equal(elements['google-signin'].disabled,false);resolve();await pending;
 console.log('PASS: valid/invalid uniqnames, rate-limit and server failures, redirect completion, back-page restore, cancellation recovery, and access-check overlay protection.');
})().catch(e=>{console.error(e);process.exit(1)});
