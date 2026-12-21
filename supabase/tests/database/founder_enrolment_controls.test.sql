begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(29);

\set cohort '30000000-0000-4000-8000-000000000001'
\set other_cohort '30000000-0000-4000-8000-000000000002'
\set learner '40000000-0000-4000-8000-000000000001'
\set paused_learner '40000000-0000-4000-8000-000000000003'
\set current_group '67000000-0000-4000-8000-000000000001'
\set retired_group '67000000-0000-4000-8000-000000000002'
\set other_group '67000000-0000-4000-8000-000000000003'
\set lesson '50000000-0000-4000-8000-000000000001'

insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref, retired_at) values
    (:'current_group', :'cohort', '990000067001', null),
    (:'retired_group', :'cohort', '990000067002', now()),
    (:'other_group', :'other_cohort', '990000067003', null);
insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state) values
    (:'learner', :'current_group', :'cohort', 'awaiting_approval'),
    (:'paused_learner', :'retired_group', :'cohort', 'removal_due');
insert into academy.lesson_replays (lesson_id, cohort_id, class_group_id, message_id, post_url) values
    (:'lesson', :'cohort', :'current_group', 11, 'https://t.me/c/990000067001/11');

set local role anon;
select throws_ok($$select public.set_tc27_telegram_membership(null, null, null, null)$$,
    '42501', null, 'An anonymous caller cannot record a membership decision');
reset role;
set local role service_role;
select throws_ok($$select public.set_tc27_replay_entitlement(null, null, null, null, null)$$,
    '42501', null, 'The ordinary service role cannot set replay entitlement');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.set_tc27_telegram_membership(null, null, null, null)$$,
    '42501', null, 'A student at AAL2 cannot approve a member');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.set_tc27_replay_entitlement(null, null, null, null, null)$$,
    '42501', null, 'The founder requires AAL2 to change replay entitlement');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select public.read_tc27_enrolment(:'learner')->>'version' as initial_version,
    public.read_tc27_enrolment(:'paused_learner')->>'version' as paused_version
\gset
select is(public.set_tc27_telegram_membership('40000000-0000-4000-8000-000000000099', :'initial_version',
    :'current_group', 'approved')->>'outcome', 'missing', 'A missing enrolment is reported without modification');
select is(public.set_tc27_telegram_membership(:'learner', :'initial_version', :'current_group',
    'removal_due')->>'outcome', 'invalid', 'The membership endpoint accepts only confirmed approvals and removals');
select is(public.set_tc27_telegram_membership(:'learner', :'initial_version', :'other_group',
    'approved')->>'outcome', 'conflict', 'A group in another cohort cannot be approved');
select is(public.set_tc27_telegram_membership(:'learner', :'initial_version', :'retired_group',
    'approved')->>'outcome', 'conflict', 'A retired group cannot receive an approval');
select is(public.set_tc27_telegram_membership(:'paused_learner', :'paused_version', :'current_group',
    'approved')->>'outcome', 'conflict', 'A paused learner cannot receive Telegram approval');

