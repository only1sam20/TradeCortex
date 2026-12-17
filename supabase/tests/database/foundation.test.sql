begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(30);

select is_empty(
    $$select unnest(array[
        'profiles', 'role_assignments', 'cohorts', 'cohort_phases', 'enrolments', 'enquiries',
        'community_groups', 'lifetime_entitlements', 'student_invitations', 'delivery_outbox',
        'telegram_class_groups', 'lessons', 'lesson_replays', 'telegram_memberships',
        'content_entries', 'content_revisions', 'reviews', 'review_invitations',
        'review_revisions', 'evidence_objects', 'admin_activity', 'abuse_counters'
    ])
    except select tablename::text from pg_catalog.pg_tables where schemaname = 'academy'$$,
    'All 22 foundation tables are present'
);
select ok(
    not exists (
        select 1
        from pg_catalog.pg_class as relation
        join pg_catalog.pg_namespace as namespace on namespace.oid = relation.relnamespace
        where namespace.nspname = 'academy' and relation.relkind = 'r'
          and not (relation.relrowsecurity and relation.relforcerowsecurity)
    ),
    'Every academy table forces row-level security'
);
select ok(
    not has_schema_privilege('anon', 'academy', 'usage')
    and not has_schema_privilege('authenticated', 'academy', 'usage')
    and not has_schema_privilege('service_role', 'academy', 'usage'),
    'Client and ordinary service data roles lack academy schema usage'
);
select is(
    (select public from storage.buckets where id = 'review-evidence'),
    false,
    'The review evidence bucket is private'
);
select ok(
    exists (
        select 1 from pg_catalog.pg_policies
        where schemaname = 'storage' and tablename = 'objects'
          and policyname = 'block_direct_review_evidence_access' and permissive = 'RESTRICTIVE'
    ),
    'The evidence policy also restricts future permissive browser policies'
);
select throws_ok(
    $$insert into academy.enrolments (profile_id, cohort_id) values
      ('20000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001')$$,
    '23505', null, 'A learner has at most one enrolment in a cohort'
);
select throws_ok(
    $$update academy.enrolments set state = 'active' where id = '40000000-0000-4000-8000-000000000002'$$,
    '23503', null, 'An unlinked profile cannot have an active enrolment'
);
select throws_ok(
    $$update academy.profiles set email = 'other-address@example.test'
      where id = '20000000-0000-4000-8000-000000000002'$$,
    '23514', null, 'A linked identity must match the intended email'
);
select throws_ok(
    $$update academy.profiles set auth_user_id = null where id = '20000000-0000-4000-8000-000000000002'$$,
    '23503', null, 'An active enrolment prevents detaching its Auth identity'
);
select throws_ok(
    $$update academy.enrolments set replay_state = 'time_limited', replay_from = now(), replay_until = now()
      where id = '40000000-0000-4000-8000-000000000001'$$,
    '23514', null, 'A time-limited replay needs a positive interval'
);

update academy.cohort_phases set starts_on = '2027-01-01', ends_on = '2027-03-31'
where cohort_id = '30000000-0000-4000-8000-000000000001' and phase = 'teaching';
select throws_ok(
    $$update academy.cohort_phases set starts_on = '2027-03-31', ends_on = '2027-06-30'
      where cohort_id = '30000000-0000-4000-8000-000000000001' and phase = 'guidance'$$,
    '23P01', null, 'Confirmed cohort phases cannot overlap on a shared date'
);

insert into academy.student_invitations (enrolment_id, recipient_email, generation, token_digest, expires_at)
values ('40000000-0000-4000-8000-000000000002', 'invited@example.test', 1, decode(repeat('ab', 32), 'hex'), now() + interval '1 day');
select throws_ok(
    $$insert into academy.student_invitations (enrolment_id, recipient_email, generation, token_digest, expires_at)
      values ('40000000-0000-4000-8000-000000000002', 'invited@example.test', 2, decode(repeat('cd', 32), 'hex'), now() + interval '1 day')$$,
    '23505', null, 'An enrolment has at most one current invitation generation'
);
select throws_ok(
    $$insert into academy.delivery_outbox (invitation_id)
      select id from academy.student_invitations where enrolment_id = '40000000-0000-4000-8000-000000000002'$$,
    '23514', null, 'Queued delivery requires an encrypted payload and key reference'
);

insert into academy.delivery_outbox (invitation_id, ciphertext, key_ref)
select id, decode('01', 'hex'), 'synthetic' from academy.student_invitations
where enrolment_id = '40000000-0000-4000-8000-000000000002';
select throws_ok(
    $$update academy.delivery_outbox set state = 'accepted', final_at = now() where key_ref = 'synthetic'$$,
    '23514', null, 'Provider acceptance requires encrypted delivery material to be cleared'
);

