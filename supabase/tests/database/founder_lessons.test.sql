begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(33);

-- Fictional provider references, used only to verify the stored paths and cross-group checks.
insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref, retired_at) values
    ('60000000-0000-4000-8000-000000000011', '30000000-0000-4000-8000-000000000001', '990000000011', null),
    ('60000000-0000-4000-8000-000000000012', '30000000-0000-4000-8000-000000000001', '990000000012', now()),
    ('60000000-0000-4000-8000-000000000013', '30000000-0000-4000-8000-000000000002', '990000000013', null);

set local role anon;
select throws_ok($$select public.list_tc27_admin_lessons('TC27', 0, 20)$$,
    '42501', null, 'Signed-out callers cannot see the founder lesson list');
reset role;
set local role service_role;
select throws_ok($$select public.publish_tc27_lesson_replay(
    '50000000-0000-4000-8000-000000000001', '1', 'https://t.me/c/990000000011/700')$$,
    '42501', null, 'The ordinary service role cannot publish a replay');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.read_tc27_admin_lesson('50000000-0000-4000-8000-000000000001')$$,
    '42501', null, 'A learner with AAL2 cannot read the founder projection');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.list_tc27_admin_lessons('TC27', 0, 20)$$,
    '42501', null, 'A founder at AAL1 cannot open the lesson workspace');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$update academy.lessons set state = 'withdrawn'$$,
    '42501', null, 'Even the founder writes lessons through the versioned RPCs');

select is(public.list_tc27_admin_lessons('TC27', 0, 1)#>>'{items,0,lesson,title}',
    'Market Structure', 'The lesson workspace orders items by their cohort position');
select is(public.list_tc27_admin_lessons('TC27', 0, 1)->>'nextPosition', '1', 'The workspace returns the last displayed position');
select is(public.list_tc27_admin_lessons('TC27', 2, 10)#>>'{items,0,lesson,state}',
    'draft', 'The founder list includes drafts');

do $$
begin
    perform set_config('tc_test_founder_lessons.edit', jsonb_build_object(
        'title', 'Synthetic founder lesson', 'topic', 'Synthetic Market Structure', 'position', 10,
        'startsAt', null, 'notes', '', 'materials', '[]'::jsonb, 'state', 'draft',
        'showInPublicSchedule', false, 'liveDestination', null)::text, true);
    perform set_config('tc_test_founder_lessons.created',
        public.create_tc27_admin_lesson('TC27', current_setting('tc_test_founder_lessons.edit')::jsonb)::text, true);
    perform set_config('tc_test_founder_lessons.id',
        current_setting('tc_test_founder_lessons.created')::jsonb#>>'{lesson,id}', true);
end;
$$;

select is(current_setting('tc_test_founder_lessons.created')::jsonb->>'outcome', 'created', 'A valid draft can be created');
select is(current_setting('tc_test_founder_lessons.created')::jsonb->>'version', '1', 'A draft starts at version one');
select is(public.create_tc27_admin_lesson('TC27', current_setting('tc_test_founder_lessons.edit')::jsonb)->>'outcome',
    'conflict', 'Another lesson cannot occupy the same cohort position');
select is(public.create_tc27_admin_lesson('TC27', current_setting('tc_test_founder_lessons.edit')::jsonb - 'notes')->>'outcome',
    'invalid', 'Direct RPC calls must supply all contract fields');
select is(public.create_tc27_admin_lesson('TC27', current_setting('tc_test_founder_lessons.edit')::jsonb
    || '{"position":11,"materials":[{"label":"Invalid","url":"http://example.test/notes"}]}'::jsonb)->>'outcome',
    'invalid', 'Material links must use HTTPS');
select is(public.create_tc27_admin_lesson('TC27', current_setting('tc_test_founder_lessons.edit')::jsonb
    || '{"position":11,"materials":[{"label":"Private recording","url":"https://t.me/c/990000000011/708"}]}'::jsonb)->>'outcome',
    'invalid', 'Private Telegram posts must use the gated lesson destination');
select is(public.create_tc27_admin_lesson('TC27', current_setting('tc_test_founder_lessons.edit')::jsonb
    || '{"position":11,"startsAt":"2026-02-31T10:00:00Z"}'::jsonb)->>'outcome',
    'invalid', 'An impossible scheduled time is rejected without an exception');
select is(public.publish_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '1',
    'https://t.me/c/990000000011/701')->>'outcome', 'conflict', 'A draft cannot have a newly published replay');
