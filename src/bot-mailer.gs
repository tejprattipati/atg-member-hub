const ATG_SENDER = 'atghelperbot@umich.edu';
const ATG_OWNER = 'tprattip@umich.edu';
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
    assertSender_();
    if (body.kind === 'interest_confirmation') {
      if(body.subject!=='Thanks for your interest in ATG'||typeof body.html!=='string'||body.html.length>60000||typeof body.text!=='string'||body.text.length>20000)return out({ok:false});
      sendHelperMail_({to:body.email,subject:body.subject,body:body.text,htmlBody:body.html});
      return out({ok:true});
    }
    if (body.kind === 'attendance_notifications') return out(sendAttendanceBatch_(body.notifications));
    const email = String(body.email || '').trim().toLowerCase();
    const code = String(body.code || '');
    if (!/^[a-z0-9][a-z0-9._-]{1,31}@umich\.edu$/.test(email) || !/^\d{6}$/.test(code)) return out({ok:false});
    sendHelperMail_({to:email,subject:'Your ATG sign-in code ('+Utilities.formatDate(new Date(),'America/Detroit','M/d')+')',name:'ATG Helper Bot',body:'Your ATG member hub sign-in code is '+code+'. It expires in 10 minutes. If you did not request it, ignore this email.',htmlBody:emailHtml_(code)});
    return out({ok:true});
  } catch (_) { return out({ok:false}); }
}
function emailHtml_(code) {
  const digits = String(code).split('').map(d => '<span style="display:inline-block;width:32px;height:48px;line-height:48px;margin:0 2px;background:#e7edf3;border:1px solid #c5ced8;border-radius:10px;text-align:center;color:#0b1d33;font-family:Arial,sans-serif;font-weight:700;font-size:25px">' + d + '</span>').join('');
  return '<!doctype html><html><head><meta charset="UTF-8"></head><body style="margin:0;background:#edf1f4;padding:28px 12px;color:#0b1d33"><table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td align="center"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#fff"><tr><td style="padding:24px 38px;background:#fff;border-bottom:5px solid #0b1d33"><table role="presentation"><tr><td style="padding-right:18px"><img src="https://atgumich.com/assets/images/atg-logo.png" width="92" alt="ATG" style="display:block;width:92px;height:auto"></td><td style="border-left:1px solid #aab8c5;padding-left:18px;color:#0b1d33;font:600 11px/1.5 Arial,sans-serif;letter-spacing:2px">MEMBER<br>HUB</td></tr></table></td></tr><tr><td style="padding:40px 38px"><h1 style="margin:0 0 22px;color:#0b1d33;font-family:Georgia,Times,serif;font-size:34px;font-weight:400;line-height:1.18;letter-spacing:-0.5px">Welcome back.</h1><p style="font-family:Helvetica,Arial,sans-serif;font-size:16px;line-height:1.75;font-weight:400;color:#344b60;margin:0 0 26px">Use the code below to sign in to your ATG member hub.</p><p style="margin:0 0 13px;color:#52667c;font:600 11px Arial,sans-serif;letter-spacing:2px;text-transform:uppercase">Your sign-in code</p><div style="white-space:nowrap;margin-left:-3px">' + digits + '</div><p style="margin:26px 0 0;font-family:Helvetica,Arial,sans-serif;font-size:15px;line-height:1.7;color:#52677b">This code expires in 10 minutes. If you didn’t request it, you can ignore this email.</p></td></tr><tr><td style="background:#0b1d33;padding:22px 38px;color:#d8e1e9;font:11px Arial,sans-serif;letter-spacing:1px">UNIVERSITY OF MICHIGAN · ANN ARBOR</td></tr></table></td></tr></table></body></html>';
}
function sendAttendanceBatch_(items) {
  assertSender_();
  if (!Array.isArray(items) || items.length > 20) return {ok:false};
  const lock=LockService.getScriptLock(); if(!lock.tryLock(20000)) return {ok:false};
  const props=PropertiesService.getScriptProperties(),sent=[];let quota=false;
  try { for(const item of items) {
    if(!/^[a-f0-9-]{36}$/i.test(String(item.id||'')) || !/^[a-z0-9][a-z0-9._-]{1,31}@umich[.]edu$/i.test(String(item.email||'')) || typeof item.html!=='string' || item.html.length>60000 || typeof item.subject!=='string' || /[\r\n]/.test(item.subject)) continue;
    const key='attendance_sent_'+item.id;
    if(props.getProperty(key)){sent.push(item.id);continue;}
    try { sendHelperMail_({to:item.email,subject:item.subject,body:String(item.text||'Open your ATG member hub for this attendance update.'),htmlBody:item.html}); }
    catch(error) { if(/quota|rate.?limit|daily.?limit|too many|429/i.test(String(error))){quota=true;break;} throw error; }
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
  assertSender_();
  const existing=ScriptApp.getProjectTriggers().filter(t=>t.getHandlerFunction()==='processAttendanceNotifications');
  if(!existing.length)ScriptApp.newTrigger('processAttendanceNotifications').timeBased().everyMinutes(10).create();
  console.log('ATG Bot attendance notifications enabled.');
}
function testAttendanceNotification() {
  const secret=PropertiesService.getScriptProperties().getProperty('ATG_MAIL_BRIDGE_SECRET');
  const r=UrlFetchApp.fetch('https://ybgpdsxltzfcgiwvshjj.supabase.co/functions/v1/atg-send-code',{method:'post',contentType:'application/json',payload:JSON.stringify({kind:'attendance_tick',secret,test:true}),muteHttpExceptions:true});
  const data=JSON.parse(r.getContentText());if(r.getResponseCode()!==200||!data.ok||data.sent<1)throw new Error('Test delivery failed');console.log('Test delivered through ATG Bot.');
}

function assertSender_() {
  if (Session.getEffectiveUser().getEmail().toLowerCase() !== ATG_OWNER) throw new Error('U-M sender account required');
}
function titleCaseSubject(value){
 const small=new Set(['a','an','and','as','at','but','by','for','in','nor','of','on','or','per','the','to','via','vs']);
 let first=true;return String(value).replace(/[A-Za-z]+(?:['’][A-Za-z]+)?/g,(word,offset,text)=>{const boundary=first||/[·:—–-]\s*$/.test(text.slice(0,offset));first=false;if(!boundary&&small.has(word.toLowerCase()))return word.toLowerCase();return word===word.toUpperCase()?word:word[0].toUpperCase()+word.slice(1);});
}
function sendHelperMail_(message) {
  message={...message,subject:titleCaseSubject(message.subject)};
  assertSender_();
  if (!/^[a-z0-9][a-z0-9._-]{1,31}@umich[.]edu$/i.test(String(message.to||'')) || /[\r\n]/.test(String(message.subject||''))) throw new Error('Invalid message');
  const encode=value=>Utilities.base64Encode(String(value),Utilities.Charset.UTF_8);
  const boundary='atg_'+Utilities.getUuid();
  const mime=[
    'From: ATG Helper Bot <'+ATG_SENDER+'>',
    'Reply-To: '+ATG_SENDER,
    'To: '+message.to,
    'Subject: =?UTF-8?B?'+encode(message.subject)+'?=',
    'MIME-Version: 1.0',
    'Content-Type: multipart/alternative; boundary="'+boundary+'"','',
    '--'+boundary,'Content-Type: text/plain; charset=UTF-8','Content-Transfer-Encoding: base64','',encode(message.body||''),
    '--'+boundary,'Content-Type: text/html; charset=UTF-8','Content-Transfer-Encoding: base64','',encode(message.htmlBody||''),
    '--'+boundary+'--',''
  ].join('\r\n');
  const result=Gmail.Users.Messages.send({raw:Utilities.base64EncodeWebSafe(mime,Utilities.Charset.UTF_8).replace(/=+$/,'')},'me');
  if(!result||!result.id)throw new Error('Gmail did not confirm delivery');
  return result.id;
}
function testHelperBotSender() {
  const id=sendHelperMail_({to:ATG_OWNER,subject:'[TEST] ATG Helper Bot website sender',body:'ATG Helper Bot is ready to send website notifications from atghelperbot@umich.edu. No member records were changed.',htmlBody:'<p><strong>ATG Helper Bot</strong> is ready to send website notifications from atghelperbot@umich.edu.</p><p>No member records were changed.</p>'});
  console.log('ATG Helper Bot sender test accepted by Gmail: '+id);
}

function previewAllNotificationEmails() {
  const secret=PropertiesService.getScriptProperties().getProperty('ATG_MAIL_BRIDGE_SECRET');
  for(let batch=0;batch<3;batch++){
    const r=UrlFetchApp.fetch('https://ybgpdsxltzfcgiwvshjj.supabase.co/functions/v1/atg-send-code',{method:'post',contentType:'application/json',payload:JSON.stringify({kind:'attendance_tick',secret,preview_batch:batch}),muteHttpExceptions:true});
    const result=JSON.parse(r.getContentText());if(!result.ok)throw new Error('Preview batch failed: '+batch);console.log(JSON.stringify(result));
  }
}
