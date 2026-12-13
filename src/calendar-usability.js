// Titles are editable for every event type; presets are suggestions, never restrictions.
const eventTitle=$('calendar-create-name');
const eventTitleHint=attNode('p','Choose a name your participants will recognize.','scheduler-title-hint');
eventTitleHint.id='scheduler-title-hint';eventTitle.setAttribute('aria-describedby',eventTitleHint.id);eventTitle.after(eventTitleHint);
let schedulerSuggestedTitle='';
function suggestEventTitle(){
 const group=calendarAccess.groups.find(g=>g.group_key===$('calendar-create-group').value);if(!group)return;
 eventTitle.readOnly=false;eventTitle.disabled=false;
 const pitch=(pitchWorkspace.pitches||[]).find(p=>p.id===$('calendar-create-pitch').value);
 const suggestion=group.event_type==='pitch'&&pitch?[pitch.sector,pitchLabel(pitch),'Pitch'].filter(Boolean).join(' · '):group.label;
 if(!schedulerEditing&&(!eventTitle.value.trim()||eventTitle.value===schedulerPresetTitle||eventTitle.value===schedulerSuggestedTitle))eventTitle.value=suggestion;
 schedulerSuggestedTitle=suggestion;
 eventTitle.placeholder=group.event_type==='recruiting'?'e.g. Winter 2027 Information Session':group.event_type==='pitch'?'e.g. TMT · Palantir (PLTR) Pitch':'Name this event';
 eventTitleHint.textContent=group.event_type==='recruiting'?'Name the recruiting event, such as Coffee Chats, Information Session, or Interviews.':group.event_type==='pitch'?'Include the sector and stock. Selecting a pitch suggests a title you can customize.':'You can edit this title. The event type controls its participants and permissions.';
}
const titleGroupUpdate=updateCalendarCreateGroup;updateCalendarCreateGroup=function(){titleGroupUpdate();suggestEventTitle()};
$('calendar-create-pitch').addEventListener('change',suggestEventTitle);

// A dashboard glance, independent of the full calendar's selected month and view.
let miniMonth=new Date(new Date().getFullYear(),new Date().getMonth(),1),miniCalendarSequence=0;
const miniCalendar=attNode('article',undefined,'dash-card dashboard-mini-calendar');miniCalendar.id='dashboard-mini-calendar';
const miniHeader=attNode('div',undefined,'dashboard-mini-heading'),miniTitle=attNode('h3','Calendar'),miniOpen=attNode('a','Open Calendar','button-light');miniOpen.href='#calendar';miniHeader.append(miniTitle,miniOpen);
const miniNavigation=attNode('div',undefined,'dashboard-mini-navigation'),miniMonthLabel=attNode('strong'),miniDays=attNode('div',undefined,'dashboard-mini-days');miniDays.setAttribute('aria-label','Calendar dates');
for(const direction of [-1,1]){const b=attNode('button',undefined,'button-light');b.type='button';b.setAttribute('aria-label',(direction<0?'Previous':'Next')+' dashboard month');b.append(portalArrowIcon(direction<0?'left':'right'));b.onclick=()=>{miniMonth=new Date(miniMonth.getFullYear(),miniMonth.getMonth()+direction,1);loadDashboardMiniCalendar()};miniNavigation.append(b);if(direction<0)miniNavigation.append(miniMonthLabel)}
miniCalendar.append(miniHeader,miniNavigation,miniDays);dashboardWorkspace.prepend(miniCalendar);
const dashboardSecondary=$('dashboard').querySelector('.dashboard-secondary');dashboardSecondary.classList.add('dashboard-quick-updates');dashboardSecondary.prepend(dashboardSecondary.lastElementChild);dashboardWorkspace.append(dashboardSecondary);
async function loadDashboardMiniCalendar(){
 const seq=++miniCalendarSequence,y=miniMonth.getFullYear(),m=miniMonth.getMonth();miniMonthLabel.textContent=miniMonth.toLocaleDateString('en-US',{month:'long',year:'numeric'});
 const key=y+'-'+String(m+1).padStart(2,'0'),next=new Date(y,m+1,1),end=next.getFullYear()+'-'+String(next.getMonth()+1).padStart(2,'0')+'-01T00:00';
 try{const rows=await client.events(new Date(detroitISO(key+'-01T00:00')),new Date(detroitISO(end)));if(seq!==miniCalendarSequence)return;miniDays.replaceChildren();for(const name of ['S','M','T','W','T','F','S'])miniDays.append(attNode('span',name,'dashboard-mini-weekday'));for(let i=0;i<new Date(y,m,1).getDay();i++)miniDays.append(attNode('span'));
 for(let d=1;d<=new Date(y,m+1,0).getDate();d++){const date=key+'-'+String(d).padStart(2,'0'),hasEvent=rows.some(e=>calendarDayKey(e.starts_at)===date),b=attNode('button',undefined,'dashboard-mini-day');b.type='button';b.append(attNode('span',String(d)));if(hasEvent)b.append(attNode('i',undefined,'dashboard-mini-dot'));if(date===calendarDayKey(new Date()))b.setAttribute('aria-current','date');b.setAttribute('aria-label',new Date(date+'T12:00:00Z').toLocaleDateString('en-US',{weekday:'long',month:'long',day:'numeric',year:'numeric',timeZone:'UTC'})+(hasEvent?', events scheduled':'')+', open day view');b.onclick=()=>{calendarSelectedDay=date;schedulerAnchor=date;location.hash='#calendar';schedulerSetView('day')};miniDays.append(b)}
 }catch(e){if(seq===miniCalendarSequence)miniDays.replaceChildren(attNode('p','Calendar unavailable. Open Calendar to retry.','subtle'))}
}
const compactDashboardShowHub=showHubTab;showHubTab=function(){compactDashboardShowHub();$('meeting-grid').prepend($('calendar'));const onDashboard=$('dashboard').style.display!=='none';if(onDashboard){$('calendar').style.display='none';$('meeting-grid').style.display='none';loadDashboardMiniCalendar()}};
const compactDashboardLoad=loadDashboard;loadDashboard=async function(...args){await compactDashboardLoad(...args);if($('dashboard').style.display!=='none')await loadDashboardMiniCalendar()};

// Fill the spare slot only when the responsive summary becomes two columns.
function fillDashboardPitchGap(){const grid=$('dashboard').querySelector('.dash-grid'),stack=grid?.querySelector('.dash-summary-stack');if(!grid||!stack)return;const columns=getComputedStyle(grid).gridTemplateColumns.split(' ').filter(Boolean);grid.classList.toggle('dashboard-two-column-fill',columns.length===2&&getComputedStyle(stack).display==='contents')}
new ResizeObserver(fillDashboardPitchGap).observe($('dashboard').querySelector('.dash-grid'));window.addEventListener('resize',fillDashboardPitchGap);fillDashboardPitchGap();
