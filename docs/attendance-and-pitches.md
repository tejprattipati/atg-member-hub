# Attendance and pitch operations

Attendance opens on Winter 2027 and follows the selected semester. The calendar filters the history by date; meeting-type and status filters combine with it. Summary percentages use recorded, completed meetings only. A missing attendance record is shown as Not recorded, never inferred as an absence.

Members can request an absence or report a correction to a past meeting. Both appear in Your requests. Board members can view and update a selected member’s attendance. Review requests lives in the Board tab and includes pending, approved, and denied filters plus an optional response. Approving a correction updates attendance through the existing audited recording function. Approving an absence marks the meeting excused unless the member is already recorded present. Existing denial-notification behavior is preserved.

No historical attendance data was imported by this change. Existing records are returned automatically by the workspace function. Private tables remain inaccessible directly, and all functions resolve the signed-in active member on the server. Non-board members cannot read another member’s attendance or review requests.

Pitch decks and models are HTTPS links. Board members can edit materials for any pitch. The President can assign and remove a desk’s material editors in Board → Desk material permissions. Desk editors can edit only pitches assigned to that desk; these assignments do not grant board privileges.

The five workflow stages are Stock Selection, Diligence, Pitching, Voting, and Investment Committee. A pitch linked to a meeting agenda advances to Pitching; an open linked poll takes precedence and displays Voting. Closing a vote with more Yes than No votes advances it to IC. A closed vote without a positive result stays at Voting complete. IC approval records the pitch in the Portfolio state; only members of the private Investment Committee role can record that decision. This changes portal records, not brokerage holdings.

The Board can create meetings with a pitch on the agenda, open or close voting, and update base workflow stages. Desk and pitch statuses are derived from those linked records and refresh while the hub is active. Vista’s existing open poll is linked to its pitch record and the sample deck and model already published on the public ATG site.

Validation included rollback-only database checks for correction approval, duplicate prevention, member isolation, anonymous denial, board/desk material permissions, agenda-driven stages, voting transitions, and IC-only portfolio decisions. UI checks covered calendar filtering, member selection, correction submission, request review, material edits, and a 390 px phone viewport. Test fixtures were rolled back or kept in a local-only mock preview.
