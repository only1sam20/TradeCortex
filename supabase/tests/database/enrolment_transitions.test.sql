begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(30);

\set cohort '30000000-0000-4000-8000-000000000001'
\set founder '20000000-0000-4000-8000-000000000001'
\set profile '20000000-0000-4000-8000-000000000002'
\set learner '40000000-0000-4000-8000-000000000001'
\set invited_learner '40000000-0000-4000-8000-000000000002'
\set paused_learner '40000000-0000-4000-8000-000000000003'
\set current_group '68000000-0000-4000-8000-000000000001'
\set retired_group '68000000-0000-4000-8000-000000000002'
\set lesson '50000000-0000-4000-8000-000000000001'

insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref, retired_at) values
    (:'current_group', :'cohort', '990000068001', null),
    (:'retired_group', :'cohort', '990000068002', now());
insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state) values
    (:'learner', :'current_group', :'cohort', 'approved'),
    (:'learner', :'retired_group', :'cohort', 'approved');
insert into academy.lesson_replays (lesson_id, cohort_id, class_group_id, message_id, post_url) values
    (:'lesson', :'cohort', :'current_group', 11, 'https://t.me/c/990000068001/11');
update academy.enrolments
set replay_state = 'time_limited', replay_from = now() - interval '1 day', replay_until = now() + interval '1 day'
where id = :'learner';
insert into academy.lifetime_entitlements (profile_id, community_code, eligible_at, granted_by, invite_issued_at)
values (:'profile', 'mentees_general', now() - interval '1 day', :'founder', now());
update auth.users set email_confirmed_at = null where id = '10000000-0000-4000-8000-000000000004';

set local role anon;
select throws_ok($$select public.update_tc27_enrolment_state(null, null, 'paused')$$,
    '42501', null, 'Anonymous callers cannot change an enrolment');
reset role;
set local role service_role;
select throws_ok($$select public.update_tc27_enrolment_state(null, null, 'paused')$$,
    '42501', null, 'The ordinary service role cannot change an enrolment');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.update_tc27_enrolment_state(null, null, 'paused')$$,
    '42501', null, 'A student still cannot change an enrolment with AAL2');
select is(public.open_tc_student_replay(:'lesson')->>'outcome', 'available',
    'The active, approved learner initially retains the published replay');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select public.update_tc27_enrolment_state(null, null, 'paused')$$,
    '42501', null, 'A founder must verify AAL2 before changing an enrolment');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select public.read_tc27_enrolment(:'learner')->>'version' as initial_version,
    public.read_tc27_enrolment(:'invited_learner')->>'version' as invited_version,
    public.read_tc27_enrolment(:'paused_learner')->>'version' as other_paused_version
\gset
select is(public.update_tc27_enrolment_state(:'learner', :'initial_version', 'invited')->>'outcome',
    'invalid', 'The endpoint cannot set an enrolment back to invited');
select is(public.update_tc27_enrolment_state('40000000-0000-4000-8000-000000000099', :'initial_version',
    'paused')->>'outcome', 'missing', 'A missing enrolment is reported without modifying any state');
select is(public.update_tc27_enrolment_state(:'invited_learner', :'invited_version', 'active')->>'outcome',
    'conflict', 'Founder restoration cannot replace the invited learner setup workflow');
select is(public.update_tc27_enrolment_state(:'invited_learner', :'invited_version', 'ended')->>'outcome',
    'conflict', 'Ending class access is reserved for a learner who had class access');
select is(public.update_tc27_enrolment_state(:'learner', 'stale', 'paused')->>'outcome',
    'stale', 'A stale version cannot pause the enrolment');

select public.update_tc27_enrolment_state(:'learner', :'initial_version', 'paused') as paused
\gset
select is(:'paused'::jsonb->>'outcome', 'updated', 'The founder can pause an active enrolment');
select is(:'paused'::jsonb#>>'{entry,state}', 'paused', 'Paused status is returned in the enrolment document');
select isnt(:'paused'::jsonb#>>'{entry,version}', :'initial_version', 'Pausing advances the enrolment version');
select ok(:'paused'::jsonb#>>'{entry,memberships,0,state}' = 'removal_due'
    and :'paused'::jsonb#>>'{entry,memberships,1,state}' = 'removal_due',
    'Pausing flags approved memberships in both the current and retired groups');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.current_access()->'activeCohortCodes', '[]'::jsonb,
    'The same learner loses current class access after pause');
select is(public.open_tc_student_replay(:'lesson')->>'outcome', 'unavailable',
    'The existing learner session cannot resolve a replay after pause');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.update_tc27_enrolment_state(:'learner', :'initial_version', 'active')->>'outcome',
    'stale', 'Restoration is subject to the same version check');
select is(public.update_tc27_enrolment_state(:'paused_learner', :'other_paused_version', 'active')->>'outcome',
    'conflict', 'Restoration is denied if the linked Auth identity is no longer confirmed');
select public.update_tc27_enrolment_state(:'learner', :'paused'::jsonb#>>'{entry,version}', 'active') as restored
\gset
select is(:'restored'::jsonb#>>'{entry,state}', 'active', 'A paused learner with a verified linked identity is restored');
select is(:'restored'::jsonb#>>'{entry,memberships,0,state}', 'removal_due',
    'Restoration preserves the Telegram decision awaiting founder follow-up');

set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.current_access()->'activeCohortCodes', '["TC27"]'::jsonb,
    'The restored account can open its cohort through the existing session');
select is(public.open_tc_student_replay(:'lesson')->>'outcome', 'group_approval_required',
    'Replay still requires approval for the current Telegram group');
set local request.jwt.claims = '{"role":"authenticated","sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select public.set_tc27_telegram_membership(:'learner', :'restored'::jsonb#>>'{entry,version}',
    :'current_group', 'approved') as reapproved
\gset
select is(:'reapproved'::jsonb->>'outcome', 'updated', 'The founder can record a verified current membership after restore');
select public.update_tc27_enrolment_state(:'learner', :'reapproved'::jsonb#>>'{entry,version}', 'ended') as ended
\gset
select is(:'ended'::jsonb#>>'{entry,state}', 'ended', 'The founder can end confirmed class access');
select is(:'ended'::jsonb#>>'{entry,memberships,0,state}', 'removal_due',
    'Ending class access flags the reapproved Telegram membership');
select is(public.update_tc27_enrolment_state(:'learner', :'ended'::jsonb#>>'{entry,version}', 'active')->>'outcome',
    'conflict', 'An ended enrolment cannot be restored');
select is(public.update_tc27_enrolment_state(:'paused_learner', :'other_paused_version', 'ended')#>>'{entry,state}',
    'ended', 'A founder can finish offboarding a paused learner');

reset role;
select ok((select eligible_at = now() - interval '1 day' and invite_issued_at = now()
    from academy.lifetime_entitlements where profile_id = :'profile' and community_code = 'mentees_general'),
    'Pausing, restoring and ending preserve the independent lifetime grant and issuance record');
select ok((select replay_state = 'time_limited' and replay_from = now() - interval '1 day'
    and replay_until = now() + interval '1 day' from academy.enrolments where id = :'learner'),
    'Class state decisions preserve the recorded terms of the replay grant');
select results_eq(format('select previous_state, new_state from academy.admin_activity
        where target_id = %L and action = ''enrolment.state_changed'' order by previous_state, new_state', :'learner'),
    $$values ('active'::text, 'ended'::text), ('active', 'paused'), ('paused', 'active')$$,
    'Each committed class transition records its previous and resulting state once');

select * from finish();
rollback;
