begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(31);

insert into academy.enquiries (id, name, email, message, state) values
    ('a0800000-0000-4000-8000-000000000001', 'Synthetic admission', 'approval-enquiry@example.test', 'Eligible local fixture', 'reviewed'),
    ('a0800000-0000-4000-8000-000000000002', 'Synthetic closed admission', 'approval-closed@example.test', 'Closed local fixture', 'closed');

set local role anon;
select throws_ok($$select public.list_tc27_enrolments('TC27',null,1,null,null)$$,
    '42501', null, 'Anonymous role cannot list admissions');
reset role;

set local role service_role;
select throws_ok($$select public.list_tc27_enrolments('TC27',null,1,null,null)$$,
    '42501', null, 'Service role has no founder roster RPC grant');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.approve_tc27_enrolment('TC27',null,'Synthetic learner','approval-new@example.test',repeat('1',64),'0102','test-key',3600)$$,
    '42501', null, 'Learner with AAL2 cannot approve an enrolment');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.list_tc27_enrolments('TC27',null,1,null,null)$$,
    '42501', null, 'Founder with AAL1 cannot access the roster');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$select * from academy.delivery_outbox$$,
    '42501', null, 'Verified founder still has no direct delivery table access');

select is(public.approve_tc27_enrolment('UNKNOWN',null,'Synthetic learner','approval-new@example.test',repeat('1',64),'0102','test-key',3600) ->> 'outcome',
    'missing', 'An unknown cohort is unavailable');
select is(public.approve_tc27_enrolment('TC27','a0800000-0000-4000-8000-000000000002',null,null,repeat('1',64),'0102','test-key',3600) ->> 'outcome',
    'conflict', 'Approval does not reopen an unlinked closed enquiry');
select is(public.approve_tc27_enrolment('TC27',null,'Synthetic learner','approval-new@example.test','not-a-digest','0102','test-key',3600) ->> 'outcome',
    'invalid', 'Malformed invitation input fails validation before writing');

do $$
declare
    result jsonb;
begin
    result := public.approve_tc27_enrolment('TC27','a0800000-0000-4000-8000-000000000001',null,null,repeat('1',64),'0102','test-key',3600);
    perform set_config('tc_test_admission.created', result::text, true);
