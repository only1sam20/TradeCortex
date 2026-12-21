begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(25);

-- Mark fixtures that must remain private even when selected for the schedule.
update academy.lessons set show_in_public_schedule = true
where id in ('50000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000004');
insert into academy.lessons (cohort_id, position, title, topic, state, show_in_public_schedule)
values ('30000000-0000-4000-8000-000000000001', 4, 'Synthetic withdrawn lesson', 'Off schedule', 'withdrawn', true);
insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref)
values ('60000000-0000-4000-8000-000000000013', '30000000-0000-4000-8000-000000000001', '990000001413');

set local role anon;
select is(public.read_tc_public_programme('TC27'), '{"outcome":"unavailable"}'::jsonb,
    'A cohort without a programme publication is unavailable');
select throws_ok($$select body from academy.content_revisions$$,
    '42501', null, 'Anonymous callers cannot read programme rows directly');
select throws_ok($$select title from academy.lessons$$,
    '42501', null, 'Anonymous callers cannot read lesson rows directly');
select throws_ok($$select starts_on from academy.cohort_phases$$,
    '42501', null, 'Anonymous callers cannot read the phase table directly');
reset role;

set local role service_role;
select throws_ok($$select public.read_tc_public_programme('TC27')$$,
    '42501', null, 'The ordinary service role has no public programme RPC grant');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$
declare
    lesson jsonb := '{"title":"Synthetic scheduled lesson","topic":"Market structure","position":10,
        "startsAt":"2027-01-18T18:00:00Z","notes":"Private synthetic notes", "state":"published",
        "showInPublicSchedule":true,"materials":[{"label":"Private material","url":"https://example.test/material"}],
        "liveDestination":{"groupId":"60000000-0000-4000-8000-000000000013","url":"https://t.me/c/990000001413/701"}}';
    other_programme jsonb;
