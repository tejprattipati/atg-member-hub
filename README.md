# ATG Member Hub

Public-facing shell for the ATG member portal. Member records and sign-in verification are handled separately.

The protected portal includes attendance, Board discipline reviews, role management, and timed education quizzes. ATG Bot delivers queued attendance notices every ten minutes. See [portal operations](docs/OPERATIONS.md) for access scopes, attendance rules, deployment details, and verification. No member records or server secrets are stored in this repository.

Run mailer checks with `node tests/test-mailer.cjs` using Node 22 or later. Database checks in `tests/operations.sql` use rollback-only fixtures after applying the migrations in timestamp order.

The calendar now supports personal, revocable Google Calendar subscription URLs with role-filtered events. Pitch desk cards expand into teams, and each pitch has its own stage/team/materials page. Private IC permissions and meeting types are managed separately from directory roles. See the operations guide for deployment, subscription setup and tests.
