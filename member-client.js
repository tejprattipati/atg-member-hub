// Browser-side connector. Supabase URL and public key must be supplied at deployment.
// Supabase restores the saved session on this device; explicit sign-out clears it.
export function createMemberClient(supabase) {
  let member = null;
  // Join simultaneous identical reads only; never cache results or combine writes.
  const sharedReads=new Map();
  const sharedReadNames=new Set(['atg_calendar_events','atg_my_attendance','atg_my_excuses','atg_board_excuses','atg_directory_profiles','atg_alumni','atg_board_members','atg_my_profile','atg_open_votes','atg_vote_history','atg_pitch_workspace','atg_desk_editors','atg_attendance_sessions','atg_session_attendance','atg_attendance_workspace','atg_attendance_requests','atg_ops_access','atg_discipline_workspace','atg_my_strike_history','atg_role_workspace','atg_education_dashboard','atg_education_roster','atg_board_notifications','atg_role_activity','atg_ic_roster','atg_calendar_access','atg_calendar_participants','atg_group_rosters','atg_sector_teams','atg_member_information','atg_pitch_history','atg_event_absence_workspace','atg_calendar_event_detail','atg_coffee_workspace','atg_market_updates']);
  async function readRpc(name,args){
    if(!sharedReadNames.has(name))return supabase.rpc(name,args);
    const owner=member?.id,key=JSON.stringify([owner,name,args||{}]);
    if(!sharedReads.has(key)){
      const pending=Promise.resolve().then(()=>supabase.rpc(name,args));sharedReads.set(key,pending);
      pending.then(()=>{if(sharedReads.get(key)===pending)sharedReads.delete(key)},()=>{if(sharedReads.get(key)===pending)sharedReads.delete(key)});
    }
    const result=await sharedReads.get(key);
    if(member?.id!==owner)return {data:null,error:{message:'Your session changed. Please sign in again.'}};
    return structuredClone(result);
  }

  async function loadMember() {
    const result = await readRpc('atg_me');
    if (result.error || !result.data || result.data.length !== 1) {
      await supabase.auth.signOut();
      const err=new Error('This account does not have access to the member hub.'); err.code='NOT_MEMBER'; throw err;
    }
    member = result.data[0];
    restorePhotoLinks();
    return member;
  }
  async function signInWithGoogle(redirectTo) {
    const {error} = await supabase.auth.signInWithOAuth({provider:'google', options:{redirectTo, queryParams:{hd:'umich.edu',prompt:'select_account'}}});
    if (error) throw new Error('Google sign-in is unavailable. Please try the sign-in code.');
  }
  async function finishGoogleSignIn() {
    const {data,error} = await supabase.auth.getSession();
    if (error) throw new Error('Unable to complete Google sign-in.');
    if (!data.session) return null;
    const address=String(data.session.user?.email||'').toLowerCase();
    if (address && !address.endsWith('@umich.edu')) { await supabase.auth.signOut(); const err=new Error('Use your Michigan account.'); err.code='NOT_MICHIGAN'; throw err; }
    return loadMember();
  }
  async function requestCode(uniqname) {
    const clean = String(uniqname).trim().toLowerCase();
    if (!/^[a-z0-9][a-z0-9._-]{1,31}$/.test(clean)) throw new Error('Enter your Michigan uniqname.');
    const email = `${clean}@umich.edu`;
    // The server-side before-user-created hook must be active before enabling signups.
    const {error} = await supabase.auth.signInWithOtp({email, options:{shouldCreateUser:true}});
    if (error) {
      if (error.status===429 || ['over_email_send_rate_limit','over_request_rate_limit'].includes(error.code)) {
        const limit=new Error('The sign-in email limit was reached. If you already received a code, enter it below. Otherwise use Google sign-in or try again later.');limit.code='AUTH_RATE_LIMIT';throw limit;
      }
      throw new Error('Unable to send a code. Please try again or contact the board.');
    }
    return email;
  }
  async function verifyCode(email,code) {
    const clean = String(code).replace(/\D/g,'');
    if (!/^\d{6}$/.test(clean)) throw new Error('Enter the six-digit code.');
    const {error} = await supabase.auth.verifyOtp({email,token:clean,type:'email'});
    if (error) throw new Error('That code could not be verified. Please try again.');
    return loadMember();
  }
  async function events(start,end) {
    if (!member) throw new Error('Sign in first.');
    const {data,error}=await readRpc('atg_calendar_events',{start_range:start.toISOString(),end_range:end.toISOString()});
    if (error) throw new Error('Unable to load meetings.');
    return data;
  }
  async function attendance(semester) {
    if (!member) throw new Error('Sign in first.');
    const {data,error}=await readRpc('atg_my_attendance',{requested_semester:semester});
    if (error) throw new Error('Unable to load attendance.');
    return data;
  }
  async function requestExcuse(eventId,reason) {
    if (!member) throw new Error('Sign in first.');
    const text=String(reason||'').trim();
    if (text.length<5 || text.length>2000) throw new Error('Enter a reason between 5 and 2,000 characters.');
    const {data,error}=await readRpc('atg_request_excuse',{event_id_input:eventId,reason_input:text});
    if(error) throw new Error(error.code==='23505'?'You already submitted an absence request for this meeting.':'Unable to submit the request. Please try again.');
    return data;
  }
  async function myExcuses(){
    if(!member) throw new Error('Sign in first.');
    const {data,error}=await readRpc('atg_my_excuses');
    if(error) throw new Error('Unable to load requests.'); return data;
  }
  async function boardExcuses(){
    if(!member?.board_member) throw new Error('Board access required.');
    const {data,error}=await readRpc('atg_board_excuses');
    if(error) throw new Error('Unable to load board requests.'); return data;
  }
  async function reviewExcuse(id,decision,note=''){
    if(!member?.board_member) throw new Error('Board access required.');
    if(!['approved','denied'].includes(decision)) throw new Error('Choose a decision.');
    const {error}=await readRpc('atg_review_excuse',{request_id_input:id,decision_input:decision,note_input:note});
    if(error) throw new Error('Unable to review the request.');
  }
  // Reuse authorized image links for their existing one-hour lifetime. Fresh signatures
  // on every poll otherwise defeat the browser's image cache.
  const photoLinks=new Map();let photoQueue=Promise.resolve();
  const photoCacheKey=()=>member?.id?'atg-photo-links-v1:'+member.id:null;
  function clearPhotoLinks(){const key=photoCacheKey();if(key)try{sessionStorage.removeItem(key)}catch(_){}photoLinks.clear();}
  function restorePhotoLinks(){photoLinks.clear();const key=photoCacheKey();if(!key)return;try{const entries=JSON.parse(sessionStorage.getItem(key)||'[]');for(const [path,item] of entries){if(typeof path==='string'&&typeof item?.url==='string'&&item.expires>Date.now()+60000)photoLinks.set(path,item)}}catch(_){} }
  function savePhotoLinks(){const key=photoCacheKey();if(!key)return;for(const [path,item] of photoLinks)if(item.expires<=Date.now()+60000)photoLinks.delete(path);try{sessionStorage.setItem(key,JSON.stringify([...photoLinks].slice(-250)))}catch(_){} }
  async function resolvePhotos(rows){
    const prefix='storage:member-headshots/',paths=[...new Set(rows.filter(r=>typeof r.photo_url==='string'&&r.photo_url.startsWith(prefix)).map(r=>r.photo_url.slice(prefix.length)))];
    if(!paths.length)return rows;
    const owner=member?.id;
    const resolve=async()=>{
      if(!owner||member?.id!==owner)return;
      const missing=paths.filter(path=>!photoLinks.has(path)||photoLinks.get(path).expires<=Date.now()+60000);
      if(missing.length){const {data,error}=await supabase.storage.from('member-headshots').createSignedUrls(missing,3600);if(!error&&member?.id===owner){for(const item of data||[])if(item.signedUrl&&!item.error)photoLinks.set(item.path,{url:item.signedUrl,expires:Date.now()+3600000});savePhotoLinks()}}
    };
    const pending=photoQueue.then(resolve,resolve);photoQueue=pending.catch(()=>{});await pending;
    return rows.map(r=>typeof r.photo_url==='string'&&r.photo_url.startsWith(prefix)?{...r,photo_url:member?.id===owner?(photoLinks.get(r.photo_url.slice(prefix.length))?.url||null):null}:r);
  }

  async function directory(){
    if(!member) throw new Error('Sign in first.');
    const {data,error}=await readRpc('atg_directory_profiles');
    if(error) throw new Error('Unable to load the member directory.');
    return resolvePhotos(data || []);
  }
  async function alumni(){
    if(!member) throw new Error('Sign in first.');
    const {data,error}=await readRpc('atg_alumni');
    if(error) throw new Error('Unable to load the alumni directory.');
    return data || [];
  }
  async function boardMembers(){
    if(!member?.board_member) throw new Error('Board access required.');
    const {data,error}=await readRpc('atg_board_members');
    if(error) throw new Error('Unable to load members.'); return data;
  }
  async function createEvent(event){
    if(!member?.board_member) throw new Error('Board access required.');
    const {data,error}=await readRpc('atg_create_event_v6',{
      title_input:event.title,type_input:event.type,starts_input:event.startsAt,ends_input:event.endsAt||null,
      location_input:event.location||null,semester_input:event.semester,required_input:!!event.required,pitch_input:event.pitchId||null,education_input:event.education||'freshman'
    });
    if(error) throw new Error('Unable to add the meeting.'); return data;
  }
  async function recordAttendance(record){
    if(!member?.board_member) throw new Error('Board access required.');
    const {error}=await readRpc('atg_record_attendance',{
      event_input:record.eventId,member_input:record.memberId,status_input:record.status,
      notice_input:record.noticeGiven,own_pitch_input:!!record.ownPitch
    });
    if(error) throw new Error('Unable to save attendance.');
  }
  async function pitches(){if(!member)throw new Error('Sign in first.');const {data,error}=await readRpc('atg_pitch_list');if(error)throw new Error('Unable to load pitches.');return data||[];}
  async function createPitch(p){if(!member?.board_member)throw new Error('Board access required.');const {data,error}=await readRpc('atg_board_create_pitch_v3',{title_input:p.title,ticker_input:p.ticker,sector_input:p.sector,date_input:p.date||null,status_input:p.status,members_input:p.members||[],semester_input:p.semester,deck_input:p.deck,model_input:p.model,exchange_input:p.exchange||null});if(error)throw new Error('Unable to save the pitch. Check the details and try again.');return data;}
  async function profile(){if(!member)throw new Error('Sign in first.');const {data,error}=await readRpc('atg_my_profile');if(error||!data)throw new Error('Unable to load your profile.');return (await resolvePhotos([data]))[0];}
  async function updateProfile(values){if(!member)throw new Error('Sign in first.');const {error}=await readRpc('atg_update_profile',{phone_input:values.phone,show_phone_input:values.showPhone,linkedin_input:values.linkedin,contact_email_input:values.email});if(error)throw new Error('Unable to save. Check your phone number, email, and LinkedIn profile URL.');}
  async function openVotes(){if(!member)throw new Error('Sign in first.');const {data,error}=await readRpc('atg_open_votes');if(error)throw new Error('Unable to load open votes.');return data||[];}
  async function voteHistory(){if(!member)throw new Error('Sign in first.');const {data,error}=await readRpc('atg_vote_history');if(error)throw new Error('Unable to load your vote history.');return data||[];}
  async function castVote(pollId,choice){if(!member)throw new Error('Sign in first.');if(!['yes','no','abstain'].includes(choice))throw new Error('Choose an option.');const {error}=await readRpc('atg_cast_vote',{poll_input:pollId,choice_input:choice});if(error)throw new Error('Unable to save your vote. The ballot may have closed.');}
  async function uploadPhoto(blob){if(!member)throw new Error('Sign in first.');if(!blob||blob.size>5242880||blob.type!=='image/jpeg')throw new Error('Choose a JPEG or PNG under 5 MB.');const {data:userData,error:userError}=await supabase.auth.getUser();if(userError||!userData?.user)throw new Error('Sign in again to update your photo.');const path='self/'+userData.user.id+'/'+crypto.randomUUID()+'.jpg';const {error:uploadError}=await supabase.storage.from('member-headshots').upload(path,blob,{contentType:'image/jpeg',upsert:false});if(uploadError)throw new Error('Unable to upload your photo. Please try again.');const {error}=await readRpc('atg_set_my_photo',{path_input:path});if(error)throw new Error('Your photo uploaded but could not be attached. Please try again.');return profile();}
  async function signOut(){clearPhotoLinks();member=null;await supabase.auth.signOut();}

  async function attendanceWorkspace(semester,memberId=null){const {data,error}=await readRpc('atg_attendance_workspace',{semester_input:semester,member_input:memberId||null});if(error)throw new Error('Unable to load attendance. Please try again.');return data;}
  async function attendanceRequests(board=false,semester=null){const {data,error}=await readRpc('atg_attendance_requests',{board_view:board,semester_input:semester});if(error)throw new Error('Unable to load attendance requests.');return data||[];}
  async function reportAttendance(eventId,status,reason){const text=String(reason).trim();if(text.length<5||text.length>2000)throw new Error('Enter an explanation between 5 and 2,000 characters.');const {error}=await readRpc('atg_request_attendance_correction',{event_input:eventId,status_input:status,reason_input:text});if(error)throw new Error(error.message||'Unable to submit your report.');}
  async function reviewAttendanceRequest(kind,id,decision,note){if(!member?.board_member)throw new Error('Board access required.');const {error}=await readRpc('atg_review_attendance_request',{kind_input:kind,request_input:id,decision_input:decision,note_input:note||null});if(error)throw new Error(error.message||'Unable to save the review.');}

 async function pitchWorkspace(){const {data,error}=await readRpc('atg_pitch_workspace');if(error)throw new Error('Unable to load pitch workflows.');for(const p of data.pitches||[]){p.team_members=await resolvePhotos(p.team_members||[]);for(const kind of ['deck','model']){const value=p[kind+'_url'];p['raw_'+kind+'_url']=value;if(value?.startsWith('storage:pitch-materials/')){const {data:file,error:fileError}=await supabase.storage.from('pitch-materials').createSignedUrl(value.slice('storage:pitch-materials/'.length),3600);p[kind+'_url']=fileError?'':file.signedUrl}}}return data;}
 async function savePitchMaterials(id,deck,model,team,exchange=''){const {error}=await readRpc('atg_save_pitch_materials_v2',{pitch_input:id,deck_input:deck,model_input:model,team_input:team,exchange_input:exchange||null});if(error)throw new Error(error.message||'Unable to save pitch materials.');}
 async function setPitchStage(id,stage){const {error}=await readRpc('atg_set_pitch_stage',{pitch_input:id,stage_input:stage});if(error)throw new Error(error.message||'Unable to update the stage.');}
 async function managePitchVote(id,action){const {error}=await readRpc('atg_manage_pitch_vote',{pitch_input:id,action_input:action});if(error)throw new Error(error.message||'Unable to update voting.');}
 async function recordICDecision(id,decision){const {error}=await readRpc('atg_record_ic_decision',{pitch_input:id,decision_input:decision});if(error)throw new Error(error.message||'Unable to save the IC decision.');}
 async function deskEditors(){const {data,error}=await readRpc('atg_desk_editors');if(error)throw new Error('Unable to load desk permissions.');return data||[];}
 async function manageDeskEditor(memberId,sector,enabled){const {error}=await readRpc('atg_manage_desk_editor',{member_input:memberId,sector_input:sector,enabled_input:enabled});if(error)throw new Error(error.message||'Unable to update desk permissions.');}

 async function attendanceSessions(semester){const {data,error}=await readRpc('atg_attendance_sessions',{semester_input:semester});if(error)throw new Error(error.message||'Unable to load sessions.');return data||[];}
 async function sessionAttendance(id){const {data,error}=await readRpc('atg_session_attendance',{event_input:id});if(error)throw new Error(error.message||'Unable to load the session roster.');return resolvePhotos(data||[]);}
 async function assignPitchTeam(id,members,semester){const {error}=await readRpc('atg_assign_pitch_team',{pitch_input:id,members_input:members,semester_input:semester});if(error)throw new Error(error.message||'Unable to assign the team.');}

 async function opsRpc(name,args={}){
  if(!member)throw new Error('Sign in first.');
  const allowed=['atg_member_notifications','atg_calendar_creator','atg_native_calendar','atg_ops_access','atg_discipline_workspace','atg_add_participation_strike','atg_void_strike','atg_decide_discipline','atg_my_strike_history','atg_role_workspace','atg_set_member_role','atg_restore_member','atg_save_quiz','atg_education_dashboard','atg_open_quiz','atg_save_quiz_answers','atg_quiz_review','atg_education_roster','atg_set_education_participant','atg_board_notifications','atg_retry_notification','atg_role_activity','atg_manage_calendar_event','atg_calendar_subscription','atg_ic_roster','atg_set_ic_member','atg_calendar_access','atg_calendar_participants','atg_calendar_create','atg_scheduler_create','atg_scheduler_edit','atg_scheduler_respond','atg_scheduler_preview','atg_group_rosters','atg_update_group_roster','atg_sector_teams','atg_assign_sector_team','atg_desk_save_pitch','atg_member_information','atg_update_member_information','atg_mark_fund_added','atg_calendar_view_preference','atg_open_ic_voting','atg_pitch_history','atg_event_absence_workspace','atg_report_event_absence','atg_calendar_event_detail','atg_replace_desk_pitch','atg_pitch_member_votes','atg_finalize_attendance','atg_push_settings','atg_coffee_workspace','atg_coffee_config','atg_coffee_confirm','atg_coffee_progress','atg_coffee_notice','atg_coffee_review','atg_strike_appeal_context','atg_submit_strike_appeal','atg_appeal_workspace','atg_review_strike_appeal','atg_alumni_contact_details','atg_begin_quiz_run','atg_save_quiz_run','atg_depart_quiz_run','atg_review_quiz_run','atg_reset_quiz_runs'];
  if(!allowed.includes(name))throw new Error('Unsupported action.');
  const {data,error}=await readRpc(name,args);if(error)throw new Error(error.message||'Unable to complete this action.');
  if(Array.isArray(data)&&data.some(r=>r.photo_url))return resolvePhotos(data);
  if(data?.members)data.members=await resolvePhotos(data.members);
  if(data?.assignments){const photos=await resolvePhotos(data.assignments.flatMap(a=>[{photo_url:a.student_photo},{photo_url:a.host_photo}]));data.assignments.forEach((a,i)=>{a.student_photo=photos[i*2].photo_url;a.host_photo=photos[i*2+1].photo_url})}
  return data;
 }
 async function uploadPitchMaterial(pitchId,file,kind){if(!member)throw Error('Sign in first.');const ext=file.name.split('.').pop().toLowerCase(),allowed=kind==='deck'?['pdf','ppt','pptx']:['pdf','xls','xlsx','csv'];if(!allowed.includes(ext)||file.size>26214400)throw Error('Choose a supported file under 25 MB.');const path=pitchId+'/'+crypto.randomUUID()+'.'+ext;const {error}=await supabase.storage.from('pitch-materials').upload(path,file,{upsert:false,contentType:file.type||'application/octet-stream'});if(error)throw Error(error.message||'Unable to upload the material.');return 'storage:pitch-materials/'+path;}
 async function testPush(endpoint){const {data,error}=await supabase.functions.invoke('atg-send-code',{body:{kind:'push_dispatch_self',endpoint}});if(error)throw Error('Test notification could not send. Reopen the app and retry.');return data;}
 async function marketUpdates(){const {data,error}=await readRpc('atg_market_updates');if(error)throw Error('Market updates could not load.');const rows=data||[];for(const row of rows){const {data:link,error:linkError}=await supabase.storage.from('market-updates').createSignedUrl(row.storage_path,3600);row.url=linkError?'':link.signedUrl}return rows;}
 async function publishMarketUpdate(title,week,file){if(!member?.board_member)throw Error('Board access required.');if(!file||!file.name.toLowerCase().endsWith('.pdf')||file.size>26214400)throw Error('Choose a PDF under 25 MB.');const {data:user,error:authError}=await supabase.auth.getUser();if(authError||!user?.user)throw Error('Sign in again.');const path=user.user.id+'/'+crypto.randomUUID()+'.pdf';const {error:uploadError}=await supabase.storage.from('market-updates').upload(path,file,{contentType:'application/pdf',upsert:false});if(uploadError)throw Error('The report could not upload. Please try again.');const {data,error}=await readRpc('atg_publish_market_update',{title_input:title,week_input:week,path_input:path});if(error)throw Error('The report uploaded but could not publish. Please try again.');return data;}

 // Google verification is optional and runs only with the member's Google permission.
 // It reads the assigned calendar-list entry, never other events or calendar contents.
 async function verifyNativeGoogleCalendar(calendarId,accountEmail){
  if(!member||!calendarId)return {status:'unavailable'};
  const {data,error}=await supabase.auth.getSession(),token=data?.session?.provider_token,portalEmail=String(data?.session?.user?.email||'').toLowerCase();
  const expectedStored=sessionStorage.getItem('atg-calendar-expected-account'),expected=expectedStored?.endsWith('@umich.edu')?expectedStored:null;
  const assignedEmail=String(accountEmail||portalEmail).toLowerCase();
  if(!portalEmail.endsWith('@umich.edu')||portalEmail!==assignedEmail)return {status:'wrong_account',expected_email:assignedEmail};
  if(expected&&expected!==portalEmail)return {status:'wrong_account',expected_email:expected};
  if(error||!token)return {status:'permission_required'};
  const read=async url=>fetch(url,{headers:{Authorization:'Bearer '+token},credentials:'omit',cache:'no-store',redirect:'error'});
  const identity=await read('https://www.googleapis.com/oauth2/v2/userinfo');
  if(identity.status===401)return {status:'permission_required'};
  if(!identity.ok)return {status:'unavailable'};
  const account=await identity.json(),email=String(account.email||'').toLowerCase();
  if(!account.verified_email||email!==assignedEmail)return {status:'wrong_account'};
  const response=await read('https://www.googleapis.com/calendar/v3/users/me/calendarList/'+encodeURIComponent(calendarId));
  if(response.status===401)return {status:'permission_required'};
  if(response.status===403){let reason='';try{const e=await response.json();reason=JSON.stringify(e.error||{})}catch(_){}return {status:/accessNotConfigured|SERVICE_DISABLED|has not been used|disabled/i.test(reason)?'unavailable':'permission_required'}}
  if(response.status===404)return {status:'not_added',email};
  if(!response.ok)return {status:'unavailable'};
  const entry=await response.json();
  if(entry.id!==calendarId||entry.deleted||!['reader','writer','owner'].includes(entry.accessRole))return {status:'not_added',email};
  sessionStorage.removeItem('atg-calendar-expected-account');
  return {status:'verified',email,selected:entry.selected!==false&&!entry.hidden,checked_at:new Date().toISOString()};
 }
 async function authorizeNativeGoogleCalendarCheck(accountEmail){
  if(!member)throw Error('Sign in first.');
  const {data}=await supabase.auth.getSession();
  const stored=sessionStorage.getItem('atg-calendar-expected-account'),expected=String(stored?.endsWith('@umich.edu')?stored:accountEmail||data?.session?.user?.email||'').toLowerCase();
  if(!expected.endsWith('@umich.edu'))throw Error('Use your Michigan account to verify the calendar.');
  sessionStorage.setItem('atg-calendar-expected-account',expected);
  sessionStorage.setItem('atg-calendar-google-check','1');sessionStorage.setItem('atg-return-route','#calendar');
  const {error}=await supabase.auth.signInWithOAuth({provider:'google',options:{redirectTo:location.origin+location.pathname,scopes:'https://www.googleapis.com/auth/calendar.calendarlist.readonly',queryParams:{hd:'umich.edu',login_hint:expected,prompt:'consent',include_granted_scopes:'true'}}});
  if(error){sessionStorage.removeItem('atg-calendar-google-check');throw Error('Google verification could not start. Your calendar will continue syncing.')}
 }

  return {verifyNativeGoogleCalendar,authorizeNativeGoogleCalendarCheck,marketUpdates,publishMarketUpdate,testPush,uploadPitchMaterial,opsRpc,attendanceSessions,sessionAttendance,assignPitchTeam,pitchWorkspace,savePitchMaterials,setPitchStage,managePitchVote,recordICDecision,deskEditors,manageDeskEditor,attendanceWorkspace,attendanceRequests,reportAttendance,reviewAttendanceRequest,signInWithGoogle,finishGoogleSignIn,requestCode,verifyCode,events,attendance,requestExcuse,myExcuses,boardExcuses,reviewExcuse,directory,alumni,boardMembers,createEvent,recordAttendance,pitches,createPitch,profile,updateProfile,openVotes,voteHistory,castVote,uploadPhoto,signOut};
}



