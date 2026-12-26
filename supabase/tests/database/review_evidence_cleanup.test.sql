begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(20);

insert into academy.profiles (id, name, email) values
    ('e3000000-0000-4000-8000-000000000003', 'Synthetic reviewer', 'cleanup-reviewer@example.test');
insert into academy.reviews (id, relationship_kind, verified_by) values
    ('e3000000-0000-4000-8000-000000000001', 'personal_guidance', 'e3000000-0000-4000-8000-000000000003'),
    ('e3000000-0000-4000-8000-000000000002', 'personal_guidance', 'e3000000-0000-4000-8000-000000000003');
insert into academy.review_revisions (id, review_id, revision_no, public_name, body, submitted_at, consent_version, consented_at) values
    ('e3000000-0000-4000-8000-000000000021', 'e3000000-0000-4000-8000-000000000001', 1,
        'Synthetic contributor', 'Declined publication', now() - interval '1 hour', null, null),
    ('e3000000-0000-4000-8000-000000000022', 'e3000000-0000-4000-8000-000000000001', 2, null, null, null, null, null),
    ('e3000000-0000-4000-8000-000000000023', 'e3000000-0000-4000-8000-000000000002', 1,
        'Synthetic contributor', 'Consented publication', now() - interval '2 hours', 'test', now() - interval '2 hours');
update academy.reviews set latest_revision_id = 'e3000000-0000-4000-8000-000000000023',
    published_revision_id = 'e3000000-0000-4000-8000-000000000023', published_at = now() - interval '1 hour', state = 'published'
where id = 'e3000000-0000-4000-8000-000000000002';

insert into academy.review_invitations (id, review_id, generation, token_digest, issued_at, expires_at, superseded_at) values
    ('e3000000-0000-4000-8000-000000000031', 'e3000000-0000-4000-8000-000000000001', 1,
        decode(repeat('7', 64), 'hex'), now() - interval '2 hours', now() - interval '1 hour', now() - interval '70 minutes'),
    ('e3000000-0000-4000-8000-000000000032', 'e3000000-0000-4000-8000-000000000001', 2,
        decode(repeat('8', 64), 'hex'), now() - interval '70 minutes', now() + interval '1 hour', null);

with fixtures(number, revision, invite, state, expires, grant_expiry, verification, purge, approved) as (values
    (11, 22, 32, 'purge_due', '-1 hour', '-3 hours', null, '-2 hours', false),
    (12, 22, 32, 'purge_due', '-1 hour', '+1 hour', null, '-2 hours', false),
    (13, 22, 32, 'rejected', '-1 hour', null, null, '-1 minute', false),
    (14, 22, 32, 'reserved', '-1 hour', null, null, null, false),
    (15, 22, 32, 'reserved', '-1 hour', null, '+1 minute', null, false),
    (16, 22, 31, 'ready', '-1 hour', null, null, null, false),
    (17, 22, 32, 'ready', '-1 hour', null, null, null, false),
    (18, 21, null, 'ready', '-1 hour', null, null, null, false),
    (19, 23, null, 'ready', '-1 hour', null, null, null, true)
), ids as (
    select *, ('e3000000-0000-4000-8000-0000000000' || number)::uuid as evidence_id,
        ('e3000000-0000-4000-8000-0000000000' || revision)::uuid as revision_id,
        ('e3000000-0000-4000-8000-0000000000' || invite)::uuid as invitation_id
    from fixtures
)
insert into academy.evidence_objects (id, revision_id, invitation_id, state, original_key, display_key, size_bytes,
    media_type, created_at, reservation_expires_at, upload_grant_expires_at, verification_id, verification_until, purge_after, approved_at)
select evidence_id, revision_id, invitation_id, state, 'original/' || revision_id || '/' || evidence_id || '.png',
    case when state <> 'reserved' or verification is not null then 'display/' || revision_id || '/' || evidence_id || '.png' end,
    100, 'image/png', now() - interval '4 hours', now() + expires::interval, now() + grant_expiry::interval,
    case when verification is not null then gen_random_uuid() end, now() + verification::interval, now() + purge::interval,
    case when approved then now() - interval '1 hour' end
from ids;

set local role anon;
select throws_ok($$select public.claim_tc_review_evidence_cleanup(300, 600, 4)$$,
    '42501', null, 'Anonymous users cannot claim private Storage keys');
