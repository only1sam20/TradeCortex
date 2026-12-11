# TradeCortex TC27 project status

Times are West Africa Time (Africa/Lagos, UTC+01:00).

| Milestone | State | Exit evidence |
| --- | --- | --- |
| Week 1 · Foundation | Local checks passed. Hosted preview blocked. | Reproducible app, clean migration, synthetic seed, access checks and a protected preview from a recorded commit |
| Weeks 2–3 · Enquiry to activation | Planned | Persisted enquiry, one enrolment, invitation delivery, setup, sign-in and verified recovery |
| Week 4 · Market Structure pilot | Planned | Correct private Telegram post, current membership and replay checks, independent lifetime access |
| Weeks 5–6 · Complete the academy | Planned | Published academy content, founder workflows, consented reviews and evidence withdrawal |
| Week 7 · Release verification | Planned | Traceability across 28 requirements, 63 operations and 38 planned checks, plus an isolated restore |
| Week 8 · Stage and launch | Planned | Staged candidate and Sam’s recorded production authorisation |

## 11 December 2026, 20:30 WAT · Baseline

- The workspace initially contained the specification PDFs, approved OpenAPI YAML and interactive prototype in `docs/`. The equivalent DOCX inputs are in Downloads. The approved PRD is `TradeCortex_PRD_v1.0 (1)` dated 11 December 2026. The unsuffixed DOCX is an earlier founder-approval draft. The deployment and security plans retain the proposed settings for Sam’s review.
- There were no source files, migrations, tests, environment settings or existing Git metadata. Initialised local Git with `main`. Repository owner and hosted remote require confirmation from Sam.
- Build sequence for the session is the Next.js shell, Supabase migrations and fixtures, contract checks, and live or local test results recorded against the working tree.
- Hosted preview requires access to a protected Vercel project and a separate Supabase preview project. There is no configured project access or preview origin in this workspace. Proceeding with local test settings.
- Sam owns the production domain, verified email sender and delivery target, programme dates and syllabus, fees and public contact wording, approved portrait and biography, public videos and guides, past mentorship records and consented reviews, Telegram group references and period, lifetime invite timing, and privacy and retention decisions. Sam and the implementer will confirm provider plans and scheduler cadence. The eight development weeks remain an estimate and the launch date is open.

## 11 December 2026, 20:57 WAT · Foundation implementation

- Built the Next.js App Router shell and Home, TC27, Sign in, Student Portal and Admin Dashboard entry pages. The public shell uses the approved monogram, TC27 artwork and programme phases. It labels schedule, fees, enquiries and guides as pending where appropriate. The portrait, public media and admissions workflows are open.
- Added `readSession`, `signIn` and `signOut` under `/api/v1/auth`, server-side identity and current-access calculation, TC27 access gating and an AAL2 founder gate. Account routes emit no-store, problem responses and opaque request IDs. The approved cookie name is `tc_session`. HTTPS uses Secure cookies, while local loopback permits HTTP. Other environments require an explicit HTTPS origin.
- Added `20261211000100_academy_foundation.sql` and `20261211000200_access_and_storage.sql`, a local seed and database regressions. The `academy` schema is unexposed. A narrow current-access function uses the verified identity. `review-evidence` is private and ordinary direct browser access is denied.
- Local Supabase uses project-specific ports `55320`–`55324` so it can coexist with another local project. Auth sign-up is disabled. The local seed is synthetic. Founder MFA enrolment in the app, verified recovery and purpose-based sign-in throttling remain part of the account milestone. Preview and production password, session and recovery policies await Sam’s decisions.

