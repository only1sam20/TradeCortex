begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(28);

set local role anon;
select throws_ok($$select public.reserve_tc_review_evidence(repeat('a',64),
    'e1000000-0000-4000-8000-000000000011','image/png',500,2000,2,900)$$,
    '42501', null, 'Anonymous direct access cannot issue an evidence reservation');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.register_tc_review_eligibility('e1000000-0000-4000-8000-000000000001',
    'personal_guidance',null,null)->>'outcome','created','The founder creates the first eligible review');
select is(public.register_tc_review_eligibility('e1000000-0000-4000-8000-000000000002',
    'personal_guidance',null,null)->>'outcome','created','A second contributor has a distinct review');
select is(public.issue_tc_review_invitation('e1000000-0000-4000-8000-000000000001','1',repeat('a',64),3600)->>'outcome',
    'issued','The founder issues an invitation for the first review');
select is(public.issue_tc_review_invitation('e1000000-0000-4000-8000-000000000002','1',repeat('b',64),3600)->>'outcome',
    'issued','The other contributor receives a different invitation');
reset role;

set local role service_role;
select is(public.reserve_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011',
    'image/svg+xml',500,2000,2,900)->>'outcome','invalid','A non-raster media claim is rejected');
select is(public.reserve_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011',
    'image/png',2001,2000,2,900)->>'outcome','invalid','An oversized claim is rejected');
do $$ begin
    perform set_config('tc_review_test.first_reservation',public.reserve_tc_review_evidence(repeat('a',64),
        'e1000000-0000-4000-8000-000000000011','image/png',500,2000,2,900)::text,true);
end $$;
select is(current_setting('tc_review_test.first_reservation')::jsonb->>'outcome','reserved',
    'The scoped contributor reserves one private original');
select is(public.reserve_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011',
    'image/png',500,2000,2,900),current_setting('tc_review_test.first_reservation')::jsonb,
    'A repeated reservation of the same ID and metadata is stable');
select is(public.reserve_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011',
    'image/png',501,2000,2,900)->>'outcome','conflict','A reservation cannot change its metadata');
select is(public.reserve_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000012',
    'image/jpeg',600,2000,1,900)->>'outcome','limit_reached','The scoped reservation enforces the file count');
select is(public.read_tc_review_form(repeat('b',64))->'evidence','[]'::jsonb,
    'The second invitation cannot see the first draft attachment');
select is(public.claim_tc_review_evidence(repeat('b',64),'e1000000-0000-4000-8000-000000000011')->>'outcome','missing',
    'A different invitation cannot claim a known attachment');
select is(public.discard_tc_review_evidence(repeat('b',64),'e1000000-0000-4000-8000-000000000011')->>'outcome','missing',
    'A different invitation cannot discard a known attachment');
select is(public.record_tc_review_evidence_grant(repeat('a',64),'e1000000-0000-4000-8000-000000000011',
    statement_timestamp()+interval '2 hours')->>'outcome','recorded','Cleanup respects the provider grant deadline');
do $$ begin
    perform set_config('tc_review_test.verification',public.claim_tc_review_evidence(repeat('a',64),
        'e1000000-0000-4000-8000-000000000011')::text,true);
end $$;
select is(current_setting('tc_review_test.verification')::jsonb->>'outcome','verifying','An active reservation permits verification');
select is(public.claim_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011')->>'outcome','conflict',
    'Concurrent verification cannot take the active lease');
select is(public.finish_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011',
    (current_setting('tc_review_test.verification')::jsonb->>'verificationId')::uuid,'ready',501)->>'outcome','conflict',
    'Verification cannot accept a different actual size');
select is(public.finish_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011',
    (current_setting('tc_review_test.verification')::jsonb->>'verificationId')::uuid,'ready',500)->>'outcome','ready',
    'The exact leased image becomes ready');
select is(public.claim_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000011')->>'outcome','ready',
    'A repeated verification returns the existing ready state');
select is(public.reserve_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000012',
    'image/jpeg',600,2000,2,900)->>'outcome','reserved','A different file can be reserved in the same draft');
select is(public.submit_tc_review(repeat('a',64),'Synthetic reviewer','Fictional feedback',true,'v1','v1',
    '{e1000000-0000-4000-8000-000000000012}')->>'outcome','evidence_not_ready','An unverified file cannot be selected');
select is(public.reserve_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000013',
    'image/webp',300,2000,3,900)->>'outcome','reserved','A third reservation can be created for a discard test');
select is(public.discard_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000013')->>'outcome','discarded',
    'The contributor can discard an attachment before submitting');
select is(public.discard_tc_review_evidence(repeat('a',64),'e1000000-0000-4000-8000-000000000013')->>'outcome','discarded',
    'Discarding the same attachment again is safe');
select is(public.submit_tc_review(repeat('a',64),'Synthetic reviewer','Fictional feedback',true,'v1','v1',
    '{e1000000-0000-4000-8000-000000000011}')->>'outcome','submitted','Submission accepts exactly the selected ready file');
reset role;

select is((select state from academy.evidence_objects where id='e1000000-0000-4000-8000-000000000012'),
    'purge_due','Unselected attachments are marked for cleanup');
select is((select state from academy.evidence_objects where id='e1000000-0000-4000-8000-000000000011'),
    'ready','The chosen attachment stays on the sealed revision');

select * from finish();
rollback;
