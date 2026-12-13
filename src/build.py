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
replace('<section id="board-review"','<div class="ops-board-tabs segmented" role="group" aria-label="Board workspace"><button type="button" data-ops-pane="requests" aria-pressed="true">Requests</button><button type="button" data-ops-pane="strikes" aria-pressed="false">Strikes &amp; reviews</button><button id="rosters-tab" type="button" data-ops-pane="rosters" aria-pressed="false" class="hidden">Group rosters</button><button id="roles-tab" type="button" data-ops-pane="roles" aria-pressed="false" class="hidden">Roles</button><button type="button" data-ops-pane="member-information" aria-pressed="false">Update Member Information</button><button type="button" data-ops-pane="notifications" aria-pressed="false">Email delivery</button><button type="button" data-ops-pane="operations" aria-pressed="false">Meetings &amp; pitches</button></div><section data-ops-section="requests" id="board-review"')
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
s=s.replace("$('google-signin').onclick=async()=>{if(googleRedirectPending)return;", "$('google-signin').onclick=async()=>{if(googleRedirectPending)return;if(/^#(?:pitch\\/[a-zA-Z0-9-]+|calendar|education|board|attendance-section|pitches-section|dashboard|current-members|alumni-section|profile|voting)$/.test(location.hash))sessionStorage.setItem('atg-return-route',location.hash);")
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
s=s.replace('</style></head>',(p/'custom-meetings.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'custom-meetings.js').read_text()+'\n</script></body>',1)
s=s.replace('<section id="pitch-detail"',(p/'sector-desks.html').read_text()+'<section id="pitch-detail"',1)
s=s.replace("let tab=location.hash.startsWith('#pitch/')?","let tab=location.hash.startsWith('#desk/')?'desk-detail':location.hash.startsWith('#pitch/')?")
s=s.replace("'pitch-detail']","'pitch-detail','desk-detail']")
s=s.replace("if(tab==='pitch-detail')renderPitchRoute();","if(tab==='pitch-detail')renderPitchRoute();if(tab==='desk-detail')renderDeskRoute();")
s=s.replace('<div id="pitch-team-picker"','<p class="subtle">The team follows the assigned sector roster.</p><div hidden id="pitch-team-picker"',1)
s=s.replace('Assign pitch teams','Assign sector teams').replace('<label for="board-team-pitch">Pitch</label>','<label for="board-team-pitch">Sector</label>')
s=s.replace('</style></head>',(p/'sector-desks.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'sector-desks.js').read_text()+'\n</script></body>',1)
s=s.replace('<section data-ops-section="roles"',(p/'member-information.html').read_text()+'<section data-ops-section="roles"',1)
s=s.replace('</script></body>',(p/'member-information.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'role-selector.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'role-selector.js').read_text()+'\n</script></body>',1)
s=s.replace("form.className='vote-ballot';","form.className='vote-ballot';form.dataset.pollId=poll.id;")
s=s.replace('<div id="pitch-list"','<div id="pitch-filters" role="group" aria-label="Pitch status"></div><p id="pitch-filter-empty" class="subtle" hidden>No pitches in this view.</p><div id="pitch-list"',1)
s=s.replace('</style></head>',(p/'ic-voting.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'ic-voting.js').read_text()+'\n</script></body>',1)
s=s.replace('<label for="calendar-create-group">Calendar / preset</label>',(p/'calendar-final-picker.html').read_text()+'<label for="calendar-create-group">Calendar / preset</label>',1)
s=s.replace('</style></head>',(p/'calendar-final-ui.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'calendar-final-ui.js').read_text()+'\n</script></body>',1)
s=s.replace('</script></body>',(p/'portal-navigation.js').read_text()+'\n</script></body>',1)
s=s.replace('<a href="#voting">Pitch Voting</a>','')
s=s.replace('<p id="pitch-status" role="status"></p>', '<p id="pitch-status" role="status"></p><section class="pitch-history-section"><h3>Historical pitches</h3><div id="integrated-pitch-history" class="historical-pitch-grid"></div></section><section class="own-pitch-history-section"><h3>Your vote history</h3><div id="integrated-own-vote-history"></div></section>',1)
s=s.replace('</style></head>',(p/'pitch-voting-integrated.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'pitch-voting-integrated.js').read_text()+'\n</script></body>',1)
s=s.replace('<dialog id="photo-crop-dialog"',(p/'calendar-polish.html').read_text()+'<dialog id="photo-crop-dialog"',1)
s=s.replace('</style></head>',(p/'calendar-polish.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'calendar-polish.js').read_text()+'\n</script></body>',1)
# Release the sign-in overlay after access is verified; fetch independent tab data together.
s=s.replace('await initAttendance(member);showHubTab();loadDashboard();await loadAttendance();await showMonth();await refreshMyExcuses();await refreshDirectory();await loadProfile();await refreshAlumni();await refreshPitches();await loadVotes();if(member.board_member){await refreshBoard();await refreshBoardMembers()}await initOperations(member)', 'showHubTab();done();await initAttendance(member);await Promise.allSettled([loadDashboard(),loadAttendance(),showMonth(),refreshMyExcuses(),refreshDirectory(),loadProfile(),refreshAlumni(),refreshPitches()]);if(member.board_member)await Promise.allSettled([refreshBoard(),refreshBoardMembers()]);await initOperations(member)')
s=s.replace("let tab=location.hash.startsWith('#desk/')?", "let tab=location.hash.startsWith('#calendar/event/')?'calendar':location.hash.startsWith('#desk/')?")
s=s.replace('calendar|education|board|attendance-section|pitches-section|dashboard|current-members|alumni-section|profile|voting)', 'calendar(?:\\/event\\/[a-fA-F0-9-]{36})?|education|board|attendance-section|pitches-section|dashboard|current-members|alumni-section|profile|voting)')
s=s.replace('for(const key of [selectedRate])', "for(const key of (ratesShowBoth?['SOFR','DGS10']:[selectedRate]))")
s=s.replace('</style></head>',(p/'calendar-layout-fixes.css').read_text()+'\n'+(p/'rates-adaptive.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'calendar-event-links.js').read_text()+'\n'+(p/'rates-adaptive.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'board-member-ballots.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'board-member-ballots.js').read_text()+'\n</script></body>',1)
s=s.replace('./member-client.js?v=session-rosters2','./member-client.js?v=signin-recovery1')
# Coffee chats and unlisted, member-bound strike appeals.
s=s.replace('<a href="#attendance-section">Attendance</a>', '<a href="#attendance-section">Attendance</a><a href="#coffee-chats">Coffee Chats</a>',1)
coffee_html=(p/'coffee-chats.html').read_text()
# Board review panels stay inside Board; pages and dialog stay inside the hub.
board_piece=coffee_html[coffee_html.index('<section data-ops-section='):coffee_html.index('<dialog id=')]
coffee_html=coffee_html.replace(board_piece,'')
s=s.replace('<section data-ops-section="requests" id="board-review"',board_piece+'<section data-ops-section="requests" id="board-review"',1)
s=s.replace('<section id="pitch-detail"',coffee_html+'<section id="pitch-detail"',1)
s=s.replace("let tab=location.hash.startsWith('#desk/')?","let tab=location.hash.startsWith('#strike-appeal/')?'strike-appeal':location.hash.startsWith('#desk/')?")
s=s.replace("'pitch-detail','desk-detail']","'pitch-detail','desk-detail','coffee-chats','strike-appeal']")
s=s.replace("let tab=location.hash.startsWith('#calendar/event/')","let tab=location.hash.startsWith('#strike-appeal/')?'strike-appeal':location.hash.startsWith('#calendar/event/')")
s=s.replace("if(tab==='desk-detail')renderDeskRoute();","if(tab==='desk-detail')renderDeskRoute();if(tab==='coffee-chats')loadCoffee();if(tab==='strike-appeal')loadStrikeAppeal();")
s=s.replace('education|board|attendance-section|pitches-section|dashboard|current-members|alumni-section|profile|voting)', 'education|board|attendance-section|pitches-section|dashboard|current-members|alumni-section|profile|voting|coffee-chats|strike-appeal\\/[a-f0-9]{64})')
s=s.replace('</style></head>',(p/'coffee-chats.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'coffee-chats.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'portal-responsive.css').read_text()+'\n</style></head>',1)
# Final calendar title, readable actions and compact dashboard calendar.
s=s.replace('</style></head>',(p/'calendar-usability.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'calendar-usability.js').read_text()+'\n</script></body>',1)
s=s.replace('member-client.js?v=signin-recovery1','member-client.js?v=coffee-progress2')
s=s.replace('<head>','<head><link rel="manifest" href="/manifest.webmanifest"><link rel="apple-touch-icon" href="/assets/app/atg-beveled-v3-180.png"><meta name="apple-mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-title" content="ATG Member Hub"><meta name="theme-color" content="#081b30">',1)
s=s.replace('</style></head>',(p/'pwa-app.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'pwa-app.js').read_text()+'\n</script></body>',1)
s=s.replace('member-client.js?v=coffee-progress2','member-client.js?v=pwa-push1')
s=s.replace('</style></head>',(p/'pitch-team-cards.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'pitch-team-cards.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'portal-geometry.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'portal-geometry.js').read_text()+'\n</script></body>',1)
s=s.replace('</style></head>',(p/'dashboard-roles.css').read_text()+'\n</style></head>',1)
s=s.replace('</script></body>',(p/'dashboard-roles.js').read_text()+'\n</script></body>',1)
s=s.replace('</script></body>',(p/'pitch-scheduling.js').read_text()+'\n</script></body>',1)
s=s.replace('</script></body>',(p/'pitch-history-archive.js').read_text()+'\n</script></body>',1)
(p/'index.html').write_text(s)
c=(p/'member-client.js.base').read_text()
extra="""
 async function opsRpc(name,args={}){
  if(!member)throw new Error('Sign in first.');
  const allowed=['atg_ops_access','atg_discipline_workspace','atg_add_participation_strike','atg_void_strike','atg_decide_discipline','atg_my_strike_history','atg_role_workspace','atg_set_member_role','atg_restore_member','atg_save_quiz','atg_education_dashboard','atg_open_quiz','atg_save_quiz_answers','atg_quiz_review','atg_education_roster','atg_set_education_participant','atg_board_notifications','atg_retry_notification','atg_role_activity','atg_manage_calendar_event','atg_calendar_subscription','atg_ic_roster','atg_set_ic_member','atg_calendar_access','atg_calendar_participants','atg_calendar_create','atg_scheduler_create','atg_scheduler_edit','atg_scheduler_respond','atg_scheduler_preview','atg_group_rosters','atg_update_group_roster','atg_sector_teams','atg_assign_sector_team','atg_desk_save_pitch','atg_member_information','atg_update_member_information','atg_mark_fund_added','atg_calendar_view_preference','atg_open_ic_voting','atg_pitch_history','atg_event_absence_workspace','atg_report_event_absence','atg_calendar_event_detail','atg_replace_desk_pitch','atg_pitch_member_votes','atg_finalize_attendance','atg_push_settings','atg_coffee_workspace','atg_coffee_config','atg_coffee_confirm','atg_coffee_progress','atg_coffee_notice','atg_coffee_review','atg_strike_appeal_context','atg_submit_strike_appeal','atg_appeal_workspace','atg_review_strike_appeal','atg_alumni_contact_details'];
  if(!allowed.includes(name))throw new Error('Unsupported action.');
  const {data,error}=await supabase.rpc(name,args);if(error)throw new Error(error.message||'Unable to complete this action.');
  if(Array.isArray(data)&&data.some(r=>r.photo_url))return resolvePhotos(data);
  if(data?.members)data.members=await resolvePhotos(data.members);
  if(data?.assignments){const photos=await resolvePhotos(data.assignments.flatMap(a=>[{photo_url:a.student_photo},{photo_url:a.host_photo}]));data.assignments.forEach((a,i)=>{a.student_photo=photos[i*2].photo_url;a.host_photo=photos[i*2+1].photo_url})}
  return data;
 }
"""
c=c.replace('  return {attendanceSessions',extra+'  return {opsRpc,attendanceSessions')
c=c.replace("'atg_create_event_v5'","'atg_create_event_v6'").replace("'atg_board_create_pitch_v2'","'atg_board_create_pitch_v3'").replace('model_input:p.model});','model_input:p.model,exchange_input:p.exchange||null});')
c=c.replace('savePitchMaterials(id,deck,model,team)',"savePitchMaterials(id,deck,model,team,exchange='')").replace("'atg_save_pitch_materials'","'atg_save_pitch_materials_v2'").replace('team_input:team});','team_input:team,exchange_input:exchange||null});')
c=c.replace("for(const p of data.pitches||[])p.team_members=await resolvePhotos(p.team_members||[]);", "for(const p of data.pitches||[]){p.team_members=await resolvePhotos(p.team_members||[]);for(const kind of ['deck','model']){const value=p[kind+'_url'];p['raw_'+kind+'_url']=value;if(value?.startsWith('storage:pitch-materials/')){const {data:file,error:fileError}=await supabase.storage.from('pitch-materials').createSignedUrl(value.slice('storage:pitch-materials/'.length),3600);p[kind+'_url']=fileError?'':file.signedUrl}}}")
upload_code=""" async function uploadPitchMaterial(pitchId,file,kind){if(!member)throw Error('Sign in first.');const ext=file.name.split('.').pop().toLowerCase(),allowed=kind==='deck'?['pdf','ppt','pptx']:['pdf','xls','xlsx','csv'];if(!allowed.includes(ext)||file.size>26214400)throw Error('Choose a supported file under 25 MB.');const path=pitchId+'/'+crypto.randomUUID()+'.'+ext;const {error}=await supabase.storage.from('pitch-materials').upload(path,file,{upsert:false,contentType:file.type||'application/octet-stream'});if(error)throw Error(error.message||'Unable to upload the material.');return 'storage:pitch-materials/'+path;}
"""
c=c.replace('  return {opsRpc,attendanceSessions',upload_code+'  return {uploadPitchMaterial,opsRpc,attendanceSessions')
c=c.replace('  return {uploadPitchMaterial,opsRpc,attendanceSessions'," async function testPush(endpoint){const {data,error}=await supabase.functions.invoke('atg-send-code',{body:{kind:'push_dispatch_self',endpoint}});if(error)throw Error('Test notification could not send. Reopen the app and retry.');return data;}\n  return {testPush,uploadPitchMaterial,opsRpc,attendanceSessions")
(p/'member-client.js').write_text(c)
script=re.findall(r'<script[^>]*>([\s\S]*?)</script>',s)[-1];(p/'app.mjs').write_text(script)
ids=re.findall(r'\bid="([^"]+)"',s);duplicates={x for x in ids if ids.count(x)>1};assert not duplicates,duplicates
refs=set(re.findall(r"\$\('([^']+)'\)",script))-set(ids)-{'dashboard-rate-card','dashboard-openvotes','role-view-banner-text','role-view-panel','role-view-banner'};assert not refs,refs
hook=(p/'email-hook.base.ts').read_text()
hook=hook.replace("const payload=new Webhook", "const raw=await req.text();\n  if(JSON.parse(raw)?.kind==='attendance_tick')return await attendanceTick(req,raw);\n  const payload=new Webhook").replace('.verify(await req.text(),Object.fromEntries(req.headers))','.verify(raw,Object.fromEntries(req.headers))')
hook=hook.replace("if(req.method !== 'POST')","if(req.method==='OPTIONS')return new Response('ok',{headers:atgPushCors});\n if(req.method !== 'POST')").replace("const raw=await req.text();","const raw=await req.text();\n  if(JSON.parse(raw)?.kind==='push_dispatch_self'){try{return await atgPushSelf(req,JSON.parse(raw))}catch(_){return Response.json({ok:false,error:'Push delivery unavailable. Try again.'},{status:503,headers:atgPushCors})}}")
hook+='\n'+(p/'notification-worker.ts').read_text()+'\n'+(p/'push-worker.ts').read_text();(p/'email-hook.ts').write_text(hook)
print('Built protected UI, client and email hook. No duplicate or missing HTML IDs.')