end;
$$;
select is(current_setting('tc_test_admission.created')::jsonb ->> 'outcome', 'created', 'Enquiry approval creates one invited enrolment');
select is(current_setting('tc_test_admission.created')::jsonb #>> '{entry,invitation,state}', 'queued', 'Initial delivery is queued');
select is(current_setting('tc_test_admission.created')::jsonb #>> '{entry,email}', 'approval-enquiry@example.test', 'The applicant address comes from the source enquiry');
select ok(not ((current_setting('tc_test_admission.created')::jsonb #> '{entry,invitation}') ? 'ciphertext'),
    'Admission output omits mail ciphertext');
select matches(current_setting('tc_test_admission.created')::jsonb #>> '{entry,version}', '^[0-9a-f]{64}$', 'Detail uses an opaque 64-character version');
select matches(current_setting('tc_test_admission.created')::jsonb #>> '{entry,cursorCreatedAt}', '\.[0-9]{6}Z$', 'Roster date uses microsecond UTC precision');

select is(public.approve_tc27_enrolment('TC27','a0800000-0000-4000-8000-000000000001',null,null,repeat('2',64),'0304','test-key',3600) #>> '{entry,id}',
    current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}', 'Repeated enquiry approval reuses the admission');
select is(public.approve_tc27_enrolment('TC27',null,'Other synthetic name','  APPROVAL-ENQUIRY@example.test  ',repeat('3',64),'0506','test-key',3600) ->> 'outcome',
    'existing', 'Direct approval canonicalizes email and reuses the cohort enrolment');
select is(public.approve_tc27_enrolment('TEST28','a0800000-0000-4000-8000-000000000001',null,null,repeat('3',64),'0506','test-key',3600) ->> 'outcome',
    'conflict', 'An existing enquiry link cannot silently change cohorts');

select is(public.read_tc27_enrolment((current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid),
    current_setting('tc_test_admission.created')::jsonb -> 'entry', 'Read gives the persisted founder detail and unchanged version');
select is(jsonb_array_length(public.list_tc27_enrolments('TC27', 'invited', 1, null, null)), 1, 'Roster honors the requested page size');
select ok(coalesce((public.list_tc27_enrolments('TC27', 'invited', 1,
        (current_setting('tc_test_admission.created')::jsonb #>> '{entry,cursorCreatedAt}')::timestamptz,
        (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid) #>> '{0,id}')
    <> (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}'), false),
    'Roster pagination uses the stable creation time and ID pair');

reset role;
select is((select count(*) from academy.student_invitations
    where enrolment_id = (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid),
    1::bigint, 'Repeated approvals created one invitation generation');
select results_eq($$select enquiry.state, enquiry.enrolment_id from academy.enquiries as enquiry
    where enquiry.id = 'a0800000-0000-4000-8000-000000000001'$$,
    $$select 'linked'::text, (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid$$,
    'Source enquiry links to the persisted cohort enrolment');

update academy.delivery_outbox set state = 'uncertain', first_attempt_at = now() - interval '20 minutes', attempts = 1
where invitation_id in (select id from academy.student_invitations
    where enrolment_id = (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid);

set local role authenticated;
select is(public.recover_tc27_invitation((current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid,
    current_setting('tc_test_admission.created')::jsonb #>> '{entry,version}', 'retry_delivery', null,null,null,null) ->> 'outcome',
    'stale', 'An intervening mail settlement invalidates the previous version');

do $$
declare
    enrolment_id uuid := (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid;
    result jsonb;
begin
    result := public.recover_tc27_invitation(enrolment_id, public.read_tc27_enrolment(enrolment_id) ->> 'version',
        'retry_delivery', null,null,null,null);
    perform set_config('tc_test_admission.retried', result::text, true);
end;
$$;
select is(current_setting('tc_test_admission.retried')::jsonb #>> '{entry,invitation,generation}', '1', 'Retry retains the old invitation generation');
select is(current_setting('tc_test_admission.retried')::jsonb #>> '{entry,invitation,state}', 'queued', 'Retry queues delivery again');
reset role;
select is((select encode(delivery.ciphertext,'hex') from academy.delivery_outbox as delivery
    join academy.student_invitations as invite on invite.id = delivery.invitation_id
    where invite.enrolment_id = (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid),
    '0102', 'Retry preserves the original ciphertext');

update academy.delivery_outbox set state = 'failed', first_attempt_at = now() - interval '24 hours'
where invitation_id in (select id from academy.student_invitations
    where enrolment_id = (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid);

set local role authenticated;
do $$
declare
    enrolment_id uuid := (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid;
    version text := public.read_tc27_enrolment(enrolment_id) ->> 'version';
begin
    perform set_config('tc_test_admission.old_retry', public.recover_tc27_invitation(enrolment_id,
        version, 'retry_delivery', null,null,null,null)::text, true);
    perform set_config('tc_test_admission.replaced', public.recover_tc27_invitation(enrolment_id,
        version, 'replace', repeat('4',64),'0708','test-key',3600)::text, true);
end;
$$;
select is(current_setting('tc_test_admission.old_retry')::jsonb ->> 'outcome',
    'invitation_replacement_required', 'Provider retry window requires a replacement');
select is(current_setting('tc_test_admission.replaced')::jsonb #>> '{entry,invitation,generation}', '2', 'Replacement issues the next generation');
select is(current_setting('tc_test_admission.replaced')::jsonb #>> '{entry,invitation,state}', 'queued', 'Replacement queues the new delivery');

reset role;
select is((select count(*) from academy.student_invitations as invite
    join academy.delivery_outbox as delivery on delivery.invitation_id = invite.id
    where invite.enrolment_id = (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid
        and invite.generation = 1 and invite.superseded_at is not null and delivery.state = 'cancelled' and delivery.ciphertext is null),
    1::bigint, 'Replacement supersedes and purges the old queued material');
select is((select count(*) from academy.admin_activity as activity
    where activity.actor_profile_id = '20000000-0000-4000-8000-000000000001'
      and ((activity.target_id = (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid and activity.action = 'enrolment.approved')
           or (activity.target_id = 'a0800000-0000-4000-8000-000000000001' and activity.action = 'enquiry.linked')
           or (activity.action in ('invitation.delivery_retried', 'invitation.replaced') and activity.target_id in (
               select invite.id from academy.student_invitations as invite
               where invite.enrolment_id = (current_setting('tc_test_admission.created')::jsonb #>> '{entry,id}')::uuid)))),
    4::bigint, 'Audit contains one record per actual admission and invitation transition');

select * from finish();
rollback;
