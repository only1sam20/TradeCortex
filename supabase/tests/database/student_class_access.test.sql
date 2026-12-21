begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(40);

set local role anon;
select throws_ok($$select public.request_tc_student_class_join('TC27')$$,
    '42501', null, 'Visitors cannot apply for the private class group');
select throws_ok($$select public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')$$,
    '42501', null, 'Visitors cannot open a private live class');
reset role;
set local role service_role;
select throws_ok($$select public.request_tc_student_class_join('TC27')$$,
    '42501', null, 'The ordinary service role cannot request class membership');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select throws_ok($$select join_request_url from academy.telegram_class_groups$$,
    '42501', null, 'Signed-in users cannot directly read configured private invites');
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'pending',
    'An active learner sees the invite pending when there is no configured group');
reset role;

-- Synthetic destinations are stored and inspected without contacting Telegram.
insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref, join_request_url) values
    ('60000000-0000-4000-8000-000000000021', '30000000-0000-4000-8000-000000000001',
        '990000000021', 'https://t.me/+123456789'),
    ('60000000-0000-4000-8000-000000000023', '30000000-0000-4000-8000-000000000002',
        '990000000023', 'https://t.me/+SyntheticOther');
update academy.lessons
set live_group_id = '60000000-0000-4000-8000-000000000021', live_url = 'https://t.me/c/990000000021/40/711'
where id in ('50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000003');

set local role authenticated;
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'pending',
    'A Telegram phone link is not a class invite');
select ok(not (public.request_tc_student_class_join('TC27') ? 'location'),
    'An unavailable invite leaks no configured destination');
reset role;
select is((select count(*) from academy.telegram_memberships
    where class_group_id = '60000000-0000-4000-8000-000000000021'),
    0::bigint, 'An invalid invite does not create an awaiting decision');
update academy.telegram_class_groups set join_request_url = 'https://t.me/+SyntheticClass'
where id = '60000000-0000-4000-8000-000000000021';

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000004","aal":"aal1"}';
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'unavailable',
    'A paused learner cannot request class membership');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'outcome', 'unavailable',
    'A paused learner cannot open the selected live class');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'unavailable',
    'An invited but inactive learner cannot request class membership');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000005","aal":"aal1"}';
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'unavailable',
    'An active learner in a different cohort cannot request TC27 membership');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'outcome', 'unavailable',
    'An active learner in another cohort cannot open the TC27 live class');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.request_tc_student_class_join('TC27')->>'location', 'https://t.me/+SyntheticClass',
    'An active learner receives the exact approved join-request link');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'outcome', 'group_approval_required',
    'An awaiting learner cannot open a live destination');
select ok(not (public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001') ? 'location'),
    'Live approval denial returns no destination');
reset role;
select is((select state from academy.telegram_memberships where enrolment_id = '40000000-0000-4000-8000-000000000001'
    and class_group_id = '60000000-0000-4000-8000-000000000021'), 'awaiting_approval',
    'The join action records the decision for the exact learner and group');
update academy.telegram_memberships set changed_at = timestamptz '2026-12-01 09:00:00Z'
where enrolment_id = '40000000-0000-4000-8000-000000000001' and class_group_id = '60000000-0000-4000-8000-000000000021';
set local role authenticated;
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'available',
    'A repeat awaiting request can still hand off to Telegram');
reset role;
select results_eq($$select state, changed_at from academy.telegram_memberships
    where enrolment_id = '40000000-0000-4000-8000-000000000001' and class_group_id = '60000000-0000-4000-8000-000000000021'$$,
    $$values ('awaiting_approval'::text, timestamptz '2026-12-01 09:00:00Z')$$,
    'A repeated awaiting request does not rewrite the existing membership');

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.set_tc27_telegram_membership('40000000-0000-4000-8000-000000000001',
    public.read_tc27_enrolment('40000000-0000-4000-8000-000000000001')->>'version',
    '60000000-0000-4000-8000-000000000021', 'approved')->>'outcome', 'updated',
    'The founder control can approve the recorded request');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'already_approved',
    'A repeat request preserves recorded approval');
select ok(not (public.request_tc_student_class_join('TC27') ? 'location'),
    'An already approved learner does not receive a join invite again');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'location',
    'https://t.me/c/990000000021/40/711', 'The approved learner can open the selected exact private topic link');
select is(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')#>>'{lesson,joinStatus}',
    'available', 'Lesson detail agrees with the approved live handoff');