insert into academy.telegram_class_groups (id, cohort_id, private_chat_ref)
values ('60000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002', '999999999999999999');
select throws_ok(
    $$insert into academy.telegram_class_groups (cohort_id, private_chat_ref) values
      ('30000000-0000-4000-8000-000000000002', '999999999999999998')$$,
    '23505', null, 'A cohort has at most one current Telegram class group'
);
select throws_ok(
    $$insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state) values
      ('40000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000001',
       '30000000-0000-4000-8000-000000000001', 'approved')$$,
    '23503', null, 'Telegram membership cannot link an enrolment with a different cohort group'
);
select throws_ok(
    $$insert into academy.lesson_replays (lesson_id, cohort_id, class_group_id, message_id, post_url) values
      ('50000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
       '60000000-0000-4000-8000-000000000001', 1, 'https://telegram-fixture.invalid/message')$$,
    '23503', null, 'Replay publication cannot link a lesson with a different cohort group'
);

insert into academy.content_entries (id, kind, slug) values
    ('70000000-0000-4000-8000-000000000001', 'home', 'home'),
    ('70000000-0000-4000-8000-000000000002', 'guide', 'synthetic-guide');
insert into academy.content_revisions (id, entry_id, revision_no, title, body, created_by) values
    ('80000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000002', 1,
     'Synthetic title', 'Synthetic body', '20000000-0000-4000-8000-000000000001');
select throws_ok(
    $$update academy.content_entries set draft_revision_id = '80000000-0000-4000-8000-000000000001'
      where id = '70000000-0000-4000-8000-000000000001'$$,
    '23503', null, 'Content pointers cannot select another entry’s revision'
);

insert into academy.reviews (id, relationship_kind, verified_by) values
    ('90000000-0000-4000-8000-000000000001', 'personal_guidance', '20000000-0000-4000-8000-000000000001'),
    ('90000000-0000-4000-8000-000000000002', 'personal_guidance', '20000000-0000-4000-8000-000000000001');
insert into academy.review_revisions (id, review_id, revision_no) values
    ('a0000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000002', 1);
select throws_ok(
    $$update academy.reviews set latest_revision_id = 'a0000000-0000-4000-8000-000000000001'
      where id = '90000000-0000-4000-8000-000000000001'$$,
    '23503', null, 'A review pointer cannot select another contributor’s revision'
);

-- Exercise the actual restrictive policy with a temporary permissive policy.
insert into storage.objects (id, bucket_id, name)
values ('b0000000-0000-4000-8000-000000000001', 'review-evidence', 'synthetic-foundation-object');
grant select on storage.objects to authenticated;
create policy synthetic_allow_review_evidence on storage.objects
    for select to authenticated using (bucket_id = 'review-evidence');

set local role anon;
select throws_ok($$select public.current_access()$$, '42501', null, 'Signed-out callers cannot invoke current access');
select throws_ok($$select message from academy.enquiries$$, '42501', null, 'Signed-out callers cannot read the enquiry inbox');
reset role;

set local role authenticated;
select throws_ok($$select email from academy.profiles$$, '42501', null, 'Authenticated clients cannot read base profile rows');
select is((select count(*) from storage.objects where bucket_id = 'review-evidence'), 0::bigint,
    'Authenticated clients cannot read evidence even with another policy granting access');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select is(public.current_access(), '{"founderAdmin":true,"activeCohortCodes":[]}'::jsonb, 'Verified founder has the current founder role');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is(public.current_access(), '{"founderAdmin":false,"activeCohortCodes":["TC27"]}'::jsonb, 'Active learner has TC27 access');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select is(public.current_access(), '{"founderAdmin":false,"activeCohortCodes":[]}'::jsonb, 'Invited account gets no active access');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
select is(public.current_access(), '{"founderAdmin":false,"activeCohortCodes":[]}'::jsonb, 'Paused account gets no active access');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000005';
select is(public.current_access(), '{"founderAdmin":false,"activeCohortCodes":["TEST28"]}'::jsonb, 'Another cohort’s learner gets only their own cohort');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000099';
select is(public.current_access(), '{"founderAdmin":false,"activeCohortCodes":[]}'::jsonb, 'An unknown identity gets no active access');
reset role;

delete from academy.role_assignments where profile_id = '20000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select is(public.current_access(), '{"founderAdmin":false,"activeCohortCodes":[]}'::jsonb, 'Current access reflects founder role removal without signing in again');
reset role;

select * from finish();
rollback;
