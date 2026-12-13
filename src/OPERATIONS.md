# Portal operations

## Attendance and discipline

Board → Requests reviews excuses and corrections. Board → Strikes & reviews records participation strikes, shows automatic and manual history, voids erroneous manual records with a reason, and reviews threshold cases. Members see their own history in Attendance.

Freshmen have two excused and two unexcused allowances separately per semester. Sophomores have two excused and three unexcused. Extra absences in each category produce membership strikes. A freshman missing their own pitch without advance notice receives an immediate strike. General-meeting sector heads have two excused allowances; no-notice absences are immediate sector-head strikes. Junior and senior attendance is excluded. Membership removal at three strikes and sector-head removal at two require a Board decision. Decisions and corrections are audited; role removal preserves historical attendance and membership removal preserves records.

## Roles

Board → Roles is available to the President, VP Internal Relations, and explicitly authorized full-access managers Ava Goldsmith and Amelia Kayi. Changes are validated on the server. The President and the operator's own role are protected; the editor cannot appoint another President. Sector-head role updates also update desk-material permissions. Removed members can be restored with a recorded reason. Recent role changes show the previous/new role, operator and timestamp.

## Education

Education is visible only to privately tagged semester participants and its managers: Tej Prattipati, Chris Louie, Ava Goldsmith, and Amelia Kayi. Untagged members, including other Board members, are rejected by the Education dashboard API. All freshmen receive the private tag by default; a saved inactive tag overrides that default. This tag is not included in directory responses. The Responses & scores member dropdown is built from active Education participants, including those with no attempts, and is visible only to education managers. These four managers create quizzes, manage private semester enrollment from Participants, and see class response/score history. Enrollment changes require a reason and are audited. Removing a participant preserves submissions. Responses & scores includes every active participant assigned to a published quiz, with Scheduled, Not started, In progress, Submitted, or Not submitted status; no attempt is silently treated as a zero. Quizzes can target freshmen or sophomore professional development; explicitly assigned sophomore sessions appear to that cohort. Each student sees only their own attempts and results.

A quiz has an opening/closing window, time limit, questions, points and answer key. All dates are entered in America/Detroit. Answers autosave, deadlines and grading are enforced on the server, and expired attempts grade saved answers. A key is withheld until the session closes. A low-score strike cutoff is disabled by default and can be explicitly configured per quiz. One attempt can create at most one strike. Scores remain private to the student and education managers.

## ATG Bot delivery

The ATG Helper Bot Google Apps Script deployment authenticates as tprattip@umich.edu and sends branded notices exclusively from the verified alias atghelperbot@umich.edu. Both From and Reply-To are fixed to that alias. It uses Gmail send-only access, does not read the inbox, and does not change Gmail settings or defaults. The ten-minute trigger invokes the existing signed-in-code Edge Function's secret-protected attendance branch. Supabase service credentials remain in the server environment; the static site never receives them. The existing sign-in webhook signature validation is preserved.

The queue supports allowance warnings, strikes, pending Board threshold alerts, decisions, and denied excuses. Claims are leased, failed delivery retries with backoff, and per-message receipts suppress duplicates. Corrected or superseded notices are revalidated before delivery. A denied request's note and meeting details are included. Mail quota defers sending rather than silently dropping messages. The test helper emails only the President with a clearly marked test message. Board → Email delivery displays the latest 200 notices for the selected semester, with sent, queued, sending, deferred, failed and cancelled states. Board can request a retry of an unsent notice with a recorded reason. Sent or cancelled notices and active delivery claims cannot be retried. The retry preserves the message ID and sender receipt, preventing duplicate sends.

Source: integrations/atg-bot/Code.gs and supabase/functions/atg-send-code/index.ts. No deployed secrets are stored in these files. Migrations must run in timestamp order; the final enable migration grants only server-checked application functions. Direct private-table access and notification-worker functions remain unavailable to browser clients.

## Verification

