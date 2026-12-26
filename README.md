# TradeCortex · TC27

The TC27 foundation is a Next.js App Router application with Supabase Auth and PostgreSQL. See [project status](docs/PROJECT_STATUS.md) for the current milestone and verification evidence. The approved same-origin API contract is [TradeCortex OpenAPI v1.0](docs/TradeCortex_OpenAPI_v1.0.yaml).

## Local setup

Use Node.js 24 (see `.nvmrc`), npm 11, Supabase CLI 3.5.0 and a running Docker engine. Commands work from the repository root. On Windows, use `npm.cmd` if PowerShell blocks the `.ps1` shim. The exact local stack was verified with the standalone CLI. [Supabase CLI setup](https://supabase.com/docs/guides/local-development/cli/getting-started), [CLI 3.5.0 release](https://github.com/supabase/cli/releases/tag/v3.5.0)

```sh
npm ci
supabase start -x realtime,imgproxy,postgres-meta,studio,edge-runtime,logflare,vector,supavisor
supabase status
```

Copy `.env.example` to `.env.local` and set `SUPABASE_PUBLISHABLE_KEY` to the local stack’s publishable key. The app uses `http://localhost:3000`. The project-specific Supabase API and local mail catcher use ports `55321` and `55324`. The start command runs the database, API, Auth, Storage and mail capture required for these checks.

For local enquiry testing, set `SUPABASE_SECRET_KEY` to the local stack’s secret key and `TC_WORKFLOW_SECRET` to 32 random bytes encoded as 64 hexadecimal characters. Store these only in the environment's secret configuration. The workflow secret signs inbox cursors and digests rate-limit subjects separately. The local and pilot defaults are 5 enquiries per email and 20 per network address per 15-minute window. Intake is available in local and restricted preview with synthetic details. Live collection requires the approved collection notice and retention policy.

To exercise invitations locally, set `TC_INVITATION_KEY_REF` to `local-v1` and `TC_INVITATION_KEYS` to a JSON object mapping that reference to a separate 64-character hexadecimal key. Set `TC_DELIVERY_RUN_SECRET` to a separate random secret of at least 32 characters. After approval queues a message, trigger `POST /api/internal/invitation-delivery` with that bearer secret and open the synthetic message in Mailpit at `http://127.0.0.1:55324`. Local invitation validity defaults to 72 hours. Keep existing decryption keys available while their invitations are queued or retryable.

```sh
npm run dev
```

Use the synthetic `active@example.test`, `invited@example.test`, `paused@example.test`, `other-cohort@example.test` and `founder@example.test` accounts with `TC27-local-fixture-2026!`. These accounts are created by the local seed. The founder signs in at AAL1 and reaches the additional verification prompt. The TC27 access screen distinguishes an active TC27 enrolment from other access states without returning private lesson data.

## Verification

Run the static and build commands from a clean dependency install. Run the HTTP smoke with the local app listening on the configured origin. Use `--public-only` for an app running without local Supabase credentials.

```sh
npm run lint
npm run typecheck
npm run check:contract
npm run build
npm run check:foundation
```

Run `npm run check:foundation -- --founder-assurance` to exercise the Supabase TOTP factor directly and verify the app’s AAL2 gate. This uses the synthetic founder account and removes the temporary factor at the end.

Run `npm run check:foundation -- --founder-assurance --enquiries` after applying the enquiry migration and setting the local enquiry secrets. The test uses the app's founder authenticator endpoints, creates two visibly synthetic enquiries and verifies the founder inbox, review and close actions. Run it against the isolated local stack with the fixture founder's factor unenrolled.

Run `npm run check:foundation -- --founder-assurance --activation` to verify approval, invitation delivery and retry, activation, and recovery with local Supabase and Mailpit. Use `supabase migration up --local` to apply pending migrations while preserving existing test records. If the local Auth container predates `supabase/templates/recovery.html`, restart the TradeCortex stack with its data volumes retained so Auth loads the recovery template and redirect allowlist.

The following reset replaces the project’s **local** database with the versioned migrations and synthetic seed. Run it from this workspace and check the local project before resetting.

```sh
supabase db reset --local
supabase test db --local
```

## Restricted preview configuration

- Use a dedicated Supabase project with its own Auth hostname and private storage. Apply only the versioned migrations to it. Provision authorised synthetic preview accounts separately and use different passwords from the local seed. After setting the preview origin in Auth, disable open sign-ups. Configure exact recovery and callback paths when the respective route is ready. [Supabase Auth redirect settings](https://supabase.com/docs/guides/auth/redirect-urls)
- Protect the chosen Vercel preview origin with Deployment Protection. Set `TC_ENV=preview`, `TC_APP_ORIGIN` to the authorised HTTPS origin, and `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` to that isolated project’s browser-safe connection values. Mutations will use the configured origin. Record the preview origin, project references, tested Git commit and migration IDs after access is available. [Vercel Deployment Protection](https://vercel.com/docs/deployment-protection)
- Use synthetic enquiries, student accounts, recordings, reviews, and email destinations in preview. Store privileged delivery, scheduling, and evidence credentials in the appropriate environment's secret store.
- For hosted Phase 2 verification, set the preview-only invitation encryption configuration and an approved `TC_INVITE_FROM`. Use `RESEND_API_KEY` with send permissions and one approved `TC_RESEND_TEST_RECIPIENT`. Set `TC_RECOVERY_TEST_EMAIL` and configure Supabase Auth to use approved test SMTP, the provided recovery template, and the exact preview `/recover/reset` redirect. The worker reports Resend acceptance. Verify the email independently in the test inbox. [Resend delivery testing](https://resend.com/docs/dashboard/emails/send-test-emails)
- Production deployment requires Sam’s recorded approval.

## Review evidence cleanup

Apply `20261212002300_review_evidence_cleanup.sql` before running the worker against an isolated local or protected preview project. Set `TC_REVIEW_EVIDENCE_CLEANUP_SECRET` to a dedicated random secret and set both retention windows in whole seconds. `TC_REVIEW_EVIDENCE_QUEUED_RETENTION_SECONDS` applies to discarded, rejected and withdrawn evidence. `TC_REVIEW_EVIDENCE_PENDING_RETENTION_SECONDS` applies to expired reservations, abandoned drafts and declined submissions. Use agreed test windows for synthetic data. The database also waits for recorded upload grants and verification leases to end.

An authorized operator can send `POST /api/internal/review-evidence-cleanup` with that secret as a bearer token. The response reports `claimed`, `purged` and `deferred` counts. The worker deletes through the private bucket’s Storage API and records completion in the review activity log. Deferred removals can be retried after their five-minute lease expires. The route is available for configured local and protected preview environments. [Supabase Storage deletion](https://supabase.com/docs/guides/storage/management/delete-objects)

## Automatic text review approval

Keep `TC_REVIEW_AUTO_APPROVAL_POLICY` blank until Sam approves the screening rules. For an isolated test using synthetic feedback, apply `20261212002400_review_auto_approval.sql` and set the variable to a JSON object such as `{"version":"synthetic-v1","blockedPhrases":["sampleflag"]}`. Give each rule change a new version. Screening checks whole words and phrases in the display name and feedback after normalizing case, accents and punctuation. Text outside the supported Latin script or with apparent contact details goes to founder review. Use representative samples for each language covered by the approved policy.

The contributor receives the usual submission receipt. The protected preview can then publish the current eligible text-only revision if it has explicit consent and passes screening. Flagged submissions and attachments remain in the founder queue, where Sam can make the final decision. If the automatic attempt is interrupted, Sam can still review the saved submission. The revision records the policy version when publication succeeds. [Next.js post-response work](https://nextjs.org/docs/app/api-reference/functions/after)