select is(public.update_tc27_admin_lesson(current_setting('tc_test_founder_lessons.id')::uuid, '2',
    current_setting('tc_test_founder_lessons.edit')::jsonb)->>'outcome', 'stale', 'A stale lesson edit cannot write');
select is(public.update_tc27_admin_lesson(current_setting('tc_test_founder_lessons.id')::uuid, '1',
    current_setting('tc_test_founder_lessons.edit')::jsonb || '{"position":1}'::jsonb)->>'outcome',
    'conflict', 'Editing to an occupied position preserves the lesson');
select is(public.update_tc27_admin_lesson(current_setting('tc_test_founder_lessons.id')::uuid, '1',
    current_setting('tc_test_founder_lessons.edit')::jsonb
    || '{"liveDestination":{"groupId":"60000000-0000-4000-8000-000000000013","url":"https://t.me/c/990000000013/701"}}'::jsonb)->>'outcome',
    'invalid', 'The configured class group must belong to the lesson cohort');

do $$
begin
    perform set_config('tc_test_founder_lessons.published', public.update_tc27_admin_lesson(
        current_setting('tc_test_founder_lessons.id')::uuid, '1', current_setting('tc_test_founder_lessons.edit')::jsonb
        || '{"state":"published","startsAt":"2026-12-15T09:00:00Z","notes":"Example notes","showInPublicSchedule":true,
            "materials":[{"label":"Synthetic notes","url":"https://example.test/notes?source=pilot"}],
            "liveDestination":{"groupId":"60000000-0000-4000-8000-000000000011","url":"https://t.me/c/990000000011/701"}}'::jsonb
    )::text, true);
end;
$$;

select is(current_setting('tc_test_founder_lessons.published')::jsonb#>>'{lesson,lesson,state}',
    'published', 'A founder can publish validated lesson details');
select is(current_setting('tc_test_founder_lessons.published')::jsonb->>'version', '2', 'Lesson edits advance the version');
select is(public.publish_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '2',
    'https://t.me/c/990000000011/42/708')#>>'{lesson,replay,postUrl}',
    'https://t.me/c/990000000011/42/708', 'A canonical private topic replay is attached to the selected lesson');
select is(public.publish_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '2',
    'https://t.me/c/990000000011/709')->>'outcome', 'stale', 'A replay change also invalidates earlier lesson versions');
select is(public.publish_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '3',
    'https://t.me/c/990000000012/709')->>'outcome', 'invalid', 'A retired group cannot be used for a replay replacement');
select is(public.publish_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '3',
    'https://t.me/c/990000000011/99999999999999999999')->>'outcome',
    'invalid', 'An out-of-range post ID is an invalid destination');
select is(public.read_tc27_admin_lesson(current_setting('tc_test_founder_lessons.id')::uuid)#>>'{lesson,replay,postUrl}',
    'https://t.me/c/990000000011/42/708', 'Invalid replacements preserve the earlier replay');
select is(public.publish_tc27_lesson_replay('50000000-0000-4000-8000-000000000001', '1',
    'https://t.me/c/990000000011/700')->>'outcome', 'updated', 'A second lesson can publish an independent replay');
select is(public.publish_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '3',
    'https://t.me/c/990000000011/709')->>'version', '4', 'A valid replacement advances the lesson version');

reset role;
select results_eq($$select message_id, topic_thread_id from academy.lesson_replays
    where lesson_id = current_setting('tc_test_founder_lessons.id')::uuid$$,
    $$values (709::bigint, null::bigint)$$, 'A non-topic replacement persists its own post ID and clears the old thread');
set local role authenticated;
select is(public.withdraw_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '3')->>'outcome',
    'stale', 'A stale withdrawal cannot remove the replacement');
select ok(public.withdraw_tc27_lesson_replay(current_setting('tc_test_founder_lessons.id')::uuid, '4')#>'{lesson,replay}' = 'null'::jsonb,
    'Withdrawing the active replay returns no selected publication');
select is(public.read_tc27_admin_lesson('50000000-0000-4000-8000-000000000001')#>>'{lesson,replay,postUrl}',
    'https://t.me/c/990000000011/700', 'The sibling lesson replay is unaffected by withdrawal');
reset role;
select is((select count(*) from academy.admin_activity
    where target_id = current_setting('tc_test_founder_lessons.id')::uuid
      and target_kind = 'lesson' and actor_profile_id = '20000000-0000-4000-8000-000000000001'),
    5::bigint, 'Only the five committed changes appear in the founder audit trail');

select * from finish();
rollback;