`tests/operations.sql` runs all fixtures inside a rolled-back transaction. It checks role restrictions, private grades and answer keys, cohort targeting, deadline grading, duplicate prevention, strike correction/removal/restoration, notice timing, queue leases and private sender access. `tests/test-mailer.cjs` verifies template escaping, secret checks, ATG Bot sender enforcement, quota handling and receipt deduplication with mocks. No real disciplinary notices or member changes are used as test fixtures.


## Calendar and personal Google Calendar subscriptions

The portal calendar supports month/agenda views, meeting-type filtering, day selection, month navigation, and meeting details. Detroit time is used consistently for calendar placement, creation and editing. Board can create and edit every meeting type, including private IC meetings. Meetings with recorded attendance or pending absence requests cannot be changed through the calendar editor, preserving the associated records. Cancelling an unrecorded meeting removes it from the active calendar and attendance-session picker, while keeping an audit trail and a cancellation record for calendar subscribers.

Link calendar creates a unique read-only feed for the signed-in member. The member adds that URL using Google Calendar → Other calendars + → From URL. Each feed evaluates the member’s current roles on every request. General/pitch meetings are shared with all members; Board, sector-head, Education and IC meetings follow the relevant permissions. All Board members have calendar management access. Inactive memberships and revoked/reset links stop feed access. Google controls its own subscription-refresh schedule; this is a subscription, not a two-way Google editing connection.

A SHA-256 hash validates each random calendar token. The sharing token is also retained in the private subscription row so its signed-in owner can copy the same URL again without breaking an existing subscription. Direct table access remains denied to browser clients; the authenticated subscription RPC returns only the caller’s own URL. Browser clients cannot read the subscription table or call the service-only feed-data RPC. The Edge Function performs the token lookup server-side and returns calendar data only. It has no member-directory contacts, quiz scores, or attendance details. Tokens and full feed URLs must never be logged. Deploy `supabase/functions/atg-calendar-feed/index.ts`; disable platform JWT verification only for this token-protected function. The final subscription-enable migration activates the own-member URL-generation RPC after access tests.

## Pitch teams, materials and IC

Desk cards keep their member lists collapsed by default. Expanding a desk shows its teams; selecting a team opens `#pitch/<id>` with the stage pipeline, real member profiles, stock/exchange/ticker, deck/model links, voting and authorized management controls. OPEN DECK and OPEN MODEL use inline PowerPoint/Excel file icons. Board can assign teams and edit all materials; desk heads can edit their desk’s materials. Analyst/Senior Analyst labels follow freshman/sophomore standing. Assignment and material changes are audited.

Linked, uncancelled calendar agendas set Pitching. Open polls set Voting; a closed majority-Yes poll advances to IC; IC approval sets Portfolio. Cancelling an agenda does not leave a phantom Pitching stage. IC membership is an independent private permission, managed by the President or VP Internal in Roles. It never replaces a person’s public role or appears on directory cards. IC members see private IC meetings and may record committee decisions; all Board members can manage IC calendar events.

`tests/calendar-pitch.sql` uses rollback-only fixtures to test linked team attendance buckets, material permissions, exchange labels, agenda/vote/IC stage transitions, private IC assignment, role-filtered feeds, token rotation/revocation, Board calendar editing, cancellation and retained attendance. `tests/test-calendar-feed.cjs` checks the encoder and request handler with mocks: UTC dates, escaping and line folding, fixed event IDs, rejected invalid/revoked tokens and private response headers. No test pitch, meeting, member, vote, subscription, or disciplinary action is retained.


## Role-based creation and meeting participants

The calendar’s Create event button lists only server-authorized groups. Board members can create and edit every group. Education managers can create Education sessions, private IC members can create IC meetings, and sector/desk heads can create meetings for their authorized head/desk groups. Non-Board creators can edit only their own events while retaining the required role; they cannot move an event into another group. Regular members can view permitted meetings without receiving organization-wide scheduling rights. The Board remains able to manage all events.

Participant lists are computed from the group. General/pitch meetings include all active current members in graduation years 2027–2030, including juniors and seniors whose attendance is not tracked. Other groups use Board, private Education enrollment, private IC membership, or desk/team assignments as appropriate. Names, public roles, class years and headshots are shown only after an event-visibility check; participant responses exclude email, phone and private role flags. Participant lists are not sent as Google Calendar invitation/attendee lists.

