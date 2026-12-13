import { Webhook } from 'npm:standardwebhooks@1.0.0';
Deno.serve(async req => {
 if(req.method==='OPTIONS')return new Response('ok',{headers:atgPushCors});
 if(req.method !== 'POST') return Response.json({error:'Method not allowed'},{status:405});
 try {
  const signingSecret=Deno.env.get('SEND_EMAIL_HOOK_SECRET');
  const bridgeSecret=Deno.env.get('ATG_MAIL_BRIDGE_SECRET');
  const bridgeUrl=Deno.env.get('ATG_MAIL_BRIDGE_URL');
  if(!signingSecret || !bridgeSecret || !bridgeUrl) throw new Error('Not configured');
  const raw=await req.text();
  if(JSON.parse(raw)?.kind==='push_dispatch_self'){try{return await atgPushSelf(req,JSON.parse(raw))}catch(_){return Response.json({ok:false,error:'Push delivery unavailable. Try again.'},{status:503,headers:atgPushCors})}}
  if(JSON.parse(raw)?.kind==='attendance_tick')return await attendanceTick(req,raw);
  const payload=new Webhook(signingSecret.replace('v1,whsec_','')).verify(raw,Object.fromEntries(req.headers)) as {user?:{email?:string},email_data?:{token?:string,email_action_type?:string}};
  const email=payload.user?.email || '',code=payload.email_data?.token || '';
  if(!/^[a-z0-9][a-z0-9._-]{1,31}@umich\.edu$/i.test(email) || !/^\d{6}$/.test(code) || !['magiclink','signup'].includes(payload.email_data?.email_action_type || '')) throw new Error('Invalid request');
  const target=new URL(bridgeUrl);
  if(target.protocol!=='https:' || target.hostname!=='script.google.com') throw new Error('Invalid sender');
  const response=await fetch(target,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({secret:bridgeSecret,email,code})});
  const result=await response.json();
  if(!response.ok || result?.ok!==true) throw new Error('Delivery failed');
  return Response.json({});
 } catch (_) { return Response.json({error:{http_code:500,message:'Unable to send sign-in email'}},{status:500}); }
});

