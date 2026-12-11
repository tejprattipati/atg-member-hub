// A member's summary always comes from their own protected attendance record.
function renderDashboardAbsences(data){
 const out=$('dashboard-absences');out.replaceChildren();
 const events=(data.events||[]).filter(e=>new Date(e.ends_at||e.starts_at)<=new Date());
 const excused=events.filter(e=>e.status==='excused').length,unexcused=events.filter(e=>e.status==='unexcused').length;
 const value=attNode('strong',String(excused+unexcused),'dash-absence-number');
 const label=attNode('span','Recorded absences','dash-absence-label');
 const detail=attNode('p',excused+' excused · '+unexcused+' unexcused','dash-absence-detail');
 const link=attNode('a','View attendance →','dash-attendance-link');link.href='#attendance-section';
 out.append(value,label,detail,link);
}
function showDirectoryPhone(name,number){
 $('directory-phone-name').textContent=name;
 $('directory-phone-number').textContent=number;
 $('directory-phone-feedback').textContent='';
 $('directory-phone-copy').onclick=async()=>{try{await navigator.clipboard.writeText(number);$('directory-phone-feedback').textContent='Number copied.'}catch{$('directory-phone-feedback').textContent='Select the number above to copy it.'}};
 $('directory-phone-dialog').showModal();
}
$('directory-grid').addEventListener('click',e=>{const phone=e.target.closest('button[data-phone-number]');if(!phone)return;e.preventDefault();const card=phone.closest('.member-card');showDirectoryPhone(card.querySelector('.member-info>strong').textContent,phone.dataset.phoneNumber)});
$('directory-phone-close').onclick=()=>$('directory-phone-dialog').close();
$('directory-phone-dialog').addEventListener('click',e=>{if(e.target===$('directory-phone-dialog')){const r=e.target.getBoundingClientRect();if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom)e.target.close()}});
