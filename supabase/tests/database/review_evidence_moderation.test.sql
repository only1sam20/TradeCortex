begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(17);

set local role anon;
select throws_ok($$select public.read_tc_admin_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000011')$$, '42501', null, 'Anonymous callers cannot preview private evidence');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$ begin
    perform public.register_tc_review_eligibility('e2000000-0000-4000-8000-000000000001', 'personal_guidance', null, null);
    perform public.issue_tc_review_invitation('e2000000-0000-4000-8000-000000000001', '1', repeat('a',64),3600);
end $$;
reset role;

set local role service_role;
do $$
declare
    id uuid;
    claim jsonb;
begin
    foreach id in array array['e2000000-0000-4000-8000-000000000011','e2000000-0000-4000-8000-000000000012']::uuid[] loop
        perform public.reserve_tc_review_evidence(repeat('a',64),id,'image/png',400,2000,2,900);
        claim := public.claim_tc_review_evidence(repeat('a',64),id);
        perform public.finish_tc_review_evidence(repeat('a',64),id,(claim->>'verificationId')::uuid,'ready',400);
    end loop;
end $$;
select is(public.submit_tc_review(repeat('a',64),'Synthetic contributor','Sample consented review',true,'v1','v1',
    '{e2000000-0000-4000-8000-000000000011,e2000000-0000-4000-8000-000000000012}')->>'outcome',
    'submitted','The scoped contributor submitted both verified images');
select is(public.read_tc_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000011')->>'outcome','unavailable','Pending images have no public delivery');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.read_tc_admin_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000011')$$, '42501', null, 'Founder preview requires AAL2');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.read_tc_admin_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000011')$$, '42501', null, 'An AAL2 learner cannot preview founder evidence');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
do $$ begin
    perform set_config('tc_evidence_test.pending',public.read_tc_admin_review('e2000000-0000-4000-8000-000000000001')::text,true);
end $$;
select is(jsonb_array_length(current_setting('tc_evidence_test.pending')::jsonb#>'{review,latestSubmission,evidence}'),2,
    'The founder receives both verified attachments');
select is(current_setting('tc_evidence_test.pending')::jsonb#>>'{review,latestSubmission,evidence,0,previewPath}',
    '/api/v1/admin/reviews/e2000000-0000-4000-8000-000000000001/evidence/e2000000-0000-4000-8000-000000000011',
    'The workspace exposes the private preview route');
select ok((current_setting('tc_evidence_test.pending')::jsonb#>'{review,latestSubmission,evidence,0}')
    - array['id','previewPath','approved'] = '{}'::jsonb,'The review document omits Storage locators');
select is(public.read_tc_admin_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000011')->>'mediaType','image/png','The binary server can resolve the validated derivative');
select is(public.read_tc_admin_review_evidence('e2000000-0000-4000-8000-000000000002',
    'e2000000-0000-4000-8000-000000000011')->>'outcome','unavailable','The exact review must own the attachment');
select is(public.moderate_tc_review('e2000000-0000-4000-8000-000000000001',
    current_setting('tc_evidence_test.pending')::jsonb->>'version','publish',
    (current_setting('tc_evidence_test.pending')::jsonb#>>'{review,latestSubmission,id}')::uuid,
    '{e2000000-0000-4000-8000-000000000013}')->>'outcome','evidence_not_ready','An unrelated file cannot be approved');
select is(public.moderate_tc_review('e2000000-0000-4000-8000-000000000001',
    current_setting('tc_evidence_test.pending')::jsonb->>'version','publish',
    (current_setting('tc_evidence_test.pending')::jsonb#>>'{review,latestSubmission,id}')::uuid,
    '{e2000000-0000-4000-8000-000000000011,e2000000-0000-4000-8000-000000000011}')->>'outcome',
    'evidence_not_ready','An approval cannot repeat an identifier');
do $$ begin
    perform set_config('tc_evidence_test.published',public.moderate_tc_review('e2000000-0000-4000-8000-000000000001',
        current_setting('tc_evidence_test.pending')::jsonb->>'version','publish',
        (current_setting('tc_evidence_test.pending')::jsonb#>>'{review,latestSubmission,id}')::uuid,
        '{e2000000-0000-4000-8000-000000000011}')::text,true);
end $$;
select is(current_setting('tc_evidence_test.published')::jsonb#>>'{review,state}','published',
    'The founder publishes the review and selects one verified image');
reset role;

set local role service_role;
select is(public.read_tc_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000011')->>'outcome','ok','The selected derivative becomes public');
select is(public.read_tc_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000012')->>'outcome','unavailable','The unselected image remains private');
reset role;

set local role authenticated;
select is(public.moderate_tc_review('e2000000-0000-4000-8000-000000000001',
    current_setting('tc_evidence_test.published')::jsonb->>'version','record_consent_withdrawal',
    (current_setting('tc_evidence_test.published')::jsonb#>>'{review,latestSubmission,id}')::uuid,null)#>>'{review,state}',
    'withdrawn','Recording withdrawn consent closes the publication');
select is(public.read_tc_admin_review_evidence('e2000000-0000-4000-8000-000000000001',
    'e2000000-0000-4000-8000-000000000011')->>'outcome','unavailable','The private preview stops serving evidence queued for deletion');
reset role;

select * from finish();
rollback;
