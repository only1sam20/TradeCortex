begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(32);

-- All enquiry records, audit writes and counters are rolled back after the assertions.
insert into academy.enquiries (id, name, email, message, received_at, state, enrolment_id) values
    ('a0600000-0000-4000-8000-000000000001', 'Queue fixture A', 'inbox-a@example.test', 'First fixture', '2099-01-01 00:00:00+00', 'new', null),
    ('a0600000-0000-4000-8000-000000000002', 'Queue fixture B', 'inbox-b@example.test', 'Second fixture', '2099-01-01 00:00:00+00', 'new', null),
    ('a0600000-0000-4000-8000-000000000003', 'Queue fixture C', 'inbox-c@example.test', 'Linked fixture', '2099-01-01 00:00:00+00', 'linked',
        '40000000-0000-4000-8000-000000000001');

insert into academy.abuse_counters (purpose, subject_digest, window_started_at, expires_at, request_count)
values ('enquiry_email', decode(repeat('7', 64), 'hex'), now() - interval '1 day', now() - interval '23 hours', 5);

set local role anon;
select throws_ok(
    $$select public.submit_tc27_enquiry('Synthetic', 'intake@example.test', 'Question', repeat('1',64), repeat('2',64))$$,
    '42501', null, 'Anonymous database callers cannot invoke the intake RPC'
);
select throws_ok(
    $$select public.list_tc27_enquiries(null, 1, null, null)$$,
    '42501', null, 'Anonymous database callers cannot list the inbox'
);
reset role;

set local role service_role;
select throws_ok(
    $$select public.list_tc27_enquiries(null, 1, null, null)$$,
    '42501', null, 'The intake service role has no inbox access'
);
select throws_ok(
    $$select public.submit_tc27_enquiry('Synthetic', 'Intake@example.test', 'Question', repeat('1',64), repeat('2',64))$$,
    '22023', null, 'Intake requires a canonical email'
);
select throws_ok(
    $$select public.submit_tc27_enquiry('Synthetic', 'intake@example.test', repeat('x', 2001), repeat('1',64), repeat('2',64))$$,
    '22023', null, 'Intake rejects oversized messages'
);
select throws_ok(
    $$select public.submit_tc27_enquiry('Synthetic', 'intake@example.test', 'Question', 'raw-value', repeat('2',64))$$,
    '22023', null, 'Intake counters accept digests alone'
);
select matches(
    public.submit_tc27_enquiry('  Intake fixture  ', 'intake@example.test', '  A synthetic question.  ', repeat('1',64), repeat('2',64))::text,
    '^\{"receivedAt": "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{6}Z"\}$',
    'The intake receipt exposes only a UTC received timestamp'
);
select results_eq(
    $$select count(*) filter (where receipt ? 'receivedAt'), count(*) filter (where receipt ? 'retryAfter')
      from (select public.submit_tc27_enquiry('Intake cap', 'cap@example.test', 'Synthetic sender cap',
          repeat('3',64), repeat('4',64)) as receipt from generate_series(1,6)) as attempts$$,
    $$values (5::bigint, 1::bigint)$$,
    'The sixth request in one sender window receives a retry response'
);
select results_eq(
    $$select count(*) filter (where receipt ? 'receivedAt'), count(*) filter (where receipt ? 'retryAfter')
      from (select public.submit_tc27_enquiry('Intake cap', 'cap-' || n || '@example.test', 'Synthetic network cap',
          repeat('5',64), lpad(to_hex(n), 64, '6')) as receipt from generate_series(1,21) as n) as attempts$$,
    $$values (20::bigint, 1::bigint)$$,
    'The twenty-first request in one network window is capped across separate senders'
);
reset role;

select results_eq(
    $$select name, email, message, state, version, enrolment_id from academy.enquiries where email = 'intake@example.test'$$,
    $$values ('Intake fixture'::text, 'intake@example.test'::text, 'A synthetic question.'::text, 'new'::text, 1, null::uuid)$$,
    'Intake persists trimmed fields as a new version-one enquiry without an enrolment'
);
select is(
    (select count(*) from academy.enquiries where message in ('Synthetic sender cap', 'Synthetic network cap')),
    25::bigint, 'Rate-limited submissions leave no enquiry rows'
);
select is(
    (select count(*) from academy.abuse_counters where subject_digest = decode(repeat('7',64), 'hex')),
    0::bigint, 'Intake purges expired enquiry counters'
);

