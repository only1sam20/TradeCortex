begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(43);

insert into academy.profiles (id, name, email) values
    ('a2300000-0000-4000-8000-000000000001', 'Synthetic setup', 'account-setup-db@example.test'),
    ('a2300000-0000-4000-8000-000000000002', 'Synthetic expired setup', 'account-expired-db@example.test');

insert into academy.enrolments (id, profile_id, cohort_id)
select format('a2310000-0000-4000-8000-%s', right(profile.id::text, 12))::uuid, profile.id, cohort.id
from academy.profiles as profile cross join academy.cohorts as cohort
where profile.id in ('a2300000-0000-4000-8000-000000000001', 'a2300000-0000-4000-8000-000000000002')
  and cohort.code = 'TC27';

insert into academy.student_invitations (id, enrolment_id, recipient_email, generation, token_digest, created_at, expires_at, superseded_at) values
    ('a2320000-0000-4000-8000-000000000001', 'a2310000-0000-4000-8000-000000000001',
        'account-setup-db@example.test', 2, decode(repeat('f1', 32), 'hex'), now(), now() + interval '1 hour', null),
    ('a2320000-0000-4000-8000-000000000002', 'a2310000-0000-4000-8000-000000000001',
        'account-setup-db@example.test', 1, decode(repeat('f2', 32), 'hex'), now() - interval '1 hour', now() + interval '1 hour', now()),
    ('a2320000-0000-4000-8000-000000000003', 'a2310000-0000-4000-8000-000000000002',
        'account-expired-db@example.test', 1, decode(repeat('f3', 32), 'hex'), now() - interval '1 hour', now() - interval '1 minute', null);

insert into academy.delivery_outbox (invitation_id, state, ciphertext, key_ref, lease_id, lease_until, next_attempt_at)
values ('a2320000-0000-4000-8000-000000000001', 'leased', decode('0102', 'hex'), 'fixture-key',
    'a2340000-0000-4000-8000-000000000001', now() + interval '1 minute', now());

-- This verified identity belongs to a different address than the applicant.
insert into auth.users (id, aud, role, email, email_confirmed_at, created_at, updated_at)
values ('a2330000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'account-other-db@example.test',
    now(), now(), now());

set local role anon;
select throws_ok($$select public.prepare_tc_student_setup(repeat('f1', 32))$$,
    '42501', null, 'An anonymous database caller cannot prepare a setup capability');
reset role;

set local role authenticated;
select throws_ok($$select public.claim_tc_student_setup(repeat('f1', 32))$$,
    '42501', null, 'An authenticated browser JWT cannot claim an invitation directly');
select throws_ok($$select public.claim_tc_account_recovery(repeat('e1', 32))$$,
    '42501', null, 'An authenticated browser JWT cannot retrieve recovery ciphertext');
reset role;

set local role service_role;
select throws_ok($$select * from academy.student_invitations$$,
    '42501', null, 'Service access uses named setup functions instead of invitation table access');
select throws_ok($$select * from academy.account_recovery_sessions$$,
    '42501', null, 'Service access uses named recovery functions instead of credential table access');

select ok((select expiry > statement_timestamp() and expiry <= statement_timestamp() + interval '15 minutes'
    from (select public.prepare_tc_student_setup(repeat('f1', 32)) as expiry) as capability),
    'A current invitation prepares a capability limited to fifteen minutes');
select is(public.prepare_tc_student_setup(repeat('f2', 32)), null::timestamptz, 'A superseded invitation cannot prepare setup');
select is(public.prepare_tc_student_setup(repeat('f3', 32)), null::timestamptz, 'An expired invitation cannot prepare setup');
select is(public.claim_tc_student_setup(repeat('f2', 32)) ->> 'kind', 'unavailable', 'A replaced proof cannot reserve setup');
select is(public.claim_tc_student_setup(repeat('f3', 32)) ->> 'kind', 'unavailable', 'An expired proof cannot reserve setup');

do $$
begin
    perform set_config('tc_test_setup.initial', public.claim_tc_student_setup(repeat('f1', 32))::text, true);
