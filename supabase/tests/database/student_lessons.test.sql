begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(28);

-- These destinations are synthetic strings. The test never contacts Telegram.
insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref, retired_at) values
    ('60000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', '990000000001', null),
    ('60000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001', '990000000002', now());

set local role anon;
select throws_ok($$select public.list_tc_student_lessons('TC27', 0, 20)$$,
    '42501', null, 'Anonymous callers cannot list cohort lessons');
select throws_ok($$select public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')$$,
    '42501', null, 'Anonymous callers cannot resolve a replay');
reset role;

set local role service_role;
select throws_ok($$select public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')$$,
    '42501', null, 'The ordinary service role cannot read a student projection');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select throws_ok($$select post_url from academy.lesson_replays$$,
    '42501', null, 'Authenticated callers cannot read private replay rows');
select is(public.list_tc_student_lessons('TC27', 0, 1)->'items'->0->>'title',
    'Market Structure', 'The first page contains the published Market Structure lesson');
select is(public.list_tc_student_lessons('TC27', 0, 1)->>'nextPosition',
    '1', 'The first page reports the final displayed position');
select is(public.list_tc_student_lessons('TC27', 1, 1)->'items'->0->>'title',
    'Synthetic second lesson', 'Paging preserves the next lesson and skips drafts');
select ok(public.list_tc_student_lessons('TC27', 1, 1)->'nextPosition' = 'null'::jsonb,
    'The last page has no continuation');
select is(public.list_tc_student_lessons('TC27', 0, 51)->>'outcome',
    'invalid', 'Direct calls are also bounded to 50 lessons');
select is(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')->'lesson'->>'timeZone',
    'Africa/Lagos', 'The selected lesson carries the cohort time zone');
select is(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')->'lesson'->>'notes',
    'Synthetic lesson notes for local checks.', 'The selected lesson includes notes for enrolled students');
select is(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000003')->>'outcome',
    'unavailable', 'A draft cannot be read by an active learner');
select is(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000004')->>'outcome',
    'unavailable', 'A published lesson in a different cohort is unavailable');
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'outcome',
    'pending', 'A published lesson without a replay has no destination');
reset role;

insert into academy.lesson_replays (lesson_id, cohort_id, class_group_id, message_id, topic_thread_id, post_url) values
    ('50000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
        '60000000-0000-4000-8000-000000000001', 701, 40, 'https://t.me/c/990000000001/40/701'),
    ('50000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001',
        '60000000-0000-4000-8000-000000000001', 702, null, 'https://t.me/c/990000000001/702');
update academy.enrolments set replay_state = 'open_ended', replay_from = now() - interval '1 day'
    where id = '40000000-0000-4000-8000-000000000001';
insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state)
    values ('40000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000002',
        '30000000-0000-4000-8000-000000000001', 'approved');

set local role authenticated;
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'outcome',
    'group_approval_required', 'Approval for a different group cannot open the selected replay');
reset role;
insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state)
    values ('40000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000001',
        '30000000-0000-4000-8000-000000000001', 'approved');

set local role authenticated;
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'location',
    'https://t.me/c/990000000001/40/701', 'The Market Structure redirect is its exact topic post');
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000002')->>'location',
    'https://t.me/c/990000000001/702', 'The second lesson resolves a different private post');
select is(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')->'lesson'->>'replayStatus',
    'available', 'Lesson detail reports only replay availability');
select ok(public.list_tc_student_lessons('TC27', 0, 20)::text not like '%https://t.me/%',
    'The lesson list never returns private Telegram destinations');
select ok(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')::text not like '%https://t.me/%',
    'The lesson detail never returns the replay destination');
reset role;

update academy.lesson_replays set post_url = 'https://t.me/c/990000000002/40/701'
    where lesson_id = '50000000-0000-4000-8000-000000000001';
set local role authenticated;
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'outcome',
    'pending', 'A stored destination that does not match the replay group fails closed');
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000002')->>'location',
    'https://t.me/c/990000000001/702', 'The sibling replay remains independent');
reset role;

update academy.lesson_replays set post_url = 'https://t.me/c/990000000001/40/701'
    where lesson_id = '50000000-0000-4000-8000-000000000001';
update academy.enrolments set replay_state = 'time_limited', replay_until = now()
    where id = '40000000-0000-4000-8000-000000000001';
set local role authenticated;
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'outcome',
    'outside_access_period', 'Replay access ends at the exclusive grant boundary');
reset role;
update academy.enrolments set replay_state = 'open_ended', replay_until = null
    where id = '40000000-0000-4000-8000-000000000001';
update academy.telegram_memberships set state = 'removed'
    where enrolment_id = '40000000-0000-4000-8000-000000000001'
      and class_group_id = '60000000-0000-4000-8000-000000000001';
set local role authenticated;
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'outcome',
    'group_approval_required', 'Recorded removal takes effect on the next request');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000004","aal":"aal1"}';
select is(public.list_tc_student_lessons('TC27', 0, 20)->>'outcome',
    'unavailable', 'A paused learner cannot list the cohort schedule');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000005","aal":"aal1"}';
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'outcome',
    'unavailable', 'An active learner in a different cohort cannot open the replay');
select ok(not (public.open_tc_student_replay('50000000-0000-4000-8000-000000000001') ? 'location'),
    'A denied replay response contains no private location');
reset role;

update academy.telegram_memberships set state = 'approved'
    where enrolment_id = '40000000-0000-4000-8000-000000000001'
      and class_group_id = '60000000-0000-4000-8000-000000000001';
update academy.telegram_class_groups set retired_at = now()
    where id = '60000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.open_tc_student_replay('50000000-0000-4000-8000-000000000001')->>'outcome',
    'pending', 'Historical approval cannot open a replay in a retired group');
reset role;

select * from finish();
rollback;
