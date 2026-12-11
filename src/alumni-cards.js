// Career details come only from the protected alumni API.
showAlumnus=function(a){
 previousFocus=document.activeElement;
 $('alumni-name').textContent=a.full_name;
 $('alumni-year').textContent=a.graduation_year?'Class of '+a.graduation_year:'';
 const out=$('alumni-experience');out.replaceChildren();
 const heading=document.createElement('h3');heading.className='alumni-history-heading';heading.textContent='Experience';out.append(heading);
 const items=Array.isArray(a.experience)&&a.experience.length?a.experience:(a.job_title||a.company?[{title:a.job_title,company:a.company,location:a.city}]:[]);
 let lastCompany=null,group=null;
 for(const item of items){
  const company=item.company||'';
  if(!group||company!==lastCompany){
   group=document.createElement('section');group.className='alumni-employer';
   const name=document.createElement('h4');name.textContent=company||item.title||'';group.append(name);out.append(group);lastCompany=company;
  }
  const role=document.createElement('article');role.className='alumni-career-role';
  if(company&&item.title){const title=document.createElement('p');title.className='alumni-career-title';title.textContent=item.title;role.append(title)}
  if(item.dates){const date=document.createElement('p');date.className='alumni-career-dates';date.textContent=item.dates;role.append(date)}
  if(item.location){const place=document.createElement('p');place.className='alumni-career-location';place.textContent=item.location;role.append(place)}
  group.append(role);
 }
 if(!items.length){const empty=document.createElement('p');empty.className='subtle';empty.textContent='No experience listed yet.';out.append(empty)}
 const link=$('alumni-link');link.classList.add('hidden');link.classList.add('alumni-profile-link');
 try{const url=new URL(a.linkedin_url);if(url.protocol==='https:'&&(url.hostname==='linkedin.com'||url.hostname.endsWith('.linkedin.com'))){link.href=url.href;link.target='_blank';link.rel='noopener noreferrer';link.classList.remove('hidden')}}catch{}
 $('alumni-drawer').classList.remove('hidden');$('alumni-close').focus();
};
