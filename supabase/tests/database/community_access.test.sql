begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(34);

-- All destinations are synthetic. This test compares strings without contacting Telegram.
update academy.community_groups set invite_url = 'https://t.me/+SyntheticCommunity' where code = 'mentees_general';
insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref, join_request_url, created_at, retired_at) values
    ('60000000-0000-4000-8000-000000000091', '30000000-0000-4000-8000-000000000001',
        '990000000091', 'https://t.me/+SyntheticCurrentClass', now() - interval '1 day', null),
    ('60000000-0000-4000-8000-000000000092', '30000000-0000-4000-8000-000000000001',
        '990000000092', 'https://t.me/+SyntheticRetiredClass', now() - interval '1 day', now());
insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state) values
    ('40000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000092',
        '30000000-0000-4000-8000-000000000001', 'approved');

set local role anon;
select throws_ok($$select public.read_tc27_student_dashboard()$$, '42501', null, 'Anonymous requests cannot read a student dashboard');
select throws_ok($$select public.issue_tc27_community_invite()$$, '42501', null, 'Anonymous requests cannot issue a community invite');
reset role;

set local role service_role;
select throws_ok($$select public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000002', now())$$,
    '42501', null, 'The service role has no public community grant');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000002', now())$$,
    '42501', null, 'A founder must verify MFA before granting community access');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select throws_ok($$select public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000002', now())$$,
    '42501', null, 'A student cannot grant their own community access');
select throws_ok($$select invite_url from academy.community_groups$$, '42501', null, 'Authenticated callers cannot select private Telegram invite URLs');
select throws_ok($$select invite_issued_at from academy.lifetime_entitlements$$, '42501', null, 'Entitlements remain private to the RPCs');
select is(public.read_tc27_student_dashboard()->'dashboard'->'cohorts',
    '[{"code":"TC27","name":"TC27","timeZone":"Africa/Lagos","state":"active","telegramState":"request_needed"}]'::jsonb,
    'Active learners see their own cohort and do not inherit approval for a retired group');
select is(public.read_tc27_student_dashboard()->'joinableCohortCodes', '["TC27"]'::jsonb,
    'A current configured class invitation is actionable for an active student without approval');
select is(public.read_tc27_student_dashboard()->'dashboard'->'communityInviteAvailable', 'false'::jsonb,
    'A configured community link alone confers no eligibility');
select is(public.issue_tc27_community_invite(), '{"outcome":"not_ready"}'::jsonb,
    'An ineligible linked student receives no Telegram destination');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.read_tc27_student_dashboard()->>'outcome', 'unavailable', 'An unlinked account cannot read the dashboard by email alone');
select is(public.issue_tc27_community_invite()->>'outcome', 'unavailable', 'An unlinked account cannot receive a community invite');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000005","aal":"aal1"}';
select is(public.read_tc27_student_dashboard()->'dashboard'->'cohorts'->0->>'code', 'TEST28', 'A different cohort learner sees their own cohort');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000001', now())->>'outcome',
    'conflict', 'An unapproved profile cannot receive student lifetime eligibility');
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000099001', now())->>'outcome',
    'missing', 'A missing profile cannot receive eligibility');
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000002', 'infinity')->>'outcome',
    'invalid', 'A grant requires a finite eligibility time');
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000002', now() - interval '1 day')
    ->'entitlement'->>'profileId', '20000000-0000-4000-8000-000000000002', 'Founder grants the chosen profile independently of replay');
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000003', now() - interval '1 day')->>'outcome',
    'ok', 'Founder may schedule a grant for an already approved but still unlinked student');
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000004', now() + interval '1 day')->>'outcome',
    'ok', 'Founder can record future eligibility for a paused learner');
reset role;

update academy.enrolments set state = 'ended', replay_state = 'revoked'
where id = '40000000-0000-4000-8000-000000000001';
update academy.community_groups set invite_url = 'https://t.me/c/990000000091/701' where code = 'mentees_general';
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.read_tc27_student_dashboard()->'dashboard'->'cohorts'->0->>'state', 'ended', 'The learner still sees their own ended enrolment');
select is(public.read_tc27_student_dashboard()->'joinableCohortCodes', '[]'::jsonb,
    'Ended learners do not receive a class join action');
select is(public.read_tc27_student_dashboard()->'dashboard'->'communityInviteAvailable', 'false'::jsonb,
    'A replay destination is never treated as a community invite');
select is(public.issue_tc27_community_invite(), '{"outcome":"not_ready"}'::jsonb, 'Invalid invite configuration cannot be returned');
reset role;

update academy.community_groups set invite_url = 'https://t.me/joinchat/SyntheticCommunity' where code = 'mentees_general';
set local role authenticated;
select is(public.read_tc27_student_dashboard()->'dashboard'->'communityInviteAvailable', 'true'::jsonb,
    'Effective lifetime eligibility survives ended enrolment and revoked replay');
select is(public.issue_tc27_community_invite()->>'location', 'https://t.me/joinchat/SyntheticCommunity',
    'The eligible learner receives the exact configured canonical community invite');
reset role;
create temporary table first_issue as select invite_issued_at from academy.lifetime_entitlements
where profile_id = '20000000-0000-4000-8000-000000000002' and community_code = 'mentees_general';
select ok((select invite_issued_at is not null from first_issue), 'First eligible handoff persists its timestamp');

set local role authenticated;
select is(public.issue_tc27_community_invite()->>'location', 'https://t.me/joinchat/SyntheticCommunity',
    'The same eligible student can reopen the invite');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000004","aal":"aal1"}';
select is(public.issue_tc27_community_invite()->>'outcome', 'not_ready', 'A future grant cannot issue an invite early');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.issue_tc27_community_invite()->>'outcome', 'unavailable', 'A grant does not bypass the verified profile link');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000002', now() - interval '1 day')->>'outcome',
    'ok', 'Repeating the exact eligibility grant is idempotent');
select is(public.grant_tc27_community_entitlement('20000000-0000-4000-8000-000000000002', now())->>'outcome',
    'conflict', 'A conflicting correction does not silently replace an existing grant');
reset role;

select is((select invite_issued_at from academy.lifetime_entitlements
    where profile_id = '20000000-0000-4000-8000-000000000002' and community_code = 'mentees_general'),
    (select invite_issued_at from first_issue), 'Repeated grant and issue preserve the first timestamp');
select is((select count(*) from academy.admin_activity
    where target_id = '20000000-0000-4000-8000-000000000002'
        and action in ('community.entitlement_granted', 'community.invite_issued')), 2::bigint,
    'One grant and one first issue leave exactly two audit records');

select * from finish();
rollback;