// Added to the existing ATG Bot send-email hook; all credentials remain server-side.
const esc=(v:unknown)=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]!));
function titleCaseSubject(value){
 const small=new Set(['a','an','and','as','at','but','by','for','in','nor','of','on','or','per','the','to','via','vs']);
 let first=true;return String(value).replace(/[A-Za-z]+(?:['’][A-Za-z]+)?/g,(word,offset,text)=>{const boundary=first||/[·:—–-]\s*$/.test(text.slice(0,offset));first=false;if(!boundary&&small.has(word.toLowerCase()))return word.toLowerCase();return word===word.toUpperCase()?word:word[0].toUpperCase()+word.slice(1);});
}
function attendanceMail(row:any){
 const p=row.payload||{},count=Number(p.count||0),head=row.category.includes('sector_head'),label=head?'sector-head':'membership';
 let title='Attendance update',subject='ATG attendance update',copy='';
 if(row.category==='test'&&!p.preview_vote_reminder){title='Your ATG Bot is connected.';subject='[TEST] ATG attendance email connection';copy='This confirms that attendance notifications can reach your Michigan inbox from ATG Bot. No attendance record, strike, or membership status was changed.';}
 else if(row.category==='vote_reminder'||(row.category==='test'&&p.preview_vote_reminder)){title='One day left to vote.';subject=(p.preview_vote_reminder?'[PREVIEW] ':'')+'ATG vote reminder · '+p.title;const deadline=p.closes_at?new Date(p.closes_at).toLocaleString('en-US',{timeZone:'America/Detroit',weekday:'short',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}):'tomorrow';copy='You haven’t recorded your member vote on <strong>'+esc(p.title)+(p.ticker?' ['+esc(p.ticker)+']':'')+'</strong>. Voting closes <strong>'+esc(deadline)+' Eastern</strong>. Review the deck and model, then submit your vote before the deadline.'+(p.preview_vote_reminder?' This is an example reminder for you to review; no vote is required.':'');}
 else if(row.category==='coffee_assignment'){title='Your weekly coffee chat.';subject='ATG coffee chat · '+p.partner_name;copy='You’re matched with <strong>'+esc(p.partner_name)+'</strong> for the week of '+esc(p.week_of)+'. Coordinate a time together, then both confirm that you met in the Member Hub. '+(p.due_at?'Complete your chat by <strong>'+esc(new Date(p.due_at).toLocaleDateString('en-US',{timeZone:'America/Detroit',weekday:'long',month:'long',day:'numeric'}))+'</strong>.':'');}
 else if(row.category==='coffee_notice_review'){title='Your coffee-chat notice was reviewed.';subject='ATG coffee-chat request · '+p.decision;copy='The Board '+(p.decision==='approved'?'approved':'did not approve')+' your coffee-chat scheduling notice for the week of '+esc(p.week_of)+'.';}
 else if(row.category==='calendar_change'){
  title=p.cancelled?'An ATG event was cancelled.':'Your ATG schedule changed.';subject='ATG calendar update · '+p.title;
  const format=(v:any)=>v?new Date(v).toLocaleString('en-US',{timeZone:'America/Detroit',weekday:'short',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}):'Not specified';
  copy='<strong>'+esc(p.title)+'</strong>'+ (p.scope==='following'?' — this and following events':p.scope==='all'?' — all events in the series':'')+'.<br><br>'+ (p.cancelled?'This event has been cancelled.':'<strong>Previously:</strong> '+esc(format(p.old_start))+' · '+esc(p.old_location||'Location to be announced')+'<br><strong>Updated:</strong> '+esc(format(p.starts_at))+' · '+esc(p.location||'Location to be announced'))+'<br><br>Times are Eastern. Your personal ATG calendar will reflect this change when Google Calendar refreshes its subscription.';
 }
 else if(row.category==='excuse_denied'){title='Absence request reviewed.';subject='ATG absence request · '+p.event_title;copy='Your absence request for '+esc(p.event_title)+' was not approved.';}
 else if(row.category==='attendance_warning'){const kind=p.allowance==='excused'?'excused':'unexcused',policy=p.policy||{},limit=Number(policy[kind+'_limit']||2);title='Attendance allowance update.';subject='ATG attendance allowance · '+p.semester;copy='You have used your '+limit+' '+kind+' absence allowance for '+esc(p.semester)+'. Additional '+kind+' absences earn membership strikes. Your attendance record and request history are available in the member hub.';}
 else if(row.category.endsWith('_strike')){title='Your attendance record changed.';subject='ATG '+label+' strike update · '+p.semester;copy='Your '+esc(p.semester)+' record now has <strong>'+count+' '+label+' strike'+(count===1?'':'s')+'</strong>. '+(count>=(head?2:3)?'The board will review the record before any removal decision.':'You can review the record and report an attendance correction in the member hub.');}
 else if(row.category.endsWith('_review')){title='Board review required.';subject='ATG board review · '+p.member_name;copy=esc(p.member_name)+' has reached <strong>'+count+' '+(p.category==='sector_head'?'sector-head':'membership')+' strikes</strong> in '+esc(p.semester)+'. Review the history and record the board’s decision in the Board tab.';}
 else if(row.category==='discipline_decision'){const removed=p.decision==='removed';title='Your board review is complete.';subject='ATG board decision · '+p.semester;copy='The board reviewed your '+(p.category==='sector_head'?'sector-head role':'membership')+' for '+esc(p.semester)+'. '+(removed?(p.category==='sector_head'?'Your sector-head role has been removed.':'Your ATG membership has been removed.'):(p.category==='sector_head'?'Your sector-head role has been retained.':'Your ATG membership has been retained.'));}
 else throw new Error('Unsupported notification');
 const url='https://members.atgumich.com/index.html#'+(row.category==='vote_reminder'||p.preview_vote_reminder?(p.pitch_id?'pitch/'+encodeURIComponent(p.pitch_id):'pitches-section'):row.category.startsWith('coffee_')?'coffee-chats':row.category==='calendar_change'?'calendar':row.category.endsWith('_review')?'board':'attendance-section');
 const bodyFont="font-family:'Helvetica Neue',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.75;font-weight:400;letter-spacing:0;color:#344b60;";
 const note=p.note?'<div style="margin:24px 0;padding:18px 20px;background:#f3f6f9;border-left:3px solid #9bafc2;border-radius:0 8px 8px 0;'+bodyFont+'">'+esc(p.note)+'</div>':'';
 const appealUrl=p.appeal_token&&/^[a-f0-9]{64}$/.test(p.appeal_token)?'https://members.atgumich.com/index.html#strike-appeal/'+p.appeal_token:null;
 const appeal=appealUrl?'<p style="margin:20px 0 0;font-family:Helvetica,Arial,sans-serif;font-size:14px;line-height:1.6;"><a href="'+appealUrl+'" style="color:#244b6c;text-decoration:underline;font-weight:600;text-underline-offset:3px;">Appeal strike</a></p>':'';
 const action=row.category==='vote_reminder'||p.preview_vote_reminder?'Review pitch &amp; vote':row.category.startsWith('coffee_')?'Open coffee chats':row.category.endsWith('_review')?'Review in Board':'Open Member Hub';
 const button='<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin-top:30px;border-collapse:separate;"><tr><td bgcolor="#183655" style="background-color:#183655;border:1px solid #183655;border-radius:9px;text-align:center;"><a href="'+url+'" target="_blank" style="display:block;padding:15px 24px;font-family:Helvetica,Arial,sans-serif;font-size:14px;line-height:20px;font-weight:600;letter-spacing:0.2px;text-decoration:none;color:#ffffff!important;border-radius:9px;">'+action+'</a></td></tr></table>';
 const html='<!doctype html><html><head><meta charset="UTF-8"></head><body style="margin:0;padding:28px 12px;background:#edf1f4;color:#0b1d33;-webkit-text-size-adjust:100%;"><table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td align="center"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#fff;border-radius:16px;overflow:hidden"><tr><td style="padding:26px 34px;border-bottom:4px solid #0b1d33"><table role="presentation"><tr><td style="padding-right:20px"><img src="https://atgumich.com/assets/images/atg-logo.png" width="92" alt="ATG" style="display:block;width:92px;height:auto"></td><td style="padding-left:20px;border-left:1px solid #c4ced8;font-family:Helvetica,Arial,sans-serif;font-size:11px;line-height:1.6;font-weight:600;letter-spacing:2px;color:#193b59;">MEMBER<br>HUB</td></tr></table></td></tr><tr><td style="padding:38px 34px"><p style="margin:0 0 14px;font-family:Helvetica,Arial,sans-serif;font-size:11px;line-height:1.5;font-weight:600;letter-spacing:1.5px;color:#65778a;text-transform:uppercase;">'+esc(p.semester||'APEX TRADING GROUP')+'</p><h1 style="font-family:Georgia,Times,serif;font-size:34px;font-weight:400;line-height:1.18;letter-spacing:-0.5px;color:#102b45;margin:0 0 26px;">'+title+'</h1><p style="'+bodyFont+'margin:0 0 14px;font-weight:600;color:#183655;">Hi '+esc(row.recipient_name?.split(' ')[0]||'there')+',</p><p style="'+bodyFont+'margin:0;">'+copy+'</p>'+note+button+appeal+'</td></tr><tr><td style="padding:20px 34px;background:#0b1d33;color:#d4dde6;font-family:Helvetica,Arial,sans-serif;font-size:10px;line-height:1.6;font-weight:500;letter-spacing:1px;">APEX TRADING GROUP · UNIVERSITY OF MICHIGAN</td></tr></table></td></tr></table></body></html>';
 return {id:row.id,email:row.email,subject:titleCaseSubject(subject).replace(/[\r\n]/g,' ').slice(0,180),html,text:copy.replace(/<[^>]*>/g,'')+(p.note?'\n\n'+p.note:'')+'\n\n'+url+(appealUrl?'\nAppeal strike: '+appealUrl:'')};
}
// Fixed-recipient previews use the production renderer and sender without changing member records.
function notificationPreviews(){
 const cases:any[]=[];const add=(label:string,category:string,payload:any={})=>cases.push({label,category,payload:{semester:'Winter 2027',...payload}});
 add('Sender connection','test');
 add('One day left for a member who has not voted','vote_reminder',{title:'Example Stock Pitch',ticker:'EXM',closes_at:'2027-02-04T23:30:00-05:00'});
 add('Coffee chat — freshman assignment','coffee_assignment',{partner_name:'Example Upperclassman',week_of:'2027-01-18',due_at:'2027-01-24T23:59:00-05:00'});
 add('Coffee chat — host assignment','coffee_assignment',{partner_name:'Example Freshman',week_of:'2027-01-18',due_at:'2027-01-24T23:59:00-05:00'});
 for(const decision of ['approved','denied'])add('Coffee-chat notice '+decision,'coffee_notice_review',{decision,week_of:'2027-01-18',note:'Example Board response to a scheduling conflict.'});
 for(const scope of ['one','following','all'])for(const cancelled of [false,true])add('Calendar — '+(cancelled?'cancelled':'date/location changed')+' — '+scope,'calendar_change',{title:'Example Education Session',scope,cancelled,old_start:'2027-01-21T18:30:00-05:00',starts_at:'2027-01-22T19:00:00-05:00',old_location:'B3560',location:'Example updated room'});
 add('Absence request denied','excuse_denied',{event_title:'Example General Meeting',note:'Example Board explanation. No real absence request was reviewed.'});
 add('Excused allowance used — freshman or sophomore','attendance_warning',{allowance:'excused',policy:{excused_limit:2}});
 add('Unexcused allowance used — freshman','attendance_warning',{allowance:'unexcused',policy:{unexcused_limit:2}});
 add('Unexcused allowance used — sophomore','attendance_warning',{allowance:'unexcused',policy:{unexcused_limit:3}});
 for(const count of [1,2,3])add('Membership strike '+count,'membership_strike',{count,appeal_token:'a'.repeat(64),note:'Example strike notification for design review only.'});
 for(const count of [1,2])add('Sector-head strike '+count,'sector_head_strike',{count,appeal_token:'a'.repeat(64),note:'Example sector-head strike notification for design review only.'});
 for(const category of ['membership','sector_head'])add('Board review — '+category,category+'_review',{category,count:category==='membership'?3:2,member_name:'Example Member'});
 for(const category of ['membership','sector_head'])for(const decision of ['removed','retained'])add('Board decision — '+category+' '+decision,'discipline_decision',{category,decision});
 return cases.map((c,i)=>{
  const mail=attendanceMail({id:'20261212-0001-4000-8000-'+String(i+1).padStart(12,'0'),email:'tprattip@umich.edu',recipient_name:'Tej Prattipati',category:c.category,payload:c.payload});
  // These are the unchanged production email layout and subject. No member records are written.
  mail.html=mail.html.replaceAll('https://members.atgumich.com/index.html#strike-appeal/'+'a'.repeat(64),'https://members.atgumich.com/index.html#attendance-section').replace('>Appeal strike</a>','>Appeal strike (sample)</a>');
  mail.text=mail.text.replaceAll('https://members.atgumich.com/index.html#strike-appeal/'+'a'.repeat(64),'https://members.atgumich.com/index.html#attendance-section');return mail;
 });
}

async function attendanceTick(req:Request,raw:string){
 const body=JSON.parse(raw),secret=Deno.env.get('ATG_MAIL_BRIDGE_SECRET')||'';
 if(!secret||typeof body.secret!=='string')return Response.json({ok:false},{status:403});
 const key=await crypto.subtle.importKey('raw',new TextEncoder().encode(secret),{name:'HMAC',hash:'SHA-256'},false,['sign']);
 const mac=async(s:string)=>new Uint8Array(await crypto.subtle.sign('HMAC',key,new TextEncoder().encode(s)));
 const a=await mac(body.secret),b=await mac(secret);let diff=a.length^b.length;for(let i=0;i<a.length;i++)diff|=a[i]^b[i];if(diff)return Response.json({ok:false},{status:403});
 const base=Deno.env.get('SUPABASE_URL'),service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),bridge=Deno.env.get('ATG_MAIL_BRIDGE_URL');
 if(!base||!service||!bridge)throw new Error('Notification sender is not configured');
 const rpc=async(name:string,args:any={})=>{const r=await fetch(base+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:service,Authorization:'Bearer '+service,'Content-Type':'application/json'},body:JSON.stringify(args)});if(!r.ok)throw new Error('Notification database request failed');const t=await r.text();return t?JSON.parse(t):null;};
 if(body.health)return Response.json({ok:true,sender:'ATG Bot'});
 if(body.preview_batch!==undefined){
  if(!Number.isInteger(body.preview_batch)||body.preview_batch<0||body.preview_batch>2)return Response.json({ok:false},{status:400});
  const notifications=notificationPreviews().slice(body.preview_batch*10,(body.preview_batch+1)*10);
  const url=new URL(bridge);if(url.protocol!=='https:'||url.hostname!=='script.google.com')throw new Error('Invalid mail bridge');
  const r=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({secret,kind:'attendance_notifications',notifications})});
  const result=await r.json();return Response.json({ok:r.ok&&result.ok,preview:true,total:notificationPreviews().length,batch:body.preview_batch,sent:result.sent?.length||0,quota:!!result.quota});
 }

 if(body.test)await rpc('atg_notification_test');
 const rows=await rpc('atg_notification_batch',{limit_input:10});let push:any;try{push=await deliverAtgPush(rpc)}catch(_){push={deferred:true}}if(!rows.length)return Response.json({ok:true,sent:0,queued:0,push});
 let result:any;try{const url=new URL(bridge);if(url.protocol!=='https:'||url.hostname!=='script.google.com')throw new Error('Invalid mail bridge');const r=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({secret,kind:'attendance_notifications',notifications:rows.map(attendanceMail)})});result=await r.json();if(!r.ok||!result?.ok)throw new Error('ATG Bot delivery failed');}catch(_){for(const row of rows)await rpc('atg_notification_ack',{id_input:row.id,token_input:row.claim_token,sent_input:false,error_input:'ATG Bot delivery unavailable'});throw new Error('ATG Bot delivery unavailable');}
 const sent=new Set(result.sent||[]);for(const row of rows)await rpc('atg_notification_ack',{id_input:row.id,token_input:row.claim_token,sent_input:sent.has(row.id),error_input:sent.has(row.id)?null:result.quota?'Daily sender quota reached':'Delivery deferred'});
 return Response.json({ok:true,sent:sent.size,deferred:rows.length-sent.size,push});
}