end;
$$;
select is(current_setting('tc_test_setup.initial')::jsonb ->> 'kind', 'claimed', 'A current invitation reserves a setup claim');
select is(current_setting('tc_test_setup.initial')::jsonb ->> 'recipientEmail', 'account-setup-db@example.test',
    'The service claim identifies the originally intended email address');
select is(public.claim_tc_student_setup(repeat('f1', 32)) ->> 'kind', 'busy', 'A second setup waits while a claim is current');
select is(public.release_tc_student_setup(repeat('f1', 32), gen_random_uuid()), false,
    'An unrelated claim cannot release the active setup reservation');
select is(public.activate_tc_student_setup(repeat('f1', 32), (current_setting('tc_test_setup.initial')::jsonb ->> 'claimId')::uuid,
    'a2330000-0000-4000-8000-000000000002') ->> 'kind', 'identity_mismatch',
    'A verified Auth user with a different address cannot activate the invitation');
reset role;

-- Simulate Auth creating the intended verified account before the original setup
-- process saves the enrolment, then let the original reservation expire.
insert into auth.users (id, aud, role, email, email_confirmed_at, created_at, updated_at)
values ('a2330000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'account-setup-db@example.test',
    now(), now(), now());
update academy.student_invitations set claim_until = now() - interval '1 second'
where id = 'a2320000-0000-4000-8000-000000000001';

set local role service_role;
select is(public.activate_tc_student_setup(repeat('f1', 32), (current_setting('tc_test_setup.initial')::jsonb ->> 'claimId')::uuid,
    'a2330000-0000-4000-8000-000000000001') ->> 'kind', 'unavailable',
    'Even the intended verified identity cannot complete an expired setup claim');

do $$
begin
    perform set_config('tc_test_setup.resumed', public.claim_tc_student_setup(repeat('f1', 32))::text, true);
end;
$$;
select is(current_setting('tc_test_setup.resumed')::jsonb ->> 'kind', 'claimed', 'The applicant can reserve the same invitation again');
select isnt(current_setting('tc_test_setup.resumed')::jsonb ->> 'claimId', current_setting('tc_test_setup.initial')::jsonb ->> 'claimId',
    'Resumed setup receives a fresh claim ID');
select is(public.release_tc_student_setup(repeat('f1', 32), (current_setting('tc_test_setup.initial')::jsonb ->> 'claimId')::uuid),
    false, 'A stale setup claim cannot release the new reservation');
select is(public.activate_tc_student_setup(repeat('f1', 32), (current_setting('tc_test_setup.resumed')::jsonb ->> 'claimId')::uuid,
    'a2330000-0000-4000-8000-000000000001'),
    jsonb_build_object('kind', 'activated', 'enrolmentId', 'a2310000-0000-4000-8000-000000000001', 'cohortCode', 'TC27'),
    'Resumed setup binds the verified Auth identity to the original enrolment');
select is(public.prepare_tc_student_setup(repeat('f1', 32)), null::timestamptz, 'A consumed invitation cannot prepare setup again');
select is(public.claim_tc_student_setup(repeat('f1', 32)) ->> 'kind', 'unavailable', 'A consumed invitation cannot be claimed again');
reset role;

select is((select auth_user_id from academy.profiles where id = 'a2300000-0000-4000-8000-000000000001'),
    'a2330000-0000-4000-8000-000000000001'::uuid, 'The original profile is linked to the pre-existing Auth user');
select is((select state from academy.enrolments where id = 'a2310000-0000-4000-8000-000000000001'),
    'active', 'The original invited enrolment is active');
select ok((select used_at is not null and claim_id is null and claim_until is null
    from academy.student_invitations where id = 'a2320000-0000-4000-8000-000000000001'),
    'Activation saves consumption and clears the setup lease');
select ok((select state = 'cancelled' and ciphertext is null and key_ref is null and lease_id is null and lease_until is null
    from academy.delivery_outbox where invitation_id = 'a2320000-0000-4000-8000-000000000001'),
    'Activation cancels unfinished mail and purges its encrypted payload');
select is((select count(*) from academy.admin_activity where target_id = 'a2310000-0000-4000-8000-000000000001'
    and actor_profile_id = 'a2300000-0000-4000-8000-000000000001' and action = 'enrolment.activated'
    and previous_state = 'invited' and new_state = 'active'), 1::bigint, 'Resumed activation records one audit entry');

