begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(22);

set local role anon;
select throws_ok($$select public.auto_publish_tc_text_review(null, null, null, null)$$,
    '42501', null, 'Anonymous callers cannot publish via the screening RPC');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$select public.auto_publish_tc_text_review(null, null, null, null)$$,
    '42501', null, 'The screening RPC is separate from founder moderation');
do $$
declare
    item record;
begin
    for item in select * from (values
        ('e4000000-0000-4000-8000-000000000001'::uuid, '1'),
        ('e4000000-0000-4000-8000-000000000002'::uuid, '2'),
        ('e4000000-0000-4000-8000-000000000003'::uuid, '3'),
        ('e4000000-0000-4000-8000-000000000004'::uuid, '4')
    ) as reviews(id, digit) loop
        perform public.register_tc_review_eligibility(item.id, 'personal_guidance', null, null);
        perform public.issue_tc_review_invitation(item.id, '1', repeat(item.digit, 64), 3600);
    end loop;
end;
$$;
reset role;

set local role service_role;
select is(public.auto_publish_tc_text_review(repeat('1', 64), now(), 'notice-v1', 'screen-v1'),
    false, 'An unconsumed invitation cannot publish');
do $$
declare
    evidence_id uuid := 'e4000000-0000-4000-8000-000000000013';
    verification jsonb;
begin
    perform public.reserve_tc_review_evidence(repeat('3', 64), evidence_id, 'image/png', 400, 2000, 2, 900);
    verification := public.claim_tc_review_evidence(repeat('3', 64), evidence_id);
    perform public.finish_tc_review_evidence(repeat('3', 64), evidence_id,
        (verification->>'verificationId')::uuid, 'ready', 400);

    perform set_config('tc_auto_test.candid', public.submit_tc_review(repeat('1', 64), 'Synthetic candid reviewer',
        'The examples were clear. I wanted more time for practice.', true, 'notice-v1', 'notice-v1', '{}')->>'submittedAt', true);
    perform set_config('tc_auto_test.declined', public.submit_tc_review(repeat('2', 64), 'Synthetic private reviewer',
        'Private feedback.', false, 'notice-v1', 'notice-v1', '{}')->>'submittedAt', true);
    perform set_config('tc_auto_test.with_image', public.submit_tc_review(repeat('3', 64), 'Synthetic image reviewer',
        'Feedback with evidence.', true, 'notice-v1', 'notice-v1', array[evidence_id])->>'submittedAt', true);
    perform set_config('tc_auto_test.returned', public.submit_tc_review(repeat('4', 64), 'Synthetic revision reviewer',
        'The content was useful.', true, 'notice-v1', 'notice-v1', '{}')->>'submittedAt', true);
end;
$$;
select ok(current_setting('tc_auto_test.candid') <> '' and current_setting('tc_auto_test.declined') <> ''
    and current_setting('tc_auto_test.with_image') <> '' and current_setting('tc_auto_test.returned') <> '',
    'The contributor workflow durably submits each fixture');
select is(public.auto_publish_tc_text_review(repeat('9', 64), current_setting('tc_auto_test.candid')::timestamptz, 'notice-v1', 'screen-v1'),
    false, 'An unrelated invitation proof is rejected');
select is(public.auto_publish_tc_text_review(repeat('1', 64), current_setting('tc_auto_test.candid')::timestamptz + interval '1 microsecond',
    'notice-v1', 'screen-v1'), false, 'The exact persisted submission instant is required');
select is(public.auto_publish_tc_text_review(repeat('1', 64), current_setting('tc_auto_test.candid')::timestamptz, 'notice-v2', 'screen-v1'),
    false, 'Consent against a different notice cannot be used');
select is(public.auto_publish_tc_text_review(repeat('1', 64), current_setting('tc_auto_test.candid')::timestamptz, 'notice-v1', null),
    false, 'A screening policy version is required');
select is(public.auto_publish_tc_text_review(repeat('2', 64), current_setting('tc_auto_test.declined')::timestamptz, 'notice-v1', 'screen-v1'),
    false, 'Declined consent always stays private');
