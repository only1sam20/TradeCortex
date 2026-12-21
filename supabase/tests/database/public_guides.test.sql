begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(24);

set local role anon;
select is(public.list_tc_public_guides(null, 20), '{"outcome":"ok","items":[],"nextSlug":null}'::jsonb,
    'A public catalogue with no published guides is empty');
select throws_ok($$select slug from academy.content_entries$$,
    '42501', null, 'Anonymous users cannot select directly from content entries');
select throws_ok($$select body from academy.content_revisions$$,
    '42501', null, 'Anonymous users cannot select directly from content revisions');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$
begin
    perform set_config('tc_test_guides.created', public.create_tc_admin_content('guide', 'alpha-guide', null,
        '{"title":"Alpha guide","body":"Original guide body","youtubeUrl":"https://www.youtube.com/watch?v=abcDEF_12-3"}')::text, true);
end;
$$;
select is(current_setting('tc_test_guides.created')::jsonb->>'outcome', 'created',
    'The founder can save the first guide draft');
reset role;

set local role anon;
select is(public.list_tc_public_guides(null, 20)->'items', '[]'::jsonb,
    'A draft does not appear in the public catalogue');
select is(public.read_tc_public_guide('alpha-guide')->>'outcome', 'unavailable',
    'A known guide slug reveals nothing until the founder publishes it');
reset role;

set local role authenticated;
do $$
declare
    created jsonb := current_setting('tc_test_guides.created')::jsonb;
begin
    perform set_config('tc_test_guides.first_publication', public.publish_tc_content(
        (created#>>'{entry,id}')::uuid, created->>'version', (created#>>'{entry,draft,id}')::uuid, null)::text, true);
end;
$$;
select is(current_setting('tc_test_guides.first_publication')::jsonb->>'outcome', 'updated',
    'The founder can publish the selected revision');
reset role;

set local role anon;
select is(public.read_tc_public_guide('alpha-guide'),
    '{"outcome":"ok","guide":{"slug":"alpha-guide","title":"Alpha guide","body":"Original guide body","youtubeUrl":"https://www.youtube.com/watch?v=abcDEF_12-3"}}'::jsonb,
    'An anonymous reader receives only the published title, body, slug and optional tutorial');
reset role;

set local role authenticated;
do $$
declare
    published jsonb := current_setting('tc_test_guides.first_publication')::jsonb;
begin
    perform set_config('tc_test_guides.new_draft', public.save_tc_content_draft(
        (published#>>'{entry,id}')::uuid, published->>'version',
        '{"title":"Updated guide","body":"<strong>Read as plain text</strong>","youtubeUrl":null}')::text, true);
end;
$$;
select is(current_setting('tc_test_guides.new_draft')::jsonb->>'outcome', 'updated',
    'The founder can save a new draft for the published guide');
reset role;

set local role anon;
select is(public.read_tc_public_guide('alpha-guide')#>>'{guide,body}', 'Original guide body',
    'A later draft does not replace the public guide body');
select is(public.list_tc_public_guides(null, 20)->'items', '[{"slug":"alpha-guide","title":"Alpha guide"}]'::jsonb,
    'Guide cards contain only the published title and slug while edits are in draft');
reset role;

set local role authenticated;
select is(public.publish_tc_content(
        (current_setting('tc_test_guides.new_draft')::jsonb#>>'{entry,id}')::uuid,
        current_setting('tc_test_guides.new_draft')::jsonb->>'version',
        (current_setting('tc_test_guides.new_draft')::jsonb#>>'{entry,draft,id}')::uuid, null)->>'outcome', 'updated',
    'The founder can publish the new revision');
reset role;

-- Simulate older data with an unapproved tutorial and a published entry of another content kind.
insert into academy.content_entries (id, kind, slug) values
    ('70000000-0000-4000-8000-000000000001', 'guide', 'beta-guide'),
    ('70000000-0000-4000-8000-000000000002', 'founder', 'founder');
insert into academy.content_revisions (id, entry_id, revision_no, title, body, attributes, created_by) values
    ('71000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001', 1,
        'Beta guide', 'Legacy guide body', '{"youtubeUrl":"https://www.youtube.com.evil.test/watch?v=abcDEF_12-3"}',
        '20000000-0000-4000-8000-000000000001'),
    ('71000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000002', 1,
        'Founder page', 'Founder profile copy', '{}', '20000000-0000-4000-8000-000000000001');
update academy.content_entries entry set published_revision_id = revision.id, published_at = now(),
    published_by = '20000000-0000-4000-8000-000000000001'
    from academy.content_revisions revision
    where revision.entry_id = entry.id and entry.id in ('70000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000002');

set local role anon;
select is(public.read_tc_public_guide('alpha-guide'),
    '{"outcome":"ok","guide":{"slug":"alpha-guide","title":"Updated guide","body":"<strong>Read as plain text</strong>","youtubeUrl":null}}'::jsonb,
    'Republishing changes the visible title and plain text body and removes the tutorial');
select is(public.list_tc_public_guides(null, 1),
    '{"outcome":"ok","items":[{"slug":"alpha-guide","title":"Updated guide"}],"nextSlug":"alpha-guide"}'::jsonb,
    'The first page returns the last displayed canonical slug as its continuation');
select is(public.list_tc_public_guides('alpha-guide', 1),
    '{"outcome":"ok","items":[{"slug":"beta-guide","title":"Beta guide"}],"nextSlug":null}'::jsonb,
    'The last page is ordered by slug and contains no continuation');
select is(public.list_tc_public_guides('beta-guide', 1),
    '{"outcome":"ok","items":[],"nextSlug":null}'::jsonb, 'A cursor at the end returns an empty page');
select is(public.list_tc_public_guides('Alpha-guide', 1)->>'outcome', 'invalid',
    'A direct catalogue RPC rejects a noncanonical cursor slug');
select is(public.list_tc_public_guides(null, 51)->>'outcome', 'invalid',
    'A direct catalogue RPC enforces the page limit');
select is(public.read_tc_public_guide('beta-guide')#>'{guide,youtubeUrl}', 'null'::jsonb,
    'A stored legacy link on an unapproved host is not exposed');
select is(public.read_tc_public_guide('founder')->>'outcome', 'unavailable',
    'The guide endpoint excludes published founder content');
select is(public.read_tc_public_guide('unknown-guide')->>'outcome', 'unavailable',
    'An unknown guide has the same result as an unpublished guide');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.read_tc_public_guide('alpha-guide')#>>'{guide,title}', 'Updated guide',
    'A signed-in learner sees the same published revision');
reset role;

set local role service_role;
select throws_ok($$select public.list_tc_public_guides(null, 20)$$,
    '42501', null, 'The ordinary service role has no catalogue RPC grant');
reset role;

set local role tradecortex_public_guide_reader;
do $$
begin
    perform set_config('tc_test_guides.reader_titles', (select coalesce(jsonb_agg(title order by title), '[]'::jsonb)::text
        from academy.content_revisions), true);
end;
$$;
reset role;
select is(current_setting('tc_test_guides.reader_titles')::jsonb, '["Beta guide","Updated guide"]'::jsonb,
    'RLS limits the internal reader to the current published guide revisions');

select * from finish();
rollback;