select public.set_tc27_telegram_membership(:'learner', :'initial_version', :'current_group', 'approved') as approval
\gset
select is(:'approval'::jsonb ->> 'outcome', 'updated', 'The founder can confirm an active learner in the current group');
select is(:'approval'::jsonb #>> '{entry,memberships,0,state}', 'approved', 'The returned enrolment shows the recorded approval');
select isnt(:'approval'::jsonb #>> '{entry,version}', :'initial_version', 'Membership approval changes the enrolment version');
select is(public.set_tc27_telegram_membership(:'learner', :'initial_version', :'current_group',
    'removed')->>'outcome', 'stale', 'An outdated version cannot overwrite the membership decision');
select public.read_tc27_enrolment(:'learner')->>'version' as approved_version
\gset
select is(public.set_tc27_telegram_membership(:'learner', :'approved_version', :'current_group',
    'approved') #>> '{entry,version}', :'approved_version', 'Confirming the same state preserves the version');
select is(public.set_tc27_telegram_membership(:'paused_learner', :'paused_version', :'retired_group',
    'removed') #>> '{entry,memberships,0,state}', 'removed', 'Offboarding can be completed for a paused learner in a retired group');

select is(public.set_tc27_replay_entitlement(:'learner', :'initial_version', 'revoked', null, null)->>'outcome',
    'stale', 'Replay writes share the enrolment version used by membership writes');
select is(public.set_tc27_replay_entitlement(:'learner', :'approved_version', 'time_limited',
    now(), now())->>'outcome', 'invalid', 'An empty grant interval is rejected');
select is(public.set_tc27_replay_entitlement(:'learner', :'approved_version', 'open_ended',
    now(), null)->>'outcome', 'conflict', 'Open-ended grants are disabled until the cohort policy is configured');
select is(public.set_tc27_replay_entitlement(:'learner', :'approved_version', 'time_limited',
    now() + interval '1 day', now() + interval '2 days') #>> '{entry,memberships,0,state}',
    'approved', 'Scheduling a future replay grant preserves the recorded current membership');
select public.read_tc27_enrolment(:'learner')->>'version' as scheduled_version
\gset
select is(public.set_tc27_replay_entitlement(:'learner', :'scheduled_version', 'time_limited',
    now(), now() + interval '1 day') #>> '{entry,replayEntitlement,state}',
    'time_limited', 'The founder can make an active learner replay grant effective');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.open_tc_student_replay(:'lesson')->>'outcome', 'available',
    'The learner can resolve the replay after the configured inclusive start');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select public.read_tc27_enrolment(:'learner')->>'version' as effective_version
\gset
select public.set_tc27_replay_entitlement(:'learner', :'effective_version', 'time_limited',
    now() - interval '1 day', now()) as expired
\gset
select is(:'expired'::jsonb #>> '{entry,memberships,0,state}', 'removal_due',
    'Moving a previously effective grant to an elapsed exclusive end flags approved Telegram membership');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select ok(not (public.open_tc_student_replay(:'lesson') ? 'location'),
    'An elapsed grant immediately stops releasing the replay destination');

reset role;
update academy.cohorts set allow_open_ended_replay = true where id = :'cohort';
update academy.enrolments set state = 'ended' where id = :'paused_learner';
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select public.read_tc27_enrolment(:'learner')->>'version' as expired_version,
    public.read_tc27_enrolment(:'paused_learner')->>'version' as ended_version
\gset
select is(public.set_tc27_replay_entitlement(:'paused_learner', :'ended_version', 'open_ended', now(),
    null)->>'outcome', 'conflict', 'The configured cohort policy does not grant replays to ended enrolments');
select is(public.set_tc27_telegram_membership(:'learner', :'expired_version', :'current_group',
    'approved')->>'outcome', 'updated', 'A verified current group membership can be approved again for an active learner');
select public.read_tc27_enrolment(:'learner')->>'version' as restored_version
\gset
select public.set_tc27_replay_entitlement(:'learner', :'restored_version', 'open_ended', now(), null) as indefinite
\gset
select is(:'indefinite'::jsonb #>> '{entry,replayEntitlement,state}', 'open_ended',
    'The configured cohort policy allows an active learner open-ended access');
select public.set_tc27_replay_entitlement(:'learner', :'indefinite'::jsonb #>> '{entry,version}', 'revoked', null, null) as revoked
\gset
select ok(:'revoked'::jsonb #>> '{entry,replayEntitlement,state}' = 'revoked'
    and :'revoked'::jsonb #>> '{entry,memberships,0,state}' = 'removal_due',
    'Explicit revocation commits the revoked state and Telegram removal flag together');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select ok(not (public.open_tc_student_replay(:'lesson') ? 'location'),
    'Explicit revocation immediately stops releasing the replay destination');
reset role;
select results_eq(
    format('select action, previous_state, new_state from academy.admin_activity
        where target_id = %L and action in (''telegram.membership_recorded'', ''telegram.removal_due'')
        order by occurred_at, action, previous_state', :'learner'),
    $$values ('telegram.membership_recorded'::text, 'awaiting_approval'::text, 'approved'::text),
        ('telegram.membership_recorded', 'removal_due', 'approved'),
        ('telegram.removal_due', 'approved', 'removal_due'),
        ('telegram.removal_due', 'approved', 'removal_due')$$,
    'Each delivered founder membership change is audited once with its prior and resulting state');

select * from finish();
rollback;
