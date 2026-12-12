let ratesShowBoth=false;
function updateAdaptiveRates(){const card=$('dashboard-rate-card'),rect=card.getBoundingClientRect();if(!rect.width||!rect.height)return;const both=window.matchMedia('(min-width:1051px)').matches&&rect.width>=340&&rect.height>=640&&rect.height>rect.width*1.2;if(both===ratesShowBoth)return;ratesShowBoth=both;card.classList.toggle('rates-show-both',both);renderRates()}
new ResizeObserver(updateAdaptiveRates).observe($('dashboard-rate-card'));
