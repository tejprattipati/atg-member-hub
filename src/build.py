from pathlib import Path
import re
p=Path(__file__).parent
for name in ['index.html','member-client.js']:
 original=p/(name+'.base')
 if not original.exists():original.write_text((p/name).read_text())
s=(p/'index.html.base').read_text()
def replace(a,b):
 global s
 assert a in s,a[:100]
 s=s.replace(a,b,1)
replace('<a href="#attendance-section">Attendance</a>','<a href="#attendance-section">Attendance</a><a href="#education" id="education-nav" class="hidden">Education</a>')
replace('<section id="roles-workspace"','<section id="roles-workspace"') if False else None
replace('<div class="board-layout">',(p/'board-operations.html').read_text()+'<div class="board-layout">')
replace('<section id="board-review"','<div class="ops-board-tabs segmented" role="group" aria-label="Board workspace"><button type="button" data-ops-pane="requests" aria-pressed="true">Requests</button><button type="button" data-ops-pane="strikes" aria-pressed="false">Strikes &amp; reviews</button><button id="rosters-tab" type="button" data-ops-pane="rosters" aria-pressed="false" class="hidden">Group rosters</button><button id="roles-tab" type="button" data-ops-pane="roles" aria-pressed="false" class="hidden">Roles</button><button type="button" data-ops-pane="notifications" aria-pressed="false">Email delivery</button><button type="button" data-ops-pane="operations" aria-pressed="false">Meetings &amp; pitches</button></div><section data-ops-section="requests" id="board-review"')
replace('<section class="workspace-card board-team-tools">','<section data-ops-section="operations" class="workspace-card board-team-tools">')
replace('<div class="board-layout">','<div data-ops-section="operations" class="board-layout">')
replace('<section id="discipline-workspace"','<section data-ops-section="strikes" id="discipline-workspace"')
replace('<section id="roles-workspace"','<section data-ops-section="roles" id="roles-workspace"')
replace("document.querySelector('[data-board-review]').onclick=()=>setTimeout", "document.querySelector('[data-board-review]').onclick=()=>{setBoardPane('requests');setTimeout")
replace("),0);$('board-review-semester').onchange", "),0)};$('board-review-semester').onchange")

replace('<dialog id="photo-crop-dialog"',(p/'operations.html').read_text()+'<dialog id="photo-crop-dialog"')
# Education is part of the signed-in hub, not a public sibling.
education=re.search(r'<section id="education"[\s\S]*?</section></section>',s)
assert education
block=education.group(0);s=s.replace(block,'',1)
replace('<section id="pitches-section"',block+'<section id="pitches-section"')
replace("'board','profile','voting']","'board','profile','voting','education']")
replace("for(const id of ['pitches-section','current-members','alumni-section','board','profile','voting'])","for(const id of ['pitches-section','current-members','alumni-section','board','profile','voting','education'])")
replace("(tab==='board'&&$('board-nav').classList.contains('hidden')))","(tab==='board'&&$('board-nav').classList.contains('hidden'))||(tab==='education'&&$('education-nav').classList.contains('hidden')))")
replace('await refreshBoardMembers()}}','await refreshBoardMembers()}await initOperations(member)}')
replace("await refreshMyExcuses()}catch(e){if(sequence===attendanceLoad)","await refreshMyExcuses();if(Object.keys(opsAccess).length)await loadOwnStrikes()}catch(e){if(sequence===attendanceLoad)")
replace('</section></div><section id="excuse-section"','<section class="workspace-card ops-member-strikes"><h3>Your strike history</h3><div id="my-strike-history"></div></section></section></div><section id="excuse-section"')
replace('</style></head>','\n'+(p/'operations.css').read_text()+'\n</style></head>')
replace('</script></body>','\n'+(p/'operations.js').read_text()+'\n</script></body>')

