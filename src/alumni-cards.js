function alumniBrandKey(value){const raw=String(value||'').toLowerCase().normalize('NFKD').replace(/\([^)]*\)/g,'').replace(/\b(incorporated|inc|llc|ltd|limited|lp|plc|the|co)\b/g,'').replace(/[^a-z0-9]/g,'');return alumniBrandAliases[raw]||raw}
function alumniCompanyTile(company){const tile=document.createElement('span');tile.className='alumni-company-tile';tile.setAttribute('aria-hidden','true');const initials=String(company||'').split(/\s+/).filter(w=>!['the','&','of'].includes(w.toLowerCase())).map(w=>w[0]).slice(0,2).join('').toUpperCase();tile.textContent=initials||'—';const src=alumniCompanyLogos[alumniBrandKey(company)];if(src){const img=document.createElement('img');img.alt='';img.loading='lazy';img.src=src;img.onerror=()=>{tile.textContent=initials||'—'};tile.replaceChildren(img)}return tile}
const renderAlumniWithoutLogos=renderAlumni;
renderAlumni=function(){renderAlumniWithoutLogos();const term=$('alumni-search').value.trim().toLowerCase(),year=$('alumni-class').value,company=$('alumni-company').value,city=$('alumni-city').value,rows=alumniRows.filter(a=>(!year||String(a.graduation_year)===year)&&(!company||a.company===company)&&(!city||a.city===city)&&[a.full_name,a.job_title,a.company,a.city].some(v=>String(v||'').toLowerCase().includes(term)));[...$('alumni-cards').children].forEach((card,i)=>{const person=rows[i];if(!person)return;const lines=[...card.children].filter(e=>e.tagName==='SPAN');let cursor=0;if(person.job_title)lines[cursor++]?.classList.add('alumni-card-role');if(person.company)lines[cursor++]?.classList.add('alumni-card-company');lines[cursor]?.classList.add('alumni-card-meta');if(person.company)card.append(alumniCompanyTile(person.company))})};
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

setAlumniMode('cards');
