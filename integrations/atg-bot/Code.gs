function doPost(e) {
  const out = value => ContentService.createTextOutput(JSON.stringify(value)).setMimeType(ContentService.MimeType.JSON);
  try {
    const body = JSON.parse(e.postData.contents);
    const secret = PropertiesService.getScriptProperties().getProperty('ATG_MAIL_BRIDGE_SECRET');
    if (!secret || secret.length < 32 || typeof body.secret !== 'string') return out({ok:false});
    const a = Utilities.computeHmacSha256Signature(body.secret, secret);
    const b = Utilities.computeHmacSha256Signature(secret, secret);
    let diff = a.length ^ b.length;
    for (let i=0; i<Math.min(a.length,b.length); i++) diff |= a[i] ^ b[i];
    if (diff !== 0) return out({ok:false});
    if (body.kind === 'attendance_notifications') return out(sendAttendanceBatch_(body.notifications));
    const email = String(body.email || '').trim().toLowerCase();
    const code = String(body.code || '');
    if (!/^[a-z0-9][a-z0-9._-]{1,31}@umich\.edu$/.test(email) || !/^\d{6}$/.test(code)) return out({ok:false});
    MailApp.sendEmail({to:email,subject:'Your ATG sign-in code ('+Utilities.formatDate(new Date(),'America/Detroit','M/d')+')',name:'Apex Trading Group',body:'Your ATG member hub sign-in code is '+code+'. It expires in 10 minutes. If you did not request it, ignore this email.',htmlBody:emailHtml_(code)});
    return out({ok:true});
  } catch (_) { return out({ok:false}); }
}
function emailHtml_(code) {
  const digits = String(code).split('').map(d => '<span style="display:inline-block;width:38px;height:54px;line-height:54px;margin:0 3px;background:#e7edf3;border:1px solid #c5ced8;border-radius:15px;text-align:center;color:#0b1d33;font-family:Arial,sans-serif;font-weight:700;font-size:25px">' + d + '</span>').join('');
  return '<!doctype html><html><body style="margin:0;background:#edf1f4;padding:28px 12px;color:#0b1d33"><table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td align="center"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#fff"><tr><td style="padding:24px 38px;background:#fff;border-bottom:5px solid #0b1d33"><table role="presentation"><tr><td style="padding-right:18px"><img src="https://atgumich.com/assets/images/atg-logo.png" width="92" alt="ATG" style="display:block;width:92px;height:auto"></td><td style="border-left:1px solid #aab8c5;padding-left:18px;color:#0b1d33;font:600 11px/1.5 Arial,sans-serif;letter-spacing:2px">MEMBER<br>HUB</td></tr></table></td></tr><tr><td style="padding:40px 38px"><h1 style="margin:0 0 22px;color:#0b1d33;font:normal 38px/1.12 Georgia,serif">Welcome back.</h1><p style="font:16px/1.7 Arial,sans-serif;margin:0 0 26px">Use the code below to sign in to your ATG member hub.</p><p style="margin:0 0 13px;color:#52667c;font:600 11px Arial,sans-serif;letter-spacing:2px;text-transform:uppercase">Your sign-in code</p><div style="white-space:nowrap;margin-left:-3px">' + digits + '</div><p style="margin:26px 0 0;font:15px/1.7 Arial,sans-serif">This code expires in 10 minutes. If you didn’t request it, you can ignore this email.</p></td></tr><tr><td style="background:#0b1d33;padding:22px 38px;color:#d8e1e9;font:11px Arial,sans-serif;letter-spacing:1px">UNIVERSITY OF MICHIGAN · ANN ARBOR</td></tr></table></td></tr></table></body></html>';
}
function sendAttendanceBatch_(items) {
  if (Session.getEffectiveUser().getEmail().toLowerCase() !== 'atg.umich.bot@gmail.com') throw new Error('ATG Bot account required');
  if (!Array.isArray(items) || items.length > 20) return {ok:false};
  const lock=LockService.getScriptLock(); if(!lock.tryLock(20000)) return {ok:false};
  const props=PropertiesService.getScriptProperties(),sent=[];let quota=false;
  try { for(const item of items) {
    if(!/^[a-f0-9-]{36}$/i.test(String(item.id||'')) || !/^[a-z0-9][a-z0-9._-]{1,31}@umich[.]edu$/i.test(String(item.email||'')) || typeof item.html!=='string' || item.html.length>60000 || typeof item.subject!=='string' || /[\r\n]/.test(item.subject)) continue;
    const key='attendance_sent_'+item.id;
    if(props.getProperty(key)){sent.push(item.id);continue;}
    if(MailApp.getRemainingDailyQuota()<1){quota=true;break;}
    MailApp.sendEmail({to:item.email,subject:item.subject,name:'Apex Trading Group',body:String(item.text||'Open your ATG member hub for this attendance update.'),htmlBody:item.html});
    props.setProperty(key,String(Date.now()));sent.push(item.id);
  }} finally {lock.releaseLock();}
  return {ok:true,sent,quota};
}
function processAttendanceNotifications() {
  const secret=PropertiesService.getScriptProperties().getProperty('ATG_MAIL_BRIDGE_SECRET');
  if(!secret)throw new Error('Mail bridge secret missing');
  const r=UrlFetchApp.fetch('https://ybgpdsxltzfcgiwvshjj.supabase.co/functions/v1/atg-send-code',{method:'post',contentType:'application/json',payload:JSON.stringify({kind:'attendance_tick',secret}),muteHttpExceptions:true});
  const data=JSON.parse(r.getContentText());if(r.getResponseCode()!==200||!data.ok)throw new Error('Attendance notification processing failed');
  console.log(JSON.stringify({sent:data.sent||0,deferred:data.deferred||0}));
}
function installAttendanceNotifications() {
  if(Session.getEffectiveUser().getEmail().toLowerCase()!=='atg.umich.bot@gmail.com')throw new Error('ATG Bot account required');
  const existing=ScriptApp.getProjectTriggers().filter(t=>t.getHandlerFunction()==='processAttendanceNotifications');
  if(!existing.length)ScriptApp.newTrigger('processAttendanceNotifications').timeBased().everyMinutes(10).create();
  console.log('ATG Bot attendance notifications enabled.');
}
function testAttendanceNotification() {
  const secret=PropertiesService.getScriptProperties().getProperty('ATG_MAIL_BRIDGE_SECRET');
  const r=UrlFetchApp.fetch('https://ybgpdsxltzfcgiwvshjj.supabase.co/functions/v1/atg-send-code',{method:'post',contentType:'application/json',payload:JSON.stringify({kind:'attendance_tick',secret,test:true}),muteHttpExceptions:true});
  const data=JSON.parse(r.getContentText());if(r.getResponseCode()!==200||!data.ok||data.sent<1)throw new Error('Test delivery failed');console.log('Test delivered through ATG Bot.');
}
