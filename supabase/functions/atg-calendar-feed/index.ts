// Shared, dependency-free iCalendar encoder. Values are data, never raw ICS lines.
function icalText(value:unknown){return String(value??'').replace(/\\/g,'\\\\').replace(/\r\n|\n|\r/g,'\\n').replace(/;/g,'\\;').replace(/,/g,'\\,');}
function icalDate(value:string){const d=new Date(value);if(!Number.isFinite(d.getTime()))throw new Error('Invalid calendar date');return d.toISOString().replace(/[-:]/g,'').replace(/\.\d{3}Z$/,'Z');}
function foldIcal(line:string){const out:string[]=[];let chunk='',size=0;for(const c of line){const bytes=new TextEncoder().encode(c).length;if(size+bytes>75){out.push(chunk);chunk=' '+c;size=1+bytes}else{chunk+=c;size+=bytes}}out.push(chunk);return out.join('\r\n');}
function calendarHubEventUrl(id:unknown){return 'https://members.atgumich.com/index.html#calendar/event/'+encodeURIComponent(String(id));}
function calendarIcs(events:any[]){const lines=['BEGIN:VCALENDAR','VERSION:2.0','PRODID:-//Apex Trading Group//Member Calendar//EN','CALSCALE:GREGORIAN','METHOD:PUBLISH','NAME:ATG Member Calendar','X-WR-CALNAME:ATG Member Calendar','X-WR-CALDESC:Your Apex Trading Group meetings and events','X-WR-TIMEZONE:America/Detroit','REFRESH-INTERVAL;VALUE=DURATION:PT1H','X-PUBLISHED-TTL:PT1H'];for(const e of events){const eventUrl=calendarHubEventUrl(e.id),end=e.ends_at||new Date(Date.parse(e.starts_at)+3600000).toISOString();lines.push('BEGIN:VEVENT','UID:'+icalText(e.id)+'@members.atgumich.com','DTSTAMP:'+icalDate(e.updated_at||e.starts_at),'SEQUENCE:'+(Math.max(0,Number(e.revision)||0)+1),'LAST-MODIFIED:'+icalDate(e.updated_at||e.starts_at),'DTSTART:'+icalDate(e.starts_at),'DTEND:'+icalDate(end),'SUMMARY:'+icalText(e.title),'LOCATION:'+icalText(e.location),'DESCRIPTION:'+icalText([e.pitch_title?'Pitch: '+e.pitch_title+(e.ticker?' ['+(e.exchange?e.exchange+': ':'')+e.ticker+']':''):'',e.description||'','Open event details in the ATG Member Hub: '+eventUrl].filter(Boolean).join('\n')),'URL:'+eventUrl,'STATUS:'+(e.cancelled_at?'CANCELLED':'CONFIRMED'),'TRANSP:OPAQUE','END:VEVENT')}lines.push('END:VCALENDAR');return lines.map(foldIcal).join('\r\n')+'\r\n';}

Deno.serve(async(req:Request)=>{
 const headers={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'};
 if(!['GET','HEAD'].includes(req.method))return new Response('Method not allowed',{status:405,headers});
 const token=new URL(req.url).searchParams.get('token')||'';
 if(!/^[a-f0-9]{64}$/.test(token))return new Response('Calendar link unavailable',{status:404,headers});
 const base=Deno.env.get('SUPABASE_URL'),key=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
 if(!base||!key)return new Response('Calendar temporarily unavailable',{status:503,headers});
 try{const r=await fetch(base+'/rest/v1/rpc/atg_calendar_feed',{method:'POST',headers:{apikey:key,Authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify({token_input:token})});
 if(!r.ok)return new Response(r.status>=500?'Calendar temporarily unavailable':'Calendar link unavailable',{status:r.status>=500?503:404,headers});
 const data=await r.json(),ics=calendarIcs(data.events||[]);
 return new Response(req.method==='HEAD'?null:ics,{headers:{...headers,'Content-Type':'text/calendar; charset=utf-8','Content-Disposition':'inline; filename="ATG Member Calendar.ics"'}});
 }catch(_){return new Response('Calendar temporarily unavailable',{status:503,headers})}
});
