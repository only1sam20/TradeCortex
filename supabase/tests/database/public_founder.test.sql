begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(13);

set local role anon;
select is(public.read_tc_public_founder(), '{"outcome":"unavailable"}'::jsonb,
    'There is no public biography until a founder revision is published');
select throws_ok($$select body from academy.content_revisions$$, '42501', null,
    'Anonymous users cannot select content revisions directly');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$
begin
    perform set_config('tc_test_founder.draft', public.create_tc_admin_content('founder', 'founder', null,
        '{"title":"Samuel Adeyemo","body":"Synthetic biography.","photoAssetRef":"founder-fixture.webp"}')::text, true);
end;
$$;
select is(current_setting('tc_test_founder.draft')::jsonb->>'outcome', 'created',
    'The founder workspace accepts the prepared portrait reference');
reset role;

set local role anon;
select is(public.read_tc_public_founder(), '{"outcome":"unavailable"}'::jsonb,
    'The unpublished portrait and biography stay private');
reset role;

set local role authenticated;
do $$
declare
    draft jsonb := current_setting('tc_test_founder.draft')::jsonb;
begin
    perform set_config('tc_test_founder.published', public.publish_tc_content(
        (draft#>>'{entry,id}')::uuid, draft->>'version', (draft#>>'{entry,draft,id}')::uuid, null)::text, true);
end;
$$;
select is(current_setting('tc_test_founder.published')::jsonb->>'outcome', 'updated',
    'The founder publishes the biography and selected portrait together');
reset role;

set local role anon;
select is(public.read_tc_public_founder(),
    '{"outcome":"ok","profile":{"name":"Samuel Adeyemo","body":"Synthetic biography.","photoAssetRef":"founder-fixture.webp"}}'::jsonb,
    'The projection carries only the published name, biography and a canonical portrait reference');
reset role;

set local role authenticated;
do $$
declare
    published jsonb := current_setting('tc_test_founder.published')::jsonb;
begin
    perform set_config('tc_test_founder.next_draft', public.save_tc_content_draft(
        (published#>>'{entry,id}')::uuid, published->>'version',
        '{"title":"Samuel Adeyemo","body":"Revised synthetic biography.","photoAssetRef":"../founder-fixture.webp"}')::text, true);
end;
$$;
select is(current_setting('tc_test_founder.next_draft')::jsonb->>'outcome', 'updated',
    'A later draft can be prepared without changing its publication');
reset role;

set local role anon;
select is(public.read_tc_public_founder()#>>'{profile,body}', 'Synthetic biography.',
    'The public biography remains on the selected revision');
select is(public.read_tc_public_founder()#>>'{profile,photoAssetRef}', 'founder-fixture.webp',
    'A later draft cannot replace the public photo');
reset role;

set local role authenticated;
select is(public.publish_tc_content(
        (current_setting('tc_test_founder.next_draft')::jsonb#>>'{entry,id}')::uuid,
        current_setting('tc_test_founder.next_draft')::jsonb->>'version',
        (current_setting('tc_test_founder.next_draft')::jsonb#>>'{entry,draft,id}')::uuid, null)->>'outcome', 'updated',
    'The founder can publish the later biography');
reset role;

set local role anon;
select is(public.read_tc_public_founder(),
    '{"outcome":"ok","profile":{"name":"Samuel Adeyemo","body":"Revised synthetic biography.","photoAssetRef":null}}'::jsonb,
    'The biography still works when a stored portrait reference is unsafe');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.read_tc_public_founder()#>>'{profile,body}', 'Revised synthetic biography.',
    'Signed-in learners see the same published biography');
reset role;

set local role service_role;
select throws_ok($$select public.read_tc_public_founder()$$, '42501', null,
    'The ordinary service role does not have a founder projection execution grant');
reset role;

select * from finish();
rollback;
