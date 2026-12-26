begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(45);

insert into academy.content_entries (id, kind, slug) values
    ('a4000000-0000-4000-8000-000000000001', 'mentorship', 'intake-test-mentorship'),
    ('a4000000-0000-4000-8000-000000000002', 'guide', 'intake-test-guide');

set local role anon;
select throws_ok($$select public.list_tc_admin_reviews(null, null, null, 10)$$,
    '42501', null, 'Anonymous readers cannot list reviews');
select throws_ok($$select public.read_tc_review_form(repeat('a', 64))$$,
    '42501', null, 'Anonymous readers cannot call the service-only capability check directly');
reset role;

set local role service_role;
select throws_ok($$select public.read_tc_admin_review('a4000000-0000-4000-8000-000000000011')$$,
    '42501', null, 'The contributor service does not have a founder read grant');
select throws_ok($$select token_digest from academy.review_invitations$$,
    '42501', null, 'The contributor service has no direct access to invitation digests');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000011',
    'personal_guidance', null, null)$$, '42501', null, 'An AAL2 learner cannot register review eligibility');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000011',
    '1', repeat('a', 64), 900)$$, '42501', null, 'A founder without AAL2 cannot issue an invitation');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$select public.submit_tc_review(repeat('a', 64),'Name','Review',true,'v1','v1','{}')$$,
    '42501', null, 'A founder session does not directly bypass the contributor service');
select is(public.read_tc_admin_review('a4000000-0000-4000-8000-000000000011')->>'outcome',
    'missing', 'An unknown review has the missing outcome');
select is(public.list_tc_admin_reviews('unsupported', null, null, 10)->>'outcome',
    'invalid', 'The queue rejects an unsupported state');
select is(public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000011', 'prior_mentorship',
    'a4000000-0000-4000-8000-000000000002', null)->>'outcome', 'missing', 'A guide cannot be linked as a mentorship');
select is(public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000011', 'personal_guidance',
    null, 'a4000000-0000-4000-8000-000000000099')->>'outcome', 'missing', 'An unknown enrolment cannot verify eligibility');
select is(public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000011', 'unsupported',
    null, null)->>'outcome', 'invalid', 'An unsupported relationship cannot verify eligibility');

do $$
begin
    perform set_config('tc_review_test.registered', public.register_tc_review_eligibility(
        'a4000000-0000-4000-8000-000000000011', 'prior_mentorship', 'a4000000-0000-4000-8000-000000000001', null)::text, true);
    perform public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000012', 'personal_guidance', null, null);
    perform public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000013', 'personal_guidance', null, null);
end;
$$;
select is(current_setting('tc_review_test.registered')::jsonb->>'outcome', 'created',
    'The founder registers a verified relationship');
select is(current_setting('tc_review_test.registered')::jsonb#>'{review,eligibility}',
    '{"relationshipKind":"prior_mentorship","mentorshipEntryId":"a4000000-0000-4000-8000-000000000001"}'::jsonb,
    'The eligibility DTO retains only the supplied optional reference');
select is(public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000011', 'prior_mentorship',
    'a4000000-0000-4000-8000-000000000001', null)->>'outcome', 'reused',
    'Reusing the same review UUID and relationship is idempotent');
select is(public.register_tc_review_eligibility('a4000000-0000-4000-8000-000000000011', 'personal_guidance',
    null, null)->>'outcome', 'conflict', 'The same review UUID cannot be rebound to a different relationship');
select is(jsonb_array_length(public.list_tc_admin_reviews('invited', null, null, 2)->'items'), 2,
    'The queue returns the requested page size');
do $$
begin
    perform set_config('tc_review_test.next_cursor',
        (public.list_tc_admin_reviews('invited', null, null, 2)->'nextPosition')::text, true);
end;
$$;
select is(jsonb_array_length(public.list_tc_admin_reviews('invited',
    (current_setting('tc_review_test.next_cursor')::jsonb->>0)::timestamptz,
    (current_setting('tc_review_test.next_cursor')::jsonb->>1)::uuid, 2)->'items'), 1,
    'The queue cursor advances across the tied registration timestamps');

select is(public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000011', '1', repeat('a', 64), 899)->>'outcome',
    'invalid', 'The issuer enforces the configured lifetime lower bound');
do $$
begin
    perform set_config('tc_review_test.first_issue', public.issue_tc_review_invitation(
        'a4000000-0000-4000-8000-000000000011', '1', repeat('a', 64), 900)::text, true);
    perform public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000012', '1', repeat('b', 64), 900);
    perform public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000013', '1', repeat('c', 64), 900);
end;
$$;
select is(current_setting('tc_review_test.first_issue')::jsonb->>'outcome', 'issued', 'A current ETag issues an invitation');
select is(current_setting('tc_review_test.first_issue')::jsonb->>'version', '2', 'Issuing an invitation advances the review ETag');
select is(public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000011', '1', repeat('d', 64), 900)->>'outcome',
    'stale', 'A stale ETag cannot replace an invitation');
select is(public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000012', '2', repeat('a', 64), 900)->>'outcome',
    'conflict', 'A duplicated capability cannot replace another review invitation');
