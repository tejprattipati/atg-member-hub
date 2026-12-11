# Portal operations

## Attendance and discipline

Board → Requests reviews excuses and corrections. Board → Strikes & reviews records participation strikes, shows automatic and manual history, voids erroneous manual records with a reason, and reviews threshold cases. Members see their own history in Attendance.

Freshmen have two excused and two unexcused allowances separately per semester. Sophomores have two excused and three unexcused. Extra absences in each category produce membership strikes. A freshman missing their own pitch without advance notice receives an immediate strike. General-meeting sector heads have two excused allowances; no-notice absences are immediate sector-head strikes. Junior and senior attendance is excluded. Membership removal at three strikes and sector-head removal at two require a Board decision. Decisions and corrections are audited; role removal preserves historical attendance and membership removal preserves records.

## Roles

Board → Roles is available to the President and VP Internal Relations. Changes are validated on the server. The President and the operator's own role are protected; the editor cannot appoint another President. Sector-head role updates also update desk-material permissions. Removed members can be restored with a recorded reason. Recent role changes show the previous/new role, operator and timestamp.

## Education

Education is visible to privately tagged semester participants, Tej Prattipati, and Chris Louie. All freshmen receive the private tag by default; a saved inactive tag overrides that default. This tag is not included in directory responses. The Responses & scores member dropdown is built from active Education participants, including those with no attempts, and is visible only to education managers. Only Tej and Chris create quizzes, manage private semester enrollment from Participants, and see class response/score history. Enrollment changes require a reason and are audited. Removing a participant preserves submissions. Responses & scores includes every active participant assigned to a published quiz, with Scheduled, Not started, In progress, Submitted, or Not submitted status; no attempt is silently treated as a zero. Quizzes can target freshmen or sophomore professional development; explicitly assigned sophomore sessions appear to that cohort. Each student sees only their own attempts and results.

A quiz has an opening/closing window, time limit, questions, points and answer key. All dates are entered in America/Detroit. Answers autosave, deadlines and grading are enforced on the server, and expired attempts grade saved answers. A key is withheld until the session closes. A low-score strike cutoff is disabled by default and can be explicitly configured per quiz. One attempt can create at most one strike. Scores remain private to the student and education managers.

## ATG Bot delivery

The existing ATG Bot Google Apps Script deployment sends branded notices from atg.umich.bot@gmail.com. The ten-minute trigger invokes the existing signed-in-code Edge Function's secret-protected attendance branch. Supabase service credentials remain in the server environment; the static site never receives them. The existing sign-in webhook signature validation is preserved.

The queue supports allowance warnings, strikes, pending Board threshold alerts, decisions, and denied excuses. Claims are leased, failed delivery retries with backoff, and per-message receipts suppress duplicates. Corrected or superseded notices are revalidated before delivery. A denied request's note and meeting details are included. Mail quota defers sending rather than silently dropping messages. The test helper emails only the President with a clearly marked test message. Board → Email delivery displays the latest 200 notices for the selected semester, with sent, queued, sending, deferred, failed and cancelled states. Board can request a retry of an unsent notice with a recorded reason. Sent or cancelled notices and active delivery claims cannot be retried. The retry preserves the message ID and sender receipt, preventing duplicate sends.

Source: integrations/atg-bot/Code.gs and supabase/functions/atg-send-code/index.ts. No deployed secrets are stored in these files. Migrations must run in timestamp order; the final enable migration grants only server-checked application functions. Direct private-table access and notification-worker functions remain unavailable to browser clients.

## Verification

`tests/operations.sql` runs all fixtures inside a rolled-back transaction. It checks role restrictions, private grades and answer keys, cohort targeting, deadline grading, duplicate prevention, strike correction/removal/restoration, notice timing, queue leases and private sender access. `tests/test-mailer.cjs` verifies template escaping, secret checks, ATG Bot sender enforcement, quota handling and receipt deduplication with mocks. No real disciplinary notices or member changes are used as test fixtures.