begin
    perform set_config('tc_programme_test.created', public.create_tc_admin_content('cohort', 'tc27', 'TC27',
        '{"title":"Synthetic TC27 programme","body":"Initial approved text.","enquiryPath":"/tc27#enrolment"}')::text, true);
    perform set_config('tc_programme_test.lesson_input', lesson::text, true);
    perform set_config('tc_programme_test.scheduled', public.create_tc27_admin_lesson('TC27', lesson)::text, true);
    perform set_config('tc_programme_test.pending', public.create_tc27_admin_lesson('TC27', lesson ||
        '{"title":"Synthetic pending lesson","topic":"Guided practice","position":11,"startsAt":null,"liveDestination":null}')::text, true);
    other_programme := public.create_tc_admin_content('cohort', 'test28', 'TEST28',
        '{"title":"Other cohort programme","body":"Keep other cohorts private."}');
    perform set_config('tc_programme_test.other', public.publish_tc_content((other_programme#>>'{entry,id}')::uuid,
        other_programme->>'version', (other_programme#>>'{entry,draft,id}')::uuid, null)::text, true);
end;
$$;
select is(current_setting('tc_programme_test.created')::jsonb->>'outcome', 'created', 'The founder creates a programme draft');
select is(current_setting('tc_programme_test.scheduled')::jsonb->>'outcome', 'created', 'The founder creates a selected scheduled lesson');
select is(current_setting('tc_programme_test.pending')::jsonb->>'outcome', 'created', 'The founder creates a selected lesson with pending time');
select is(current_setting('tc_programme_test.other')::jsonb->>'outcome', 'updated', 'A published other cohort exists for isolation checks');
reset role;

set local role anon;
select is(public.read_tc_public_programme('TC27'), '{"outcome":"unavailable"}'::jsonb,
    'A draft programme reveals neither copy nor selected lessons');
select is(public.read_tc_public_programme('TEST28'), '{"outcome":"unavailable"}'::jsonb,
    'The pilot endpoint does not expose another cohort or its publication');
select is(public.read_tc_public_programme('tc27'), '{"outcome":"unavailable"}'::jsonb,
    'Only the canonical TC27 code is accepted');
reset role;

set local role tradecortex_public_programme_reader;
do $$
begin
    perform set_config('tc_programme_test.private_count', (select count(*)::text from academy.lessons), true);
end;
$$;
reset role;
select is(current_setting('tc_programme_test.private_count'), '0',
    'The internal reader sees no scheduled lessons without a published programme');

set local role authenticated;
do $$
declare
    created jsonb := current_setting('tc_programme_test.created')::jsonb;
begin
    perform set_config('tc_programme_test.published', public.publish_tc_content((created#>>'{entry,id}')::uuid,
        created->>'version', (created#>>'{entry,draft,id}')::uuid,
        '[{"phase":"teaching","startsOn":"2027-01-15","endsOn":"2027-04-14"}]')::text, true);
end;
$$;
select is(current_setting('tc_programme_test.published')::jsonb->>'outcome', 'updated', 'The founder publishes the programme and dates');
reset role;

set local role anon;
select is(public.read_tc_public_programme('TC27'), '{"outcome":"ok","programme":{
    "code":"TC27","title":"Synthetic TC27 programme","body":"Initial approved text.","timeZone":"Africa/Lagos",
    "phases":[{"phase":"teaching","plannedMonths":3,"startsOn":"2027-01-15","endsOn":"2027-04-14"},
        {"phase":"guidance","plannedMonths":3,"startsOn":null,"endsOn":null}],
    "schedule":[{"title":"Synthetic scheduled lesson","topic":"Market structure","startsAt":"2027-01-18T18:00:00.000000Z"},
        {"title":"Synthetic pending lesson","topic":"Guided practice","startsAt":null}],"enquiryPath":"/tc27#enrolment"}}'::jsonb,
    'The public payload contains only published copy, phase dates and allowlisted schedule fields in position order');
select is((public.read_tc_public_programme('TC27')#>>'{programme,schedule,0,startsAt}')::timestamptz at time zone 'Africa/Lagos',
    timestamp '2027-01-18 19:00:00', 'The exact published instant is 19:00 WAT');
reset role;

set local role tradecortex_public_programme_reader;
do $$
begin
    perform set_config('tc_programme_test.reader_titles',
        (select array_agg(title order by position)::text from academy.lessons), true);
end;
$$;
reset role;
select is(current_setting('tc_programme_test.reader_titles')::text[],
    array['Synthetic scheduled lesson', 'Synthetic pending lesson']::text[],
    'Reader RLS suppresses unselected, cross-cohort, draft and withdrawn lessons');
select ok(not has_column_privilege('tradecortex_public_programme_reader', 'academy.lessons', 'live_url', 'SELECT'),
    'The reader role has no privilege to inspect private lesson destinations');

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.read_tc_public_programme('TC27')#>>'{programme,title}', 'Synthetic TC27 programme',
    'A signed-in learner receives the same public programme');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$
declare
    published jsonb := current_setting('tc_programme_test.published')::jsonb;
begin
    perform set_config('tc_programme_test.draft', public.save_tc_content_draft((published#>>'{entry,id}')::uuid,
        published->>'version', '{"title":"Revised synthetic TC27","body":"Draft changes.","enquiryPath":null}')::text, true);
end;
$$;
reset role;

set local role anon;
select is(public.read_tc_public_programme('TC27')#>>'{programme,body}', 'Initial approved text.',
    'Saving a new draft leaves the published copy unchanged');
reset role;

set local role authenticated;
do $$
declare
    draft jsonb := current_setting('tc_programme_test.draft')::jsonb;
    lesson jsonb := current_setting('tc_programme_test.scheduled')::jsonb;
begin
    perform set_config('tc_programme_test.republished', public.publish_tc_content((draft#>>'{entry,id}')::uuid,
        draft->>'version', (draft#>>'{entry,draft,id}')::uuid,
        '[{"phase":"guidance","startsOn":"2027-04-15","endsOn":null}]')::text, true);
    perform set_config('tc_programme_test.updated_lesson', public.update_tc27_admin_lesson((lesson#>>'{lesson,id}')::uuid,
        lesson->>'version', current_setting('tc_programme_test.lesson_input')::jsonb ||
        '{"startsAt":"2027-01-18T20:00:00Z"}')::text, true);
end;
$$;
select is(current_setting('tc_programme_test.republished')::jsonb->>'outcome', 'updated', 'A founder publishes a revised programme');
reset role;

set local role anon;
select is(public.read_tc_public_programme('TC27')#>'{programme,enquiryPath}', 'null'::jsonb,
    'A revised publication can remove the approved enquiry path');
select is(public.read_tc_public_programme('TC27')#>>'{programme,phases,1,startsOn}', '2027-04-15',
    'Revised publication exposes the confirmed guidance start');
select is(public.read_tc_public_programme('TC27')#>>'{programme,schedule,0,startsAt}', '2027-01-18T20:00:00.000000Z',
    'A saved founder lesson time updates the public schedule from the same record');
reset role;

-- Privileged fixtures model old content and force the schedule's empty case.
update academy.content_revisions set attributes = '{"enquiryPath":"//example.test/enquire"}'
where id = (current_setting('tc_programme_test.republished')::jsonb#>>'{entry,published,id}')::uuid;
update academy.lessons set show_in_public_schedule = false
where id in ((current_setting('tc_programme_test.scheduled')::jsonb#>>'{lesson,id}')::uuid,
    (current_setting('tc_programme_test.pending')::jsonb#>>'{lesson,id}')::uuid);

set local role anon;
select is(public.read_tc_public_programme('TC27')#>'{programme}', '{"code":"TC27","title":"Revised synthetic TC27",
    "body":"Draft changes.","timeZone":"Africa/Lagos","phases":[
        {"phase":"teaching","plannedMonths":3,"startsOn":"2027-01-15","endsOn":"2027-04-14"},
        {"phase":"guidance","plannedMonths":3,"startsOn":"2027-04-15","endsOn":null}],
    "schedule":[],"enquiryPath":null}'::jsonb,
    'The removed schedule is empty and an unsafe legacy path is withheld');
reset role;

select * from finish();
rollback;
