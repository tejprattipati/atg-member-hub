# Attendance sessions and pitch teams

Attendance rosters are generated server-side from each scheduled event's semester, education track, and linked pitch. No typed team names or client-side audience selector is used for recording attendance.

- Freshman education includes freshmen; professional development includes sophomores.
- General and pitch meetings include freshmen and sophomores, grouped into sector heads, presenting pitch team, freshmen and sophomores without duplicate rows.
- Juniors and seniors remain directory members but are excluded from attendance records and recording controls. Existing historical records are preserved.
- A linked pitch's assigned profiles determine the presenting group and own-pitch flag. Changes to the team update its scheduled rosters automatically. Recorded own-pitch flags are preserved for historical policy calculations.
- Board members assign profiles and a team-specific Sector Head designation from Board > Assign pitch teams. This designation does not grant broader portal permissions. Sophomores are Senior Analysts; freshmen are Analysts, derived from the pitch semester.
- A meeting with a pitch must link its pitch under Schedule a meeting. Session rosters do not mark anyone absent merely because a meeting is scheduled.

Freshmen have two excused and two unexcused absences per semester. Sophomores have two excused and three unexcused absences. Excess absences in each category generate membership strikes. A freshman's missed own pitch without notice is an immediate strike. Sector heads have two excused general-meeting absences; a general-meeting absence without notice or an excused absence beyond that allowance earns a sector-head strike. Manual participation strikes remain separate records. Three membership strikes or two sector-head strikes require board review; access is not automatically removed.

Both session rosters and assignment mutations require existing board access. All private tables retain RLS with direct anonymous/authenticated access revoked. Signed headshots are resolved only inside the authenticated client. The December 11 verification used transaction-scoped fixtures and rolled them back; no member attendance was invented.
