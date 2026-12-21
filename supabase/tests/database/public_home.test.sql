begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(11);

set local role anon;
select is(public.read_tc_public_home()->>'outcome', 'unavailable', 'The home projection waits for publication');
select throws_ok($$select body from academy.content_revisions$$,
    '42501', null, 'Visitors cannot read content revisions directly');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$
begin
    perform set_config('tc_test_home.created', public.create_tc_admin_content('home', 'home', null,
        '{"title":"Synthetic academy","body":"Synthetic introduction","youtubeVideoId":"abcDEF_12-3"}')::text, true);
end;
$$;
select is(current_setting('tc_test_home.created')::jsonb->>'outcome', 'created', 'The founder can create a home draft');
reset role;

set local role anon;
select is(public.read_tc_public_home()->>'outcome', 'unavailable', 'A home draft stays private');
reset role;

set local role authenticated;
do $$
declare
    created jsonb := current_setting('tc_test_home.created')::jsonb;
begin
    perform set_config('tc_test_home.published', public.publish_tc_content(
        (created#>>'{entry,id}')::uuid, created->>'version', (created#>>'{entry,draft,id}')::uuid, null)::text, true);
end;
$$;
select is(current_setting('tc_test_home.published')::jsonb->>'outcome', 'updated', 'The founder can publish the saved home draft');
reset role;

set local role anon;
select is(public.read_tc_public_home(),
    '{"outcome":"ok","home":{"title":"Synthetic academy","body":"Synthetic introduction","youtubeVideoId":"abcDEF_12-3"}}'::jsonb,
    'The public home includes only published content and the optional video ID');
reset role;

set local role authenticated;
do $$
declare
    published jsonb := current_setting('tc_test_home.published')::jsonb;
begin
    perform set_config('tc_test_home.edited', public.save_tc_content_draft((published#>>'{entry,id}')::uuid,
        published->>'version', '{"title":"Updated synthetic copy","body":"Still private text"}')::text, true);
end;
$$;
select is(current_setting('tc_test_home.edited')::jsonb->>'outcome', 'updated', 'The founder can save revised home copy');
reset role;

set local role anon;
select is(public.read_tc_public_home()#>>'{home,body}', 'Synthetic introduction', 'The public home retains the published revision');
reset role;

set local role authenticated;
select is(public.publish_tc_content(
        (current_setting('tc_test_home.edited')::jsonb#>>'{entry,id}')::uuid,
        current_setting('tc_test_home.edited')::jsonb->>'version',
        (current_setting('tc_test_home.edited')::jsonb#>>'{entry,draft,id}')::uuid, null)->>'outcome', 'updated',
    'Updated home copy can publish without a video');
reset role;

set local role anon;
select is(public.read_tc_public_home(),
    '{"outcome":"ok","home":{"title":"Updated synthetic copy","body":"Still private text","youtubeVideoId":null}}'::jsonb,
    'Published home text remains available without an introduction video');
reset role;

update academy.content_revisions set attributes = '{"youtubeVideoId":"different/path"}'::jsonb
where id = (current_setting('tc_test_home.edited')::jsonb#>>'{entry,draft,id}')::uuid;
set local role anon;
select is(public.read_tc_public_home()#>'{home,youtubeVideoId}', 'null'::jsonb,
    'The projection omits invalid video IDs in legacy revisions');
reset role;

select * from finish();
rollback;
