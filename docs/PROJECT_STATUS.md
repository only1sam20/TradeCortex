# TradeCortex TC27 project status

Times are West Africa Time (Africa/Lagos, UTC+01:00).

| Milestone | State | Exit evidence |
| --- | --- | --- |
| Week 1 · Foundation | Local checks passed. Hosted sign-in and founder MFA passed on the protected preview. | Reproducible app, clean migration, synthetic seed, access checks and a protected preview from a recorded commit |
| Weeks 2–3 · Enquiry to activation | Local and hosted acceptance passed. PR #1 merged and protected staged build verified. | Persisted enquiry, one enrolment, invitation delivery, setup, sign-in and verified recovery |
| Week 4 · Market Structure pilot | Student and founder access workflows implemented and locally verified. Hosted Telegram acceptance is awaiting test destinations and accounts. | Correct private Telegram post, current membership and replay checks, independent lifetime access |
| Weeks 5–6 · Complete the academy | In progress. Founder publishing and public guides are the first increment. | Published academy content, founder workflows, consented reviews and evidence withdrawal |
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

## 11 December 2026, 22:05 WAT · Vercel project created

- Sam’s Dashboard screenshot shows Vercel created `tradecortex` from `only1sam20/TradeCortex` on `main`. A read-only Git check confirmed GitHub `main` at `f0bd829`, which includes the tested foundation.
- Vercel targets Production for the first deployment of a new project, including attempts from a preview branch. Hosted verification remains blocked until Sam approves a protected initial stage with automatic domain assignment disabled or confirms an earlier deployment exists. [Vercel first-deployment rules](https://vercel.com/docs/deployments/environments#first-deployment)
- The visual preview can run with the academy shell alone. Hosted sign-in verification requires the separate Supabase preview project and preview environment values.

## 11 December 2026, 22:21 WAT · Deployment protection enabled

- Sam’s Dashboard screenshot confirms **Require Log In** and **Standard Protection** are enabled for `only1sam/tradecortex`. This protection covers the generated deployment URL. The Production environment’s **Auto-assign Custom Production Domains** setting still needs confirmation before staging. [Vercel deployment protection](https://vercel.com/docs/deployment-protection#standard-protection)
- Awaiting Sam’s approval for the initial Production-target stage with domain assignment disabled. The regular Preview and its HTTPS smoke remain pending.

## 11 December 2026, 22:53 WAT · Preview branch deployment

- Sam approved an initial staged deployment with automatic domain assignment disabled. The Production settings screenshot showed the toggle disabled with **Save** still active. Persistence of that setting remains unverified.
- A read-only HTTPS check found `tradecortex-sam.vercel.app` already served the TradeCortex foundation publicly with status 200. An existing deployment removes the bootstrap prerequisite. The work proceeded on `tc27-preview` in GitHub.
- The branch initially pointed to `f0bd829`. GitHub showed only that commit’s existing Vercel status. The branch advanced to `f4f5125`, a commit with the identical file tree, to trigger a branch-specific Preview. The local and remote `main` still point to `f0bd829`.

## 11 December 2026, 22:55 WAT · Protected Preview verified

- Vercel reported the build for `tc27-preview` at `f4f5125` as successful. [Preview URL](https://tradecortex-git-tc27-preview-only1sam.vercel.app) · [Vercel deployment record](https://vercel.com/only1sam/tradecortex/FHbYZrg7emjxb5xRZnqQsNXcpT7q)
- Signed-out HTTPS checks for `/`, `/tc27` and `/sign-in` each returned 302 to Vercel Authentication. Git verified the preview file tree matches `f0bd829` and remote `main` still points there. The existing production alias continued to return the foundation home page with HTTP 200.
- Hosted page rendering after Vercel sign-in and the application’s hosted account flow remain to be exercised. The latter requires the separate Supabase preview project.

## 12 December 2026, 14:02 WAT · Enquiry and founder inbox

- Built the TC27 enquiry form, `/api/v1/enquiries` and the founder inbox. A `201` follows a committed row. The receipt contains status and time. Sam can filter, open, mark reviewed and close enquiries. Updates require the current strong ETag and write activity in the same transaction.
- Implemented first-factor founder TOTP enrolment, challenge and verification so the founder can reach the inbox through ordinary sign-in. Initial enrolment requires a password authentication within ten minutes. Founder role and AAL2 checks apply in the app and the enquiry database functions.
- Added forward migration `20261212000100_enquiry_workflow.sql` and two server-only settings documented in `.env.example`. The local and pilot enquiry caps are five requests per email and twenty per network address in fifteen minutes. These are implementation defaults for Sam to review before opening live collection. The limiter stores keyed digests and expires its counters. Real preview and production values remain environment-specific.
- Intake accepts synthetic submissions in local and restricted preview. Live collection stays gated until Sam approves the collection notice, privacy contact and retention policy. Founder factor recovery and replacement remain scheduled with the account workflow.

| Check | Outcome and evidence |
| --- | --- |
| Local migration and database checks | Applied the forward migration to the running Supabase 3.5.0 local stack with the existing foundation seed. `supabase test db` passed 62 assertions including 32 enquiry checks. Schema lint passed. `supabase/tests/database/enquiries.test.sql` covers grants, intake, both caps, expiry, paging, access states, linked closure, versions and audit. |
| HTTP · T06, T07, T13 and portions of T30–T32 | Passed on the local app and real Supabase with `TC_APP_ORIGIN=http://localhost:3012` and `npm run check:foundation -- --founder-assurance --enquiries`. Verified the committed receipt and founder inbox, filter-bound pagination, malformed and stale tags, reviewed and closed states, competing PATCH requests, same-origin checks, and real founder TOTP. The fixture factor was removed. |
| Public Chromium · T06 and part of T33 | Passed at 390 and 320 CSS px. Verified reflow, CTA focus, associated field errors, a `201` receipt and confirmation focus. Signed-out and ordinary student browser sessions were denied the founder inbox. |
| Founder Chromium · T07, T13 and part of T33 | Passed on the real local stack at 1280, 390 and 320 CSS px. Exercised authorisation, first authenticator setup, filtering and pagination, review, stale-write recovery from a second tab, and close. The first run exposed a click dropped before hydration after reload. Controls now wait until hydrated, and the rerun passed. The temporary founder factor was removed. |
| Build and contract | Passed `npm run lint -- --max-warnings 0`, `npm run typecheck`, `npm run build` and `npm run check:contract`. The contract validator covered 53 paths and 63 operations. A staged whitespace check and targeted secret-pattern scan passed. |
| Compiled app smoke | Passed `npm run check:foundation -- --founder-assurance --enquiries` again on the compiled app at `http://localhost:3000`. The verified local review entry point is `http://localhost:3000/tc27`. |

## 16 December 2026, 22:58 WAT · Local enquiry-to-activation integration

- The founder inbox can approve an enquiry and the roster supports direct admission. The approval transaction reuses the unique profile and cohort enrolment across repeated requests and records the initial invitation, encrypted email, and audit event together. Roster detail shows the mail provider’s acceptance state and offers version-checked retry or replacement.
- Students can use the invitation to set up a new account or prove ownership of an existing account for the invited address. Verified recovery uses a separate short-lived reset session. The approved intake and delivery tests used synthetic accounts and local Mailpit. The invitation lifetime used for this test was 72 hours.
- Applied `20261212000200_admission.sql`, `20261212000300_invitation_delivery.sql` and `20261212000400_account_setup_recovery.sql` to the running local Supabase stack. All seven pre-existing enquiry records were present immediately after application.
- Corrected the worker’s empty-trigger handling and made malformed delivery jobs fail individually. Updated the foundation test to verify its named tables after the recovery migration added another private table. Setup and reset validation enforce the proposed 15-character minimum and the provider’s 72 UTF-8 byte limit.

| Check | Outcome and evidence |
| --- | --- |
| Database | `supabase test db` passed all 161 assertions across five files. Schema lint passed for `academy,public`. The tests cover approval atomicity, repeat approval, delivery leases and generation fences, expired and replaced invitation proofs, adoption of an Auth identity created before an interrupted activation, and recovery credential cleanup. |
| Local HTTP | `npm run check:foundation -- --founder-assurance --activation` passed on `localhost:3000` with local Supabase and Mailpit. Verified concurrent approval, uncertain delivery and retry, replacement and invalidation of the old proof, new and existing account activation, wrong-account denial, and recovery. The old password failed and the new password restored access. The temporary founder factor was removed. |
| Local Chromium and page security | Passed the browser journey from public enquiry through founder MFA, approval, invitation, activation, and password recovery. Tested fragment removal at setup and recovery, scoped cookies and the sign-in gate, and new-password validation. Added hydration guards after reproducing premature sign-in controls. Separate HTTP checks confirmed no-store and no-referrer on setup and recovery pages, and denied worker calls without the bearer secret. |
| Static checks and build | Lint, Next route type generation, TypeScript, the approved API contract check, and `npm run build` passed. A staged whitespace check and targeted secret-pattern scan passed. |

## 17 December 2026, 19:56 WAT · Compiled application checks

- Verified source commit `54a393e` on `tc27-enquiries`. The compiled app is running on `http://localhost:3000`. Lint and the contract check passed again.
- Restarted the isolated stack with its existing data volumes. The first compiled smoke hit a `503` while the database was warming up. Once Auth and the data API were ready, `npm run check:foundation -- --founder-assurance --activation` passed against the compiled app and local Mailpit. The run reconfirmed concurrent approval, invitation retry and replacement, both account activation paths, scoped recovery and sign-in with the new password.

## 17 December 2026, 20:08 WAT · Protected Phase 2 preview

- Advanced `tc27-preview` to `c3d2c1a`, preserving its previous history. `git diff --exit-code 00d078d c3d2c1a` passed, confirming the preview has the same tree as the locally verified branch before this status update. `git ls-remote` confirmed the preview revision and `main` at `f0bd829`.
- GitHub’s Vercel check for `c3d2c1a` reported `success` with “Deployment has completed”. Unauthenticated HTTPS requests to `/`, `/tc27`, `/sign-in`, `/setup` and `/recover` on the preview branch each returned `302` to Vercel’s sign-in gate. Signed-in application rendering and the hosted account workflow remain pending. [Vercel deployment](https://vercel.com/only1sam/tradecortex/DUQuPSsJEUZuJemuXQtrahGzPQdp) · [Protected preview](https://tradecortex-git-tc27-preview-only1sam.vercel.app/)
- `vercel whoami` and `supabase projects list` required sign-in. The separate Supabase project, Vercel Preview settings, and approved test mail configuration could not be verified from this workspace.

## 17 December 2026, 20:33 WAT · Conditional staged-build approval

- Sam approved merging Phase 2 into `main` and creating a staged Vercel build after the hosted Phase 2 workflow passes, with automatic production domain assignment disabled. Live promotion requires Sam’s separate approval.
- Opened draft pull request #1 from `tc27-enquiries` to `main`. GitHub reported it open and unmerged. Compared the feature and protected preview trees before this update. Only `docs/PROJECT_STATUS.md` differed. [Draft pull request](https://github.com/only1sam20/TradeCortex/pull/1)
- Rechecked `/tc27`, `/setup`, `/recover` and `/recover/reset` on the protected preview. Signed-out requests returned `302` to Vercel’s sign-in gate. The Vercel CLI was logged out, so the saved auto-assignment setting remains unverified. Hosted application, mail and recovery checks are still pending.

## 18 December 2026, 01:00 WAT · Hosted preview backend

- Authenticated both provider CLIs and confirmed the supplied Supabase target is the separate, healthy `tradecortex-preview` project (`borwdbskqxuvamwjlulw`). Its initial migration history and Auth user and storage bucket counts were empty. Reviewed the dry run, applied the six versioned migrations, and verified each migration ID in the remote history. Provisioned the `TC27` cohort in `Africa/Lagos` with teaching and guidance phases.
- Read-only hosted SQL checks confirmed RLS on all 23 `academy` tables, the private `review-evidence` bucket, and denied anonymous use of the private schema and direct enquiry RPC. The server role has the enquiry RPC grant. A hosted Supabase API smoke check denied the anonymous access RPC, signed in a synthetic account by password, confirmed it had neither founder nor active cohort access, and verified that the Data API excludes `academy`. Removed the synthetic Auth account after the test.
- Configured Supabase Auth with the protected preview Site URL and exact `/recover/reset` redirect and disabled public signup. The verification diff showed these settings applied. Supabase rejected the recovery template update while the project uses its default mail provider. The template can be applied after custom SMTP is configured.
- Set nine environment variables on Vercel Preview branch `tc27-preview` for its app origin, Supabase connection and workflow secrets. Redeployed `c3d2c1a` to Preview and verified Ready and assignment of the existing preview alias. Unauthenticated HTTPS requests for `/tc27`, `/setup` and `/recover/reset` on the alias and `/tc27` on the unique deployment URL all redirected to Vercel sign-in. [Connected preview deployment](https://vercel.com/only1sam/tradecortex/5fQhxmL7DoA9CjT7RwhpCzsoeinB)
- The authenticated Vercel project check confirmed `main` as the production branch and automatic production domain assignment saved as disabled. Signed-in browser acceptance and test mail delivery remain pending.

## 20 December 2026, 16:32 WAT · Preview email configuration check

- Authenticated Vercel CLI checks confirmed `RESEND_API_KEY` is present for `tc27-preview`. The checks found no `TC_INVITE_FROM`, `TC_RESEND_TEST_RECIPIENT` or `TC_RECOVERY_TEST_EMAIL` in the Preview scopes. Sam supplied the test inbox for the domainless preview. Resend’s `onboarding@resend.dev` test sender is limited to the email on the Resend account. [Resend test sender rules](https://resend.com/docs/knowledge-base/403-error-resend-dev-domain)
- The Supabase CLI dry run confirmed custom Gmail SMTP on port `587` and the TradeCortex recovery email subject. The exact template body and delivery still need verification. An unauthenticated HTTPS request to `/tc27` redirected to Vercel sign-in with HTTP `302`.

## 20 December 2026, 16:44 WAT · Hosted invitation and SMTP check

- With Sam’s approval for one invitation and one reset email, configured `tc27-preview` with the Resend test sender and approved recipient, refreshed the Preview delivery worker secret, and verified the rebuilt deployment was Ready on the protected branch alias. Applied the checked-in recovery subject and HTML to isolated Supabase and verified both by API readback. Corrected the Gmail SMTP username and verified the sender, host, port, password field and template were preserved. [Vercel preview deployment](https://vercel.com/only1sam/tradecortex/7iX2kezWmZRZ8iis2RuqRxn1YGeZ)
- Hosted HTTPS checks passed for the signed-out and pre-MFA founder gates, founder TOTP at AAL2, synthetic enquiry submission and approval, and one enrolment with a generation-one queued invitation. The preview database showed exactly one eligible job. One worker call produced one Resend acceptance at 16:39 WAT, and the expected message arrived in the approved Gmail inbox. The first-party invitation link created one learner account, refused reuse, and allowed sign-in and access to the active TC27 student portal.
- Chromium rendered the authenticated founder dashboard at 1280 CSS px and the learner’s active TC27 portal after sign-in at 390 CSS px. Removed and verified cleanup of the synthetic founder’s Auth account, MFA factor, sessions and founder role. Preserved its audit history and kept the synthetic learner in the isolated preview for the recovery check.
- One recovery request at 16:41 WAT returned the app’s generic `202`. Supabase Auth logged HTTP `500` and Gmail SMTP `535 5.7.8 BadCredentials`. Read-only checks found no recovery send timestamp, matching recovery audit event or Gmail message. Hosted password recovery remains pending. [Gmail SMTP error reference](https://support.google.com/mail/answer/3726730)

## 20 December 2026, 16:57 WAT · Hosted recovery acceptance

- After Sam saved the new Gmail App Password, the Supabase dashboard had reset the SMTP username. Corrected that field in the isolated preview and verified the saved password, recovery template and redirect were preserved. The single recovery retry reached the approved Gmail inbox at 16:52 WAT with the expected first-party link. Together with the invitation test, this verifies Phase 2 preview delivery without a custom sender domain.
- Vercel recorded the first reset-link verification at `200`, reuse from the separate test browser at `410`, and completion at `204`. Supabase Auth recorded the successful account update and global sign-out. Vercel then recorded browser password sign-in and the active student portal at `200`. The isolated Supabase database confirmed a new password-authenticated session for the exact learner, and a separate request with the original synthetic password returned `401 INVALID_CREDENTIALS`. The recovery capability was consumed.
- Kept the synthetic learner available for the protected preview review and cleared temporary local session and test-password data. GitHub PR #1 is open, in draft and unmerged. The deployed preview source and feature branch differ only in the status document. Vercel confirmed `main` is the production branch and automatic custom production domain assignment is disabled. [Protected preview](https://tradecortex-git-tc27-preview-only1sam.vercel.app/tc27) · [Draft PR](https://github.com/only1sam20/TradeCortex/pull/1)

## 20 December 2026, 17:01 WAT · Phase 2 staging review

- Reviewed PR #1’s enquiry and admission transactions, account activation, invitation delivery and recovery. The application tree is identical to the hosted acceptance revision on `tc27-preview`. The only branch difference is this status document. Review found no blocker to an unpromoted Phase 2 build.
- Ran `npm run lint -- --max-warnings 0`, `npm run typecheck`, `npm run check:contract` and `npm run build` on Node 24.22.1. All passed. The contract check covered 53 paths and 63 operations, and the Git diff whitespace checks passed. The local Docker engine was unavailable during this review, so database evidence remains the earlier 161 passing assertions and the hosted workflow acceptance.
- GitHub reported the PR mergeable. Vercel confirmed `main` as the production branch, automatic domain assignment disabled and no Production environment variables. The live project domain resolved to `dpl_A1L5RHBzCvzoS82gZzMSLZpwwzNQ` at `f0bd829`. Staged verification covers the build, public pages and protection. Live readiness still requires production configuration, approval for public enquiry collection, production mail delivery and repeat sign-in throttling evidence. [Vercel staging documentation](https://vercel.com/docs/deployments/promoting-a-deployment#staging-and-promoting-a-production-deployment)

## 20 December 2026, 19:55 WAT · Phase 2 staged build verified

- Pushed the reviewed status update to PR #1 at `5812f21`. GitHub’s Vercel deployment and Preview Comments checks both passed. After rechecking the disabled production domain assignment setting, merged PR #1 as `21680d1`. The merged tree matches the reviewed feature tree. [Merged PR](https://github.com/only1sam20/TradeCortex/pull/1)
- Vercel reports `21680d1` as Production `READY` and `STAGED`, with only the generated Git branch alias. The public `tradecortex-sam.vercel.app` domain still resolves to the previously promoted foundation commit `f0bd829` and its `/tc27` returned `200`. Unauthenticated requests to `/`, `/recover` and `/tc27` on the staged URL returned `302` to Vercel sign-in with `noindex`. [Staged deployment](https://vercel.com/only1sam/tradecortex/3y8Vkk4i6WMjAtY2Sj6LgTK7P5Mh)
- Authenticated staged checks passed for `/tc27`, `/recover` and `/recover/reset`. Recovery responses applied `no-store` and `no-referrer`. The session endpoint returned the visitor state without an account cookie and returned `503` with a placeholder cookie while Production is unconfigured. The exact protected Preview remains the evidence for hosted activation and email delivery.

## 20 December 2026, 20:10 WAT · Market Structure student access

- Started `tc27-market-structure` from the exact staged merge. The student portal now shows published lesson cards with WAT times or pending labels. Lesson pages show notes, materials and replay status. The replay button uses a server redirect that rechecks the current learner, enrolment, published lesson, current group approval and replay window. The exact canonical private post appears only in an authorized redirect.
- Added a scoped read-only database role and three RPCs in `20261212000500_student_lessons.sql`. All 28 new pgTAP assertions passed in an isolated native PostgreSQL 18.6 database with local Auth and Storage stubs. The tests cover two distinct recording posts, pagination, inactive and cross-cohort access, private location redaction, grant expiry, group retirement and recorded removal. Of the 161 existing assertions, 160 passed in this environment. The remaining foundation assertion expects PostgreSQL 17’s `23503`; native PostgreSQL 18 returns `23001` for the same enforced restriction, verified on the unchanged foundation schema.
- Passed lint, TypeScript, the approved OpenAPI check and the production build. The compiled app rejected signed-out calls to all three new APIs and redirected signed-out student pages to sign-in. Automatic review blocked launching the temporary local Auth simulator, so the authenticated portal walkthrough remains pending against the isolated Supabase preview. No Telegram requests or Phase 3 deployment were made.
- The hosted pilot still needs founder controls to publish and withdraw a recording and record private group membership, plus an authorized Telegram test group and two distinct Class Recordings posts. The separate lifetime-community test also requires its own test group and designated member and non-member accounts. The synthetic fixtures cover only the portal’s access decisions.

## 21 December 2026, 01:58 WAT · Market Structure founder controls

- Added **Lessons** to the verified founder dashboard. Founders can create or edit a lesson in WAT and publish, replace or withdraw its private Telegram recording. The database validates the canonical post against the current configured class group. Invalid replacements preserve the saved recording, and a withdrawal affects only the selected lesson. Private Telegram posts are rejected as ordinary lesson materials.
- The student roster detail now records Telegram approvals and removals after the founder acts in Telegram. Founders can set or revoke replay entitlements. Open-ended access requires an explicitly enabled cohort policy and defaults to disabled. Recording and enrolment writes require the current version and commit their audit entries with the change. The student replay check applies the grant’s exclusive end immediately.
- Applied `20261212000600_founder_lessons.sql` and `20261212000700_founder_enrolment_controls.sql` in the isolated native PostgreSQL validation database. All 90 Market Structure pgTAP assertions passed, including 33 founder lesson, 29 founder enrolment and 28 student lesson checks. The first membership test exposed a column-permission error in the upsert. Reusing the existing validated input parameters resolved it without granting extra read access.
- Passed lint, TypeScript, the 53-path and 63-operation OpenAPI check, the production build and WAT conversion checks. The compiled app returned `401` for signed-out requests to all eight new founder API operations and redirected four signed-out admin pages to sign-in. Signed-in browser and actual Telegram membership and playback remain to be verified on the protected preview. No hosted migrations or Telegram actions were run for this increment.

## 21 December 2026, 14:35 WAT · Market Structure access and offboarding

- Students can request admission to the current private class group and see recorded membership status. The join request uses a same-origin `303` handoff and repeated requests preserve recorded approval. The selected live class opens through a gated `302` for an approved active learner. The founder can set the exact configured private group link or a private message or topic link in the current class group. Both lesson status and live redirection use the same destination check. Replays still use the exact private recording post. [Telegram link formats](https://core.telegram.org/api/links)
- Founders can pause, restore eligible learners or end active or paused enrolments. Pause and end take effect for portal access immediately and flag approved memberships for manual removal. Restoring class access preserves the recorded Telegram status so an outstanding removal stays visible. Lifetime eligibility and its one-time issuance record are independent of enrolment and replay. The portal shows the community action to eligible linked learners even after class access ends.
- Applied `20261212000800_enrolment_transitions.sql`, `20261212000900_student_class_access.sql` and `20261212001000_community_access.sql` in the isolated native PostgreSQL validation database with Auth and Storage stubs. All 194 Market Structure pgTAP assertions passed, including 30 transition, 40 class access, 34 community and 90 existing phase checks. Corrected a table alias in the new community policy after the first transactional apply exposed it.
- Passed lint, TypeScript, the 53-path and 63-operation OpenAPI check and the production build. The compiled app denied signed-out requests to six new access API operations and redirected three protected pages to sign-in. Chromium reproduced a missing usable Origin for native form posts from a page with `no-referrer`. The Student Portal now sends same-origin referrers, and the Telegram handoffs retain `no-referrer`. The compiled app confirmed those header scopes.
- A read-only check of isolated `tradecortex-preview` found zero configured TC27 class invites, zero TC27 recording posts and zero configured lifetime community invites. The hosted signed-in browser walkthrough and actual Telegram membership, handoffs and playback need the approved test fixtures.

## 21 December 2026, 15:06 WAT · Complete the academy started

- Sam approved starting Phase 4 while the hosted Market Structure walkthrough is pending. Work began on `tc27-academy` from `7b4342b`. The first increment covers founder draft preview and publication, and signed-out access to published written guides. The approved scope is FR-04 and FR-17, with initial checks from T03 and T23.
- Added **Content** to the AAL2 founder dashboard. The workspace supports saving and previewing a draft, comparing it with the current publication and publishing the selected saved revision. Edits and publication require the current record version. Cohort phase date updates and publication share a transaction and audit entry.
- Added **Free guides** to the public site. `/guides` and `/guides/{slug}` show only the current published revision. Written guides work independently of their optional YouTube links. Public home, founder, mentorship and cohort content projections remain planned. Approved guide copy and any matching tutorial links come from Sam.
- Applied `20261212001100_founder_content.sql` and `20261212001200_public_guides.sql` in an isolated PostgreSQL 18.6 database with Auth and Storage stubs. All 66 new pgTAP assertions passed on the final function definitions, including AAL2 and denied access, revision selection, publication rollback, audit and the founder-to-anonymous guide workflow. All 194 Market Structure checks and 131 enquiry, admission, delivery and recovery checks passed. The foundation suite passed 29 of 30 checks. The existing foreign-key test still expects PostgreSQL 17’s `23503` and receives PostgreSQL 18’s `23001` for the same enforced restriction.
- By 15:17 WAT, lint, TypeScript, the OpenAPI check for 53 paths and 63 operations, and the production build had passed. The compiled app rejected signed-out calls to five founder content operations and redirected three editor pages to sign-in. A local guide response fixture exercised empty results, pagination, an invalid cursor, missing guides, guides with and without tutorials, and provider errors. Chromium verified keyboard navigation and reflow at 1,280, 390 and 320 CSS px after page titles settled. Axe found zero violations in the scanned A/AA rules. No external requests were made by the tested guide pages.
- T03 and T23 have partial local evidence. The signed-in founder browser walkthrough and guide rendering with the actual Supabase preview remain pending. No approved guide copy has been published, and neither migration has been applied to a hosted database. Production deployment and promotion remain subject to Sam’s approval.

## Next step

Connect published TC27 programme details and confirmed WAT schedule to the public TC27 page. Finish the remaining public academy pages and run a signed-in publishing walkthrough on the protected preview with synthetic content. The parallel hosted Market Structure walkthrough needs Sam’s authorized private TC27 test group and approval-based join invite, a live class destination, two distinct Class Recordings posts, the separate lifetime community invite and designated Telegram member and non-member accounts. Retire the Phase 2 synthetic learner after preview review. Live promotion requires Sam’s separate approval.