Group-specific creation and management live in the protected calendar API, not client-only dropdown checks. Internal desk meetings linked to a pitch do not advance its presentation stage. `tests/calendar-groups.sql` verifies group ownership, blocked cross-group creation/editing, private IC participants, Board-wide management and all-current-member participant coverage using rolled-back fixtures.

`tests/education-access.sql` verifies the four managers, Ava/Amelia full-access permissions, denial for an untagged Board member, and private student results using rollback-only fixtures. Full-access tags are private and do not change public directory titles.

## Calendar, sectors, IC and member editing

Apply migrations in this order after the original scheduler: `group-rosters.sql`, `custom-meetings.sql`, `sector-desks.sql`, `ic-voting.sql`, `member-information.sql`.

- Group rosters are restricted to President, VP Internal and VP Operations. Recruitment was intentionally omitted.
- All Board members can maintain member information and positions. The President and an editor's own position are protected. Role changes are audited; membership removal is reversible.
- Sector rosters apply to active stocks and new pitches. Completed attendance records and approved historical stocks are preserved.
- Board and the appropriate sector heads manage desk stocks, ticker/exchange, private deck/model uploads, links and workflow stage. Uploads use a private Storage bucket; public pages never receive file keys or membership data.
- Member voting remains separate from the committee's discussed decision. Every closed member poll reaches IC, regardless of its tally. Any IC member can record the decision. IC approval takes precedence; Board then records the fund addition in portal tracking.
- ATG Bot queues a non-voter reminder at 10:30 AM Eastern the day before the seven-day poll closes. IC members are included as regular member voters. A completed ballot, closed poll or disabled member cancels a queued reminder.
- Role Selector is an in-memory, read-only view preview. It is limited by the user's actual VP/President role, never changes account permissions and resets on a new page instance.

Validation: `test-custom-meetings.sql`, `test-sector-desks.sql`, and `test-ic-member-information.sql` run inside a transaction that is rolled back. `test-mailer.cjs` checks sender behavior without sending real mail.

The final Calendar view uses compact event-type tiles and a secondary selector for Education tracks, leadership groups and sectors. Month cells scroll through all events, event clicks open details with a prominent Edit control, and Month/Week/Day/Overview choice is saved privately per member through `calendar-view-preference.sql`.


## Coffee chats, appeals and completed roll calls

Apply `coffee-chats.sql` and `directory-followup.sql` after the existing portal migrations. Private tables use RLS, and every exposed RPC checks the signed-in member and role. Source contact imports are intentionally excluded from this repository.

- Coffee assignments release on Mondays at 10:30 AM Eastern during the configured term. Fall intake receives one weekly assignment; Winter intake receives two distinct hosts. Intake is private to Board. Board can edit term dates, enrollment and verified host details in Coffee Chats.
- Non-Board hosts receive at most one assignment per week. Board can receive additional chats. Pairing minimizes prior repeats. Both participants must confirm for a chat to count as complete.
- A student's third and each subsequent missed chat without timely notice creates a membership strike. Pending timely notices hold disciplinary action for Board review. A student's own confirmation prevents a missing host confirmation from automatically penalizing them.
- Every strike notification includes an expiring, recipient-bound appeal link. Appeals appear in Board Requests. Approving one voids the applicable recorded strike or waives an attendance-policy strike without falsifying attendance.
- Finish attendance fills unmarked required attendees as excused when their request is approved, pending while under review, and unexcused otherwise. Existing Present records are preserved. Review decisions reconcile finalized records.
- The database clock runs each minute. ATG Bot delivery uses the existing ten-minute sender cadence, so queued assignments may arrive several minutes after 10:30.

`test-coffee-chats.sql` covers quotas, host limits, duplicate prevention, private intake visibility, confirmations, third-miss strikes, recipient-bound appeals and roll-call filling in a rolled-back transaction. `test-mailer.cjs` additionally verifies the coffee-chat link and appeal button without sending mail.

