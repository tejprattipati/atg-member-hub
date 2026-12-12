function alumniRoleLocation(a){
 const entries=Array.isArray(a.experience)?a.experience:[];
 const norm=v=>String(v||'').toLowerCase().replace(/[^a-z0-9]/g,'');
 const current=entries.filter(e=>alumniBrandKey(e.company)===alumniBrandKey(a.company)&&/present|current/i.test(e.dates||''));
 const exact=current.find(e=>norm(e.title)===norm(a.job_title));
 const role=exact||(current.length===1?current[0]:null);
 let place=String(role?.location||'').trim();
 if(/^(?:on-site|hybrid|remote)$/i.test(place))return ''; 
 if(/^New York (?:City )?(?:Metro Area|Metropolitan Area)(?:, NY)?$/i.test(place))place='New York, NY';
 return place;
}
function alumniBrandKey(value){const raw=String(value||'').toLowerCase().normalize('NFKD').replace(/\([^)]*\)/g,'').replace(/\b(incorporated|inc|llc|ltd|limited|lp|plc|the|co)\b/g,'').replace(/[^a-z0-9]/g,'');return alumniBrandAliases[raw]||raw}
function alumniCompanyTile(company,student=false){if(/^(?:stealth(?: startup)?|startups?|building (?:a )?startup|undisclosed)$/i.test(String(company||'').trim()))company='Stealth Startup';const tile=document.createElement('span');tile.className='alumni-company-tile';tile.setAttribute('aria-hidden','true');const initials=String(company||'').split(/\s+/).filter(w=>!['the','&','of'].includes(w.toLowerCase())).map(w=>w[0]).slice(0,2).join('').toUpperCase();const fallback=()=>{tile.replaceChildren();if(initials){tile.textContent=initials;return}const svg=document.createElementNS('http://www.w3.org/2000/svg','svg');svg.setAttribute('viewBox','0 0 24 24');svg.setAttribute('fill','none');svg.setAttribute('stroke','currentColor');svg.setAttribute('stroke-width','1.5');const path=document.createElementNS('http://www.w3.org/2000/svg','path');path.setAttribute('d',student?'M2 9l10-5 10 5-10 5-10-5zm4 2v6c4 3 8 3 12 0v-6M22 9v8':'M4 21V5h16v16M2 21h20M8 9h2m4 0h2M8 13h2m4 0h2M10 21v-4h4v4');svg.append(path);tile.append(svg);tile.title=student?'School not listed':'Employer not listed'};fallback();const src=alumniCompanyLogos[alumniBrandKey(company)];if(src){const img=document.createElement('img');img.alt='';img.loading='lazy';img.src=src;img.onerror=fallback;tile.replaceChildren(img)}return tile}
const renderAlumniWithoutLogos=renderAlumni;
renderAlumni=function(){renderAlumniWithoutLogos();const term=$('alumni-search').value.trim().toLowerCase(),year=$('alumni-class').value,company=$('alumni-company').value,city=$('alumni-city').value,rows=alumniRows.filter(a=>(!year||String(a.graduation_year)===year)&&(!company||a.company===company)&&(!city||a.city===city)&&[a.full_name,a.job_title,a.company,a.city].some(v=>String(v||'').toLowerCase().includes(term)));[...$('alumni-cards').children].forEach((card,i)=>{const person=rows[i];if(!person)return;const lines=[...card.children].filter(e=>e.tagName==='SPAN');let cursor=0;if(person.job_title)lines[cursor++]?.classList.add('alumni-card-role');if(person.company)lines[cursor++]?.classList.add('alumni-card-company');lines[cursor]?.classList.add('alumni-card-meta');card.append(alumniCompanyTile(person.company||(/startup|stealth/i.test(person.job_title||'')?'Stealth Startup':''),/master|student|candidate|doctor of medicine/i.test(person.job_title||'')))})};
// Career details come only from the protected alumni API.
showAlumnus=function(a){
 previousFocus=document.activeElement;
 $('alumni-name').textContent=a.full_name;
 $('alumni-year').textContent=a.graduation_year?'Class of '+a.graduation_year:'';
 const out=$('alumni-experience');out.replaceChildren();
 const items=Array.isArray(a.experience)&&a.experience.length?a.experience:(a.job_title||a.company?[{title:a.job_title,company:a.company,location:a.city}]:[]);
 let lastCompany=null,group=null;
 for(const item of items){
  const company=item.company||'';
  if(!group||alumniBrandKey(company)!==lastCompany){
   group=document.createElement('section');group.className='alumni-employer';
   const heading=document.createElement('div');heading.className='alumni-employer-heading';const name=document.createElement('h4');name.textContent=company||item.title||'';heading.append(alumniCompanyTile(company),name);group.append(heading);out.append(group);lastCompany=alumniBrandKey(company);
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

// Filters must use the enhanced renderer, preserving logos and text hierarchy.
$('alumni-search').oninput=renderAlumni;
['alumni-class','alumni-company','alumni-city'].forEach(id=>$(id).onchange=renderAlumni);
setAlumniMode('cards');