import webpush from 'npm:web-push@3.6.7';
const atgPushCors={'Access-Control-Allow-Origin':'https://members.atgumich.com','Access-Control-Allow-Headers':'authorization,x-client-info,apikey,content-type','Access-Control-Allow-Methods':'POST,OPTIONS','Vary':'Origin'};

function atgPushMessage(row:any){
 const p=row.payload||{};if(row.test)return {title:'ATG Member Hub',body:String(p.body||'Notifications are ready.'),url:'/#profile',tag:'atg-push-test'};
 if(row.category==='coffee_assignment')return {title:'Your ATG Coffee Chat',body:'You’re matched with '+String(p.partner_name||'your host')+' for the week of '+String(p.week_of||'this week')+'. Open the hub to coordinate your chat.',url:'/#coffee-chats',tag:'coffee-'+row.id};
 if(row.category==='vote_reminder')return {title:'ATG Voting Deadline',body:'You haven’t voted on '+String(p.title||'this pitch')+(p.ticker?' ['+p.ticker+']':'')+'. '+(p.closes_at?'Voting closes '+new Date(p.closes_at).toLocaleString('en-US',{timeZone:'America/Detroit',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'})+' Eastern.':'Open the pitch to vote before the deadline.'),url:p.pitch_id?'/#pitch/'+encodeURIComponent(p.pitch_id):'/#pitches-section',tag:'vote-'+String(p.poll_id||row.id)};
 if(row.category==='calendar_change')return {title:p.cancelled?'ATG Meeting Cancelled':'ATG Meeting Updated',body:String(p.title||'Your meeting')+(p.cancelled?' has been cancelled.':': '+(p.starts_at?new Date(p.starts_at).toLocaleString('en-US',{timeZone:'America/Detroit',weekday:'short',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'})+' Eastern':'Schedule changed')+(p.location?' · '+p.location:'')),url:p.event_id?'/#calendar/event/'+encodeURIComponent(p.event_id):'/#calendar',tag:'meeting-'+String(p.event_id||row.id)};
 throw new Error('Unsupported push type');
}
async function deliverAtgPush(rpc:(name:string,args?:any)=>Promise<any>,memberId:string|null=null){
 const batch=await rpc('atg_push_batch',{limit_input:30,member_input:memberId});let sent=0,deferred=0,expired=0;
 if(!batch.items?.length)return {sent,deferred,expired};if(!batch.config?.privateKey)throw new Error('Push sender is not configured');
 for(const row of batch.items){let ok=false,gone=false;try{
 const endpoint=new URL(row.subscription.endpoint);if(endpoint.protocol!=='https:'||!['web.push.apple.com','fcm.googleapis.com','updates.push.services.mozilla.com'].includes(endpoint.hostname)||endpoint.port||endpoint.username||endpoint.password)throw new Error('Unsupported push endpoint');
 const request=webpush.generateRequestDetails(row.subscription,JSON.stringify(atgPushMessage(row)),{TTL:86400,urgency:'normal',contentEncoding:'aes128gcm',vapidDetails:batch.config});
 const response=await fetch(request.endpoint,{method:'POST',headers:request.headers,body:request.body,redirect:'error',signal:AbortSignal.timeout(10000)});ok=response.status>=200&&response.status<300;gone=response.status===404||response.status===410;await response.body?.cancel();
 }catch(_){/* Delivery retries never log device endpoints or encryption keys. */}
 await rpc('atg_push_ack',{id_input:row.id,token_input:row.claim_token,sent_input:ok,expired_input:gone});if(ok)sent++;else if(gone)expired++;else deferred++;
 }return {sent,deferred,expired};
}
async function atgPushSelf(req:Request,body:any){
 const base=Deno.env.get('SUPABASE_URL'),service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),bearer=req.headers.get('Authorization');
 if(!base||!service||!bearer?.startsWith('Bearer '))return Response.json({ok:false,error:'Sign in first'},{status:401,headers:atgPushCors});
 const verify=await fetch(base+'/auth/v1/user',{headers:{apikey:service,Authorization:bearer}});if(!verify.ok)return Response.json({ok:false,error:'Sign in again to test notifications'},{status:401,headers:atgPushCors});await verify.body?.cancel();
 const r=await fetch(base+'/rest/v1/rpc/atg_push_settings',{method:'POST',headers:{apikey:service,Authorization:bearer,'Content-Type':'application/json'},body:JSON.stringify({action_input:'test',subscription_input:{endpoint:body.endpoint},preferences_input:null})});
 if(!r.ok)return Response.json({ok:false,error:'Enable notifications on this device first, or wait one minute before another test'},{status:400,headers:atgPushCors});const own=await r.json();
 const rpc=async(name:string,args:any={})=>{const res=await fetch(base+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:service,Authorization:'Bearer '+service,'Content-Type':'application/json'},body:JSON.stringify(args)});if(!res.ok)throw new Error('Push delivery request failed');const text=await res.text();return text?JSON.parse(text):null};
 const result=await deliverAtgPush(rpc,own.member_id);return Response.json({ok:result.sent>0,...result},{headers:atgPushCors});
}