select ok(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')::text not like '%https://t.me/%',
    'The student lesson detail does not expose the private live destination');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000002')->>'outcome', 'pending',
    'The valid approval does not open a sibling lesson without a live destination');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000003')->>'outcome', 'unavailable',
    'Approval and a configured link cannot make a draft accessible');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.update_tc27_admin_lesson(
    '50000000-0000-4000-8000-000000000001',
    public.read_tc27_admin_lesson('50000000-0000-4000-8000-000000000001')->>'version',
    public.read_tc27_admin_lesson('50000000-0000-4000-8000-000000000001')#>'{lesson,lesson}'
        || '{"liveDestination":{"groupId":"60000000-0000-4000-8000-000000000021","url":"https://t.me/+SyntheticClass"}}'::jsonb
)->>'outcome', 'updated', 'The founder may set the exact configured group link as the lesson destination');
select is(public.update_tc27_admin_lesson(
    '50000000-0000-4000-8000-000000000001',
    public.read_tc27_admin_lesson('50000000-0000-4000-8000-000000000001')->>'version',
    public.read_tc27_admin_lesson('50000000-0000-4000-8000-000000000001')#>'{lesson,lesson}'
        || '{"liveDestination":{"groupId":"60000000-0000-4000-8000-000000000021","url":"https://t.me/+OtherClass"}}'::jsonb
)->>'outcome', 'invalid', 'An unrelated group invite cannot replace the configured live destination');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'location',
    'https://t.me/+SyntheticClass', 'An approved learner reaches the configured private group link');
reset role;

update academy.lessons set live_url = 'https://t.me/c/990000000023/711'
where id = '50000000-0000-4000-8000-000000000001';
set local role authenticated;
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'outcome', 'pending',
    'A misconfigured live post pointing to a different group has no handoff');
select is(public.read_tc_student_lesson('50000000-0000-4000-8000-000000000001')#>>'{lesson,joinStatus}',
    'pending', 'Lesson detail withholds the live action for a misconfigured destination');
reset role;
update academy.lessons set live_url = 'https://t.me/c/990000000021/40/711'
where id = '50000000-0000-4000-8000-000000000001';
update academy.telegram_memberships set state = 'removal_due'
where enrolment_id = '40000000-0000-4000-8000-000000000001' and class_group_id = '60000000-0000-4000-8000-000000000021';
set local role authenticated;
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'pending',
    'An outstanding removal cannot be bypassed with a new request');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'outcome', 'group_approval_required',
    'A removal due decision immediately blocks the private live class');
reset role;
update academy.telegram_memberships set state = 'removed', changed_by = '20000000-0000-4000-8000-000000000001'
where enrolment_id = '40000000-0000-4000-8000-000000000001' and class_group_id = '60000000-0000-4000-8000-000000000021';
set local role authenticated;
select is(public.request_tc_student_class_join('TC27')->>'outcome', 'available',
    'An active learner may reapply after the founder completes removal');
reset role;
select results_eq($$select state, changed_by from academy.telegram_memberships
    where enrolment_id = '40000000-0000-4000-8000-000000000001' and class_group_id = '60000000-0000-4000-8000-000000000021'$$,
    $$values ('awaiting_approval'::text, null::uuid)$$,
    'A retry records a learner request without attributing it to the founder');

update academy.telegram_memberships set state = 'approved'
where enrolment_id = '40000000-0000-4000-8000-000000000001' and class_group_id = '60000000-0000-4000-8000-000000000021';
update academy.telegram_class_groups set retired_at = now() where id = '60000000-0000-4000-8000-000000000021';
insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref, join_request_url)
values ('60000000-0000-4000-8000-000000000022', '30000000-0000-4000-8000-000000000001',
    '990000000022', 'https://t.me/joinchat/SyntheticReplacement');
set local role authenticated;
select is(public.request_tc_student_class_join('TC27')->>'location', 'https://t.me/joinchat/SyntheticReplacement',
    'After retirement only the current group invite is available');
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'outcome', 'pending',
    'A live destination in a retired group becomes unavailable');
reset role;
update academy.lessons
set live_url = 'https://t.me/c/990000000022/722', live_group_id = '60000000-0000-4000-8000-000000000022'
where id = '50000000-0000-4000-8000-000000000001';
set local role authenticated;
select is(public.open_tc_student_live_lesson('50000000-0000-4000-8000-000000000001')->>'outcome', 'group_approval_required',
    'Recorded approval in the retired group does not transfer to its replacement');
reset role;
select is((select count(*) from academy.telegram_memberships
    where enrolment_id = '40000000-0000-4000-8000-000000000001' and class_group_id in (
        '60000000-0000-4000-8000-000000000021', '60000000-0000-4000-8000-000000000022')),
    2::bigint, 'The new group request leaves the earlier group decision in history');

select * from finish();
rollback;
