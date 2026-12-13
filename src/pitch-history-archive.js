// Archive records preserve unknown results and distinguish design examples.
renderPitchHistory=function(){
 const root=$('integrated-pitch-history');root.replaceChildren();
 const sort=rows=>[...rows].sort((a,b)=>String(b.presentation_month).localeCompare(String(a.presentation_month))||a.title.localeCompare(b.title));
 const actual=sort(integratedHistory.filter(p=>!p.illustrative)),examples=sort(integratedHistory.filter(p=>p.illustrative));
 function card(p){
  const article=attNode('article',undefined,'historical-pitch-card'),head=attNode('div',undefined,'card-heading'),copy=attNode('div');
  const date=p.presentation_label||new Date((p.presentation_date||p.presentation_month)+'T12:00:00Z').toLocaleDateString('en-US',{month:'long',...(p.presentation_date?{day:'numeric'}:{}),year:'numeric',timeZone:'UTC'});
  copy.append(attNode('small',date,'eyebrow'),attNode('h3',pitchLabel(p)));head.append(copy,attNode('span',p.ic_decision==='approved'?'IC · Yes':p.ic_decision==='declined'?'IC · No':'IC · Not Recorded','historical-ic-result'));article.append(head);
  if(p.yes_count==null||p.no_count==null)article.append(attNode('p','Club voting results were not recorded in the available archive.','subtle'));else article.append(pitchVoteChart(p.yes_count,p.no_count));
  if(p.source_note)article.append(attNode('p',p.source_note,'historical-source-note subtle'));
  const links=attNode('div',undefined,'pitch-material-links');for(const [url,label,type]of [[p.deck_url,'Open Deck','powerpoint'],[p.model_url,'Open DCF Model','excel']])if(url){const link=pitchMaterialLink(type==='powerpoint'?'deck':'model',url);link.children[1].textContent=label.toUpperCase();links.append(link)}if(links.children.length)article.append(links);
  return article;
 }
 function list(rows,target,collapse){for(const [index,p]of rows.entries()){if(collapse&&index===2){const older=attNode('details',undefined,'historical-older');older.append(attNode('summary','Show Older Pitches ('+(rows.length-2)+')'));const grid=attNode('div',undefined,'historical-pitch-grid');older.append(grid);target.append(older);target=grid}target.append(card(p))}}
 list(actual,root,true);if(!actual.length)attEmpty(root,'No historical pitches','Completed investment decisions will appear here.');
 if(examples.length){const details=attNode('details',undefined,'historical-older historical-design-examples');details.append(attNode('summary','Design Examples ('+examples.length+')'),attNode('p','Illustrative results supplied for the original layout preview. These are separate from the verified archive.','subtle'));const grid=attNode('div',undefined,'historical-pitch-grid');details.append(grid);list(examples,grid,false);root.append(details)}
};
