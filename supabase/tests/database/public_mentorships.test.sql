begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(20);

set local role anon;
select is(public.list_tc_public_mentorships(null, 20), '{"outcome":"ok","items":[],"nextSlug":null}'::jsonb,
    'The mentorship catalogue begins empty');
select throws_ok($$select slug from academy.content_entries$$, '42501', null,
    'Anonymous readers cannot select from content entries directly');
select throws_ok($$select body from academy.content_revisions$$, '42501', null,
    'Anonymous readers cannot select from revisions directly');
select is(public.list_tc_public_mentorships('invalid/slug', 20), '{"outcome":"invalid"}'::jsonb,
    'The projection rejects a noncanonical cursor slug');
select is(public.list_tc_public_mentorships(null, 51), '{"outcome":"invalid"}'::jsonb,
    'The projection enforces its page size');
reset role;

set local role service_role;
select throws_ok($$select public.list_tc_public_mentorships(null, 20)$$, '42501', null,
    'The ordinary service role cannot use the anonymous catalogue projection');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$
declare
    guide jsonb := public.create_tc_admin_content('guide', 'fictional-guide', null,
        '{"title":"Guide fixture","body":"Another content kind."}');
begin
    perform set_config('tc_mentorship_test.guide', public.publish_tc_content(
        (guide#>>'{entry,id}')::uuid, guide->>'version', (guide#>>'{entry,draft,id}')::uuid, null)::text, true);
    perform set_config('tc_mentorship_test.created', public.create_tc_admin_content('mentorship', 'alpha-class', null,
        '{"title":"Synthetic Alpha mentorship","body":"First approved story."}')::text, true);
end;
$$;
select is(current_setting('tc_mentorship_test.created')::jsonb->>'outcome', 'created',
    'The founder has a saved mentorship draft');
select is(current_setting('tc_mentorship_test.guide')::jsonb->>'outcome', 'updated',
    'Another content kind is published as an isolation fixture');
reset role;

set local role anon;
select is(public.list_tc_public_mentorships(null, 20), '{"outcome":"ok","items":[],"nextSlug":null}'::jsonb,
    'The catalogue excludes mentorship drafts and published guides');
reset role;

set local role authenticated;
do $$
declare
    created jsonb := current_setting('tc_mentorship_test.created')::jsonb;
begin
    perform set_config('tc_mentorship_test.published', public.publish_tc_content(
        (created#>>'{entry,id}')::uuid, created->>'version', (created#>>'{entry,draft,id}')::uuid, null)::text, true);
end;
$$;
select is(current_setting('tc_mentorship_test.published')::jsonb->>'outcome', 'updated',
    'The founder publishes the mentorship through the revision workflow');
reset role;

set local role anon;
select is(public.list_tc_public_mentorships(null, 20), '{"outcome":"ok","items":[
    {"slug":"alpha-class","title":"Synthetic Alpha mentorship","body":"First approved story."}],"nextSlug":null}'::jsonb,
    'A public card contains only its approved slug, title and body');
reset role;

set local role authenticated;
do $$
declare
    published jsonb := current_setting('tc_mentorship_test.published')::jsonb;
    second jsonb := public.create_tc_admin_content('mentorship', 'beta-class', null,
        '{"title":"Synthetic Beta mentorship","body":"Second approved story."}');
begin
    perform set_config('tc_mentorship_test.draft', public.save_tc_content_draft(
        (published#>>'{entry,id}')::uuid, published->>'version',
        '{"title":"Revised synthetic Alpha mentorship","body":"Revised story."}')::text, true);
    perform set_config('tc_mentorship_test.second', public.publish_tc_content(
        (second#>>'{entry,id}')::uuid, second->>'version', (second#>>'{entry,draft,id}')::uuid, null)::text, true);
end;
$$;
select is(current_setting('tc_mentorship_test.draft')::jsonb->>'outcome', 'updated',
    'The founder saves a later draft separately');
reset role;

set local role anon;
select is(public.list_tc_public_mentorships(null, 1), '{"outcome":"ok","items":[
    {"slug":"alpha-class","title":"Synthetic Alpha mentorship","body":"First approved story."}],"nextSlug":"alpha-class"}'::jsonb,
    'The first page retains the old publication and exposes the last displayed slug');
select is(public.list_tc_public_mentorships('alpha-class', 1), '{"outcome":"ok","items":[
    {"slug":"beta-class","title":"Synthetic Beta mentorship","body":"Second approved story."}],"nextSlug":null}'::jsonb,
    'The final page advances by slug');
select is(public.list_tc_public_mentorships('beta-class', 1), '{"outcome":"ok","items":[],"nextSlug":null}'::jsonb,
    'A cursor past the final card yields an empty page');
reset role;

set local role tradecortex_public_mentorship_reader;
do $$
begin
    perform set_config('tc_mentorship_test.reader_titles',
        (select array_agg(title order by title)::text from academy.content_revisions), true);
end;
$$;
reset role;
select is(current_setting('tc_mentorship_test.reader_titles')::text[],
    array['Synthetic Alpha mentorship','Synthetic Beta mentorship']::text[],
    'Reader RLS includes only the selected mentorship revisions');
select ok(not has_column_privilege('tradecortex_public_mentorship_reader', 'academy.content_revisions', 'attributes', 'SELECT'),
    'The reader cannot inspect unrelated revision attributes');

set local role authenticated;
select is(public.publish_tc_content((current_setting('tc_mentorship_test.draft')::jsonb#>>'{entry,id}')::uuid,
    current_setting('tc_mentorship_test.draft')::jsonb->>'version',
    (current_setting('tc_mentorship_test.draft')::jsonb#>>'{entry,draft,id}')::uuid, null)->>'outcome',
    'updated', 'The founder publishes the later draft');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.list_tc_public_mentorships(null, 1)#>>'{items,0,body}', 'Revised story.',
    'A signed-in learner sees the updated published mentorship');
reset role;

set local role anon;
select is(public.list_tc_public_mentorships(null, 1)#>>'{items,0,title}', 'Revised synthetic Alpha mentorship',
    'Anonymous visitors also see the newest published revision');
reset role;

select * from finish();
rollback;