set local role authenticated;
select throws_ok(
    $$select public.submit_tc27_enquiry('Synthetic', 'intake@example.test', 'Question', repeat('1',64), repeat('2',64))$$,
    '42501', null, 'Authenticated database callers require the service intake route'
);
select throws_ok(
    $$select * from academy.enquiries$$,
    '42501', null, 'Authenticated database callers have no direct inbox read access'
);

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok(
    $$select public.read_tc27_enquiry('a0600000-0000-4000-8000-000000000001')$$,
    '42501', null, 'An ordinary learner at AAL2 cannot read an enquiry'
);
select throws_ok(
    $$select public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000001', 1, 'closed')$$,
    '42501', null, 'An ordinary learner at AAL2 cannot change enquiry state'
);

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok(
    $$select public.list_tc27_enquiries(null, 1, null, null)$$,
    '42501', null, 'Founder inbox access requires AAL2'
);

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(
    public.list_tc27_enquiries('new', 1, null, null) #>> '{0,id}',
    'a0600000-0000-4000-8000-000000000002', 'List uses descending ID to break a received-time tie'
);
select is(
    public.list_tc27_enquiries('new', 1, '2099-01-01 00:00:00+00', 'a0600000-0000-4000-8000-000000000002') #>> '{0,id}',
    'a0600000-0000-4000-8000-000000000001', 'The next page applies a strict composite cursor boundary'
);
select throws_ok(
    $$select public.list_tc27_enquiries('new', 1, '2099-01-01 00:00:00+00', null)$$,
    '22023', null, 'List requires both cursor components'
);
select is(
    public.read_tc27_enquiry('a0600000-0000-4000-8000-000000000001'),
    '{"id":"a0600000-0000-4000-8000-000000000001","name":"Queue fixture A","email":"inbox-a@example.test","message":"First fixture","receivedAt":"2099-01-01T00:00:00.000000Z","state":"new","enrolmentId":null,"version":1}'::jsonb,
    'An AAL2 founder receives a versioned enquiry projection'
);
select is(
    public.read_tc27_enquiry('a0600000-0000-4000-8000-000000000099'), null::jsonb,
    'A missing enquiry has no detail projection'
);
select is(
    public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000099', 1, 'closed') ->> 'outcome',
    'missing', 'A missing enquiry yields the missing outcome'
);
select is(
    public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000001', 1, 'reviewed') #>> '{entry,version}',
    '2', 'Reviewing an enquiry advances its optimistic version'
);
select is(
    public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000001', 1, 'closed') ->> 'outcome',
    'stale', 'A second decision using the earlier version cannot replace the review'
);
select is(
    public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000001', 2, 'reviewed') #>> '{entry,version}',
    '2', 'Repeating the current decision preserves the version'
);
select is(
    public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000001', 2, 'closed') #>> '{entry,state}',
    'closed', 'The founder can close a reviewed enquiry using its current version'
);
select is(
    public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000001', 3, 'reviewed') ->> 'outcome',
    'conflict', 'A closed enquiry cannot transition back to reviewed'
);
select is(
    public.update_tc27_enquiry('a0600000-0000-4000-8000-000000000003', 1, 'closed') #>> '{entry,enrolmentId}',
    '40000000-0000-4000-8000-000000000001', 'Closing a linked enquiry preserves the enrolment reference'
);
reset role;

select results_eq(
    $$select previous_state, new_state, actor_profile_id, actor_kind, target_kind, action from academy.admin_activity
      where target_id = 'a0600000-0000-4000-8000-000000000001' order by previous_state$$,
    $$values ('new'::text, 'reviewed'::text, '20000000-0000-4000-8000-000000000001'::uuid, 'founder'::text, 'enquiry'::text, 'enquiry.state_changed'::text),
             ('reviewed', 'closed', '20000000-0000-4000-8000-000000000001'::uuid, 'founder', 'enquiry', 'enquiry.state_changed')$$,
    'Exactly the committed changes produce actor-scoped audit events'
);
select ok(
    (select handled_at is not null and handled_by = '20000000-0000-4000-8000-000000000001'::uuid and version = 3
        from academy.enquiries where id = 'a0600000-0000-4000-8000-000000000001'),
    'The decision stores founder provenance and the committed current version'
);

delete from academy.role_assignments where profile_id = '20000000-0000-4000-8000-000000000001';
set local role authenticated;
select throws_ok(
    $$select public.list_tc27_enquiries(null, 1, null, null)$$,
    '42501', null, 'Removing the founder role revokes the existing AAL2 session at the database boundary'
);
reset role;

select * from finish();
rollback;
