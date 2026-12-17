begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(25);

create temporary table delivery_probe (name text primary key, result jsonb) on commit drop;
grant select, insert on delivery_probe to service_role;

insert into academy.profiles (id, name, email) values
    ('a0900000-0000-4000-8000-000000000001', 'Delivery fixture A', 'delivery-a@example.test'),
    ('a0900000-0000-4000-8000-000000000002', 'Delivery fixture B', 'delivery-b@example.test'),
    ('a0900000-0000-4000-8000-000000000003', 'Delivery fixture C', 'delivery-c@example.test');

insert into academy.enrolments (id, profile_id, cohort_id)
select format('a0910000-0000-4000-8000-%s', right(profile.id::text, 12))::uuid, profile.id, cohort.id
from academy.profiles as profile cross join academy.cohorts as cohort
where profile.id in ('a0900000-0000-4000-8000-000000000001', 'a0900000-0000-4000-8000-000000000002',
    'a0900000-0000-4000-8000-000000000003') and cohort.code = 'TC27';

insert into academy.student_invitations (id, enrolment_id, recipient_email, generation, token_digest, expires_at) values
    ('a0920000-0000-4000-8000-000000000001', 'a0910000-0000-4000-8000-000000000001',
        'delivery-a@example.test', 1, decode(repeat('d1', 32), 'hex'), now() + interval '2 days'),
    ('a0920000-0000-4000-8000-000000000002', 'a0910000-0000-4000-8000-000000000002',
        'delivery-b@example.test', 1, decode(repeat('d2', 32), 'hex'), now() + interval '2 days'),
    ('a0920000-0000-4000-8000-000000000003', 'a0910000-0000-4000-8000-000000000003',
        'delivery-c@example.test', 1, decode(repeat('d3', 32), 'hex'), now() + interval '2 days');

insert into academy.delivery_outbox (id, invitation_id, ciphertext, key_ref, next_attempt_at) values
    ('a0930000-0000-4000-8000-000000000001', 'a0920000-0000-4000-8000-000000000001',
        decode('0a', 'hex'), 'fixture-v1', '2000-01-01T00:00:00Z'),
    ('a0930000-0000-4000-8000-000000000002', 'a0920000-0000-4000-8000-000000000002',
        decode('0b', 'hex'), 'fixture-v1', now() + interval '1 day'),
    ('a0930000-0000-4000-8000-000000000003', 'a0920000-0000-4000-8000-000000000003',
        decode('0c', 'hex'), 'fixture-v1', now() + interval '1 day');

set local role anon;
select throws_ok($$select public.claim_tc27_delivery(1)$$, '42501', null, 'Anonymous actors cannot claim delivery work');
reset role;

set local role authenticated;
select throws_ok($$select public.prepare_tc27_delivery(null, null)$$, '42501', null, 'A signed-in account cannot preflight a delivery');
reset role;

set local role service_role;
select throws_ok($$select * from academy.delivery_outbox$$, '42501', null, 'The service worker cannot read the outbox table directly');
select throws_ok($$select public.claim_tc27_delivery(11)$$, '22023', null, 'Worker batches have a bounded claim count');

insert into delivery_probe values ('first', public.claim_tc27_delivery(1) #> '{jobs,0}');
select is((select result->>'outboxId' from delivery_probe where name = 'first'),
    'a0930000-0000-4000-8000-000000000001', 'The earliest due job is leased');
select is((select result->>'tokenDigest' from delivery_probe where name = 'first'), repeat('d1', 32),
    'The lease carries the digest needed to decrypt the payload');
reset role;

select ok((select first_attempt_at is null and attempts = 0 from academy.delivery_outbox
    where id = 'a0930000-0000-4000-8000-000000000001'), 'Claiming alone does not start the provider retry window');

set local role service_role;
select ok(public.prepare_tc27_delivery('a0930000-0000-4000-8000-000000000001',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'first')), 'A current lease can begin delivery');
select is(public.prepare_tc27_delivery('a0930000-0000-4000-8000-000000000001',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'first')), false, 'Preparation is single-use for a lease');
select is(public.settle_tc27_delivery('a0930000-0000-4000-8000-000000000001', gen_random_uuid(), 'accepted', 'fake-id', null),
    null::text, 'An unrelated lease cannot report provider acceptance');
select is(public.settle_tc27_delivery('a0930000-0000-4000-8000-000000000001',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'first'), 'failed', null, 'LOCAL_FAILURE'),
    'failed', 'A definite failure is saved for the founder to retry');
reset role;

select ok((select ciphertext = decode('0a', 'hex') and first_attempt_at is not null and attempts = 1
    from academy.delivery_outbox where id = 'a0930000-0000-4000-8000-000000000001'), 'A safe retry retains the exact payload and first attempt');
