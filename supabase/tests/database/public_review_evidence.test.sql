begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(22);

-- These fictional rows model moderation and withdrawal without contacting Storage.
insert into academy.reviews (id, relationship_kind, verified_by) values
    ('91000000-0000-4000-8000-000000000001', 'personal_guidance', '20000000-0000-4000-8000-000000000001'),
    ('91000000-0000-4000-8000-000000000002', 'personal_guidance', '20000000-0000-4000-8000-000000000001');
insert into academy.review_revisions (id, review_id, revision_no, public_name, body, submitted_at, consent_version, consented_at)
select ('92000000-0000-4000-8000-00000000000' || revision)::uuid, review_id, revision_no,
    'Synthetic contributor', 'Synthetic feedback', '2027-01-01 UTC', 'synthetic-notice-v1', '2027-01-02 UTC'
from (values (1, '91000000-0000-4000-8000-000000000001'::uuid, 1),
    (2, '91000000-0000-4000-8000-000000000001', 2), (3, '91000000-0000-4000-8000-000000000002', 1))
as fixture(revision, review_id, revision_no);
update academy.reviews set state = 'published', latest_revision_id = '92000000-0000-4000-8000-000000000002',
    published_revision_id = '92000000-0000-4000-8000-000000000002', published_at = '2027-01-04 UTC'
where id = '91000000-0000-4000-8000-000000000001';
update academy.reviews set state = 'pending', latest_revision_id = '92000000-0000-4000-8000-000000000003'
where id = '91000000-0000-4000-8000-000000000002';

insert into academy.evidence_objects (id, revision_id, original_key, display_key, state, size_bytes, media_type,
    created_at, reservation_expires_at, approved_at)
select ids.evidence_id, ids.revision_id, 'original/' || ids.evidence_id,
    case fixture.id
        when 6 then 'display/../old-object.png'
        when 7 then 'display/' || ids.revision_id || '/93000000-0000-4000-8000-000000000099.png'
        when 9 then 'display/' || ids.revision_id || '/' || ids.evidence_id || '.webp'
        else 'display/' || ids.revision_id || '/' || ids.evidence_id || '.png' end,
    fixture.state, 123, 'image/png', '2026-12-31 UTC', '2027-01-01 UTC', fixture.approved_at
from (values (1, 2, 'ready', '2027-01-03 UTC'::timestamptz), (2, 1, 'ready', '2027-01-03 UTC'),
    (3, 3, 'ready', '2027-01-03 UTC'), (4, 2, 'ready', null), (5, 2, 'rejected', '2027-01-03 UTC'),
    (6, 2, 'ready', '2027-01-03 UTC'), (7, 2, 'ready', '2027-01-03 UTC'), (8, 2, 'ready', '2027-01-05 UTC'),
    (9, 2, 'ready', '2027-01-03 UTC'), (10, 2, 'ready', '2027-01-01 UTC')) as fixture(id, revision, state, approved_at)
cross join lateral (values (('93000000-0000-4000-8000-' || lpad(fixture.id::text, 12, '0'))::uuid,
    ('92000000-0000-4000-8000-00000000000' || fixture.revision)::uuid)) as ids(evidence_id, revision_id);

set local role anon;
select throws_ok($$select display_key from academy.evidence_objects$$, '42501', null,
    'Anonymous callers have no direct evidence metadata access');
select throws_ok($$select public.read_tc_review_evidence(null, null)$$, '42501', null,
    'The anonymous role cannot invoke the storage locator');
select is(public.list_tc_public_reviews(null, null, null, 20)#>'{items,0,evidence}',
    '[{"id":"93000000-0000-4000-8000-000000000001","path":"/api/v1/public/reviews/91000000-0000-4000-8000-000000000001/evidence/93000000-0000-4000-8000-000000000001"}]'::jsonb,
    'The public review list exposes exactly the eligible first-party evidence path');
reset role;

