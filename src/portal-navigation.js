// Use explicit parent destinations instead of browser history, which may lead back to sign-in.
for(const id of ['calendar','attendance-section','education','pitches-section','voting','profile','current-members','alumni-section','board']){
 const section=$(id);if(!section||section.querySelector(':scope > .portal-back-link'))continue;
 const back=document.createElement('a');back.className='portal-back-link';back.href='#dashboard';back.textContent='← Back to Dashboard';section.prepend(back);
}
const pitchBack=$('pitch-detail-back');pitchBack.classList.add('portal-back-link');pitchBack.textContent='← Back to Pitch Teams';
const alumniReturn=document.createElement('button');alumniReturn.type='button';alumniReturn.className='portal-back-link';alumniReturn.textContent='← Back to Alumni';alumniReturn.onclick=closeAlumni;document.querySelector('.alumni-detail').prepend(alumniReturn);
