begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(18);

set local role anon;
select is(public.list_tc_public_reviews(null, null, null, 20),
    '{"outcome":"ok","items":[],"nextPosition":null}'::jsonb, 'The public reviews list starts empty');
select throws_ok($$select id from academy.reviews$$, '42501', null, 'Anonymous callers cannot select review records');
select throws_ok($$select body from academy.review_revisions$$, '42501', null, 'Anonymous callers cannot select private feedback');
select throws_ok($$select original_key from academy.evidence_objects$$, '42501', null, 'Anonymous callers cannot read evidence object keys');
reset role;

insert into academy.content_entries (id, kind, slug) values
    ('71000000-0000-4000-8000-000000000001', 'mentorship', 'published-fixture'),
    ('71000000-0000-4000-8000-000000000002', 'mentorship', 'pending-fixture'),
    ('71000000-0000-4000-8000-000000000003', 'guide', 'unrelated-fixture');
insert into academy.content_revisions (id, entry_id, revision_no, title, body, created_by) values
    ('72000000-0000-4000-8000-000000000001', '71000000-0000-4000-8000-000000000001', 1,
        'Synthetic mentorship', 'A synthetic public mentorship.', '20000000-0000-4000-8000-000000000001'),
    ('72000000-0000-4000-8000-000000000003', '71000000-0000-4000-8000-000000000003', 1,
        'Synthetic guide', 'A synthetic public guide.', '20000000-0000-4000-8000-000000000001');
update academy.content_entries entry set published_revision_id = revision.id, published_at = now(),
    published_by = '20000000-0000-4000-8000-000000000001'
from academy.content_revisions revision where revision.entry_id = entry.id
    and revision.id in ('72000000-0000-4000-8000-000000000001', '72000000-0000-4000-8000-000000000003');

create temporary table public_review_fixture on commit drop as
select ('73000000-0000-4000-8000-' || lpad(fixture.number::text, 12, '0'))::uuid as review_id,
    ('74000000-0000-4000-8000-' || lpad(fixture.number::text, 12, '0'))::uuid as revision_id,
    case when fixture.mentorship is not null then
        ('71000000-0000-4000-8000-' || lpad(fixture.mentorship::text, 12, '0'))::uuid end as mentorship_id,
    fixture.name, fixture.publish, fixture.consent, fixture.revoke,
    case when fixture.number = 8 then '2026-12-19 12:00:00Z'::timestamptz else '2026-12-20 12:00:00Z'::timestamptz end as published_at
from (values
    (1, 1, 'Linked synthetic contributor', true, true, false),
    (2, null, 'Independent synthetic contributor', true, true, false),
    (3, null, 'Pending synthetic contributor', false, true, false),
    (4, null, 'Unconsented synthetic contributor', true, false, false),
    (5, null, 'Revoked synthetic contributor', true, true, true),
    (6, 2, 'Hidden mentorship synthetic contributor', true, true, false),
    (7, 3, 'Wrong content kind synthetic contributor', true, true, false),
    (8, 1, 'Older linked synthetic contributor', true, true, false)
) as fixture(number, mentorship, name, publish, consent, revoke);

insert into academy.reviews (id, relationship_kind, mentorship_entry_id, verified_by, state)
select review_id, case when mentorship_id is null then 'personal_guidance' else 'prior_mentorship' end,
    mentorship_id, '20000000-0000-4000-8000-000000000001', 'pending'
from public_review_fixture;

insert into academy.review_revisions (
    id, review_id, revision_no, public_name, body, submitted_at, consent_version, consented_at, consent_revoked_at
)
select revision_id, review_id, 1, name, 'Synthetic feedback.', published_at - interval '1 day',
    case when consent then 'synthetic-notice-v1' end,
    case when consent then published_at - interval '1 day' end,
    case when revoke then published_at + interval '1 hour' end
from public_review_fixture;

update academy.reviews review set latest_revision_id = fixture.revision_id,
    state = case when fixture.publish then 'published' else 'pending' end,
    published_revision_id = case when fixture.publish then fixture.revision_id end,
    published_at = case when fixture.publish then fixture.published_at end
from public_review_fixture fixture where review.id = fixture.review_id;

set local role anon;
select is(jsonb_array_length(public.list_tc_public_reviews(null, null, null, 20)->'items'), 3,
    'Only consented public reviews with available mentorship links or no link appear');
select is(public.list_tc_public_reviews(null, null, null, 1),
    '{"outcome":"ok","items":[{"id":"73000000-0000-4000-8000-000000000002","displayName":"Independent synthetic contributor","feedback":"Synthetic feedback.","mentorshipSlug":null,"evidence":[],"publishedAt":"2026-12-20T12:00:00.000000Z"}],"nextPosition":["2026-12-20T12:00:00.000000Z","73000000-0000-4000-8000-000000000002"]}'::jsonb,
    'The first page exposes only the approved public fields and a stable next position');
select is(public.list_tc_public_reviews(null, '2026-12-20T12:00:00Z', '73000000-0000-4000-8000-000000000002', 1)
    #>>'{items,0,id}', '73000000-0000-4000-8000-000000000001', 'Pagination retains reviews published at the same time');
select is(public.list_tc_public_reviews(null, '2026-12-20T12:00:00Z', '73000000-0000-4000-8000-000000000001', 1)
    ->'nextPosition', 'null'::jsonb, 'The last public page has no continuation');
select is(jsonb_array_length(public.list_tc_public_reviews('published-fixture', null, null, 20)->'items'), 2,
    'A published mentorship filter returns only its own available reviews');
select is(public.list_tc_public_reviews('unrelated-fixture', null, null, 20)->'items', '[]'::jsonb,
    'A guide with a matching slug cannot be used as a mentorship');
select is(public.list_tc_public_reviews('pending-fixture', null, null, 20)->'items',
    public.list_tc_public_reviews('missing-fixture', null, null, 20)->'items', 'Pending and missing mentorship filters are indistinguishable');
select is(public.list_tc_public_reviews('Invalid/slug', null, null, 20)->>'outcome', 'invalid', 'Malformed mentorship filters are rejected');
select is(public.list_tc_public_reviews(null, null, '73000000-0000-4000-8000-000000000001', 20)->>'outcome', 'invalid',
    'A partial cursor position is rejected');
select is(public.list_tc_public_reviews(null, null, null, 51)->>'outcome', 'invalid', 'Unbounded page reads are rejected');
reset role;

update academy.review_revisions set consent_revoked_at = '2026-12-20T13:00:00Z'
where id = '74000000-0000-4000-8000-000000000002';
set local role anon;
select is(jsonb_array_length(public.list_tc_public_reviews(null, null, null, 20)->'items'), 2,
    'Consent revocation removes the review even if its publication pointer is still present');
reset role;

update academy.reviews set state = 'withdrawn', published_revision_id = null, published_at = null
where id = '73000000-0000-4000-8000-000000000001';
set local role anon;
select is(jsonb_array_length(public.list_tc_public_reviews('published-fixture', null, null, 20)->'items'), 1,
    'Withdrawal immediately hides the review from the same filter');
reset role;

set local role authenticated;
select is(public.list_tc_public_reviews(null, null, null, 20)#>>'{items,0,id}', '73000000-0000-4000-8000-000000000008',
    'Authenticated visitors receive the same public review projection');
reset role;

set local role service_role;
select throws_ok($$select public.list_tc_public_reviews(null, null, null, 20)$$, '42501', null,
    'The ordinary service role has no list execution grant');
reset role;

select * from finish();
rollback;
