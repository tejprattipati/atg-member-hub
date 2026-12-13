// Flatten the visual summary into real grid children, so odd wrapper placement cannot leave holes.
const dashboardSummaryGrid=$('dashboard').querySelector('.dash-grid');
const summaryStack=dashboardSummaryGrid.querySelector('.dash-summary-stack');if(summaryStack)summaryStack.replaceWith(...summaryStack.children);
function sizeDashboardSummaries(){const width=dashboardSummaryGrid.getBoundingClientRect().width;const columns=width>=960?4:width>=340?2:1;dashboardSummaryGrid.style.setProperty('--dashboard-summary-columns',columns);dashboardSummaryGrid.classList.remove('dashboard-two-column-fill')}
new ResizeObserver(sizeDashboardSummaries).observe(dashboardSummaryGrid);sizeDashboardSummaries();
// Use a single clean close icon; focus remains visible for keyboard navigation.
const schedulerCloseIcon=document.createElementNS('http://www.w3.org/2000/svg','svg');schedulerCloseIcon.setAttribute('viewBox','0 0 24 24');schedulerCloseIcon.setAttribute('aria-hidden','true');schedulerCloseIcon.innerHTML='<path d="m6 6 12 12M18 6 6 18" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/>';$('calendar-create-close').replaceChildren(schedulerCloseIcon);