select is(public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000011', '2', repeat('d', 64), 900)->>'outcome',
    'issued', 'Replacing an invitation issues a new generation');
reset role;

update academy.review_invitations set issued_at = statement_timestamp() - interval '2 hours',
    expires_at = statement_timestamp() - interval '1 hour'
where token_digest = decode(repeat('c', 64), 'hex');

set local role service_role;
select is(public.read_tc_review_form(repeat('a', 64))->>'outcome', 'unavailable',
    'A superseded invitation cannot open its form');
select is(public.read_tc_review_form(repeat('c', 64))->>'outcome', 'unavailable',
    'An expired invitation cannot open its form');
select is(public.read_tc_review_form('not-a-digest')->>'outcome', 'unavailable',
    'A malformed digest receives the same unavailable response');
select is(public.read_tc_review_form(repeat('b', 64))->>'outcome', 'ok',
    'A failed replacement leaves the other invitation usable');
select ok(public.read_tc_review_form(repeat('d', 64)) ? 'expiresAt'
    and public.read_tc_review_form(repeat('d', 64))->'evidence' = '[]'::jsonb
    and public.read_tc_review_form(repeat('d', 64)) - array['outcome','expiresAt','evidence'] = '{}'::jsonb,
    'A current form exposes only its expiration, attachment states and outcome');
select is(public.submit_tc_review(repeat('d',64), 'Synthetic name', 'Synthetic feedback', true, 'v1', 'v2', '{}')->>'outcome',
    'consent_notice_changed', 'A stale notice cannot seal consent');
select is(public.submit_tc_review(repeat('d',64), 'Synthetic name', 'Synthetic feedback', true, 'v1', 'v1',
    '{a4000000-0000-4000-8000-000000000091}'::uuid[])->>'outcome',
    'evidence_not_ready', 'A text-only submission cannot attach an unverified object');
select is(public.submit_tc_review(repeat('d',64), 'Synthetic name', '   ', true, 'v1', 'v1', '{}')->>'outcome',
    'invalid', 'Blank feedback does not consume an invitation');
select is(public.submit_tc_review(repeat('d',64), 'Synthetic name', 'Synthetic feedback', true, 'v1', 'v1', '{}')->>'outcome',
    'submitted', 'The current invitation seals a valid text submission');
select is(public.submit_tc_review(repeat('d',64), 'Different name', 'Different feedback', true, 'v1', 'v1', '{}')->>'outcome',
    'unavailable', 'Reusing a consumed invitation cannot overwrite a submission');
select is(public.read_tc_review_form(repeat('b', 64))->>'outcome', 'ok', 'A submission cannot consume another invited form');
select is(public.submit_tc_review(repeat('b',64), 'Private name', 'Private feedback', false, 'v1', 'v1', '{}')->>'outcome',
    'submitted', 'A contributor can decline publication and submit private feedback');
select is(public.take_tc_account_attempt('review_prepare', repeat('e', 64), repeat('f', 64)), 0,
    'The service can rate-limit review preparation');
select is(public.take_tc_account_attempt('review_submit', repeat('e', 64), repeat('f', 64)), 0,
    'Review submission uses its own rate-limit bucket');
reset role;

set local role authenticated;
select is(public.read_tc_admin_review('a4000000-0000-4000-8000-000000000011')#>>'{review,latestSubmission,feedback}',
    'Synthetic feedback', 'The founder reads the original committed feedback');
select is(public.read_tc_admin_review('a4000000-0000-4000-8000-000000000011')#>>'{review,state}',
    'pending', 'A submitted review waits for moderation');
select is(public.read_tc_admin_review('a4000000-0000-4000-8000-000000000012')#>'{review,latestSubmission,consentedAt}',
    'null'::jsonb, 'A private submission records no publication consent');
select is(public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000011', '4', repeat('e',64), 900)->>'outcome',
    'conflict', 'A pending review must be returned before issuing a replacement');
reset role;

select is((select submission_notice_version from academy.review_revisions
    where review_id = 'a4000000-0000-4000-8000-000000000012'), 'v1',
    'Declining consent still retains the shown notice version in the internal record');
update academy.reviews set state = 'returned' where id = 'a4000000-0000-4000-8000-000000000011';

set local role authenticated;
do $$
declare
    current_version text;
begin
    select public.read_tc_admin_review('a4000000-0000-4000-8000-000000000011')->>'version' into current_version;
    perform public.issue_tc_review_invitation('a4000000-0000-4000-8000-000000000011', current_version, repeat('e',64), 900);
end;
$$;
reset role;
set local role service_role;
select is(public.submit_tc_review(repeat('e',64), 'Corrected name', 'Corrected feedback', true, 'v2', 'v2', '{}')->>'outcome',
    'submitted', 'A returned review accepts a correction on a fresh invitation');
reset role;

select is((select array_agg(body order by revision_no) from academy.review_revisions
    where review_id = 'a4000000-0000-4000-8000-000000000011'), array['Synthetic feedback','Corrected feedback']::text[],
    'A corrected revision preserves the original sealed review');

select * from finish();
rollback;