| Check | Outcome and evidence |
| --- | --- |
| Locked dependencies | Passed on Windows with Node 24.22.1 and npm 11.19.1. Initial install from an empty workspace, `npm ci --dry-run --ignore-scripts --prefer-offline --no-audit` and `npm audit --audit-level=low` succeeded. npm audit reported zero findings. ESLint 9.39.5 provides current Next plugin peer compatibility and emitted an upstream support deprecation notice. |
| Static and build | Passed on the local foundation working tree. `npm run lint -- --max-warnings 0`, `npm run typecheck` and `npm run build` completed successfully. |
| Contract and traceability | Passed. `npm run check:contract` validated 53 paths and 63 operations. An isolated official OpenAPI 3.1 schema validation and seven synthetic negative checks passed. All 63 operations and 28 requirements matched the API specification and test plan inventory. Workflow execution remains separate from contract verification. |
| SQL foundation · NFR-01, NFR-02 | Passed 30 pgTAP assertions from `supabase/tests/database/foundation.test.sql` against PostgreSQL 17.12.0.006 in a disposable Supabase database image with Auth and Storage stand-ins. Both migrations and the synthetic seed were applied to a clean database. The checks covered current roles, TC27/other-cohort scope, deny-by-default, storage policy and database invariants. |
| Public browser · portions of T01, T05 and T33 | Passed in local Chromium 158 on `/` and `/tc27` at 1280, 390 and 320 CSS px. Validated reflow, keyboard menu and focus, approved phases and local assets. Axe reported zero violations in the scanned A/AA rules. Screens with the future media, enquiry and replay workflows and screen-reader walkthroughs remain Planned. |
| Signed-out HTTP smoke · portions of T11 and T30 | Passed using `npm run check:foundation -- --public-only` against the compiled app on `localhost:3000`. Home and TC27 returned 200, `/student` and `/admin` redirected to `/sign-in`, and `readSession` returned a no-store visitor response with a request ID. |
| Full local Supabase startup | Blocked so far during the provider CLI’s Realtime initialization, before project migrations. Implementer is verifying the independent local Auth/PostgREST path. |
| Hosted preview and release | Blocked on hosted project access. All full release cases remain Planned unless a later entry carries pass evidence. Production promotion requires Sam’s approval. |

## 11 December 2026, 20:58 WAT · Local provider verification

| Check | Outcome and evidence |
| --- | --- |
| Clean local provider · NFR-01, NFR-02 | Passed. Standalone Supabase CLI 3.5.0 completed the lean startup documented in `README.md`. The clean PostgreSQL 17 database applied both migrations and the seed. `supabase test db` passed all 30 assertions on the real stack. `supabase db lint --schema academy,public --level warning --fail-on error` reported no errors. |
| Auth and current-access projection · part of T30 | Passed. GoTrue verified passwords, PostgREST returned current role and cohort scope, and signed-out RPC calls were denied. The TC27-active fixture could see its access state. The invited, paused and other-cohort fixtures received the generic TC27 denial. Lesson and replay permissions still need their workflow acceptance checks. |
| Private bucket · part of T30, NFR-03 | Passed. The local test placed a temporary synthetic object via privileged Storage, verified that ordinary signed-out and authenticated callers could neither read nor sign it and that its public object URL was unavailable, then removed the fixture. Evidence reservation, consent, derivative serving and withdrawal remain Planned. |
| Sign-in and sign-out · T11 local | Passed. `npm run check:foundation -- --founder-assurance` verified generic 401 credential responses, success and no-store session reads, CSRF origin and media checks, HttpOnly and SameSite=Lax account cookies, and 204 sign-out with cookie clearing. Chromium at 390 CSS px verified the visible error, active Student Portal, successful sign-out and redirect from the next protected visit. |
| Founder assurance · part of T13 | Passed for the local server gate. The HTTP suite confirmed the AAL1 prompt and ordinary student denial, enrolled a temporary local TOTP factor directly through Supabase Auth, verified AAL2 access and removed the factor. The app’s enrolment and challenge screens remain Planned. |

- The local Docker daemon and CLI installation/startup issues were recovered. The documented standalone CLI and lean startup produced the real Auth, PostgreSQL, PostgREST, Storage and mail capture stack. Resend, hosted Supabase and Telegram have separate provider checks.
- Outstanding release checks include isolated hosted preview, HTTPS cookie verification, account and network throttling, verified recovery, invitations and outbox, the Market Structure handoff, current consent and evidence withdrawal, and isolated restore. T11 will be rerun in the restricted preview.

## 11 December 2026, 21:00 WAT · Tested source revision

- Foundation source commit `714337a` on local `main`. The contract and full HTTP smoke with AAL2 passed again after the commit. The compiled app is running on `http://localhost:3000` against the isolated local Supabase stack.
- The staged whitespace check passed for authored files. A targeted scan found no matching private-key or privileged provider secret patterns in the implementation and operating files. `.env.local` is ignored.

## Next step

Sam provides the Vercel preview URL or project reference and grants access to it and a separate Supabase preview project. The implementer applies the tested migrations there and verifies preview isolation and access against the recorded revision. The next workflow milestone starts with enquiry persistence and the founder inbox.
