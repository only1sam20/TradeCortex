begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(33);

insert into academy.content_entries (id, kind, slug)
values ('a5000000-0000-4000-8000-000000000030', 'mentorship', 'moderation-test-draft-mentorship');

insert into academy.reviews (id, relationship_kind, mentorship_entry_id, verified_by)
select ('a5000000-0000-4000-8000-' || lpad(sequence::text, 12, '0'))::uuid, 'personal_guidance',
    case when sequence = 3 then 'a5000000-0000-4000-8000-000000000030'::uuid end,
    '20000000-0000-4000-8000-000000000001'::uuid
from generate_series(1, 6) as sequence;

insert into academy.review_revisions (id, review_id, revision_no, public_name, body, submitted_at, consent_version, consented_at)
select ('a5000000-0000-4000-8000-' || lpad((sequence + 10)::text, 12, '0'))::uuid,
    ('a5000000-0000-4000-8000-' || lpad(sequence::text, 12, '0'))::uuid, 1,
    'Synthetic participant ' || sequence, 'Candid feedback for test ' || sequence, statement_timestamp() - interval '3 hours',
    case when sequence <> 2 then 'moderation-test-v1' end,
    case when sequence <> 2 then statement_timestamp() - interval '3 hours' end
from generate_series(1, 6) as sequence;

update academy.reviews review set latest_revision_id = revision.id,
    state = case when revision.review_id in (
        'a5000000-0000-4000-8000-000000000004', 'a5000000-0000-4000-8000-000000000005'
    ) then 'published' else 'pending' end,
    published_revision_id = case when revision.review_id in (
        'a5000000-0000-4000-8000-000000000004', 'a5000000-0000-4000-8000-000000000005'
    ) then revision.id end,
    published_at = case when revision.review_id in (
        'a5000000-0000-4000-8000-000000000004', 'a5000000-0000-4000-8000-000000000005'
    ) then statement_timestamp() - interval '1 hour' end
from academy.review_revisions revision where revision.review_id = review.id
    and review.id::text like 'a5000000-0000-4000-8000-%';

-- Existing synthetic validated derivatives exercise text-only publication and withdrawal.
insert into academy.evidence_objects (
    id, revision_id, original_key, display_key, state, size_bytes, media_type,
    reservation_expires_at, upload_grant_expires_at, approved_at
) select ('a5000000-0000-4000-8000-' || lpad((sequence + 20)::text, 12, '0'))::uuid,
    ('a5000000-0000-4000-8000-' || lpad((sequence + 10)::text, 12, '0'))::uuid,
    'original/fixture-moderation-' || sequence,
    'display/a5000000-0000-4000-8000-' || lpad((sequence + 10)::text, 12, '0') ||
        '/a5000000-0000-4000-8000-' || lpad((sequence + 20)::text, 12, '0') || '.png',
    'ready', 1024, 'image/png', statement_timestamp() + interval '2 hours',
    statement_timestamp() + interval '1 hour', statement_timestamp() - interval '2 hours'
from unnest(array[1, 3, 4, 5]) as sequence;

set local role anon;
select throws_ok($$select public.moderate_tc_review('a5000000-0000-4000-8000-000000000001', '2', 'publish',
    'a5000000-0000-4000-8000-000000000011', '{}')$$, '42501', null, 'Anonymous callers cannot moderate');
reset role;
set local role service_role;
select throws_ok($$select public.moderate_tc_review('a5000000-0000-4000-8000-000000000001', '2', 'publish',
    'a5000000-0000-4000-8000-000000000011', '{}')$$, '42501', null, 'The service role has no moderation grant');
select is(public.read_tc_review_evidence('a5000000-0000-4000-8000-000000000004',
    'a5000000-0000-4000-8000-000000000024')->>'outcome', 'ok', 'The pre-existing approved derivative is publicly eligible');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.moderate_tc_review('a5000000-0000-4000-8000-000000000001', '2', 'publish',
    'a5000000-0000-4000-8000-000000000011', '{}')$$, '42501', null, 'An AAL2 learner cannot moderate');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.moderate_tc_review('a5000000-0000-4000-8000-000000000001', '2', 'publish',
    'a5000000-0000-4000-8000-000000000011', '{}')$$, '42501', null, 'A founder without AAL2 cannot moderate');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000099', '2', 'publish',
    'a5000000-0000-4000-8000-000000000011', '{}')->>'outcome', 'missing', 'An unknown review has the missing outcome');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000001', '1', 'publish',
    'a5000000-0000-4000-8000-000000000011', '{}')->>'outcome', 'stale', 'A stale ETag cannot publish');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000001', '2', 'publish',
    'a5000000-0000-4000-8000-000000000012', '{}')->>'outcome', 'conflict', 'A revision of another review cannot publish');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000002', '2', 'publish',
    'a5000000-0000-4000-8000-000000000012', '{}')->>'outcome', 'consent_required', 'Declined publication consent keeps the text private');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000003', '2', 'publish',
    'a5000000-0000-4000-8000-000000000013', '{}')->>'outcome', 'conflict', 'A linked unpublished mentorship is not eligible for public display');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000001', '2', 'publish',
    'a5000000-0000-4000-8000-000000000011', '{a5000000-0000-4000-8000-000000000021}')->>'outcome',
    'evidence_not_ready', 'Text moderation rejects an evidence approval');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000006', '2', 'withdraw',
    'a5000000-0000-4000-8000-000000000016', null)->>'outcome', 'conflict', 'A plain withdrawal applies to a published review');