reset role;
set local role authenticated;
select throws_ok($$select public.finish_tc_review_evidence_cleanup(null, null)$$,
    '42501', null, 'Authenticated users cannot complete cleanup directly');
reset role;

set local role service_role;
select is(public.claim_tc_review_evidence_cleanup(null, 600, 4), null, 'Retention must be explicit');
select is(public.claim_tc_review_evidence_cleanup(300, 600, 5), null, 'Claim batches are bounded');
select is(public.claim_tc_review_evidence_cleanup(10800, 10800, 4), '[]'::jsonb, 'Longer retention protects queued and pending evidence');
do $$ begin
    perform set_config('tc_cleanup_test.batch', public.claim_tc_review_evidence_cleanup(300, 600, 4)::text, true);
end $$;
select is(jsonb_array_length(current_setting('tc_cleanup_test.batch')::jsonb), 4, 'A run claims up to four eligible objects');
select is((select string_agg(right(item->>'id', 2), ',' order by item->>'id')
    from jsonb_array_elements(current_setting('tc_cleanup_test.batch')::jsonb) item), '11,14,16,18',
    'Only due queued, stale reservations, superseded draft images and declined images are claimed');
select is((current_setting('tc_cleanup_test.batch')::jsonb->0->>'originalKey'),
    'original/e3000000-0000-4000-8000-000000000022/e3000000-0000-4000-8000-000000000011.png',
    'The worker receives the exact stored path');
select is(public.claim_tc_review_evidence_cleanup(300, 600, 4), '[]'::jsonb, 'A second run skips active cleanup leases');
select is(public.finish_tc_review_evidence_cleanup('e3000000-0000-4000-8000-000000000011', gen_random_uuid()),
    false, 'An unrelated lease cannot complete deletion');
select is(public.finish_tc_review_evidence_cleanup('e3000000-0000-4000-8000-000000000011',
    (current_setting('tc_cleanup_test.batch')::jsonb->0->>'leaseId')::uuid), true, 'Storage confirmation completes the current lease');
select is(public.finish_tc_review_evidence_cleanup('e3000000-0000-4000-8000-000000000011',
    (current_setting('tc_cleanup_test.batch')::jsonb->0->>'leaseId')::uuid), false, 'Repeating completion preserves the tombstone');
reset role;

select is((select state from academy.evidence_objects where id = 'e3000000-0000-4000-8000-000000000011'
    and original_key is null and display_key is null and purge_lease_id is null), 'purged', 'Completion clears private locators and keeps the evidence record');
select is((select count(*) from academy.admin_activity where action = 'review.evidence_purged' and actor_kind = 'system'
    and target_id = 'e3000000-0000-4000-8000-000000000001' and related_id = 'e3000000-0000-4000-8000-000000000011'),
    1::bigint, 'Completion audits the review and evidence once');
select is((select state from academy.evidence_objects where id = 'e3000000-0000-4000-8000-000000000019'),
    'ready', 'Published evidence remains ready');
select is((select body from academy.review_revisions where id = 'e3000000-0000-4000-8000-000000000021'),
    'Declined publication', 'The cleanup job preserves the sealed review');

update academy.evidence_objects set purge_lease_until = now() - interval '1 second'
where id = 'e3000000-0000-4000-8000-000000000014';
set local role service_role;
select is(public.finish_tc_review_evidence_cleanup('e3000000-0000-4000-8000-000000000014',
    (select (item->>'leaseId')::uuid from jsonb_array_elements(current_setting('tc_cleanup_test.batch')::jsonb) item
        where right(item->>'id', 2) = '14')), false, 'An expired worker cannot complete a retryable claim');
do $$ begin
    perform set_config('tc_cleanup_test.retry', public.claim_tc_review_evidence_cleanup(300, 600, 4)::text, true);
end $$;
select is(current_setting('tc_cleanup_test.retry')::jsonb->0->>'id', 'e3000000-0000-4000-8000-000000000014',
    'The next run reclaims an interrupted removal');
select is(public.finish_tc_review_evidence_cleanup('e3000000-0000-4000-8000-000000000014',
    (current_setting('tc_cleanup_test.retry')::jsonb->0->>'leaseId')::uuid), true, 'The new lease can settle an idempotent Storage removal');
select is(public.claim_tc_review_evidence_cleanup(300, 600, 4), '[]'::jsonb, 'Completed records stay out of later runs');
reset role;

select * from finish();
rollback;