## Sender migration — December 12, 2026

The existing sign-in and notification templates are preserved. Supabase's protected mail bridge URL points to ATG Helper Bot. The existing Interest Form endpoint retains its response-sheet handling and original HTML confirmation; its server-side relay now delivers the confirmation through the same protected bot bridge. Bridge secrets remain in Script Properties and Supabase secrets, outside the repository and static site.

The new bot owns the ten-minute notification-delivery trigger. The legacy bot polling function is a reversible no-op. Database coffee-chat and pitch-voting clocks remain active every minute. The Gmail primary address remains the default; the website explicitly chooses the bot alias for each message.

Verified live: direct alias delivery, protected notification queue delivery, member sign-in email request, public interest-form submission and unchanged confirmation template. All arrived in the President's inbox from ATG Helper Bot. The labelled signup test row was removed and the test deduplication cache cleared. Coffee-chat quotas, host capacity, participant confirmations, third-miss strikes, member-bound appeals, Board corrections and attendance finalization passed in a rolled-back database transaction. Sender unit checks cover secret validation, owner restrictions, fixed From/Reply-To, retry deduplication, quota handling, HTML escaping, interest relay validation and preserved sign-in formatting.

Email presentation was refined without changing the surrounding branded frame: explicit email-safe font declarations, clearer response-table hierarchy, UTF-8 metadata, compact mobile code digits, and a table-based navy/white primary action button. The updated notification and interest samples were checked inside Gmail, including the rendered button colors, font size and padding. A fresh sign-in message confirmed the deployed code template and alias headers. Gmail's primary/default sending address remains tprattip@umich.edu; no default was changed.


## Verified 2026-12-12 sign-in and scenario previews
- Raised the live Auth email quota from 2 to 120 per hour with explicit approval. Other limits unchanged. A real Chrome portal request delivered an ATG Helper Bot code and completed sign-in to the President dashboard. Google account-chooser Back recovery was verified on the new deployment with no blocking overlay.
- `notificationPreviews()` renders 27 fixed-recipient, labelled scenarios through the canonical renderer. The secret-protected worker handles three bounded preview batches and sends through the existing authenticated Apps Script bridge. Fixed IDs make reruns idempotent. Previews never create or update attendance, strikes, votes, appeals or membership. The sample appeal action is labelled preview-only and opens attendance; real email-bound appeal authorization is covered by database regression checks.
- All 27 previews arrived in tprattip@umich.edu INBOX from ATG Helper Bot <atghelperbot@umich.edu>, Reply-To atghelperbot@umich.edu. The separate actual sign-in and interest confirmations were verified earlier. The reminder is for non-voters, at 10:30 AM Eastern on the day before closing; there is no separate after-deadline reminder.


## Coffee Chats and calendar connection follow-up
Coffee Chats separates My Chats from Board-only Manage Program. Program setup is divided into Schedule, People (Hosts and Participants), and Matches. Searchable hosts use a dedicated editor; enrollment saves only changed participant rows. Member cards show the other participant, contact action, individual confirmation states and scheduling conflicts. Board data is masked from Role Selector Member/IC/Education participant previews; cached management controls and rosters are cleared immediately. Role previews remain read-only.

Apply `calendar-link-reminder.sql` after earlier scheduler/calendar-link migrations. It consolidates persisted tokens and linked confirmation and adds recipient-owned reminder dismissal. Repeated create requests keep the existing token; rotation remains explicit. The suggestion is suppressed for active links, confirmed links, permanent dismissal and role previews. Dismissal is stored privately per member, not just in browser memory. The connected state was confirmed for the President at the user's request. Rolled-back checks passed for reminder persistence, linked-state persistence, stable tokens and rejection of unauthenticated preference writes.

Feed metadata includes NAME, X-WR-CALNAME, description and a human-readable download filename. New generated URLs end in ATG-Member-Calendar.ics. Google may preserve an existing subscriber's custom or original label; the portal cannot rename an existing calendar inside another person's Google account.


## Home Screen App and Push Notifications — December 13, 2026

