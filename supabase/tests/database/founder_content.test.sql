begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(42);

set local role anon;
select throws_ok($$select public.list_tc_admin_content(null, null, 20)$$,
    '42501', null, 'Anonymous callers cannot list founder content');
reset role;

set local role service_role;
select throws_ok($$select public.create_tc_admin_content('guide', 'guide', null, '{}')$$,
    '42501', null, 'The ordinary service role cannot create founder content');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.read_tc_admin_content('90000000-0000-4000-8000-000000000001')$$,
    '42501', null, 'An AAL2 learner cannot read founder content');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.publish_tc_content('90000000-0000-4000-8000-000000000001', '1', null, null)$$,
    '42501', null, 'A founder with AAL1 cannot publish content');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$select id from academy.content_revisions$$,
    '42501', null, 'The founder reads content only through approved RPCs');
select is(public.read_tc_admin_content('90000000-0000-4000-8000-000000000001')->>'outcome',
    'missing', 'An absent entry returns a missing outcome');
select is(public.list_tc_admin_content('unsupported', null, 20)->>'outcome',
    'invalid', 'The workspace rejects unknown content kinds');
select is(public.create_tc_admin_content('home', 'other-home', null, '{"title":"Site","body":"Approved text"}')->>'outcome',
    'invalid', 'Singleton home content requires the fixed slug');
select is(public.create_tc_admin_content('guide', 'video', null,
    '{"title":"Video","body":"Guide","youtubeUrl":"https://www.youtube.com.evil.test/watch?v=AbCd_ef-012"}')->>'outcome',
    'invalid', 'Guide video URL lookalikes are rejected');
select is(public.create_tc_admin_content('guide', 'video', null,
    '{"title":"Video","body":"Guide","youtubeUrl":"https://youtu.be/AbCd_ef-012?next=https://example.test"}')->>'outcome',
    'invalid', 'Guide video URLs reject extra parameters');
select is(public.create_tc_admin_content('guide', 'video', null,
    '{"title":"Video","body":"Guide","youtubeVideoId":"AbCd_ef-012"}')->>'outcome',
    'invalid', 'Guide content cannot carry a homepage video ID');
select is(public.create_tc_admin_content('guide', 'video', 'TC27', '{"title":"Video","body":"Guide"}')->>'outcome',
    'invalid', 'Only cohort programme entries can carry a cohort code');
select is(public.create_tc_admin_content('cohort', 'tc27', 'UNKNOWN',
    '{"title":"Programme","body":"Synthetic programme"}')->>'outcome',
    'invalid', 'Cohort publication must reference an existing cohort');
select is(public.create_tc_admin_content('cohort', 'tc27', 'TC27',
    '{"title":"Programme","body":"Synthetic programme","enquiryPath":"//example.test"}')->>'outcome',
    'invalid', 'Cohort enquiry paths must stay on the current site');

