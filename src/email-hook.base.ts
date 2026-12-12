import { Webhook } from 'npm:standardwebhooks@1.0.0';
Deno.serve(async req => {
 if(req.method !== 'POST') return Response.json({error:'Method not allowed'},{status:405});
 try {
  const signingSecret=Deno.env.get('SEND_EMAIL_HOOK_SECRET');
  const bridgeSecret=Deno.env.get('ATG_MAIL_BRIDGE_SECRET');
  const bridgeUrl=Deno.env.get('ATG_MAIL_BRIDGE_URL');
  if(!signingSecret || !bridgeSecret || !bridgeUrl) throw new Error('Not configured');
  const payload=new Webhook(signingSecret.replace('v1,whsec_','')).verify(await req.text(),Object.fromEntries(req.headers)) as {user?:{email?:string},email_data?:{token?:string,email_action_type?:string}};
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