The portal now serves a standalone manifest, ATG Home Screen icons, an offline fallback and a service worker. Profile contains install instructions and device-specific notification controls. Coffee chats, voting deadlines and meeting changes all default on after permission is granted. Notifications require a Home Screen installation on iPhone. Private pages and API responses are never cached. Sign-out disables and unsubscribes the current device.

Private push subscriptions, preferences, delivery claims and VAPID keys live in the private database schema. The public RPC accepts only the signed-in member’s device. The existing ten-minute ATG Helper Bot clock calls the same deployed edge sender, which now also claims and sends Web Push deliveries. Future assignments remain delayed until their outbox availability time; opted-out categories, cancelled notices, stale ballots, already-voted members and expired subscriptions are handled by the push queue. No private keys or roster exports belong in GitHub.

Validation: live rollback database tests covered defaults, endpoint restrictions, ownership, timing, stale ballots, leases, acknowledgements and expired devices. Node verification independently decrypted the encrypted push payload and checked service-worker deep links and cross-origin rejection. Live Profile controls and 390px portrait, 844px landscape and 1440px desktop layouts were verified without horizontal overflow. The deployed sender returned the expected 405 for GET, 200 for browser preflight, and 401 for unsigned self-tests. the final browser permission and actual iPhone delivery still require an unlocked device and the user’s permission tap.

## Fall 2026 Pitch Team Import

Imported only Tej’s Global Equities/Vista team and Eddie’s and Chris’s separate TMT teams. Freshworks’ deck explicitly identifies Eddie’s team. IREN is the other TMT stock in the Fall 2026 folder, mapped to Team 2 in the placement sheet; that association is inferred rather than named in the IREN cover. Team members use the placement sheet, with Vista’s newer deck cover and analyst assignments taking precedence for its expanded roster. The original Vista member ballot and decisions are preserved. No unverified club margins or IC approvals were added.

Private source URLs and the import backup remain in the private database/import script. The public migration adds team keys so parallel teams share a desk without overwriting one another. Replacements inherit the team key and roster. Live rollback tests covered duplicate-stock prevention, replacement inheritance, independent roster editing and unchanged member votes.

Final live checks: saved Eddie’s existing four-person roster and Freshworks’ existing stock/material fields from the actual portal. Chris’s five-person IREN roster remained unchanged. Additional rollback tests verified valid vote and coffee-chat notifications, already-voted suppression and cancelled-chat suppression.

December 13 follow-up: live Profile test notifications were accepted by the push service. Fixed the self-test sender’s handling of empty acknowledgement RPC responses, which had falsely returned 503 after successful delivery. Retested through Profile: “Test sent. Check your device’s notifications.” All three categories were enabled on the device. Physical iPhone delivery remains unverified.


## Dynamic dashboard and calendar geometry — December 13, 2026

The primary tab router now leaves the full calendar in its own tab, including when invoked by the originally registered hash-change handler. Dashboard summaries are real grid children and choose four, two, or one columns from their measured usable width. Lower widgets use container queries to fill three, two, or one columns. Removed the previous pitch-card spanning workaround that left another card stranded.

The calendar toolbar wraps groups without fixed intrinsic minimum widths; the redundant native month input is hidden in narrow calendars. Calendar bottom navigation remains in normal flow. The event creator has a bounded dialog with one internally scrolling body between its header and footer. Native date/time fields use constrained column widths; the close control uses a single SVG icon and keyboard-only focus ring.

Verified local previews at 320, 390, 844, 1024, 1440 and 1920 CSS-pixel widths, including short landscape heights. No horizontal page or dialog overflow, toolbar collisions, hidden main-dashboard calendar regression, or field escape was observed. Card headers align. Verified Calendar → Dashboard transitions, matched 48px phone action buttons, and preserved the four-card/three-column laptop composition. Actual iOS native control rendering still needs a device check.

The Home Screen icon now uses the user-selected metallic silver ATG lettering and a dark navy gradient. Versioned icon URLs update the manifest, Apple touch icon, service-worker notification icon and Profile image together. Previously installed iOS Home Screen icons may retain the old image until removed and added again.
