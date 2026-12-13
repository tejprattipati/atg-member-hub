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
