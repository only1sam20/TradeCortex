-- Synthetic local fixtures. Never include this seed when pushing migrations to a hosted project.
create extension if not exists pgcrypto with schema extensions;

with fixture_users (id, email) as (
    values
        ('10000000-0000-4000-8000-000000000001'::uuid, 'founder@example.test'),
        ('10000000-0000-4000-8000-000000000002'::uuid, 'active@example.test'),
        ('10000000-0000-4000-8000-000000000003'::uuid, 'invited@example.test'),
        ('10000000-0000-4000-8000-000000000004'::uuid, 'paused@example.test'),
        ('10000000-0000-4000-8000-000000000005'::uuid, 'other-cohort@example.test')
)
insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, recovery_token, email_change_token_new, email_change,
    email_change_token_current, reauthentication_token, phone_change, phone_change_token
)
select
    '00000000-0000-0000-0000-000000000000', id, 'authenticated', 'authenticated', email,
    extensions.crypt('TC27-local-fixture-2026!', extensions.gen_salt('bf')), now(),
    '{"provider":"email","providers":["email"]}'::jsonb, '{"fixture":true}'::jsonb, now(), now(),
    '', '', '', '', '', '', '', ''
from fixture_users;

insert into auth.identities (id, provider_id, user_id, identity_data, provider, created_at, updated_at)
select
    gen_random_uuid(), id::text, id,
    jsonb_build_object('sub', id::text, 'email', email, 'email_verified', true, 'phone_verified', false),
    'email', now(), now()
from auth.users
where id in (
    '10000000-0000-4000-8000-000000000001',
    '10000000-0000-4000-8000-000000000002',
    '10000000-0000-4000-8000-000000000003',
    '10000000-0000-4000-8000-000000000004',
    '10000000-0000-4000-8000-000000000005'
);

insert into academy.profiles (id, auth_user_id, name, email) values
    ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'Synthetic founder', 'founder@example.test'),
    ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', 'Synthetic active learner', 'active@example.test'),
    ('20000000-0000-4000-8000-000000000003', null, 'Synthetic invited learner', 'invited@example.test'),
    ('20000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000004', 'Synthetic paused learner', 'paused@example.test'),
    ('20000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000005', 'Synthetic other-cohort learner', 'other-cohort@example.test');

insert into academy.role_assignments (profile_id, role)
values ('20000000-0000-4000-8000-000000000001', 'founder_admin');

insert into academy.cohorts (id, code, name, time_zone) values
    ('30000000-0000-4000-8000-000000000001', 'TC27', 'TC27', 'Africa/Lagos'),
    ('30000000-0000-4000-8000-000000000002', 'TEST28', 'Synthetic second cohort', 'Africa/Lagos');

insert into academy.cohort_phases (cohort_id, phase) values
    ('30000000-0000-4000-8000-000000000001', 'teaching'),
    ('30000000-0000-4000-8000-000000000001', 'guidance');

insert into academy.enrolments (id, profile_id, cohort_id, state) values
    ('40000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001', 'active'),
    ('40000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000001', 'invited'),
    ('40000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000004', '30000000-0000-4000-8000-000000000001', 'paused'),
    ('40000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000005', '30000000-0000-4000-8000-000000000002', 'active');

insert into academy.community_groups (code, name) values ('mentees_general', 'General mentees');

insert into academy.lessons (id, cohort_id, position, title, topic, starts_at, notes, state, published_at) values
    ('50000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 1, 'Market Structure', 'Technical analysis', '2027-01-18 18:00:00+00', 'Synthetic lesson notes for local checks.', 'published', '2026-12-11 10:00:00+00'),
    ('50000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001', 2, 'Synthetic second lesson', 'Technical analysis', null, '', 'published', '2026-12-11 10:00:00+00'),
    ('50000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000001', 3, 'Synthetic draft lesson', 'Fundamental analysis', null, '', 'draft', null),
    ('50000000-0000-4000-8000-000000000004', '30000000-0000-4000-8000-000000000002', 1, 'Synthetic other-cohort lesson', 'Technical analysis', null, '', 'published', '2026-12-11 10:00:00+00');

insert into academy.enquiries (name, email, message)
values ('Synthetic enquiry', 'enquiry@example.test', 'Synthetic test enquiry for the local inbox.');