insert into academy.account_recovery_sessions (token_digest, auth_user_id, ciphertext, expires_at)
values (decode(repeat('e4', 32), 'hex'), 'a2330000-0000-4000-8000-000000000002',
    decode(repeat('af', 40), 'hex'), now() - interval '1 second');

set local role service_role;
select is(public.claim_tc_account_recovery(repeat('e4', 32)), null::jsonb, 'An expired recovery proof cannot reserve a credential');
select is(public.issue_tc_account_recovery(repeat('e1', 32), 'a2330000-0000-4000-8000-000000000001',
    decode(repeat('af', 40), 'hex'), now() + interval '20 minutes'), false, 'Recovery capability validity is bounded');
select is(public.issue_tc_account_recovery(repeat('e1', 32), 'a2330000-0000-4000-8000-000000000001',
    decode(repeat('af', 40), 'hex'), now() + interval '5 minutes'), true, 'A valid recovery proof stores scoped credential ciphertext');
select is(public.issue_tc_account_recovery(repeat('e2', 32), 'a2330000-0000-4000-8000-000000000001',
    decode(repeat('bf', 40), 'hex'), now() + interval '5 minutes'), true, 'A fresh proof replaces an unclaimed recovery credential');
select is(public.claim_tc_account_recovery(repeat('e1', 32)), null::jsonb, 'The replaced recovery proof is unavailable');

do $$
begin
    perform set_config('tc_test_recovery.initial', public.claim_tc_account_recovery(repeat('e2', 32))::text, true);
end;
$$;
select is(current_setting('tc_test_recovery.initial')::jsonb ->> 'identity', 'a2330000-0000-4000-8000-000000000001',
    'A recovery claim is scoped to the intended Auth identity');
select is(current_setting('tc_test_recovery.initial')::jsonb ->> 'ciphertext', $$\x$$ || repeat('bf', 40),
    'Only a valid service claim retrieves the currently scoped encrypted credential');
select is(public.claim_tc_account_recovery(repeat('e2', 32)), null::jsonb, 'An active recovery lease excludes another claimant');
select is(public.issue_tc_account_recovery(repeat('e3', 32), 'a2330000-0000-4000-8000-000000000001',
    decode(repeat('cf', 40), 'hex'), now() + interval '5 minutes'), false, 'A fresh proof cannot replace a credential with an active lease');
select is(public.finish_tc_account_recovery(repeat('e2', 32), gen_random_uuid(), true), false,
    'An unrelated recovery lease cannot consume the credential');
select is(public.finish_tc_account_recovery(repeat('e2', 32), (current_setting('tc_test_recovery.initial')::jsonb ->> 'claimId')::uuid, false),
    true, 'Releasing a failed reset makes its capability retryable');

do $$
begin
    perform set_config('tc_test_recovery.retried', public.claim_tc_account_recovery(repeat('e2', 32))::text, true);
end;
$$;
select isnt(current_setting('tc_test_recovery.retried')::jsonb ->> 'claimId',
    current_setting('tc_test_recovery.initial')::jsonb ->> 'claimId', 'Retried reset receives a fresh lease');
select is(public.finish_tc_account_recovery(repeat('e2', 32), (current_setting('tc_test_recovery.initial')::jsonb ->> 'claimId')::uuid, true),
    false, 'The stale recovery lease cannot consume a fresh reservation');
select is(public.finish_tc_account_recovery(repeat('e2', 32), (current_setting('tc_test_recovery.retried')::jsonb ->> 'claimId')::uuid, true),
    true, 'The current recovery lease can consume its credential once');
select is(public.claim_tc_account_recovery(repeat('e2', 32)), null::jsonb, 'A consumed recovery proof cannot reserve another reset');
reset role;

select is((select count(*) from academy.account_recovery_sessions
    where auth_user_id in ('a2330000-0000-4000-8000-000000000001', 'a2330000-0000-4000-8000-000000000002')),
    0::bigint, 'Recovery completion and expiry cleanup remove the synthetic credential rows');

select * from finish();
rollback;