do $$
begin
    perform set_config('tc_content_test.draft', '{"title":"Synthetic guide","body":"Approved text",
        "youtubeUrl":"https://www.youtube.com/watch?v=AbCd_ef-012"}', true);
    perform set_config('tc_content_test.created', public.create_tc_admin_content(
        'guide', 'synthetic-guide', null, current_setting('tc_content_test.draft')::jsonb)::text, true);
    perform set_config('tc_content_test.id', current_setting('tc_content_test.created')::jsonb#>>'{entry,id}', true);
    perform set_config('tc_content_test.v1', current_setting('tc_content_test.created')::jsonb->>'version', true);
    perform set_config('tc_content_test.r1', current_setting('tc_content_test.created')::jsonb#>>'{entry,draft,id}', true);
end;
$$;
select is(current_setting('tc_content_test.created')::jsonb->>'outcome', 'created', 'A valid guide draft is created');
select is(current_setting('tc_content_test.created')::jsonb#>'{entry,published}', 'null'::jsonb,
    'Creating a draft leaves the publication pointer unset');
select is(public.create_tc_admin_content('guide', 'synthetic-guide', null, current_setting('tc_content_test.draft')::jsonb)->>'outcome',
    'conflict', 'A title can be edited without releasing the reserved kind and slug');
select is(public.save_tc_content_draft(current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v1'),
    current_setting('tc_content_test.draft')::jsonb || '{"enquiryPath":null}'::jsonb)->>'version',
    current_setting('tc_content_test.v1'), 'An unchanged draft with an absent optional value is idempotent');
select is(public.publish_tc_content(current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v1'),
    '90000000-0000-4000-8000-000000000001', null)->>'outcome',
    'conflict', 'Only the selected draft revision can be published');
select is(public.publish_tc_content(current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v1'),
    current_setting('tc_content_test.r1')::uuid, '[{"phase":"teaching","startsOn":null,"endsOn":null}]')->>'outcome',
    'invalid', 'A guide publication rejects cohort phase dates');

do $$
begin
    perform set_config('tc_content_test.published', public.publish_tc_content(
        current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v1'),
        current_setting('tc_content_test.r1')::uuid, null)::text, true);
    perform set_config('tc_content_test.v2', current_setting('tc_content_test.published')::jsonb->>'version', true);
    perform set_config('tc_content_test.saved', public.save_tc_content_draft(
        current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v2'),
        current_setting('tc_content_test.draft')::jsonb || '{"body":"New draft text"}'::jsonb)::text, true);
    perform set_config('tc_content_test.v3', current_setting('tc_content_test.saved')::jsonb->>'version', true);
    perform set_config('tc_content_test.r2', current_setting('tc_content_test.saved')::jsonb#>>'{entry,draft,id}', true);
end;
$$;

select is(current_setting('tc_content_test.published')::jsonb#>>'{entry,published,id}',
    current_setting('tc_content_test.r1'), 'Publication selects the requested current draft');
select is(current_setting('tc_content_test.saved')::jsonb#>>'{entry,draft,content,body}',
    'New draft text', 'A revision receives the edited draft body');
select is(current_setting('tc_content_test.saved')::jsonb#>>'{entry,published,content,body}',
    'Approved text', 'A draft edit preserves the earlier published body');
select isnt(current_setting('tc_content_test.r2'), current_setting('tc_content_test.r1'),
    'A changed draft has its own immutable revision ID');
select is(public.save_tc_content_draft(current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v2'),
    current_setting('tc_content_test.draft')::jsonb)->>'outcome',
    'stale', 'An old edit version cannot overwrite the current draft');
select is(public.publish_tc_content(current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v2'),
    current_setting('tc_content_test.r2')::uuid, null)->>'outcome',
    'stale', 'An old publication version cannot publish the current draft');
select is(public.publish_tc_content(current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v3'),
    current_setting('tc_content_test.r1')::uuid, null)->>'outcome',
    'conflict', 'A previously published revision cannot replace the newer selected draft');

do $$
begin
    perform set_config('tc_content_test.republished', public.publish_tc_content(
        current_setting('tc_content_test.id')::uuid, current_setting('tc_content_test.v3'),
        current_setting('tc_content_test.r2')::uuid, null)::text, true);
    perform set_config('tc_content_test.blank', public.create_tc_admin_content(
        'guide', 'blank-guide', null, '{"title":"Blank","body":""}')::text, true);
end;
$$;

select is(current_setting('tc_content_test.republished')::jsonb#>>'{entry,published,content,body}',
    'New draft text', 'The new revision becomes visible when published');
select is(public.publish_tc_content(current_setting('tc_content_test.id')::uuid,
    current_setting('tc_content_test.republished')::jsonb->>'version', current_setting('tc_content_test.r2')::uuid,
    null), current_setting('tc_content_test.republished')::jsonb, 'Repeating an unchanged publication is idempotent');
select is(public.publish_tc_content((current_setting('tc_content_test.blank')::jsonb#>>'{entry,id}')::uuid,
    current_setting('tc_content_test.blank')::jsonb->>'version',
    (current_setting('tc_content_test.blank')::jsonb#>>'{entry,draft,id}')::uuid, null)->>'outcome',
    'invalid', 'A draft may have a blank body but publication needs approved copy');
select is(public.list_tc_admin_content('guide', null, 1)->>'nextId',
    least(current_setting('tc_content_test.id')::uuid, (current_setting('tc_content_test.blank')::jsonb#>>'{entry,id}')::uuid)::text,
    'The first founder page returns a cursor for the last item shown');
select is(public.list_tc_admin_content('guide', (public.list_tc_admin_content('guide', null, 1)->>'nextId')::uuid, 1)
        #>>'{items,0,id}',
    greatest(current_setting('tc_content_test.id')::uuid, (current_setting('tc_content_test.blank')::jsonb#>>'{entry,id}')::uuid)::text,
    'The founder cursor returns the next entry in UUID order');

do $$
begin
    perform set_config('tc_content_test.programme', public.create_tc_admin_content(
        'cohort', 'tc27', 'TC27', '{"title":"Programme","body":"Synthetic programme","enquiryPath":"/enquire"}')::text, true);
    perform set_config('tc_content_test.cohort_id', current_setting('tc_content_test.programme')::jsonb#>>'{entry,id}', true);
    perform set_config('tc_content_test.cohort_v1', current_setting('tc_content_test.programme')::jsonb->>'version', true);
    perform set_config('tc_content_test.cohort_revision',
        current_setting('tc_content_test.programme')::jsonb#>>'{entry,draft,id}', true);
end;
$$;

select is(public.create_tc_admin_content('cohort', 'tc27-other', 'TC27',
    '{"title":"Programme","body":"Synthetic programme"}')->>'outcome',
    'conflict', 'A cohort has only one programme entry');
select is(public.publish_tc_content(current_setting('tc_content_test.cohort_id')::uuid, current_setting('tc_content_test.cohort_v1'),
    current_setting('tc_content_test.cohort_revision')::uuid,
    '[{"phase":"teaching","startsOn":null,"endsOn":"2027-02-29"}]')->>'outcome',
    'invalid', 'A partial phase still rejects an impossible date');
select is(public.publish_tc_content(current_setting('tc_content_test.cohort_id')::uuid, current_setting('tc_content_test.cohort_v1'),
    current_setting('tc_content_test.cohort_revision')::uuid,
    '[{"phase":"teaching","startsOn":"2027-01-01","endsOn":"2027-01-31"},
      {"phase":"guidance","startsOn":"2027-01-31","endsOn":"2027-02-28"}]')->>'outcome',
    'conflict', 'Phase ranges shared on an inclusive boundary conflict');
select is(public.read_tc_admin_content(current_setting('tc_content_test.cohort_id')::uuid)#>'{entry,published}',
    'null'::jsonb, 'A conflicting phase edit rolls back the programme publication');

do $$
begin
    perform set_config('tc_content_test.dates', public.publish_tc_content(
        current_setting('tc_content_test.cohort_id')::uuid, current_setting('tc_content_test.cohort_v1'),
        current_setting('tc_content_test.cohort_revision')::uuid,
        '[{"phase":"teaching","startsOn":"2027-01-01","endsOn":"2027-01-31"},
          {"phase":"guidance","startsOn":"2027-02-01","endsOn":"2027-02-28"}]')::text, true);
    perform set_config('tc_content_test.cohort_v2', current_setting('tc_content_test.dates')::jsonb->>'version', true);
end;
$$;

select is(current_setting('tc_content_test.dates')::jsonb#>>'{entry,published,id}',
    current_setting('tc_content_test.cohort_revision'), 'A programme and its confirmed dates can publish together');
select is(public.publish_tc_content(current_setting('tc_content_test.cohort_id')::uuid, current_setting('tc_content_test.cohort_v2'),
    current_setting('tc_content_test.cohort_revision')::uuid,
    '[{"phase":"teaching","startsOn":"2027-01-10","endsOn":"2027-03-01"}]')->>'outcome',
    'conflict', 'A change conflicting with an untouched phase rolls back');
reset role;
select results_eq($$select phase, starts_on, ends_on from academy.cohort_phases
    where cohort_id = '30000000-0000-4000-8000-000000000001' order by phase$$,
    $$values ('guidance'::text, '2027-02-01'::date, '2027-02-28'::date),
        ('teaching'::text, '2027-01-01'::date, '2027-01-31'::date)$$,
    'The confirmed dates survive the rejected replacement');
set local role authenticated;
select is(public.publish_tc_content(current_setting('tc_content_test.cohort_id')::uuid, current_setting('tc_content_test.cohort_v2'),
    current_setting('tc_content_test.cohort_revision')::uuid,
    '[{"phase":"teaching","startsOn":"2027-01-02","endsOn":"2027-01-30"},
      {"phase":"guidance","startsOn":"2027-02-02","endsOn":null}]')->>'outcome',
    'updated', 'A date-only publication can also leave an end date unconfirmed');
reset role;
select is((select count(*) from academy.admin_activity
    where target_id = current_setting('tc_content_test.id')::uuid and target_kind = 'content_entry'
        and actor_profile_id = '20000000-0000-4000-8000-000000000001'),
    4::bigint, 'Only committed guide changes create founder audit rows');
select is((select count(*) from academy.admin_activity
    where target_id = current_setting('tc_content_test.cohort_id')::uuid and action = 'content.published'
        and new_state::jsonb->'phaseDates' <> 'null'::jsonb),
    2::bigint, 'The programme audit records both committed sets of phase dates');

select * from finish();
rollback;
