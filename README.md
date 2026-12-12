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

The following reset replaces the project’s **local** database with the versioned migrations and synthetic seed. Run it from this workspace and check the local project before resetting.

```sh
supabase db reset --local
supabase test db --local
```

## Restricted preview configuration

- Use a dedicated Supabase project with its own Auth hostname and private storage. Apply only the versioned migrations to it. Provision authorised synthetic preview accounts separately and use different passwords from the local seed. After setting the preview origin in Auth, disable open sign-ups. Configure exact recovery and callback paths when the respective route is ready. [Supabase Auth redirect settings](https://supabase.com/docs/guides/auth/redirect-urls)
- Protect the chosen Vercel preview origin with Deployment Protection. Set `TC_ENV=preview`, `TC_APP_ORIGIN` to the authorised HTTPS origin, and `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` to that isolated project’s browser-safe connection values. Mutations will use the configured origin. Record the preview origin, project references, tested Git commit and migration IDs after access is available. [Vercel Deployment Protection](https://vercel.com/docs/deployment-protection)
- Keep real enquiries, students, recordings, reviews and email destinations out of preview. Privileged credentials for future invitation delivery, scheduling and evidence handling belong in each environment’s provider secret store when those integrations are added.
- Production deployment requires Sam’s recorded approval.