do $$
begin
    perform set_config('tc_review_test.moderation', public.moderate_tc_review(
        'a5000000-0000-4000-8000-000000000001', '2', 'publish', 'a5000000-0000-4000-8000-000000000011', '{}')::text, true);
end;
$$;
select is(current_setting('tc_review_test.moderation')::jsonb->>'outcome', 'updated', 'The founder can publish consented candid text');
select is(current_setting('tc_review_test.moderation')::jsonb#>>'{review,publishedRevisionId}',
    'a5000000-0000-4000-8000-000000000011', 'Publication points to the selected submitted revision');
select is(current_setting('tc_review_test.moderation')::jsonb->>'version', '3', 'A moderation decision advances the review version');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000002', '2', 'return_for_edits',
    'a5000000-0000-4000-8000-000000000012', null)#>>'{review,state}', 'returned', 'The founder can return a pending review lacking consent');
select is(public.issue_tc_review_invitation('a5000000-0000-4000-8000-000000000002', '3', repeat('9', 64), 900)->>'outcome',
    'issued', 'Returning the review permits a fresh correction invitation');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000004', '2', 'withdraw',
    'a5000000-0000-4000-8000-000000000014', null)#>>'{review,state}', 'withdrawn', 'The founder can withdraw a published review');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000005', '2', 'record_consent_withdrawal',
    'a5000000-0000-4000-8000-000000000015', null)#>>'{review,state}', 'withdrawn', 'Recording withdrawal closes a published review immediately');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000006', '2', 'record_consent_withdrawal',
    'a5000000-0000-4000-8000-000000000016', null)#>>'{review,state}', 'withdrawn', 'Contributors may withdraw consent before publication');
select is(public.moderate_tc_review('a5000000-0000-4000-8000-000000000005', '3', 'publish',
    'a5000000-0000-4000-8000-000000000015', '{}')->>'outcome', 'conflict', 'Revoked consent cannot be republished through moderation');
reset role;

set local role anon;
select is((select item->>'feedback' from jsonb_array_elements(public.list_tc_public_reviews(null, null, null, 50)->'items') item
    where item->>'id' = 'a5000000-0000-4000-8000-000000000001'), 'Candid feedback for test 1',
    'Published text is available to visitors');
select is((select item->'evidence' from jsonb_array_elements(public.list_tc_public_reviews(null, null, null, 50)->'items') item
    where item->>'id' = 'a5000000-0000-4000-8000-000000000001'), '[]'::jsonb,
    'Legacy evidence is not exposed by a text-only publication');
select is((select count(*)::integer from jsonb_array_elements(public.list_tc_public_reviews(null, null, null, 50)->'items') item
    where item->>'id' in ('a5000000-0000-4000-8000-000000000004', 'a5000000-0000-4000-8000-000000000005')), 0,
    'Both kinds of withdrawal remove the corresponding public rows');
reset role;

set local role service_role;
select is(public.read_tc_review_evidence('a5000000-0000-4000-8000-000000000004',
    'a5000000-0000-4000-8000-000000000024')->>'outcome', 'unavailable', 'The same withdrawn evidence locator becomes unavailable');
select is(public.read_tc_review_evidence('a5000000-0000-4000-8000-000000000005',
    'a5000000-0000-4000-8000-000000000025')->>'outcome', 'unavailable', 'The same consent-revoked evidence locator becomes unavailable');
reset role;

select ok((select consented_at is not null and consent_revoked_at is null from academy.review_revisions
    where id = 'a5000000-0000-4000-8000-000000000014'), 'A founder withdrawal preserves the contributor’s consent record');
select ok((select consent_revoked_at is not null from academy.review_revisions
    where id = 'a5000000-0000-4000-8000-000000000015'), 'Consent withdrawal records the revocation on the selected revision');
select is((select count(*)::integer from academy.evidence_objects
    where revision_id in ('a5000000-0000-4000-8000-000000000014', 'a5000000-0000-4000-8000-000000000015')
        and state = 'purge_due' and original_key is not null and display_key is not null and approved_at is null
        and purge_after >= upload_grant_expires_at), 2,
    'Withdrawal queues cleanup after any outstanding upload grant without deleting private keys');
select is((select state from academy.evidence_objects where revision_id = 'a5000000-0000-4000-8000-000000000013'),
    'ready', 'An unrelated review’s evidence remains untouched');
select is((select body from academy.review_revisions where id = 'a5000000-0000-4000-8000-000000000012'),
    'Candid feedback for test 2', 'Returning a submission preserves the sealed feedback');
select is((select count(*)::integer from academy.admin_activity where target_kind = 'review'
    and action in ('review.published', 'review.returned', 'review.withdrawn', 'review.consent_withdrawal_recorded')
    and target_id::text like 'a5000000-0000-4000-8000-%'
    and actor_profile_id = '20000000-0000-4000-8000-000000000001' and related_id is not null), 5,
    'Moderation records only committed decisions with the founder and exact revision');
select ok(not exists (select 1 from academy.reviews where state = 'withdrawn' and published_revision_id is not null),
    'Withdrawn reviews hold no publication pointer');

select * from finish();
rollback;
