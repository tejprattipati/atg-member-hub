// Role-specific dashboard shortcuts use the same authorized data as their destination pages.
const dashboardLegacyNext=$('dashboard-next'),dashboardNextCard=dashboardLegacyNext.closest('article');
dashboardLegacyNext.hidden=true;$('dashboard').append(dashboardLegacyNext);dashboardNextCard.remove();
function dashboardShortcut(card,label,href){
 card.classList.add('dashboard-shortcut');const heading=card.querySelector('h3'),link=attNode('a',label,'dashboard-card-link');link.href=href;heading.replaceChildren(link);return link;
}
dashboardShortcut($('dashboard-absences').closest('article'),'Absences','#attendance-section');
dashboardShortcut($('dashboard-pitches').closest('article'),'Upcoming Pitches','#pitches-section');
dashboardShortcut($('dashboard-events').closest('article'),'Upcoming Events','#calendar');
function dashboardRoleContext(){
 const preview=typeof roleViewSelection!=='undefined'&&roleViewSelection,flags=preview?roleViewFlags():null,me=attendanceMember;
 if(!me)return null;
 const semester=$('semester').value,year=Number(semester.match(/\d{4}/)?.[0]),freshman=preview?(preview.has('freshman')||preview.has('education')):Number(me.class_year)===year+(semester.startsWith('Fall')?4:3);
 const pitches=(pitchWorkspace.pitches||[]).filter(pitchIsCurrent),own=pitches.filter(p=>(p.team_members||[]).some(m=>(m.member_id||m.id)===me.id));
 const assigned=(sectorTeamData.members||[]).filter(m=>(m.member_id||m.id)===me.id).map(m=>m.sector);
 const sectors=preview&&flags.sectors.length?flags.sectors:[...new Set([...own.map(p=>p.sector),...assigned])];
 return {me,board:preview?flags.board:!!me.board_member,education:freshman&&!!opsAccess.education_visible,sectors,pitches:preview&&flags.sectors.length?pitches.filter(p=>flags.sectors.includes(p.sector)):own};
}
function dashboardRoleCard(id,title,href){
 let card=document.getElementById(id);if(!card){card=attNode('article',undefined,'dash-card');card.id=id;card.append(attNode('h3'),attNode('div'));dashboardSummaryGrid.append(card)}
 dashboardShortcut(card,title,href);card.hidden=false;card.querySelector('div').replaceChildren();return card.querySelector('div');
}
function renderRoleDashboard(){
 const context=dashboardRoleContext();if(!context)return;
 for(const id of ['dashboard-team-card','dashboard-education-card','dashboard-board-card']){const card=document.getElementById(id);if(card)card.hidden=true}
 if(context.sectors.length){
  const pitch=context.pitches[0],sector=pitch?.sector||context.sectors[0],body=dashboardRoleCard('dashboard-team-card','Pitch Team',pitch?'#pitch/'+pitch.id:'#desk/'+encodeURIComponent(sector));
  const row=attNode('div',undefined,'dashboard-team-summary'),art=document.querySelectorAll('.sector-card')[sixDesks.indexOf(sector)]?.querySelector('.sector-art img');
  if(art){const img=document.createElement('img');img.src=art.src;img.alt=sector+' sector';img.className='dashboard-team-logo';row.append(img)}
  const copy=attNode('div');copy.append(attNode('strong',sector),attNode('p',pitch?pitchLabel(pitch):'Your sector team','subtle'));row.append(copy);body.append(row);
  if(pitch)body.append(attNode('small',pitchStages[pitch.stage]||'View your current pitch','subtle'));
  for(const other of context.pitches.slice(1)){const link=attNode('a',pitchLabel(other),'dashboard-detail-link');link.href='#pitch/'+other.id;body.append(link)}
 }
 if(context.education){const body=dashboardRoleCard('dashboard-education-card','Education','#education');const pending=(educationData.quizzes||[]).filter(q=>q.published&&!q.submitted_at&&q.cohort==='freshman');body.append(attNode('strong',pending.length?pending.length+' assigned quiz'+(pending.length===1?'':'zes'):'Your Education workspace'),attNode('p','Sessions, quizzes and course materials.','subtle'))}
 if(context.board){const body=dashboardRoleCard('dashboard-board-card','Board','#board'),count=boardRequestRows.filter(r=>r.status==='pending').length;body.append(attNode('strong',String(count),'dashboard-request-number'),attNode('p','absence request'+(count===1?'':'s')+' pending','subtle'));body.append(attNode('small','Open Board Viewer','subtle'));document.getElementById('dashboard-board-card').querySelector('.dashboard-card-link').onclick=()=>setBoardPane('requests')}
 sizeDashboardSummaries();
}
const roleDashboardLoad=loadDashboard;loadDashboard=async function(...args){await roleDashboardLoad(...args);renderRoleDashboard()};
const roleDashboardPitches=refreshPitches;refreshPitches=async function(...args){await roleDashboardPitches(...args);renderRoleDashboard()};
const roleDashboardOperations=initOperations;initOperations=async function(...args){await roleDashboardOperations(...args);renderRoleDashboard()};
const roleDashboardBoard=refreshBoard;refreshBoard=async function(...args){await roleDashboardBoard(...args);renderRoleDashboard()};
renderRoleDashboard();