# Calendar and dedicated pitch pages use the same protected hub and APIs.
s=re.sub(r'<section id="calendar" class="panel">[\s\S]*?</section>',(p/'calendar.html').read_text(),s,count=1)
s=s.replace('<dialog id="photo-crop-dialog"',(p/'calendar-dialogs.html').read_text()+'<dialog id="photo-crop-dialog"',1)
s=s.replace('<section id="pitches-section"','<section id="pitch-detail" class="pitch-detail-page"><a id="pitch-detail-back" href="#pitches-section">← Pitch Teams</a><div id="pitch-detail-content"></div></section><section id="pitches-section"',1)
s=s.replace("let tab=location.hash.slice(1);", "let tab=location.hash.startsWith('#pitch/')?'pitch-detail':location.hash.slice(1);document.body.dataset.hubView=tab;")
s=s.replace("'board','profile','voting','education']", "'board','profile','voting','education','pitch-detail']")
s=s.replace("a.getAttribute('href')==='#'+tab", "(a.getAttribute('href')==='#'+tab||(tab==='pitch-detail'&&a.getAttribute('href')==='#pitches-section'))")
s=s.replace("window.scrollTo({top:0,behavior:'smooth'})}","if(tab==='pitch-detail')renderPitchRoute();window.scrollTo({top:0,behavior:'smooth'})}",1)
s=s.replace('<option value="board_meeting">Board meeting</option>','<option value="board_meeting">Board meeting</option><option value="ic_meeting">Investment Committee meeting</option>',1)
s=s.replace('<label for="event-location">Location</label>','<label for="event-end">Ends · Detroit time</label><input id="event-end" type="datetime-local"><label for="event-location">Location</label>',1)
s=s.replace('Date and time</label><input id="event-start"','Starts · Detroit time</label><input id="event-start"',1)
s=s.replace('<label for="pitch-sector">Sector</label>','<label for="pitch-exchange">Exchange</label><input id="pitch-exchange" maxlength="20" placeholder="NYSE, NASDAQ…"><label for="pitch-sector">Sector</label>',1)
s=s.replace('<label for="pitch-material-deck">','<label for="pitch-material-exchange">Exchange</label><input id="pitch-material-exchange" maxlength="20" placeholder="NYSE, NASDAQ…"><label for="pitch-material-deck">',1)
s=s.replace("sector:$('pitch-sector').value,date:","sector:$('pitch-sector').value,exchange:$('pitch-exchange').value.trim().toUpperCase(),date:")
s=s.replace("$('pitch-material-model').value=pitch.model_url||'';", "$('pitch-material-model').value=pitch.model_url||'';$('pitch-material-exchange').value=pitch.exchange||'';")
s=s.replace("editingPitch.team||'');pitchSaving", "editingPitch.team||'',$('pitch-material-exchange').value.trim().toUpperCase());pitchSaving")
s=s.replace("$('google-signin').onclick=async()=>{busy", "$('google-signin').onclick=async()=>{if(/^#(?:pitch\\/[a-zA-Z0-9-]+|calendar|education|board|attendance-section|pitches-section|dashboard|current-members|alumni-section|profile|voting)$/.test(location.hash))sessionStorage.setItem('atg-return-route',location.hash);busy")
s=s.replace("async function enterHub(member){", "async function enterHub(member){const route=sessionStorage.getItem('atg-return-route');sessionStorage.removeItem('atg-return-route');if(route&&/^#(?:pitch\\/[a-zA-Z0-9-]+|calendar|education|board|attendance-section|pitches-section|dashboard|current-members|alumni-section|profile|voting)$/.test(route))history.replaceState(null,'',location.pathname+location.search+route);")
s=s.replace('</style></head>',(p/'calendar-pitch.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'pitch-detail-card.js').read_text()+'\n'+(p/'pitch-ui.js').read_text()+'\n'+(p/'calendar-ui.js').read_text()+'\n'+(p/'calendar-create.js').read_text()+'\n'+(p/'calendar-groups-ui.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'alumni-cards.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'company-logo-map.js').read_text()+'\n'+(p/'alumni-cards.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'dashboard-refinements.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'dashboard-refinements.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'calendar-scheduler.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'calendar-scheduler.js').read_text()+'\n</script></body>',1)
s=s.replace('<section data-ops-section="roles"', (p/'group-rosters.html').read_text()+'<section data-ops-section="roles"',1)
s=s.replace('</style></head>',(p/'group-rosters.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'group-rosters.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'calendar-action-icons.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'calendar-action-icons.js').read_text()+'\n</script></body>',1)
s=s.replace('</script></body>',(p/'portal-navigation.js').read_text()+'\n</script></body>',1)
s=s.replace('./member-client.js?v=session-rosters2','./member-client.js?v=rosters1')
(p/'index.html').write_text(s)
c=(p/'member-client.js.base').read_text()
extra="""
 async function opsRpc(name,args={}){
  if(!member)throw new Error('Sign in first.');
  const allowed=['atg_ops_access','atg_discipline_workspace','atg_add_participation_strike','atg_void_strike','atg_decide_discipline','atg_my_strike_history','atg_role_workspace','atg_set_member_role','atg_restore_member','atg_save_quiz','atg_education_dashboard','atg_open_quiz','atg_save_quiz_answers','atg_quiz_review','atg_education_roster','atg_set_education_participant','atg_board_notifications','atg_retry_notification','atg_role_activity','atg_manage_calendar_event','atg_calendar_subscription','atg_ic_roster','atg_set_ic_member','atg_calendar_access','atg_calendar_participants','atg_calendar_create','atg_scheduler_create','atg_scheduler_edit','atg_scheduler_respond','atg_scheduler_preview','atg_group_rosters','atg_update_group_roster'];
  if(!allowed.includes(name))throw new Error('Unsupported action.');
  const {data,error}=await supabase.rpc(name,args);if(error)throw new Error(error.message||'Unable to complete this action.');
  if(Array.isArray(data)&&data.some(r=>r.photo_url))return resolvePhotos(data);
  if(data?.members)data.members=await resolvePhotos(data.members);
  return data;
 }
"""
c=c.replace('  return {attendanceSessions',extra+'  return {opsRpc,attendanceSessions')
c=c.replace("'atg_create_event_v5'","'atg_create_event_v6'").replace("'atg_board_create_pitch_v2'","'atg_board_create_pitch_v3'").replace('model_input:p.model});','model_input:p.model,exchange_input:p.exchange||null});')
c=c.replace('savePitchMaterials(id,deck,model,team)',"savePitchMaterials(id,deck,model,team,exchange='')").replace("'atg_save_pitch_materials'","'atg_save_pitch_materials_v2'").replace('team_input:team});','team_input:team,exchange_input:exchange||null});')
(p/'member-client.js').write_text(c)
script=re.findall(r'<script[^>]*>([\s\S]*?)</script>',s)[-1];(p/'app.mjs').write_text(script)
ids=re.findall(r'\bid="([^"]+)"',s);duplicates={x for x in ids if ids.count(x)>1};assert not duplicates,duplicates
refs=set(re.findall(r"\$\('([^']+)'\)",script))-set(ids)-{'dashboard-openvotes'};assert not refs,refs
hook=Path('/private/tmp/atg-hook-original.ts').read_text()
hook=hook.replace("const payload=new Webhook", "const raw=await req.text();\n  if(JSON.parse(raw)?.kind==='attendance_tick')return await attendanceTick(req,raw);\n  const payload=new Webhook").replace('.verify(await req.text(),Object.fromEntries(req.headers))','.verify(raw,Object.fromEntries(req.headers))')
hook+='\n'+(p/'notification-worker.ts').read_text();(p/'email-hook.ts').write_text(hook)
print('Built protected UI, client and email hook. No duplicate or missing HTML IDs.')