set local role authenticated;
select throws_ok($$select public.read_tc_review_evidence(null, null)$$, '42501', null,
    'An ordinary signed-in caller cannot invoke the storage locator');
reset role;

select ok(not has_column_privilege('tradecortex_public_review_reader', 'academy.evidence_objects', 'original_key', 'SELECT'),
    'The internal reader cannot read original storage keys');

set local role service_role;
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000001'),
    '{"outcome":"ok","displayKey":"display/92000000-0000-4000-8000-000000000002/93000000-0000-4000-8000-000000000001.png",
        "mediaType":"image/png","revisionId":"92000000-0000-4000-8000-000000000002"}'::jsonb,
    'The server can locate only the approved display derivative and its format');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000002', '93000000-0000-4000-8000-000000000001'),
    '{"outcome":"unavailable"}'::jsonb, 'The same evidence ID is unavailable under a different review');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000002'),
    '{"outcome":"unavailable"}'::jsonb, 'Approved evidence on a superseded revision is unavailable');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000002', '93000000-0000-4000-8000-000000000003'),
    '{"outcome":"unavailable"}'::jsonb, 'Evidence on a pending review is unavailable');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000004'),
    '{"outcome":"unavailable"}'::jsonb, 'Ready evidence still requires moderator approval');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000005'),
    '{"outcome":"unavailable"}'::jsonb, 'Rejected evidence remains unavailable even with an old approval time');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000006'),
    '{"outcome":"unavailable"}'::jsonb, 'The locator suppresses legacy noncanonical storage paths');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000007'),
    '{"outcome":"unavailable"}'::jsonb, 'A canonical path must bind the exact selected evidence ID');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000008'),
    '{"outcome":"unavailable"}'::jsonb, 'An approval after publication does not extend that publication');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000009'),
    '{"outcome":"unavailable"}'::jsonb, 'A media type inconsistent with the approved derivative is unavailable');
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000010'),
    '{"outcome":"unavailable"}'::jsonb, 'An approval recorded before consent cannot authorize delivery');
reset role;

update academy.reviews set state = 'withdrawn', published_revision_id = null, published_at = null
where id = '91000000-0000-4000-8000-000000000001';

set local role service_role;
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000001'),
    public.read_tc_review_evidence('91000000-0000-4000-8000-000000000099', '93000000-0000-4000-8000-000000000099'),
    'Withdrawal closes the same evidence path with the ordinary unavailable result');
reset role;
set local role anon;
select is(public.list_tc_public_reviews(null, null, null, 20)->'items', '[]'::jsonb,
    'Withdrawal also removes the review and its evidence path from the list');
reset role;
select is((select state from academy.evidence_objects where id = '93000000-0000-4000-8000-000000000001'),
    'ready', 'Public access ends even while the approved derivative still awaits private cleanup');

-- Exercise independent consent revocation while a publication pointer still exists.
update academy.reviews set state = 'published', published_revision_id = '92000000-0000-4000-8000-000000000002',
    published_at = '2027-01-04 UTC' where id = '91000000-0000-4000-8000-000000000001';
update academy.review_revisions set consent_revoked_at = '2027-01-05 UTC'
where id = '92000000-0000-4000-8000-000000000002';
set local role service_role;
select is(public.read_tc_review_evidence('91000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000001'),
    '{"outcome":"unavailable"}'::jsonb, 'Consent withdrawal always prevents delivery at the original path');
reset role;
set local role anon;
select is(public.list_tc_public_reviews(null, null, null, 20)->'items', '[]'::jsonb,
    'Consent withdrawal simultaneously removes the public evidence link');
reset role;
select is((select display_key from academy.evidence_objects where id = '93000000-0000-4000-8000-000000000001'),
    'display/92000000-0000-4000-8000-000000000002/93000000-0000-4000-8000-000000000001.png',
    'Runtime access checks do not depend on the object key already being removed');

select * from finish();
rollback;