update academy.delivery_outbox set state = 'queued', next_attempt_at = '2000-01-01T00:00:00Z' where id = 'a0930000-0000-4000-8000-000000000001';

set local role service_role;
insert into delivery_probe values ('retry', public.claim_tc27_delivery(1) #> '{jobs,0}');
select results_eq(
    $$select result->>'outboxId', result->>'ciphertext' from delivery_probe where name = 'retry'$$,
    $$values ('a0930000-0000-4000-8000-000000000001'::text, '0a'::text)$$, 'Retry keeps the outbox key and same ciphertext');
select isnt((select result->>'leaseId' from delivery_probe where name = 'retry'),
    (select result->>'leaseId' from delivery_probe where name = 'first'), 'Retry uses a fresh lease');
select ok(public.prepare_tc27_delivery('a0930000-0000-4000-8000-000000000001',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'retry')), 'The fresh lease can prepare a retry');
select is(public.settle_tc27_delivery('a0930000-0000-4000-8000-000000000001',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'retry'), 'accepted', 'fixture-provider-id', null),
    'accepted', 'The worker records provider acceptance');
reset role;

select ok((select ciphertext is null and key_ref is null and lease_id is null and final_at is not null and attempts = 2
    from academy.delivery_outbox where id = 'a0930000-0000-4000-8000-000000000001'), 'Acceptance clears encrypted work and keeps non-sensitive metadata');

update academy.delivery_outbox set next_attempt_at = '2000-01-01T00:00:00Z' where id = 'a0930000-0000-4000-8000-000000000002';
set local role service_role;
insert into delivery_probe values ('interrupted', public.claim_tc27_delivery(1) #> '{jobs,0}');
select ok(public.prepare_tc27_delivery('a0930000-0000-4000-8000-000000000002',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'interrupted')), 'An interrupted worker can leave a prepared lease');
reset role;
update academy.delivery_outbox set lease_until = now() - interval '1 second' where id = 'a0930000-0000-4000-8000-000000000002';

set local role service_role;
insert into delivery_probe values ('reclaimed', public.claim_tc27_delivery(1) #> '{jobs,0}');
select is((select result->>'outboxId' from delivery_probe where name = 'reclaimed'),
    'a0930000-0000-4000-8000-000000000002', 'A stranded prepared send is reclaimed with the same idempotency key');
select is(public.settle_tc27_delivery('a0930000-0000-4000-8000-000000000002',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'interrupted'), 'accepted', 'old-id', null),
    null::text, 'The stranded worker cannot settle a reclaimed job');
select ok(public.prepare_tc27_delivery('a0930000-0000-4000-8000-000000000002',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'reclaimed')), 'The reclaim rechecks delivery before contacting the provider');
select is(public.settle_tc27_delivery('a0930000-0000-4000-8000-000000000002',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'reclaimed'), 'failed', null, 'LOCAL_FAILURE'),
    'uncertain', 'A later definite rejection preserves uncertainty about an interrupted send');
reset role;

update academy.delivery_outbox set first_attempt_at = now() - interval '1 day' where id = 'a0930000-0000-4000-8000-000000000002';
set local role service_role;
insert into delivery_probe values ('purge', public.claim_tc27_delivery(1));
reset role;
select ok((select state = 'uncertain' and ciphertext is null and key_ref is null and last_error_code = 'RETRY_WINDOW_ENDED'
    from academy.delivery_outbox where id = 'a0930000-0000-4000-8000-000000000002'),
    'The expired provider window clears ciphertext and preserves the uncertain status');

update academy.delivery_outbox set next_attempt_at = '1999-01-01T00:00:00Z' where id = 'a0930000-0000-4000-8000-000000000003';
set local role service_role;
insert into delivery_probe values ('superseded', public.claim_tc27_delivery(1) #> '{jobs,0}');
reset role;
update academy.student_invitations set superseded_at = now() where id = 'a0920000-0000-4000-8000-000000000003';
set local role service_role;
select is(public.prepare_tc27_delivery('a0930000-0000-4000-8000-000000000003',
    (select (result->>'leaseId')::uuid from delivery_probe where name = 'superseded')), false, 'A superseded invitation cannot begin delivery');
insert into delivery_probe values ('cancel', public.claim_tc27_delivery(1));
reset role;
select ok((select state = 'cancelled' and ciphertext is null and key_ref is null and lease_id is null
    from academy.delivery_outbox where id = 'a0930000-0000-4000-8000-000000000003'), 'The worker cancels obsolete work and clears its encrypted payload');

select * from finish();
rollback;