select is(public.auto_publish_tc_text_review(repeat('3', 64), current_setting('tc_auto_test.with_image')::timestamptz, 'notice-v1', 'screen-v1'),
    false, 'Database checks keep attached evidence in the founder queue');
reset role;

set local role authenticated;
do $$
declare
    review_id uuid := 'e4000000-0000-4000-8000-000000000004';
    document jsonb := public.read_tc_admin_review(review_id);
begin
    perform set_config('tc_auto_test.return_decision', public.moderate_tc_review(review_id, document->>'version', 'return_for_edits',
        (document#>>'{review,latestSubmission,id}')::uuid, null)::text, true);
    perform set_config('tc_auto_test.initial', public.read_tc_admin_review('e4000000-0000-4000-8000-000000000001')::text, true);
end;
$$;
select is(current_setting('tc_auto_test.return_decision')::jsonb#>>'{review,state}', 'returned', 'The founder can return a screened candidate before publication');
reset role;

set local role service_role;
select is(public.auto_publish_tc_text_review(repeat('4', 64), current_setting('tc_auto_test.returned')::timestamptz, 'notice-v1', 'screen-v1'),
    false, 'Screening cannot override a founder decision');
select is(public.auto_publish_tc_text_review(repeat('1', 64), current_setting('tc_auto_test.candid')::timestamptz, 'notice-v1', 'screen-v1'),
    true, 'A verified and consented text-only candid review can be published automatically');
select is(public.auto_publish_tc_text_review(repeat('1', 64), current_setting('tc_auto_test.candid')::timestamptz, 'notice-v1', 'screen-v1'),
    false, 'Duplicate publication does not change the record');
reset role;

select is((select auto_approval_policy_version from academy.review_revisions
    where review_id = 'e4000000-0000-4000-8000-000000000001'), 'screen-v1', 'The exact revision keeps its screening policy version');
select is((select count(*) from academy.admin_activity where action = 'review.auto_published' and actor_kind = 'system'
    and actor_profile_id is null and target_id = 'e4000000-0000-4000-8000-000000000001' and related_id is not null),
    1::bigint, 'The system publication is audited once');
select is((select state from academy.reviews where id = 'e4000000-0000-4000-8000-000000000003'), 'pending',
    'The evidence review remains in the founder queue');

set local role anon;
select is((select item->>'feedback' from jsonb_array_elements(public.list_tc_public_reviews(null, null, null, 50)->'items') item
    where item->>'id' = 'e4000000-0000-4000-8000-000000000001'), 'The examples were clear. I wanted more time for practice.',
    'Public readers see the sealed candid text through the existing projection');
select is((select item->'evidence' from jsonb_array_elements(public.list_tc_public_reviews(null, null, null, 50)->'items') item
    where item->>'id' = 'e4000000-0000-4000-8000-000000000001'), '[]'::jsonb, 'Automatic publication exposes no evidence');
reset role;

set local role authenticated;
select is(public.moderate_tc_review('e4000000-0000-4000-8000-000000000001', current_setting('tc_auto_test.initial')::jsonb->>'version',
    'return_for_edits', (current_setting('tc_auto_test.initial')::jsonb#>>'{review,latestSubmission,id}')::uuid, null)->>'outcome',
    'stale', 'Automatic publication advances the existing founder version');
select is(public.moderate_tc_review('e4000000-0000-4000-8000-000000000001',
    public.read_tc_admin_review('e4000000-0000-4000-8000-000000000001')->>'version', 'record_consent_withdrawal',
    (current_setting('tc_auto_test.initial')::jsonb#>>'{review,latestSubmission,id}')::uuid, null)#>>'{review,state}',
    'withdrawn', 'The founder can close the publication and record revoked consent');
reset role;

set local role service_role;
select is(public.auto_publish_tc_text_review(repeat('1', 64), current_setting('tc_auto_test.candid')::timestamptz, 'notice-v1', 'screen-v1'),
    false, 'A withdrawn auto-approved review cannot be republished');
reset role;

select * from finish();
rollback;
